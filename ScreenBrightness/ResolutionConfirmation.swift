import AppKit
import Observation
import SwiftUI
import os

/// The "Keep this resolution?" prompt. Reverts by itself after 15 seconds so a bad mode can never
/// leave the screen unreadable.
@MainActor
final class ResolutionConfirmation {
    @MainActor
    @Observable
    final class Model {
        var remaining = 15
        var isReverting = false
    }

    private let model = Model()
    private var panel: NSPanel?
    private var displayID: CGDirectDisplayID?
    private var revertModeID: Int32 = 0
    private var keepModeID: Int32 = 0
    private static let log = Logger(subsystem: "com.jespermol.ScreenBrightness", category: "ResolutionConfirmation")

    /// Borderless panels can't become key by default, which the Keep shortcut needs.
    private final class KeyablePanel: NSPanel {
        override var canBecomeKey: Bool { true }
    }
    private var countdownTask: Task<Void, Never>?
    private var observer: (any NSObjectProtocol)?

    /// Whether a prompt is open.
    var isAsking: Bool { panel != nil }
    /// True while a failed revert is being retried. New resolution changes are refused then.
    var isReverting: Bool { model.isReverting }

    /// Commits the change a still-open prompt is asking about, as if Keep was pressed. Does nothing
    /// while reverting: the user rejected that mode, so it must never be made permanent.
    func acceptPending() { keepNow() }

    /// Shows the prompt on `displayID`. `keep` is the mode just applied app-only; pressing Keep commits it
    /// permanently. A prompt that is already open is accepted first.
    func ask(on displayID: CGDirectDisplayID, keep keepID: Int32, revertTo modeID: Int32) {
        guard !model.isReverting else { return }
        keepNow()
        self.displayID = displayID
        keepModeID = keepID
        revertModeID = modeID
        model.remaining = 15
        model.isReverting = false

        let view = ResolutionConfirmationView(model: model, keep: { [weak self] in self?.keepNow() },
                                              revert: { [weak self] in self?.startRevert() })
        let host = NSHostingController(rootView: view)
        let panel = KeyablePanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.contentViewController = host
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = LevelHUD.windowLevel
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.setContentSize(host.sizeThatFits(in: NSSize(width: 1000, height: 1000)))
        self.panel = panel
        center()
        panel.orderFrontRegardless()
        panel.makeKey()
        // The screen's frame may still be the old one right after a mode change; settle it next turn.
        Task { @MainActor [weak self] in self?.center() }

        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.displayMayBeGone(); self?.center() }
        }

        let countdown = ResolutionCountdown(startedAt: Date())
        countdownTask = Task { [weak self] in
            while !Task.isCancelled {
                let now = Date()
                if countdown.shouldRevert(at: now) {
                    self?.startRevert()
                    return
                }
                self?.model.remaining = countdown.remaining(at: now)
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    private func center() {
        guard let panel, let displayID else { return }
        let screen = ScreenInfo.online().first { $0.displayID == displayID }?.screen ?? NSScreen.main
        guard let frame = screen?.frame else { return }
        panel.setFrameOrigin(NSPoint(x: frame.midX - panel.frame.width / 2,
                                     y: frame.midY - panel.frame.height / 2))
    }

    private func displayMayBeGone() {
        guard let displayID, !ScreenInfo.online().contains(where: { $0.displayID == displayID }) else { return }
        close()
    }

    /// Commits the new mode permanently and closes. If that fails the mode lasts for this app run only.
    private func keepNow() {
        guard !model.isReverting else { return }
        if let displayID, panel != nil,
           !DisplayModes.apply(keepModeID, to: displayID, permanently: true) {
            Self.log.error("Could not make mode \(self.keepModeID) permanent; it lasts until the app quits")
        }
        close()
    }

    /// Goes back to the previous mode. A failed revert keeps the prompt open and retries, because closing
    /// would leave the unwanted mode with nothing on screen to undo it.
    private func startRevert() {
        guard let displayID, !model.isReverting else { return }
        model.isReverting = true
        model.remaining = 0
        countdownTask?.cancel()
        let modeID = revertModeID
        countdownTask = Task { [weak self] in
            for attempt in 1...8 {
                if DisplayModes.apply(modeID, to: displayID, permanently: true) {
                    self?.close()
                    return
                }
                Self.log.error("Revert to mode \(modeID) failed (attempt \(attempt))")
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
            }
            // Gave up: the rejected mode now lasts only until the app quits, because it was applied app-only.
            self?.close()
        }
    }

    private func close() {
        countdownTask?.cancel()
        countdownTask = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        panel?.orderOut(nil)
        panel = nil
        displayID = nil
        model.isReverting = false
    }
}

private struct ResolutionConfirmationView: View {
    let model: ResolutionConfirmation.Model
    let keep: () -> Void
    let revert: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Text("Keep this resolution?")
                .font(.system(size: 14, weight: .semibold))
            Text(model.isReverting ? "Reverting…" : "Revert in \(model.remaining) s")
                .font(.system(size: 12))
                .monospacedDigit()
                .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button("Revert", action: revert)
                Button("Keep", action: keep)
                    .disabled(model.isReverting)
                    .keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .frame(width: 260)
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
        .padding(10)
    }
}
