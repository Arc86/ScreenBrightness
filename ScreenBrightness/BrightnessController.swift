import AppKit
import Observation
import OSLog
import ServiceManagement

@MainActor
@Observable
final class BrightnessController {
    typealias Status = ScreenController.Status

    static let shared = BrightnessController()

    static let idleMinuteChoices = [1, 2, 5, 10, 15, 30]
    static let lockDelayChoices = [5, 15, 30, 60]
    private static let log = Logger(subsystem: "com.jespermol.ScreenBrightness", category: "idle")
    private static let scheduleLog = Logger(subsystem: "com.jespermol.ScreenBrightness", category: "schedule")

    // MARK: Screens

    /// One controller per online screen, left to right.
    private(set) var screens: [ScreenController] = []
    /// The screen with the menu bar, else the first one. Shortcuts, Siri and Control Center act on it.
    var mainScreen: ScreenController? {
        screens.first { $0.id == CGMainDisplayID() } ?? screens.first
    }
    /// The screen the mouse pointer is on, which the brightness keys, shortcuts and scrolling act on.
    var screenUnderMouse: ScreenController? {
        let nsScreens = NSScreen.screens
        guard let index = ScreenSelection.index(containing: NSEvent.mouseLocation, in: nsScreens.map(\.frame)),
              let number = nsScreens[index].deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        else { return nil }
        return screens.first { $0.id == number.uint32Value }
    }
    /// The screens presets, the schedule and idle dimming act on: every ready screen, minus the built-in
    /// one unless macOS's auto-brightness for it is known to be off.
    var sharedScreens: [ScreenController] {
        // A monitor showing another computer is left alone (see `InputOwnership`).
        let candidates = screens.map { (isBuiltIn: $0.info.isBuiltIn, isReady: $0.status == .ready && $0.showsThisMac) }
        return ScreenSelection.shared(candidates, autoBrightness: BuiltInBrightness.isAutoBrightnessEnabled)
            .map { screens[$0] }
    }

    // Forwards to the main screen, for the menu bar icon and the intents.
    var status: Status { mainScreen?.status ?? .unavailable }
    var display: ScreenInfo? { mainScreen?.info }
    /// See `BrightnessLevel`: 0…100 is hardware brightness, below 0 is extra (software) dimming.
    var level: Double { mainScreen?.level ?? 50 }

    /// Sound is playing through the monitor, so its volume is ours to control.
    private(set) var isMonitorAudioActive = false
    /// True while dimmed for inactivity; the next input restores the previous level.
    private(set) var isIdleDimmed = false
    /// Apps currently keeping the display awake, which pauses idle dimming.
    private(set) var idleDimBlockers: [String] = []
    private(set) var launchesAtLogin = SMAppService.mainApp.status == .enabled
    /// Shortcuts another app already owns.
    private(set) var hotkeyConflicts: Set<BrightnessDirection> = []
    /// Where the schedule stands, while it is on and can be placed in the day.
    private(set) var scheduleState: ScheduleState?
    /// Set by a manual change while the schedule is on; the schedule takes over again at this time.
    private(set) var schedulePausedUntil: Date? = UserDefaults.standard.object(forKey: "schedulePausedUntil") as? Date {
        didSet { UserDefaults.standard.set(schedulePausedUntil, forKey: "schedulePausedUntil") }
    }

    /// Every colour preset any screen lists, for choosing what a brightness preset switches to.
    var presetColorChoices: [ColorPreset] {
        var seen = Set<Int>()
        return screens.flatMap(\.colorPresets).filter { seen.insert($0.code).inserted }
    }
    var minimumLevel: Double { allowsExtraDimming ? BrightnessLevel.extraDimFloor : 0 }

    // MARK: Settings

    var presets: [Preset] = Preset.load() {
        didSet {
            Preset.save(presets)
            ScreenBrightnessShortcuts.updateAppShortcutParameters()
            if schedule.isEnabled { updateSchedule() }
        }
    }
    var schedule = StoredSettings.schedule() {
        didSet {
            StoredSettings.set(schedule)
            if !schedule.isEnabled || schedule.entries != oldValue.entries {
                // Start over: the next update fades in from wherever the new schedule says it should be.
                activeScheduleEntryID = nil
                schedulePausedUntil = nil
            }
            if schedule.usesSun { sunLocation.updateIfNeeded() }
            updateSchedule()
        }
    }
    var turnsOffWhenLocked = StoredSettings.bool("turnsOffWhenLocked", default: false) {
        didSet { StoredSettings.set(turnsOffWhenLocked, for: "turnsOffWhenLocked") }
    }
    /// Seconds after locking before the displays go to sleep.
    var lockDelay = StoredSettings.integer("lockDelay", default: 15) {
        didSet { StoredSettings.set(lockDelay, for: "lockDelay") }
    }
    var smoothTransitions = StoredSettings.bool("smoothTransitions", default: true) {
        didSet {
            StoredSettings.set(smoothTransitions, for: "smoothTransitions")
            pushScreenSettings()
        }
    }
    var allowsExtraDimming = StoredSettings.bool("allowsExtraDimming", default: true) {
        didSet {
            StoredSettings.set(allowsExtraDimming, for: "allowsExtraDimming")
            pushScreenSettings()
            guard !allowsExtraDimming else { return }
            for screen in screens where screen.targetLevel < 0 {
                screen.changeLevel(to: 0, duration: 0)
            }
        }
    }
    var dimmingMethod = SoftwareDimmer.Method(rawValue: StoredSettings.string("dimmingMethod") ?? "") ?? .gamma {
        didSet {
            StoredSettings.set(dimmingMethod.rawValue, for: "dimmingMethod")
            pushScreenSettings()
        }
    }
    var dimsWhenIdle = StoredSettings.bool("dimsWhenIdle", default: true) {
        didSet { StoredSettings.set(dimsWhenIdle, for: "dimsWhenIdle") }
    }
    var idleMinutes = StoredSettings.integer("idleMinutes", default: 5) {
        didSet { StoredSettings.set(idleMinutes, for: "idleMinutes") }
    }
    var controlsMonitorVolume = StoredSettings.bool("controlsMonitorVolume", default: true) {
        didSet { StoredSettings.set(controlsMonitorVolume, for: "controlsMonitorVolume") }
    }
    var brighterHotkey = StoredSettings.hotkey("brighterHotkey", default: .defaultBrighter) {
        didSet { StoredSettings.set(brighterHotkey, for: "brighterHotkey"); registerHotkeys() }
    }
    var dimmerHotkey = StoredSettings.hotkey("dimmerHotkey", default: .defaultDimmer) {
        didSet { StoredSettings.set(dimmerHotkey, for: "dimmerHotkey"); registerHotkeys() }
    }

    let inputTap = SystemInputTap()
    let sunLocation = SunLocation()

    @ObservationIgnored private let hud = LevelHUD()
    /// One "Keep this resolution?" prompt at a time, shared by every screen.
    @ObservationIgnored let resolutionConfirmation = ResolutionConfirmation()
    @ObservationIgnored private let hotkeys = HotkeyCenter()
    /// Where the main screen's level is heading, which runs ahead of `level` during a fade.
    private var targetLevel: Double { mainScreen?.targetLevel ?? 50 }
    private var screenSettings: ScreenSettings {
        ScreenSettings(minimumLevel: minimumLevel, smoothTransitions: smoothTransitions, dimmingMethod: dimmingMethod)
    }
    /// The level each screen had when idle dimming took it down.
    @ObservationIgnored private var idleRestoreLevels: [CGDirectDisplayID: Double] = [:]
    @ObservationIgnored private var idleTimer: Timer?
    @ObservationIgnored private var scheduleTimer: Timer?
    /// The latest level asked for on a screen whose input is being re-read; applied once the reading is in.
    @ObservationIgnored private var pendingLevels: [CGDirectDisplayID: (value: Double, animated: Bool, showHUD: Bool)] = [:]
    /// How old an input reading may be before a change re-reads it. The other computer's user can
    /// switch the monitor over at any moment.
    private static let inputMaxAge: TimeInterval = 3
    /// The entry the schedule last faded into, and the level each screen's fade started from.
    @ObservationIgnored private var activeScheduleEntryID: UUID?
    @ObservationIgnored private var scheduleFadeStart: [CGDirectDisplayID: Double] = [:]
    @ObservationIgnored private var lockTask: Task<Void, Never>?
    /// A control's command that launched the app, run once the monitor answers.
    @ObservationIgnored private var launchCommand = UserDefaults.standard.string(forKey: "command").flatMap(SharedStore.Command.init)
    #if DEBUG
    @ObservationIgnored private let createdAt = Date.now
    #endif

    private init() {
        // Copies presets saved by older versions into the shared store, where the controls extension reads them.
        Preset.save(presets)
        inputTap.onBrightnessKey = { [weak self] direction, fine in
            self?.step(direction: direction, fine: fine) ?? false
        }
        inputTap.onVolumeKey = { [weak self] key, fine in
            self?.handleVolumeKey(key, fine: fine) ?? false
        }
        inputTap.onStatusItemScroll = { [weak self] deltaY, isPrecise in
            self?.scroll(deltaY: deltaY, isPrecise: isPrecise)
        }
        inputTap.start()
        hotkeys.onPress = { [weak self] direction in
            // A shortcut can't pass through, so with no controllable screen under the mouse it does nothing.
            _ = self?.step(direction: direction, fine: false)
        }
        registerHotkeys()
        updateScreens()

        let center = NotificationCenter.default
        center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reconnect() }
        }
        center.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.screens.forEach { $0.tearDown() }
                SoftwareDimmer.restoreAll()
            }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reconnect() }
        }
        let distributed = DistributedNotificationCenter.default()
        distributed.addObserver(forName: DisplaySleep.lockedNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.screenLocked() }
        }
        distributed.addObserver(forName: DisplaySleep.unlockedNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.lockTask?.cancel()
                self?.lockTask = nil
            }
        }
        distributed.addObserver(forName: SharedStore.commandNotification, object: nil, queue: .main) { [weak self] notification in
            let command = (notification.object as? String).flatMap(SharedStore.Command.init)
            MainActor.assumeIsolated {
                if let command { self?.perform(command) }
            }
        }
        sunLocation.onChange = { [weak self] in self?.updateSchedule() }
        if schedule.isEnabled && schedule.usesSun { sunLocation.updateIfNeeded() }
        scheduleTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleTick() }
        }
        scheduleIdleCheck(after: 5)
        Task { await refresh() }
        #if DEBUG
        openDebugPreviewIfRequested()
        #endif
    }

    // MARK: Reading

    /// Re-reads every screen so the UI matches changes made with the monitors' own buttons.
    func refresh() async {
        isMonitorAudioActive = SystemStatus.isOutputtingToDisplayAudio()
        await withTaskGroup(of: Void.self) { group in
            for screen in screens {
                group.addTask { await screen.refresh() }
            }
        }
        guard screens.contains(where: { $0.status == .ready }) else { return }

        updateSchedule()
        if let command = launchCommand {
            launchCommand = nil
            perform(command)
        }
    }

    // MARK: Brightness

    /// A deliberate change by the user on the main screen, from Shortcuts and Siri (and the menu,
    /// until it shows every screen).
    func setLevel(_ value: Double, animated: Bool = false, showHUD: Bool = false) {
        guard let mainScreen else { return }
        setLevel(value, on: mainScreen, animated: animated, showHUD: showHUD)
    }

    /// A deliberate change by the user on one screen, from the menu, keys, shortcuts or scrolling.
    func setLevel(_ value: Double, on screen: ScreenController, animated: Bool = false, showHUD: Bool = false) {
        guard screen.isInputFresh(maxAge: Self.inputMaxAge) else {
            // Re-read the input first. Changes that arrive meanwhile (a slider drag) keep only the latest.
            let isWaiting = pendingLevels[screen.id] != nil
            pendingLevels[screen.id] = (value, animated, showHUD)
            guard !isWaiting else { return }
            Task {
                await screen.checkInput(maxAge: Self.inputMaxAge)
                guard let pending = self.pendingLevels.removeValue(forKey: screen.id) else { return }
                self.setLevel(pending.value, on: screen, animated: pending.animated, showHUD: pending.showHUD)
            }
            return
        }
        guard screen.showsThisMac else {
            if showHUD { showOtherInputHUD(for: screen) }
            return
        }
        // Any deliberate change ends an idle dim: the other screens come back, this one takes the new level.
        endIdleDim(except: [screen.id])
        // A manual change on any screen pauses the schedule, so it doesn't overwrite the change.
        pauseSchedule()
        screen.changeLevel(to: value, duration: animated ? 0.3 : 0)
        if showHUD { showLevelHUD(for: screen) }
    }

    /// Fades every shared screen to the preset's level, and sets its colour on the monitors that list it.
    func apply(preset: Preset) {
        Task {
            await checkInputs(maxAge: Self.inputMaxAge)
            applyNow(preset)
        }
    }

    private func applyNow(_ preset: Preset) {
        let shared = sharedScreens
        guard !shared.isEmpty else { return }
        endIdleDim(except: Set(shared.map(\.id)))
        pauseSchedule()
        for screen in shared {
            screen.changeLevel(to: Double(preset.level), duration: 0.3)
            applyColor(of: preset, to: screen)
        }
    }

    /// Runs a command sent by a Control Center control.
    func perform(_ command: SharedStore.Command) {
        switch command {
        case .step(let direction):
            if let mainScreen { step(mainScreen, direction: direction, fine: false) }
        case .applyPreset(let id):
            if let preset = presets.first(where: { $0.id == id }) { apply(preset: preset) }
        case .turnOffMonitor:
            DisplaySleep.sleepNow()
        }
    }

    /// A brightness key or shortcut, for the screen under the mouse. Returns false when the app can't
    /// control that screen, so a key can go on to macOS.
    @discardableResult
    func step(direction: BrightnessDirection, fine: Bool) -> Bool {
        guard let screen = screenUnderMouse, screen.status == .ready else { return false }
        step(screen, direction: direction, fine: fine)
        return true
    }

    private func step(_ screen: ScreenController, direction: BrightnessDirection, fine: Bool) {
        let step = fine ? BrightnessLevel.keyStep / 4 : BrightnessLevel.keyStep
        setLevel(BrightnessLevel.stepped(from: screen.targetLevel, direction: direction, step: step), on: screen, showHUD: true)
    }

    /// Scrolling on the menu bar icon, which sits on the screen the mouse is on.
    private func scroll(deltaY: Double, isPrecise: Bool) {
        guard let screen = screenUnderMouse, screen.status == .ready else { return }
        // Trackpads and free-spinning wheels send many small precise deltas; notched wheels send one per click.
        let change = isPrecise ? deltaY * 0.25 : (deltaY > 0 ? 1 : -1) * BrightnessLevel.keyStep / 2
        setLevel(screen.targetLevel + change, on: screen, showHUD: true)
    }

    /// A key or scroll on a monitor that's showing another computer: say so instead of changing it.
    private func showOtherInputHUD(for screen: ScreenController) {
        let input = screen.currentInput?.name ?? "another input"
        hud.show(LevelHUD.Content(
            systemImage: "cable.connector.horizontal",
            title: "\(screen.info.name) is on \(input)",
            fraction: 0,
            value: 0,
            valueText: "–"), on: screen.info.screen)
    }

    /// Re-reads which input each monitor shows (all of them, or `targets`), unless read within `maxAge`.
    private func checkInputs(of targets: [ScreenController]? = nil, maxAge: TimeInterval) async {
        await withTaskGroup(of: Void.self) { group in
            for screen in targets ?? screens {
                group.addTask { await screen.checkInput(maxAge: maxAge) }
            }
        }
    }

    private func showLevelHUD(for screen: ScreenController) {
        let target = screen.targetLevel
        hud.show(LevelHUD.Content(
            systemImage: BrightnessSymbol.name(for: target),
            title: target < 0 ? "Extra dimming" : screen.info.name,
            fraction: (target - minimumLevel) / (100 - minimumLevel),
            value: target,
            isAccented: target < 0), on: screen.info.screen)
    }

    // MARK: Idle dimming

    private func scheduleIdleCheck(after interval: TimeInterval) {
        idleTimer?.invalidate()
        idleTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                Task { await self?.checkIdle() }
            }
        }
    }

    private func checkIdle() async {
        var idleSeconds = SystemStatus.secondsSinceLastInput() ?? 0
        var threshold = Double(idleMinutes * 60)
        #if DEBUG
        // SB_IDLE_SECONDS shortens the threshold; SB_FAKE_IDLE_UNTIL=<s> reports idle for that long after launch.
        if let override = ProcessInfo.processInfo.environment["SB_IDLE_SECONDS"].flatMap(Double.init) { threshold = override }
        if let fakeUntil = ProcessInfo.processInfo.environment["SB_FAKE_IDLE_UNTIL"].flatMap(Double.init) {
            idleSeconds = Date.now.timeIntervalSince(createdAt) < fakeUntil ? 999 : 0
        }
        #endif

        if isIdleDimmed {
            if idleSeconds < 1 {
                Self.log.info("Input after idle, restoring \(self.idleRestoreLevels.count) screens")
                endIdleDim()
                scheduleIdleCheck(after: 5)
            } else {
                // Poll quickly while dimmed so the screen comes back as soon as the user does.
                scheduleIdleCheck(after: 0.25)
            }
            return
        }

        if dimsWhenIdle, idleSeconds >= threshold {
            // While this Mac sits idle, someone may be working on another computer on the same monitor.
            await checkInputs(maxAge: 0)
            let shared = sharedScreens
            if !shared.isEmpty {
                idleDimBlockers = SystemStatus.appsPreventingDisplaySleep()
                let dimmable = shared.filter { $0.targetLevel > 0 }
                if idleDimBlockers.isEmpty && !dimmable.isEmpty {
                    Self.log.info("Idle for \(Int(idleSeconds)) s, dimming \(dimmable.count) screens")
                    idleRestoreLevels = Dictionary(dimmable.map { ($0.id, $0.targetLevel) }, uniquingKeysWith: { first, _ in first })
                    isIdleDimmed = true
                    for screen in dimmable { screen.changeLevel(to: 0, duration: 2) }
                    scheduleIdleCheck(after: 0.25)
                    return
                }
            }
        }
        // Check again around when the threshold could next be crossed.
        scheduleIdleCheck(after: min(max(threshold - idleSeconds, 5), 30))
    }

    /// Brings each idle-dimmed screen back to its own level, except the `excluded` ones the user has
    /// just set. A screen that went away while dimmed is forgotten, never restored onto another one.
    private func endIdleDim(except excluded: Set<CGDirectDisplayID> = []) {
        guard isIdleDimmed else { return }
        isIdleDimmed = false
        let restores = ScreenSelection.idleRestores(saved: idleRestoreLevels, online: screens.map(\.id), except: excluded)
        idleRestoreLevels = [:]
        let targets = restores.compactMap { restore in
            screens.first { $0.id == restore.id }.map { (screen: $0, level: restore.level) }
        }
        guard !targets.isEmpty else { return }
        // Input on this Mac doesn't mean the monitor shows it: with a shared keyboard the monitor may
        // be on the other computer, which this Mac must leave alone.
        Task {
            await checkInputs(of: targets.map(\.screen), maxAge: 0)
            for target in targets { target.screen.changeLevel(to: target.level, duration: 0.3) }
        }
    }

    // MARK: Schedule

    /// The 30-second timer: re-reads the monitors' inputs before the schedule writes to them.
    private func scheduleTick() {
        guard schedule.isEnabled else { return updateSchedule() }
        Task {
            await checkInputs(maxAge: 25)
            updateSchedule()
        }
    }

    /// Moves brightness towards where the schedule says it should be. Runs every 30 seconds,
    /// so a long transition creeps along a step at a time.
    private func updateSchedule() {
        guard schedule.isEnabled, let state = schedule.state(at: .now, location: sunLocation.coordinate) else {
            scheduleState = nil
            activeScheduleEntryID = nil
            return
        }
        scheduleState = state
        if let pausedUntil = schedulePausedUntil {
            guard Date.now >= pausedUntil else { return }
            schedulePausedUntil = nil
        }
        let shared = sharedScreens
        guard !shared.isEmpty else { return }

        if state.current.id != activeScheduleEntryID {
            let isFirstUpdate = activeScheduleEntryID == nil
            activeScheduleEntryID = state.current.id
            // Joining mid-transition (at launch, or when the schedule was just turned on) picks up the fade
            // where it would have been; a new entry fades each screen from wherever it is now.
            let previousLevel = isFirstUpdate
                ? state.previous.flatMap { previous in presets.first { $0.id == previous.presetID }?.level }
                : nil
            scheduleFadeStart = [:]
            for screen in shared {
                scheduleFadeStart[screen.id] = previousLevel.map(Double.init) ?? idleRestoreLevels[screen.id] ?? screen.targetLevel
            }
            if let preset = presets.first(where: { $0.id == state.current.presetID }) {
                Self.scheduleLog.info("Fading \(shared.count) screens into \(preset.name, privacy: .public)")
                for screen in shared { applyColor(of: preset, to: screen) }
            }
        }

        for screen in shared {
            // A screen that joins mid-entry (plugged in, or auto-brightness turned off) fades from where it is.
            let start = scheduleFadeStart[screen.id] ?? idleRestoreLevels[screen.id] ?? screen.targetLevel
            scheduleFadeStart[screen.id] = start
            guard let level = state.level(from: start, presets: presets) else { continue }
            let clamped = min(max(level, minimumLevel), 100)
            if isIdleDimmed {
                idleRestoreLevels[screen.id] = clamped
            } else if abs(clamped - screen.targetLevel) >= 0.5 {
                screen.changeLevel(to: clamped, duration: 1)
            }
        }
    }

    private func pauseSchedule() {
        guard schedule.isEnabled, let scheduleState else { return }
        schedulePausedUntil = scheduleState.nextAt
    }

    func resumeSchedule() {
        guard let scheduleState else { return }
        schedulePausedUntil = nil
        activeScheduleEntryID = scheduleState.current.id
        let shared = sharedScreens
        scheduleFadeStart = [:]
        for screen in shared { scheduleFadeStart[screen.id] = screen.targetLevel }
        if let preset = presets.first(where: { $0.id == scheduleState.current.presetID }) {
            for screen in shared { applyColor(of: preset, to: screen) }
        }
        updateSchedule()
    }

    // MARK: Screen lock

    /// Puts the displays to sleep a little after the screen locks, and again whenever they wake
    /// at the lock screen and are left alone, so an OLED doesn't sit on a static image.
    private func screenLocked() {
        lockTask?.cancel()
        guard turnsOffWhenLocked else { return }
        let delay = Double(lockDelay)
        lockTask = Task { [weak self] in
            var wait = delay
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(wait))
                guard !Task.isCancelled, let self, self.turnsOffWhenLocked, DisplaySleep.isScreenLocked else { return }
                let idle = SystemStatus.secondsSinceLastInput() ?? 0
                if idle + 0.5 >= delay, !DisplaySleep.isAsleep(self.display?.displayID) {
                    Self.log.info("Screen locked and idle for \(Int(idle)) s, sleeping displays")
                    DisplaySleep.sleepNow()
                }
                wait = 5
            }
        }
    }

    // MARK: Colour, volume and contrast

    private func applyColor(of preset: Preset, to screen: ScreenController) {
        guard let code = preset.colorPreset, code != screen.colorPreset?.code,
              let color = screen.colorPresets.first(where: { $0.code == code }) else { return }
        screen.setColorPreset(color)
    }

    /// After a colour preset change has been read back: some presets (sRGB) lock brightness, which the
    /// schedule should see, and the change can affect the monitor's audio.
    private func colorPresetSettled() {
        isMonitorAudioActive = SystemStatus.isOutputtingToDisplayAudio()
        updateSchedule()
    }

    /// The monitor the volume keys drive: the first one with volume control.
    var volumeScreen: ScreenController? {
        screens.first { $0.capabilities?.supports(.volume) == true }
    }

    /// Volume keys go to the monitor only while sound plays through it; otherwise macOS handles them.
    private func handleVolumeKey(_ key: SystemInputTap.VolumeKey, fine: Bool) -> Bool {
        guard controlsMonitorVolume, let screen = volumeScreen, screen.showsThisMac,
              SystemStatus.isOutputtingToDisplayAudio() else { return false }
        isMonitorAudioActive = true
        let step = fine ? BrightnessLevel.keyStep / 4 : BrightnessLevel.keyStep
        let current = screen.volume ?? 50
        switch key {
        case .up: screen.setVolume(((current + step) / step).rounded() * step)
        case .down: screen.setVolume(((current - step) / step).rounded() * step)
        case .mute: screen.setMuted(!screen.isMuted)
        }
        showVolumeHUD(for: screen)
        return true
    }

    private func showVolumeHUD(for screen: ScreenController) {
        let level = screen.volume ?? 0
        let symbol = screen.isMuted || level == 0 ? "speaker.slash.fill"
            : level < 34 ? "speaker.wave.1.fill" : level < 67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
        hud.show(LevelHUD.Content(
            systemImage: symbol,
            title: "\(screen.info.name) speakers",
            fraction: screen.isMuted ? 0 : level / 100,
            value: level,
            valueText: screen.isMuted ? "Muted" : nil), on: screen.info.screen)
    }

    // MARK: Inputs

    /// The main screen, or when that's the built-in one (which has no inputs), the first external monitor.
    func switchInput(to input: MonitorInput) async {
        let mainExternal = mainScreen.flatMap { $0.info.isBuiltIn ? nil : $0 }
        await (mainExternal ?? screens.first { !$0.info.isBuiltIn })?.switchInput(to: input)
    }

    // MARK: Settings

    func setLaunchesAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            NSLog("ScreenBrightness: launch at login change failed: \(error)")
        }
        launchesAtLogin = SMAppService.mainApp.status == .enabled
    }

    func addPreset(level: Int? = nil) {
        guard presets.count < Preset.maximumCount else { return }
        presets.append(Preset(name: "Preset \(presets.count + 1)", level: level ?? Int(targetLevel.rounded())))
    }

    private func registerHotkeys() {
        hotkeys.register(brighter: brighterHotkey, dimmer: dimmerHotkey)
        hotkeyConflicts = hotkeys.conflicts
    }

    private func pushScreenSettings() {
        let settings = screenSettings
        for screen in screens { screen.settings = settings }
    }

    /// Matches `screens` to the online displays: drops screens that went away, adds new ones,
    /// and keeps the rest (with their state) in left-to-right order.
    private func updateScreens() {
        let online = ScreenInfo.online()
        ScreenController.migrateExtraDimLevel(to: online)
        let roster = ScreenRoster.reconcile(existing: screens.map(\.id), online: online.map(\.displayID))
        for screen in screens where roster.remove.contains(screen.id) {
            screen.tearDown()
            // Its idle restore level and schedule fade go with it, never onto another screen.
            idleRestoreLevels[screen.id] = nil
            scheduleFadeStart[screen.id] = nil
        }
        let kept = screens.filter { roster.keep.contains($0.id) }
        kept.forEach { $0.reconnect() }
        let added = online.filter { roster.add.contains($0.displayID) }.map { info in
            let screen = ScreenController(info: info, settings: screenSettings)
            screen.onColorPresetSettled = { [weak self] in self?.colorPresetSettled() }
            return screen
        }
        screens = (kept + added).sorted { CGDisplayBounds($0.id).minX < CGDisplayBounds($1.id).minX }
    }

    private func reconnect() {
        updateScreens()
        Task { await refresh() }
    }
}

/// UserDefaults access for the settings above.
private enum StoredSettings {
    static func bool(_ key: String, default value: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? value
    }

    static func integer(_ key: String, default value: Int) -> Int {
        UserDefaults.standard.object(forKey: key) as? Int ?? value
    }

    static func string(_ key: String) -> String? {
        UserDefaults.standard.string(forKey: key)
    }

    static func set(_ value: Any, for key: String) {
        UserDefaults.standard.set(value, forKey: key)
    }

    /// A missing value means "use the default"; an empty value means the user cleared the shortcut.
    static func hotkey(_ key: String, default value: Hotkey) -> Hotkey? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return value }
        return data.isEmpty ? nil : try? JSONDecoder().decode(Hotkey.self, from: data)
    }

    static func set(_ hotkey: Hotkey?, for key: String) {
        UserDefaults.standard.set(hotkey.flatMap { try? JSONEncoder().encode($0) } ?? Data(), forKey: key)
    }

    /// Until the user sets one up, the schedule is a disabled suggestion built from the presets.
    static func schedule() -> BrightnessSchedule {
        guard let data = UserDefaults.standard.data(forKey: "schedule"),
              let schedule = try? JSONDecoder().decode(BrightnessSchedule.self, from: data) else {
            return .suggested(for: Preset.load())
        }
        return schedule
    }

    static func set(_ schedule: BrightnessSchedule) {
        UserDefaults.standard.set(try? JSONEncoder().encode(schedule), forKey: "schedule")
    }
}
