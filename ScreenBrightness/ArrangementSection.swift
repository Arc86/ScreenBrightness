import SwiftUI

/// A small map of the connected screens that can be dragged to rearrange them, with quick fixes for the
/// usual mistakes. Hidden unless two or more screens (mirrored sets count once) are connected.
struct ArrangementSection: View {
    private static let mapSize = CGSize(width: 288, height: 120)
    private static let failure = "macOS didn't accept that arrangement."

    @State private var frames: [ScreenFrame]
    @State private var names: [UInt32: String] = [:]
    @State private var selected: UInt32?
    @State private var drag: (id: UInt32, translation: CGSize)?
    @State private var message: String?
    @State private var messageToken = 0
    @State private var window: NSWindow?

    /// `frames` is what the parent just read, so building the view does not query CoreGraphics again.
    init(frames: [ScreenFrame]) {
        _frames = State(initialValue: frames)
    }

    private var space: ArrangementMapSpace {
        ArrangementMapSpace(frames: frames.map(\.frame), size: Self.mapSize)
    }

    var body: some View {
        // The parent only includes the section when it shows 2+ tiles, and rebuilds it (via .id) when the screens change.
        VStack(alignment: .leading, spacing: 16) {
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                Text("Arrangement")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                map
                actions
                if let message {
                    Text(message)
                        .font(.system(size: 11))
                        .foregroundStyle(.red)
                }
            }
        }
        .background(WindowReader(window: $window))
        .onAppear(perform: reload)
    }

    // MARK: Map

    private var map: some View {
        let space = space
        return ZStack(alignment: .topLeading) {
            ForEach(frames, id: \.id) { screen in
                tile(for: screen, space: space)
            }
        }
        .frame(width: Self.mapSize.width, height: Self.mapSize.height)
    }

    private func tile(for screen: ScreenFrame, space: ArrangementMapSpace) -> some View {
        var rect = space.mapRect(for: screen.frame)
        let isDragging = drag?.id == screen.id
        if let drag, isDragging {
            rect = rect.offsetBy(dx: drag.translation.width, dy: drag.translation.height)
        }
        let name = names[screen.id] ?? "Display"
        let isMain = screen.frame.origin == .zero
        let isSelected = selected == screen.id
        return RoundedRectangle(cornerRadius: 3)
            .fill(Color.secondary.opacity(isDragging ? 0.35 : 0.22))
            .overlay(alignment: .top) {
                // The menu bar lives on the main screen.
                if isMain {
                    Rectangle().fill(.white).frame(height: 3)
                        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 3, topTrailingRadius: 3))
                }
            }
            .overlay {
                Text(ScreenShortName.make(name))
                    .font(.system(size: 11))
                    .lineLimit(1)
                    .padding(.horizontal, 2)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 3)
                    .strokeBorder(isSelected ? Color.accentColor : Color.secondary.opacity(0.5),
                                  lineWidth: isSelected ? 2 : 1)
            }
            .frame(width: rect.width, height: rect.height)
            .position(x: rect.midX, y: rect.midY)
            .zIndex(isDragging ? 1 : 0)
            .help(name)
            .onTapGesture { selected = screen.id }
            .gesture(
                DragGesture(minimumDistance: 3)
                    .onChanged { value in
                        selected = screen.id
                        drag = (screen.id, value.translation)
                    }
                    .onEnded { value in
                        drop(screen, translation: value.translation, space: space)
                    }
            )
    }

    private func drop(_ screen: ScreenFrame, translation: CGSize, space: ArrangementMapSpace) {
        let proposed = space.proposedOrigin(for: screen.frame, mapTranslation: translation)
        let result = ArrangementLayout.snapped(moving: screen.id, to: proposed, in: frames)
        // The tile stays where it was dropped until the new arrangement is known, so a refusal can animate it back.
        // Success: commit replaces the layout and clears the drag, so the tile ends where it was dropped.
        // Failure or no change: animate the tile back to its place.
        if !commit(result) || result == frames {
            withAnimation(.snappy) { drag = nil }
        }
    }

    // MARK: Quick fixes

    private var neighbor: UInt32? {
        guard let selected else { return nil }
        return ArrangementLayout.neighbor(of: selected, in: frames)
    }

    /// One row of three equal buttons; the tooltips carry the longer explanations.
    private var actions: some View {
        HStack(spacing: 6) {
            swapButton
            alignButton
            mainMenu
        }
        .controlSize(.small)
        .font(.system(size: 11))
    }

    private var swapButton: some View {
        Button {
            guard let selected, let neighbor else { return }
            commit(ArrangementLayout.swapped(selected, neighbor, in: frames))
        } label: {
            ActionLabel(title: "Swap", systemImage: "arrow.left.arrow.right")
        }
        .disabled(neighbor == nil)
        .help("Swap the selected screen with its left or right neighbour")
    }

    private var alignButton: some View {
        Button { commit(ArrangementLayout.bottomsAligned(frames)) } label: {
            ActionLabel(title: "Align", systemImage: "arrow.down.to.line")
        }
        .help("Line up the bottom edges of the side-by-side screens")
    }

    private var mainMenu: some View {
        Menu {
            ForEach(frames, id: \.id) { screen in
                Button(names[screen.id] ?? "Display") { makeMain(screen.id) }
                    .disabled(screen.frame.origin == .zero)
            }
        } label: {
            ActionLabel(title: "Make Main", systemImage: "menubar.rectangle")
        }
        .menuIndicator(.hidden)
        .help("Move the menu bar and Dock to another screen")
    }

    private func makeMain(_ id: UInt32) {
        guard commit(ArrangementLayout.withMain(id, in: frames)) else { return }
        // The menu bar has moved, so this window no longer sits under its status item. MenuBarExtra(.window) hosts
        // its content in an NSPanel; closing that window dismisses the menu. It is captured by WindowReader because
        // the key window can be the Menu's popup by the time this runs.
        (window ?? NSApp.keyWindow)?.close()
    }

    // MARK: Applying

    /// Applies `result` if it is a valid, changed arrangement. Returns false and shows the failure message when
    /// the layout is invalid or macOS refuses it; returns true when applied or when nothing needed to change.
    @discardableResult
    private func commit(_ unrounded: [ScreenFrame]) -> Bool {
        // Whole points, because that is all apply sends: validate exactly what will be applied.
        let result = unrounded.map {
            ScreenFrame(id: $0.id, frame: CGRect(x: $0.frame.minX.rounded(), y: $0.frame.minY.rounded(),
                                                 width: $0.frame.width, height: $0.frame.height))
        }
        guard result != frames else { return true }
        guard ArrangementLayout.isValid(result), DisplayArrangement.apply(result) else {
            show(Self.failure)
            return false
        }
        withAnimation(.snappy) { frames = result }
        reload()
        return true
    }

    private func show(_ text: String) {
        message = text
        messageToken += 1
        let token = messageToken
        Task {
            try? await Task.sleep(for: .seconds(4))
            if token == messageToken { message = nil }
        }
    }

    private func reload() {
        let current = DisplayArrangement.current()
        drag = nil
        frames = current
        names = Dictionary(ScreenInfo.online().map { ($0.displayID, $0.name) }, uniquingKeysWith: { first, _ in first })
        if selected == nil || !current.contains(where: { $0.id == selected }) {
            selected = (current.first { $0.frame.origin != .zero } ?? current.first)?.id
        }
    }
}

/// Hands back the window that hosts the view.
/// An icon over a short title, filling its share of the row.
private struct ActionLabel: View {
    let title: LocalizedStringKey
    let systemImage: String

    var body: some View {
        Label(title, systemImage: systemImage)
            .labelStyle(.titleAndIcon)
            .lineLimit(1)
            .frame(maxWidth: .infinity)
    }
}

/// Hands back the window a view sits in, once it has one.
struct WindowReader: NSViewRepresentable {
    @Binding var window: NSWindow?

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { window = view.window }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async { if window !== view.window { window = view.window } }
    }
}
