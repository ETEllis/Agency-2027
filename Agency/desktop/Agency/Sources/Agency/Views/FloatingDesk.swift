import SwiftUI

/// Fractions describe the free space around the desk, independently on each
/// axis. Resizing the window or raising the keyboard never overwrites them.
struct FloatingDeskLayout {
    struct Axis {
        let inset, travel, home: CGFloat

        func origin(_ fraction: Double?, by translation: CGFloat = 0) -> CGFloat {
            let start = fraction.map { inset + travel * $0 } ?? min(inset + travel, max(inset, home))
            return min(inset + travel, max(inset, start + translation))
        }

        func moved(_ fraction: Double?, by translation: CGFloat) -> Double? {
            guard travel > 0, translation != 0 else { return fraction }
            return (origin(fraction, by: translation) - inset) / travel
        }
    }

    let horizontal, vertical: Axis
    let gripHeight, scrollHeight: CGFloat

    init(viewport: CGSize, width: CGFloat, contentHeight: CGFloat, leading: CGFloat, top: CGFloat?) {
        let dx = max(0, viewport.width - width)
        let side = min(14, dx / 2)
        let inset = min(12, max(0, viewport.height / 8))
        let room = max(1, viewport.height - 2 * inset)
        let height = max(1, contentHeight)
        horizontal = Axis(inset: side, travel: dx - 2 * side, home: leading)
        // In a very small tile the whole desk is a scroll view. Don't reserve
        // space for a grip if there's nowhere to put the desk.
        gripHeight = room >= 140 && (horizontal.travel >= 12 || room - height >= 56) ? 44 : 0
        scrollHeight = min(height, room - gripHeight)
        let remaining = max(0, room - gripHeight - scrollHeight)
        vertical = Axis(inset: inset, travel: remaining, home: top ?? (inset + remaining / 2))
    }
}

struct FloatingDesk<Content: View>: View {
    let viewport: CGSize
    let width: CGFloat
    let leading: CGFloat
    let top: CGFloat?
    @Binding var eye: CGSize
    @ViewBuilder let content: Content

    @Environment(\.accessibilityReduceMotion) private var reduced
    @SceneStorage("agency.office.desk.x") private var x: Double?
    @SceneStorage("agency.office.desk.y") private var y: Double?
    @State private var contentHeight: CGFloat?
    @GestureState private var drag = CGSize.zero

    var body: some View {
        let height = contentHeight ?? viewport.height
        let layout = FloatingDeskLayout(viewport: viewport, width: width, contentHeight: height,
                                        leading: leading, top: top)
        VStack(spacing: 0) {
            if layout.gripHeight > 0 {
                HStack(spacing: 0) {
                    Color.clear.frame(width: 44, height: 1).allowsHitTesting(false)
                    grip(layout)
                    ViewFinder()
                }
            }
            ScrollView {
                content
                    .frame(width: width, alignment: .leading)
                    .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { contentHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            .scrollEdgeEffectStyle(.soft, for: .vertical)
            .scrollClipDisabled(height <= layout.scrollHeight)
            .frame(width: width, height: layout.scrollHeight)
        }
        .onChange(of: viewpoint(layout), initial: true) { _, value in
            if eye != value { eye = value }
        }
        .position(x: layout.horizontal.origin(x, by: drag.width) + width / 2,
                  y: layout.vertical.origin(y, by: drag.height) + (layout.gripHeight + layout.scrollHeight) / 2)
    }

    private func viewpoint(_ layout: FloatingDeskLayout) -> CGSize {
        guard !reduced else { return .zero }
        let dx = layout.horizontal.origin(x, by: drag.width) - layout.horizontal.origin(nil)
        let dy = layout.vertical.origin(y, by: drag.height) - layout.vertical.origin(nil)
        return CGSize(width: dx / max(1, layout.horizontal.travel),
                      height: dy / max(1, layout.vertical.travel))
    }

    private func grip(_ layout: FloatingDeskLayout) -> some View {
        let held = drag != .zero
        return Capsule()
            .fill(.primary.opacity(held ? 0.88 : 0.50))
            .frame(width: 38, height: 5)
            .frame(width: 78, height: 24)
            .glassEffect(.regular.interactive(), in: .capsule)
            .scaleEffect(held && !reduced ? 1.06 : 1)
            .animation(reduced ? nil : .snappy(duration: 0.16), value: held)
            .frame(width: 110, height: layout.gripHeight)
            .contentShape(.rect)
            // Only the grip moves the desk. Use a stationary coordinate system
            // so each update follows the finger instead of chasing the handle.
            .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .global)
                .updating($drag) { value, offset, _ in offset = value.translation }
                .onEnded { move(layout, by: $0.translation) })
            .onTapGesture(count: 2, perform: reset)
            .help("Drag to move the desk. Double-tap to reset.")
            .accessibilityElement()
            .accessibilityLabel("Desk position")
            .accessibilityHint("Activate to reset. Use actions to move the desk.")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { reset() }
            .accessibilityActions {
                if layout.horizontal.travel > 0 {
                    Button("Move left") { move(layout, by: CGSize(width: -72, height: 0)) }
                    Button("Move right") { move(layout, by: CGSize(width: 72, height: 0)) }
                }
                if layout.vertical.travel > 0 {
                    Button("Move up") { move(layout, by: CGSize(width: 0, height: -72)) }
                    Button("Move down") { move(layout, by: CGSize(width: 0, height: 72)) }
                }
            }
    }

    private func move(_ layout: FloatingDeskLayout, by translation: CGSize) {
        x = layout.horizontal.moved(x, by: translation.width)
        y = layout.vertical.moved(y, by: translation.height)
        StudioFeedback.shared.signal(.select)
    }

    private func reset() {
        withAnimation(reduced ? nil : .snappy(duration: 0.26)) {
            x = nil
            y = nil
        }
        StudioFeedback.shared.signal(.select)
    }
}

private struct ViewFinder: View {
    @AppStorage(OfficeWindow.preference) private var window: OfficeWindow = .observatory
    @AppStorage(OfficeWindow.pauseKey) private var still = false

    var body: some View {
        Menu {
            Picker("View", selection: $window.withCue(.mode)) {
                ForEach(OfficeWindow.allCases) { view in
                    Label(view.name, systemImage: view.symbol).tag(view)
                }
            }
            Divider()
            Button(still ? "Resume scenery" : "Pause scenery",
                   systemImage: still ? "play" : "pause") { still.toggle() }
        } label: {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.callout)
                .frame(width: 32, height: 32)
                .glassEffect(.regular.interactive(), in: .circle)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .accessibilityLabel("Change view")
        .accessibilityValue(window.name)
    }
}
