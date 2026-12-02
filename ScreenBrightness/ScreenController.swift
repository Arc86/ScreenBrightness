import AppKit
import Observation

/// The shared settings each screen needs to apply a level.
struct ScreenSettings: Equatable {
    var minimumLevel: Double
    var smoothTransitions: Bool
    var dimmingMethod: SoftwareDimmer.Method
}

/// One online screen: its brightness, software dimming and (over DDC) its monitor controls.
@MainActor
@Observable
final class ScreenController: Identifiable {
    enum Status: Equatable {
        case connecting, ready, unavailable
    }

    let info: ScreenInfo
    nonisolated var id: CGDirectDisplayID { info.displayID }
    var settings: ScreenSettings {
        didSet { if settings != oldValue { applyDimming() } }
    }

    private(set) var status: Status = .connecting
    /// See `BrightnessLevel`: 0…100 is hardware brightness, below 0 is extra (software) dimming.
    private(set) var level: Double = 50
    /// Where the level is heading, which runs ahead of `level` during a fade.
    private(set) var targetLevel: Double = 50
    private(set) var capabilities: MonitorCapabilities?
    private(set) var currentInput: MonitorInput?
    /// The input this Mac is plugged into, learned from the first reading. See `InputOwnership`.
    private(set) var homeInput: MonitorInput?
    /// 0…100, or nil when the monitor doesn't report it.
    private(set) var contrast: Double?
    /// The monitor's colour temperature preset, when it lists them.
    private(set) var colorPreset: ColorPreset?
    private(set) var volume: Double?
    private(set) var isMuted = false
    /// Set when the screen reported a different brightness than the one just sent.
    private(set) var changeIgnored = false
    private(set) var isHDRActive = false
    /// The "Larger Text" to "More Space" resolutions on offer, and the one in use.
    private(set) var resolutionSteps: [DisplayModeInfo] = []
    private(set) var currentModeID: Int32?

    /// Runs after a colour preset change has been read back, so shared state (the schedule,
    /// display audio) can catch up with what the monitor did.
    @ObservationIgnored var onColorPresetSettled: (() -> Void)?

    var inputs: [MonitorInput] { capabilities?.inputs ?? [] }
    var inputOwnership: InputOwnership { .state(home: homeInput?.code, current: currentInput?.code) }
    /// False while the monitor shows another computer: then nothing but an input switch is sent.
    var showsThisMac: Bool { inputOwnership.allowsWrites }
    var colorPresets: [ColorPreset] { capabilities?.colorPresets ?? [] }

    /// Nil for the built-in screen, which has no DDC link: no contrast, colour, volume or inputs.
    @ObservationIgnored private let link: DDCLink?
    @ObservationIgnored private let backend: BrightnessBackend
    @ObservationIgnored private let dimmer = SoftwareDimmer()
    @ObservationIgnored private var lastHardwareValue: Int?
    /// Bumped on every local change so a slow read never overwrites a fresher user value.
    @ObservationIgnored private var changeGeneration = 0
    @ObservationIgnored private var hasRestoredExtraDimming = false
    @ObservationIgnored private var fadeTask: Task<Void, Never>?
    @ObservationIgnored private var verifyTask: Task<Void, Never>?
    /// Cleared by `tearDown()`; after that nothing is written to the screen any more.
    @ObservationIgnored private var isActive = true
    @ObservationIgnored private var inputCheckedAt: Date?

    private var extraDimKey: String { "extraDimLevel.\(info.unitKey)" }
    private var homeInputKey: String { "homeInput.\(info.unitKey)" }

    init(info: ScreenInfo, settings: ScreenSettings) {
        self.info = info
        self.settings = settings
        if info.isBuiltIn {
            link = nil
            backend = BuiltInBrightnessBackend(displayID: info.displayID)
        } else {
            let link = DDCLink(displayID: info.displayID)
            self.link = link
            backend = DDCBrightnessBackend(link: link)
        }
        if let code = UserDefaults.standard.object(forKey: homeInputKey) as? Int {
            homeInput = MonitorInput(code: code)
        }
        reloadResolutionSteps()
    }

    /// Moves a level saved by older, single-monitor versions to the first external screen.
    static func migrateExtraDimLevel(to screens: [ScreenInfo]) {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: "extraDimLevel") != nil,
              let external = screens.first(where: { !$0.isBuiltIn }) else { return }
        let key = "extraDimLevel.\(external.unitKey)"
        if defaults.object(forKey: key) == nil {
            defaults.set(defaults.double(forKey: "extraDimLevel"), forKey: key)
        }
        defaults.removeObject(forKey: "extraDimLevel")
    }

    // MARK: Reading

    /// Re-reads the screen so the UI matches changes made with the monitor's own buttons.
    func refresh() async {
        guard isActive else { return }
        isHDRActive = info.isHDRActive
        reloadResolutionSteps()

        let generation = changeGeneration
        guard let hardware = await backend.readBrightness() else {
            if isActive { status = .unavailable }
            return
        }
        guard isActive else { return }
        status = .ready
        // At hardware 0 the extra-dim level is ours to keep; anything else means the monitor changed.
        if generation == changeGeneration, !(hardware == 0 && level < 0) {
            level = hardware
            targetLevel = hardware
            lastHardwareValue = Int(hardware)
            restoreExtraDimmingIfNeeded(hardware: hardware)
            applyDimming()
        }

        if capabilities == nil {
            capabilities = await loadCapabilities()
        }
        await refreshMonitorControls()
    }

    /// After a restart the monitor still sits at 0, but the software dimming on top of it is gone.
    private func restoreExtraDimmingIfNeeded(hardware: Double) {
        guard !hasRestoredExtraDimming else { return }
        hasRestoredExtraDimming = true
        let saved = UserDefaults.standard.double(forKey: extraDimKey)
        guard hardware == 0, saved < 0, settings.minimumLevel < 0 else { return }
        level = max(saved, settings.minimumLevel)
        targetLevel = level
    }

    private func refreshMonitorControls() async {
        await readInput()
        guard let capabilities, let link, isActive else { return }
        if capabilities.supports(.contrast), let reading = await link.read(.contrast) {
            contrast = percent(reading)
        }
        if !colorPresets.isEmpty, let reading = await link.read(.colorPreset) {
            let code = ColorPreset.fromReading(reading.current, monitor: info.modelKey)
            colorPreset = colorPresets.first { $0.code == code }
        }
        if capabilities.supports(.volume), let reading = await link.read(.volume) {
            volume = percent(reading)
        }
        if capabilities.supports(.mute), let reading = await link.read(.mute) {
            isMuted = reading.current == 1
        }
    }

    /// Cached per monitor model, since the capabilities string takes about a second to read.
    private func loadCapabilities() async -> MonitorCapabilities? {
        guard let link else { return nil }
        let key = "capabilities.\(info.modelKey)"
        if let cached = UserDefaults.standard.string(forKey: key) {
            return MonitorCapabilities(parsing: cached)
        }
        guard let string = await link.readCapabilities() else { return nil }
        UserDefaults.standard.set(string, forKey: key)
        return MonitorCapabilities(parsing: string)
    }

    private func percent(_ reading: (current: Int, maximum: Int)) -> Double {
        (Double(reading.current) / Double(reading.maximum) * 100).rounded()
    }

    // MARK: Brightness

    /// Moves to `value`, clamped to the allowed range, fading over `duration` when smooth transitions are on.
    func changeLevel(to value: Double, duration: Double) {
        guard isActive, showsThisMac else { return }
        let target = min(max(value, settings.minimumLevel), 100)
        targetLevel = target
        fadeTask?.cancel()
        fadeTask = nil

        if duration > 0 && settings.smoothTransitions && abs(target - level) > 1 {
            let start = level
            let frames = max(Int(duration / 0.035), 2)
            fadeTask = Task { [weak self] in
                for frame in 1...frames {
                    try? await Task.sleep(for: .milliseconds(35))
                    guard !Task.isCancelled, let self else { return }
                    let progress = Double(frame) / Double(frames)
                    let eased = 1 - pow(1 - progress, 3)
                    self.applyLevel(start + (target - start) * eased)
                }
            }
        } else {
            applyLevel(target)
        }
    }

    private func applyLevel(_ value: Double) {
        guard isActive, showsThisMac else { return }
        changeGeneration += 1
        level = value

        let hardware = BrightnessLevel.hardwareValue(for: value)
        if hardware != lastHardwareValue {
            lastHardwareValue = hardware
            backend.writeBrightness(hardware)
            scheduleVerification(expecting: hardware)
        }
        applyDimming()

        if value < 0 {
            UserDefaults.standard.set(value, forKey: extraDimKey)
        } else {
            UserDefaults.standard.removeObject(forKey: extraDimKey)
        }
    }

    /// HDR ignores gamma tables, so the overlay takes over while HDR is on.
    private func applyDimming() {
        guard isActive else { return }
        let method: SoftwareDimmer.Method = isHDRActive ? .overlay : settings.dimmingMethod
        dimmer.apply(BrightnessLevel.dimFactor(for: level), to: info.displayID, method: method)
    }

    /// Reads the brightness back shortly after a change to catch monitors that lock it (HDR, Eco modes).
    private func scheduleVerification(expecting expected: Int) {
        verifyTask?.cancel()
        verifyTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let self, let reading = await self.backend.readBrightness(),
                  !Task.isCancelled else { return }
            self.changeIgnored = abs(Int(reading) - expected) > 2
            self.isHDRActive = self.info.isHDRActive
        }
    }

    // MARK: Colour, volume and contrast

    func setColorPreset(_ preset: ColorPreset) {
        guard isActive, showsThisMac, let link, colorPresets.contains(preset) else { return }
        colorPreset = preset
        link.set(.colorPreset, value: preset.code)
        // Some presets (sRGB) lock brightness; read it back so the menu shows what the monitor did.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard let self else { return }
            await self.refresh()
            guard self.isActive else { return }
            self.onColorPresetSettled?()
        }
    }

    func setContrast(_ value: Double) {
        guard isActive, showsThisMac, let link else { return }
        let value = min(max(value, 0), 100).rounded()
        contrast = value
        link.set(.contrast, value: Int(value))
    }

    func setVolume(_ value: Double) {
        guard isActive, showsThisMac, let link else { return }
        let value = min(max(value, 0), 100).rounded()
        volume = value
        link.set(.volume, value: Int(value))
        if isMuted && value > 0 { setMuted(false) }
    }

    func setMuted(_ muted: Bool) {
        guard isActive, showsThisMac, let link else { return }
        isMuted = muted
        link.set(.mute, value: muted ? 1 : 2)
    }

    // MARK: Inputs

    func switchInput(to input: MonitorInput) async {
        guard isActive, let link, await link.write(.input, value: input.code) else { return }
        currentInput = input
        inputCheckedAt = .now
    }

    /// Whether the input reading is recent enough to decide on, or there's nothing to read.
    func isInputFresh(maxAge: TimeInterval) -> Bool {
        inputs.isEmpty || InputOwnership.isFresh(checkedAt: inputCheckedAt, now: .now, maxAge: maxAge)
    }

    /// Re-reads which input the monitor shows, unless the last reading is younger than `maxAge`.
    func checkInput(maxAge: TimeInterval) async {
        guard !isInputFresh(maxAge: maxAge) else { return }
        await readInput()
    }

    /// Makes the input the monitor shows now this Mac's own, for when the first reading was the
    /// other computer's.
    func claimCurrentInput() {
        guard let currentInput else { return }
        setHomeInput(currentInput)
    }

    private func readInput() async {
        // Marked as checked even when there's nothing to read or the read fails, so callers waiting
        // on a fresh reading move on.
        defer { inputCheckedAt = .now }
        guard isActive, let link, !inputs.isEmpty else { return }
        let reading = await link.read(.input)
        guard isActive, let reading else { return }
        let input = inputs.first { $0.code == reading.current } ?? MonitorInput(code: reading.current)
        currentInput = input
        if homeInput == nil, InputOwnership.learnedHome(
            saved: nil, reading: input.code,
            secondsSinceInput: SystemStatus.secondsSinceLastInput() ?? .infinity) != nil {
            setHomeInput(input)
        }
    }

    private func setHomeInput(_ input: MonitorInput) {
        homeInput = input
        UserDefaults.standard.set(input.code, forKey: homeInputKey)
    }

    // MARK: Resolution

    /// Re-reads the display's modes, after a reconfiguration or when the menu opens (System Settings may
    /// have changed the resolution). Only assigns what changed, so an open menu doesn't redraw for nothing.
    func reloadResolutionSteps() {
        let id = info.displayID
        guard let current = DisplayModes.current(for: id), let native = DisplayModes.native(for: id) else {
            if !resolutionSteps.isEmpty { resolutionSteps = [] }
            if currentModeID != nil { currentModeID = nil }
            return
        }
        let steps = DisplayModeSelection.steps(from: DisplayModes.all(for: id), current: current,
                                               nativeWidth: native.width, nativeHeight: native.height)
        if steps != resolutionSteps { resolutionSteps = steps }
        if currentModeID != current.id { currentModeID = current.id }
    }

    /// Marks a mode as in use right after switching to it, before macOS reports the reconfiguration.
    func noteModeApplied(_ modeID: Int32) {
        currentModeID = modeID
    }

    // MARK: Lifecycle

    /// After a reconfiguration or wake: forget the cached DDC service and put the dimming back,
    /// since macOS may have reset the display's tables. The caller refreshes afterwards.
    func reconnect() {
        guard isActive else { return }
        backend.reset()
        dimmer.reapply()
    }

    /// The screen went away (or the app is quitting): stop fades and readbacks, undo the dimming,
    /// and never write to it again.
    func tearDown() {
        fadeTask?.cancel()
        fadeTask = nil
        verifyTask?.cancel()
        verifyTask = nil
        dimmer.reset()
        isActive = false
    }
}
