import SwiftUI

/// Content of the menu bar window.
struct BrightnessMenu: View {
    let controller: BrightnessController

    @State private var contentHeight: CGFloat = 0
    /// Bumped whenever the screen layout may have changed (including mirroring toggles, which keep the screen
    /// count), so the arrangement gate below is re-evaluated and the section is rebuilt with fresh frames.
    @State private var arrangementGeneration = 0
    @State private var window: NSWindow?
    /// The usable height of the screen this window opens on. Not `NSScreen.main`: that's the screen of
    /// whichever app had focus, which can be a taller monitor than the one under the clicked icon.
    @State private var screenHeight: CGFloat?

    /// Tall menus (many screens) scroll instead of running off the display.
    private var maximumHeight: CGFloat {
        (screenHeight ?? NSScreen.main?.visibleFrame.height ?? 800) * 0.85
    }

    var body: some View {
        Group {
            if contentHeight > maximumHeight {
                ScrollView { content }
                    .frame(height: maximumHeight)
            } else {
                content
            }
        }
        .frame(width: 320)
        .background(WindowReader(window: $window))
        .onChange(of: window) { updateScreenHeight() }
        // The window is reused between openings, so resync with the monitor each time it is shown.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { notification in
            if notification.object as? NSWindow === window { updateScreenHeight() }
            Task { await controller.refresh() }
            arrangementGeneration += 1
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeScreenNotification)) { notification in
            if notification.object as? NSWindow === window { updateScreenHeight() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            arrangementGeneration += 1
        }
    }

    private func updateScreenHeight() {
        guard let screen = window?.screen else { return }
        screenHeight = screen.visibleFrame.height
    }

    private var content: some View {
        let screens = controller.screens
        let isSingle = screens.count <= 1
        // Mirrored sets count once, so two screens can still leave nothing to arrange.
        // Reading the generation makes this body depend on it.
        let generation = arrangementGeneration
        let arrangement = isSingle ? [] : DisplayArrangement.current()
        return VStack(alignment: .leading, spacing: 16) {
            ForEach(Array(screens.enumerated()), id: \.element.id) { index, screen in
                if index > 0 { Divider() }
                ScreenBlock(screen: screen, controller: controller, isCollapsible: !isSingle) {
                    sharedControls
                }
            }
            if screens.isEmpty {
                // No screen yet: keep the notice the single-screen menu shows when nothing answers.
                UnavailableNotice(retry: { Task { await controller.refresh() } })
            }

            if !isSingle {
                Divider()
                sharedControls
            }

            if arrangement.count >= 2 {
                ArrangementSection(frames: arrangement)
                    .id(generation)
            }

            if !controller.inputTap.isTrusted {
                Divider()
                KeyAccessRow(inputTap: controller.inputTap)
            }

            Divider()

            MenuFooter()
        }
        .padding(16)
        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { contentHeight = $0 }
    }

    /// Presets and the schedule apply to every screen, so they sit once, under the screen blocks.
    @ViewBuilder private var sharedControls: some View {
        if controller.screens.contains(where: { $0.status != .unavailable }) {
            PresetGrid(presets: controller.presets,
                       current: controller.level,
                       select: controller.apply(preset:))
                .disabled(controller.status != .ready)
            if let state = controller.scheduleState {
                ScheduleStatus(state: state, presets: controller.presets,
                               pausedUntil: controller.schedulePausedUntil,
                               resume: controller.resumeSchedule)
            }
        }
    }
}

/// One screen: header, brightness slider, notices and (behind a chevron when there are several screens)
/// the monitor's other controls. With a single screen the shared controls are placed right after the
/// slider, which is where the single-screen menu has always had them.
private struct ScreenBlock<Shared: View>: View {
    let screen: ScreenController
    let controller: BrightnessController
    let isCollapsible: Bool
    @ViewBuilder let shared: Shared

    @AppStorage private var isCollapsed: Bool

    init(screen: ScreenController, controller: BrightnessController, isCollapsible: Bool,
         @ViewBuilder shared: () -> Shared) {
        self.screen = screen
        self.controller = controller
        self.isCollapsible = isCollapsible
        self.shared = shared()
        _isCollapsed = AppStorage(wrappedValue: true, "menu.collapsed.\(screen.info.unitKey)")
    }

    private var showsControls: Bool { !isCollapsible || !isCollapsed }
    /// The built-in screen (and monitors that report nothing) have no controls to expand.
    private var hasControls: Bool {
        screen.status == .ready && screen.showsThisMac && MonitorControls.hasContent(screen: screen, controller: controller)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            MenuHeader(name: screen.info.name,
                       systemImage: screen.info.isBuiltIn ? "laptopcomputer" : "display",
                       status: screen.status,
                       level: screen.level,
                       isHDRActive: screen.isHDRActive,
                       isExpanded: isCollapsible && hasControls ? Binding(
                           get: { !isCollapsed },
                           set: { isCollapsed = !$0 }) : nil)

            if screen.status == .unavailable {
                UnavailableNotice(retry: { Task { await screen.refresh() } })
            } else {
                if !screen.showsThisMac {
                    OtherInputNotice(screen: screen)
                }
                BrightnessSlider(value: screen.level,
                                 minimum: controller.minimumLevel,
                                 onChange: { controller.setLevel($0, on: screen) })
                    .disabled(screen.status != .ready || !screen.showsThisMac)
                ResolutionRow(screen: screen, confirmation: controller.resolutionConfirmation)
                if !isCollapsible {
                    shared
                }
                if screen.changeIgnored {
                    IgnoredChangeNotice(isHDRActive: screen.isHDRActive)
                }
            }

            if hasControls, showsControls {
                Divider()
                MonitorControls(screen: screen, controller: controller)
            }
        }
        .animation(.snappy(duration: 0.2), value: isCollapsed)
    }
}

/// "Larger Text" to "More Space": one small round button per resolution step. Hidden when the screen
/// offers fewer than two steps.
private struct ResolutionRow: View {
    let screen: ScreenController
    let confirmation: ResolutionConfirmation

    var body: some View {
        // The steps live on the screen and are loaded there, not in `onAppear`: this view is empty until
        // they exist, and an empty view never appears.
        let steps = screen.resolutionSteps
        if steps.count >= 2 {
            HStack(spacing: 8) {
                Text("Larger Text")
                Spacer(minLength: 0)
                ForEach(steps, id: \.id) { step in
                    Button { choose(step) } label: {
                        Circle()
                            .fill(step.id == screen.currentModeID ? Color.primary : Color.clear)
                            .overlay(Circle().strokeBorder(Color.primary.opacity(0.5), lineWidth: 1))
                            .frame(width: 10, height: 10)
                            .padding(3)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Looks like \(step.width) × \(step.height)")
                }
                Spacer(minLength: 0)
                Text("More Space")
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
        }
    }

    private func choose(_ step: DisplayModeInfo) {
        let displayID = screen.info.displayID
        // Refused while a failed revert is retrying, so the rejected mode is never committed.
        guard step.id != screen.currentModeID, !confirmation.isReverting else { return }
        // Accept any open prompt (this or another display) first, so `previous` is the mode just kept.
        confirmation.acceptPending()
        guard let previous = DisplayModes.current(for: displayID) else { return }
        // App-only until the user presses Keep, so quitting or crashing during the prompt restores the old mode.
        guard DisplayModes.apply(step.id, to: displayID, permanently: false) else { return }
        screen.noteModeApplied(step.id)
        confirmation.ask(on: displayID, keep: step.id, revertTo: previous.id)
    }
}

/// Sun glyph that shrinks at low brightness and turns into a moon when extra dimming kicks in.
struct BrightnessSymbol: View {
    let level: Double

    static func name(for level: Double) -> String {
        level < 0 ? "moon.fill" : level < 34 ? "sun.min.fill" : "sun.max.fill"
    }

    var body: some View {
        Image(systemName: Self.name(for: level))
            .symbolRenderingMode(.hierarchical)
            .contentTransition(.symbolEffect(.replace))
    }
}

private struct MenuHeader: View {
    let name: String
    let systemImage: String
    let status: BrightnessController.Status
    let level: Double
    let isHDRActive: Bool
    /// Set when the block can be collapsed: shows a chevron that toggles it.
    var isExpanded: Binding<Bool>?

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(Color.accentColor.gradient, in: .rect(cornerRadius: 9))

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(name)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    if isHDRActive {
                        Text("HDR")
                            .font(.system(size: 9, weight: .bold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(.quaternary, in: .capsule)
                    }
                }
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            Text(level / 100, format: .percent.precision(.fractionLength(0)))
                .font(.system(size: 26, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(level < 0 ? AnyShapeStyle(.indigo) : AnyShapeStyle(.primary))
                .contentTransition(.numericText(value: level))
                .animation(.snappy, value: level)
                .opacity(status == .ready ? 1 : 0.35)

            if let isExpanded {
                Button {
                    isExpanded.wrappedValue.toggle()
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded.wrappedValue ? 90 : 0))
                        .frame(width: 18, height: 18)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help(isExpanded.wrappedValue ? "Hide this display's other controls" : "Show this display's other controls")
                .accessibilityLabel(isExpanded.wrappedValue ? "Hide controls" : "Show controls")
            }
        }
    }

    private var subtitle: LocalizedStringKey {
        switch status {
        case .connecting: "Connecting…"
        case .ready: level < 0 ? "Extra dimming" : "Hardware brightness"
        case .unavailable: "Not responding"
        }
    }
}

/// A Control Center–style slider: a thick track with a tinted fill and a round knob.
/// The part left of the zero mark is extra (software) dimming.
private struct BrightnessSlider: View {
    let value: Double
    let minimum: Double
    let onChange: (Double) -> Void

    @Environment(\.isEnabled) private var isEnabled
    @State private var isDragging = false

    private let height: CGFloat = 24

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: minimum < 0 ? "moon.fill" : "sun.min.fill")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            track
            Image(systemName: "sun.max.fill")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .opacity(isEnabled ? 1 : 0.4)
    }

    private var track: some View {
        GeometryReader { proxy in
            let travel = proxy.size.width - height
            let range = 100 - minimum
            let fillWidth = height + travel * (value - minimum) / range
            let zeroX = height / 2 + travel * -minimum / range

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.quaternary)
                Capsule()
                    .fill(value < 0 ? AnyShapeStyle(Color.indigo.gradient) : AnyShapeStyle(Color.accentColor.gradient))
                    .frame(width: fillWidth)
                if minimum < 0 {
                    Capsule()
                        .fill(.secondary.opacity(0.5))
                        .frame(width: 2, height: height * 0.4)
                        .offset(x: zeroX - 1)
                }
                Circle()
                    .fill(.white)
                    .shadow(color: .black.opacity(0.25), radius: isDragging ? 4 : 2, y: 1)
                    .padding(2)
                    .scaleEffect(isDragging ? 1.08 : 1)
                    .frame(width: height, height: height)
                    .offset(x: fillWidth - height)
            }
            .contentShape(Capsule())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        isDragging = true
                        let fraction = min(max((gesture.location.x - height / 2) / max(travel, 1), 0), 1)
                        onChange(minimum + fraction * range)
                    }
                    .onEnded { _ in isDragging = false }
            )
            .animation(.snappy(duration: 0.15), value: isDragging)
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel("Brightness")
        .accessibilityValue(Text(value / 100, format: .percent.precision(.fractionLength(0))))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onChange(value + BrightnessLevel.keyStep)
            case .decrement: onChange(value - BrightnessLevel.keyStep)
            @unknown default: break
            }
        }
    }
}

private struct PresetGrid: View {
    let presets: [Preset]
    let current: Double
    let select: (Preset) -> Void

    private let columns = [GridItem(.adaptive(minimum: 66), spacing: 6)]

    var body: some View {
        LazyVGrid(columns: columns, spacing: 6) {
            ForEach(presets) { preset in
                Button {
                    select(preset)
                } label: {
                    VStack(spacing: 1) {
                        Text(preset.name)
                            .font(.system(size: 11, weight: .semibold))
                            .lineLimit(1)
                        Text(Double(preset.level) / 100, format: .percent)
                            .font(.system(size: 10, weight: .medium, design: .rounded))
                            .monospacedDigit()
                            .opacity(0.7)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(PresetButtonStyle(isSelected: Int(current.rounded()) == preset.level))
            }
        }
    }
}

private struct PresetButtonStyle: ButtonStyle {
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .padding(.vertical, 6)
            .padding(.horizontal, 4)
            .background(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary.opacity(0.7)),
                        in: .rect(cornerRadius: 10))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(.rect(cornerRadius: 10))
            .animation(.snappy(duration: 0.15), value: isSelected)
    }
}

private struct UnavailableNotice: View {
    let retry: () -> Void

    var body: some View {
        NoticeCard(systemImage: "exclamationmark.triangle.fill", tint: .orange,
                   title: "The monitor didn't answer",
                   message: "Make sure DDC/CI is turned on in the monitor's settings menu.") {
            Button("Try Again", action: retry)
        }
    }
}

/// The monitor shows another computer, so this Mac leaves it alone. Offers a way back, and a way to
/// correct the remembered input when the first reading was the other computer's.
private struct OtherInputNotice: View {
    let screen: ScreenController

    var body: some View {
        let current = screen.currentInput?.name ?? "another input"
        let home = screen.homeInput?.name ?? "this Mac's input"
        NoticeCard(systemImage: "cable.connector.horizontal", tint: .blue,
                   title: "Showing \(current)",
                   message: "This Mac is on \(home), so it leaves the monitor alone until it's switched back.") {
            HStack {
                if let homeInput = screen.homeInput {
                    Button("Switch to \(homeInput.name)") {
                        Task { await screen.switchInput(to: homeInput) }
                    }
                }
                if let currentInput = screen.currentInput {
                    Button("This Mac Uses \(currentInput.name)", action: screen.claimCurrentInput)
                }
            }
        }
    }
}

private struct IgnoredChangeNotice: View {
    let isHDRActive: Bool

    var body: some View {
        if isHDRActive {
            NoticeCard(systemImage: "sun.max.trianglebadge.exclamationmark", tint: .orange,
                       title: "Brightness is locked in HDR",
                       message: "The monitor ignores brightness changes while HDR is on. Turn HDR off for this display to use the slider.") {
                Button("Open Displays Settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Displays-Settings.extension")!)
                }
            }
        } else {
            NoticeCard(systemImage: "sun.max.trianglebadge.exclamationmark", tint: .orange,
                       title: "The monitor ignored the change",
                       message: "Its current picture mode may lock brightness. Pick a different mode in the monitor's own menu.") {
                EmptyView()
            }
        }
    }
}

private struct NoticeCard<Actions: View>: View {
    let systemImage: String
    let tint: Color
    let title: LocalizedStringKey
    let message: LocalizedStringKey
    @ViewBuilder let actions: Actions

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: systemImage)
                .foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                Text(message)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                actions
                    .controlSize(.small)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
    }
}

/// What the schedule is doing: one line, or a pause notice with a way back.
private struct ScheduleStatus: View {
    let state: ScheduleState
    let presets: [Preset]
    let pausedUntil: Date?
    let resume: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: pausedUntil == nil ? "calendar.badge.clock" : "pause.circle")
                .foregroundStyle(.secondary)
            Group {
                if let pausedUntil {
                    Text("Paused until \(time(pausedUntil))")
                } else {
                    Text("\(name(of: state.current)) until \(time(state.nextAt)), then \(name(of: state.next))")
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            Spacer(minLength: 4)
            if pausedUntil != nil {
                Button("Resume", action: resume)
                    .controlSize(.mini)
            }
        }
    }

    private func name(of entry: ScheduleEntry) -> String {
        presets.first { $0.id == entry.presetID }?.name ?? "?"
    }

    private func time(_ date: Date) -> String {
        let time = date.formatted(.dateTime.hour().minute())
        return Calendar.current.isDateInToday(date) ? time : "tomorrow \(time)"
    }
}

/// Picks the monitor's colour temperature preset.
private struct ColorRow: View {
    let screen: ScreenController

    var body: some View {
        HStack {
            SettingLabel(title: "Color", systemImage: "thermometer.medium")
            Spacer()
            Menu {
                ForEach(screen.colorPresets) { preset in
                    Toggle(preset.name, isOn: Binding(
                        get: { screen.colorPreset == preset },
                        set: { _ in screen.setColorPreset(preset) }))
                }
            } label: {
                Text(screen.colorPreset?.name ?? "Unknown")
            }
            .menuStyle(.button)
            .controlSize(.small)
            .fixedSize()
        }
    }
}

/// Picks the monitor's video input. Leaving this Mac's input needs a second click to confirm.
private struct InputRow: View {
    let screen: ScreenController

    @State private var pendingInput: MonitorInput?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                SettingLabel(title: "Input", systemImage: "cable.connector.horizontal")
                Spacer()
                Menu {
                    ForEach(screen.inputs) { input in
                        Toggle(input.name, isOn: Binding(
                            get: { screen.currentInput == input },
                            set: { _ in
                                if input != screen.currentInput { pendingInput = input }
                            }))
                    }
                } label: {
                    Text(screen.currentInput?.name ?? "Unknown")
                }
                .menuStyle(.button)
                .controlSize(.small)
                .fixedSize()
            }

            if let pendingInput {
                NoticeCard(systemImage: "arrow.left.arrow.right", tint: .accentColor,
                           title: "Switch to \(pendingInput.name)?",
                           message: "This Mac's picture goes away until you switch back with the monitor's buttons.") {
                    HStack {
                        Button("Cancel") { self.pendingInput = nil }
                        Button("Switch") {
                            self.pendingInput = nil
                            Task { await screen.switchInput(to: pendingInput) }
                        }
                        .keyboardShortcut(.defaultAction)
                    }
                }
            }
        }
        .animation(.snappy(duration: 0.2), value: pendingInput)
    }
}

private struct KeyAccessRow: View {
    let inputTap: SystemInputTap

    var body: some View {
        NoticeCard(systemImage: "keyboard", tint: .accentColor,
                   title: "Brightness keys and scrolling are off",
                   message: "Allow Accessibility access so F1/F2 and scrolling on the menu bar icon can change brightness.") {
            Button("Enable…", action: inputTap.requestAccess)
        }
    }
}

/// Contrast, volume and input: the monitor's other controls, shown when it supports them.
private struct MonitorControls: View {
    let screen: ScreenController
    let controller: BrightnessController

    /// Whether any row below would show. Keep in step with `body`.
    static func hasContent(screen: ScreenController, controller: BrightnessController) -> Bool {
        screen.contrast != nil
            || !screen.colorPresets.isEmpty
            || (controller.isMonitorAudioActive && controller.volumeScreen === screen && screen.volume != nil)
            || !screen.inputs.isEmpty
    }

    var body: some View {
        VStack(spacing: 10) {
            if let contrast = screen.contrast {
                CompactSliderRow(title: "Contrast", systemImage: "circle.lefthalf.filled",
                                 value: contrast, onChange: screen.setContrast)
            }
            if !screen.colorPresets.isEmpty {
                ColorRow(screen: screen)
            }
            if controller.isMonitorAudioActive, controller.volumeScreen === screen, let volume = screen.volume {
                VolumeRow(screen: screen, volume: volume)
            }
            if !screen.inputs.isEmpty {
                InputRow(screen: screen)
            }
        }
    }
}

private struct CompactSliderRow: View {
    let title: LocalizedStringKey
    let systemImage: String
    let value: Double
    let onChange: @MainActor @Sendable (Double) -> Void

    var body: some View {
        HStack(spacing: 8) {
            SettingLabel(title: title, systemImage: systemImage)
                .frame(width: 92, alignment: .leading)
            Slider(value: Binding(get: { value }, set: onChange), in: 0...100)
                .controlSize(.small)
            Text(value, format: .number.precision(.fractionLength(0)))
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 26, alignment: .trailing)
        }
    }
}

private struct VolumeRow: View {
    let screen: ScreenController
    let volume: Double

    var body: some View {
        HStack(spacing: 8) {
            Button {
                screen.setMuted(!screen.isMuted)
            } label: {
                Label {
                    Text("Volume")
                        .font(.system(size: 12))
                        .foregroundStyle(.primary)
                } icon: {
                    Image(systemName: screen.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(screen.isMuted ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 16)
                }
            }
            .buttonStyle(.plain)
            .help(screen.isMuted ? "Unmute" : "Mute")
            .frame(width: 92, alignment: .leading)

            Slider(value: Binding(get: { volume }, set: { screen.setVolume($0) }), in: 0...100)
                .controlSize(.small)
                .opacity(screen.isMuted ? 0.5 : 1)
            Text(volume, format: .number.precision(.fractionLength(0)))
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 26, alignment: .trailing)
        }
    }
}

private struct SettingLabel: View {
    let title: LocalizedStringKey
    let systemImage: String

    var body: some View {
        Label {
            Text(title)
                .font(.system(size: 12))
        } icon: {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 16)
        }
    }
}

private struct MenuFooter: View {
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        HStack {
            Text("Screen Brightness")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
            Spacer()
            Button {
                // Give the click time to finish, or releasing the mouse wakes the display straight away.
                Task {
                    try? await Task.sleep(for: .milliseconds(600))
                    DisplaySleep.sleepNow()
                }
            } label: {
                Image(systemName: "moon.zzz")
            }
            .controlSize(.small)
            .help("Turn off the monitor. Any key or mouse movement turns it back on.")
            Button("Settings…") {
                NSApp.activate()
                openSettings()
            }
            .keyboardShortcut(",")
            .controlSize(.small)
            Button("Quit") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
                .controlSize(.small)
        }
    }
}
