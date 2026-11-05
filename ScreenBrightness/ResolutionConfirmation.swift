import AppKit
import Observation
import SwiftUI

/// The "Keep this resolution?" prompt. Reverts by itself after 15 seconds so a bad mode can never
/// leave the screen unreadable.
@MainActor
final class ResolutionConfirmation {
    @MainActor
    @Observable
    final class Model {
        var remaining = 15
    }

    private let model = Model()
    private var panel: NSPanel?
    private var displayID: CGDirectDisplayID?
    private var revertModeID: Int32 = 0
    private var countdownTask: Task<Void, Never>?
    private var observer: (any NSObjectProtocol)?

    /// Whether a prompt is open.
    var isAsking: Bool { panel != nil }

    /// Shows the prompt on `displayID`. A prompt that is already open is accepted first.
    func ask(on displayID: CGDirectDisplayID, revertTo modeID: Int32) {
        close()
        self.displayID = displayID
        revertModeID = modeID
        model.remaining = 15

        let view = ResolutionConfirmationView(model: model, keep: { [weak self] in self?.close() },
                                              revert: { [weak self] in self?.revert() })
        let host = NSHostingController(rootView: view)
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.contentViewController = host
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = LevelHUD.windowLevel
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.setContentSize(host.sizeThatFits(in: NSSize(width: 1000, height: 1000)))
        // The new mode changes the screen's frame, so look the screen up now.
        let screen = ScreenInfo.online().first { $0.displayID == displayID }?.screen ?? NSScreen.main
        if let frame = screen?.frame {
            panel.setFrameOrigin(NSPoint(x: frame.midX - panel.frame.width / 2,
                                         y: frame.midY - panel.frame.height / 2))
        }
        panel.orderFrontRegardless()
        self.panel = panel

        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.displayMayBeGone() }
        }

        let countdown = ResolutionCountdown(startedAt: Date())
        countdownTask = Task { [weak self] in
            while !Task.isCancelled {
                let now = Date()
                if countdown.shouldRevert(at: now) {
                    self?.revert()
                    return
                }
                self?.model.remaining = countdown.remaining(at: now)
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    private func displayMayBeGone() {
        guard let displayID, !ScreenInfo.online().contains(where: { $0.displayID == displayID }) else { return }
        close()
    }

    private func revert() {
        if let displayID { DisplayModes.apply(revertModeID, to: displayID) }
        close()
    }

    private func close() {
        countdownTask?.cancel()
        countdownTask = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        panel?.orderOut(nil)
        panel = nil
        displayID = nil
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
            Text("Revert in \(model.remaining) s")
                .font(.system(size: 12))
                .monospacedDigit()
                .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button("Revert", action: revert)
                Button("Keep", action: keep)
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
