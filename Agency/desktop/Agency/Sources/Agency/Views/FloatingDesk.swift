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
    let scrollHeight: CGFloat
    let scrolls: Bool

    var canMove: Bool { horizontal.travel > 0 || vertical.travel > 0 }

    init(viewport: CGSize, width: CGFloat, contentHeight: CGFloat, leading: CGFloat, top: CGFloat?) {
        let dx = max(0, viewport.width - width)
        let side = min(14, dx / 2)
        let inset = min(12, max(0, viewport.height / 8))
        let room = max(1, viewport.height - 2 * inset)
        let height = max(1, contentHeight)
        horizontal = Axis(inset: side, travel: dx - 2 * side, home: leading)
        scrollHeight = min(height, room)
        scrolls = height > room
        let remaining = room - scrollHeight
        vertical = Axis(inset: inset, travel: remaining, home: top ?? (inset + remaining / 2))
    }

    // Decide once, before the finger changes direction. A vertical scroll in a
    // short window must never turn into a sideways drag halfway down the list.
    func takesDrag(startingWith delta: CGSize) -> Bool {
        canMove && (!scrolls || abs(delta.width) > abs(delta.height))
    }
}

struct DeskPosition: Equatable {
    var x, y: Double?

    func moved(in layout: FloatingDeskLayout, by delta: CGSize) -> Self {
        DeskPosition(x: layout.horizontal.moved(x, by: delta.width),
                     y: layout.vertical.moved(y, by: delta.height))
    }
}

/// Keep a scroll locked to its original direction until it ends or is cancelled.
struct DeskStroke {
    private(set) var moving: Bool?
    private(set) var offset = CGSize.zero

    mutating func track(_ delta: CGSize, in layout: FloatingDeskLayout) {
        if moving == nil { moving = layout.takesDrag(startingWith: delta) }
        if moving == true { offset = delta }
    }
}

/// Resolve control bounds in the desk's own coordinates. Anchors follow changes
/// in type size, keyboard and layout without keeping a second copy of any frame.
private struct DeskTarget {
    let bounds: Anchor<CGRect>
    let focusBlankBrief: (@MainActor () -> Void)?
}

private struct DeskTargets: PreferenceKey {
    static var defaultValue: [DeskTarget] { [] }
    static func reduce(value: inout [DeskTarget], nextValue: () -> [DeskTarget]) {
        value.append(contentsOf: nextValue())
    }
}

extension View {
    func deskControl(focusBlankBrief: (@MainActor () -> Void)? = nil) -> some View {
        anchorPreference(key: DeskTargets.self, value: .bounds) {
            [DeskTarget(bounds: $0, focusBlankBrief: focusBlankBrief)]
        }
    }
}

/// A cutout passes gestures through to the actual SwiftUI control, including
/// text selection, long presses, menus and the horizontally scrolling team row.
struct DeskSurface: Shape {
    let controls: [CGRect]
    func path(in rect: CGRect) -> Path {
        var holes = Path()
        holes.addRects(controls)
        return Path(rect).subtracting(holes)
    }
}

private struct DeskMovement {
    let layout: FloatingDeskLayout
    let move: @MainActor (CGSize) -> Void
    let reset: @MainActor () -> Void
}

private extension EnvironmentValues {
    @Entry var deskMovement: DeskMovement?
}

struct FloatingDesk<Content: View>: View {
    let viewport: CGSize
    let width: CGFloat
    let leading: CGFloat
    let top: CGFloat?
    @Binding var eye: CGSize
    @ViewBuilder let content: Content

    @Environment(\.accessibilityReduceMotion) private var reduced
    @SceneStorage("agency.office.desk.x") private var savedX: Double?
    @SceneStorage("agency.office.desk.y") private var savedY: Double?
    @State private var contentHeight: CGFloat?
    @State private var placement: DeskPosition?
    @State private var stroke = DeskStroke()
    @GestureState private var touching = false

    // Scene storage updates each key separately. Use a single immediate value
    // for rendering so neither coordinate jumps back on release.
    private var position: DeskPosition { placement ?? DeskPosition(x: savedX, y: savedY) }

    var body: some View {
        let height = contentHeight ?? viewport.height
        let layout = FloatingDeskLayout(viewport: viewport, width: width, contentHeight: height,
                                        leading: leading, top: top)
        ScrollView(layout.scrolls ? .vertical : []) {
            content
                .environment(\.deskMovement, DeskMovement(layout: layout, move: { move(layout, by: $0) }, reset: reset))
                .frame(width: width, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { contentHeight = $0 }
                .overlayPreferenceValue(DeskTargets.self) { targets in
                    GeometryReader { proxy in
                        let controls = targets.compactMap { $0.focusBlankBrief == nil ? proxy[$0.bounds] : nil }
                        Color.clear
                            .contentShape(DeskSurface(controls: controls))
                            .simultaneousGesture(dragDesk(layout), isEnabled: layout.canMove)
                            .onTapGesture(count: 2, perform: reset)
                            .onTapGesture { point in
                                targets.first { $0.focusBlankBrief != nil && proxy[$0.bounds].contains(point) }?.focusBlankBrief?()
                            }
                            .accessibilityHidden(true)
                    }
                }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .scrollEdgeEffectStyle(.soft, for: .vertical)
        .scrollClipDisabled(!layout.scrolls)
        .frame(width: width, height: layout.scrollHeight)
        .onChange(of: touching) { _, isDown in
            if !isDown, stroke.moving != nil { stroke = DeskStroke() }
        }
        .onChange(of: viewpoint(layout), initial: true) { _, value in
            if eye != value { eye = value }
        }
        .position(x: layout.horizontal.origin(position.x, by: stroke.offset.width) + width / 2,
                  y: layout.vertical.origin(position.y, by: stroke.offset.height) + layout.scrollHeight / 2)
    }

    private func dragDesk(_ layout: FloatingDeskLayout) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .updating($touching) { _, active, transaction in
                transaction.animation = nil
                active = true
            }
            .onChanged { value in stroke.track(value.translation, in: layout) }
            .onEnded { value in
                if stroke.moving == true { move(layout, by: value.translation) }
                stroke = DeskStroke()
            }
    }

    private func viewpoint(_ layout: FloatingDeskLayout) -> CGSize {
        guard !reduced else { return .zero }
        let dx = layout.horizontal.origin(position.x, by: stroke.offset.width) - layout.horizontal.origin(nil)
        let dy = layout.vertical.origin(position.y, by: stroke.offset.height) - layout.vertical.origin(nil)
        return CGSize(width: dx / max(1, layout.horizontal.travel),
                      height: dy / max(1, layout.vertical.travel))
    }

    private func move(_ layout: FloatingDeskLayout, by translation: CGSize) {
        let next = position.moved(in: layout, by: translation)
        guard position != next else { return }
        place(next)
    }

    private func reset() {
        withAnimation(reduced ? nil : .snappy(duration: 0.26)) { place(DeskPosition()) }
    }

    private func place(_ next: DeskPosition) {
        placement = next
        savedX = next.x
        savedY = next.y
        StudioFeedback.shared.signal(.select)
    }
}

/// The picture menu lives in the console's existing control rail on iPad.
struct DeskViewFinder<Fallback: View>: View {
    @ViewBuilder let fallback: Fallback
    @Environment(\.deskMovement) private var movement
    @Environment(\.studioInk) private var ink
    @AppStorage(OfficeWindow.preference) private var window: OfficeWindow = .observatory
    @AppStorage(OfficeWindow.pauseKey) private var still = false

    var body: some View {
        if let movement {
            Menu {
                Picker("View", selection: $window.withCue(.mode)) {
                    ForEach(OfficeWindow.allCases) { view in
                        Label(view.name, systemImage: view.symbol).tag(view)
                    }
                }
                Divider()
                Button(still ? "Resume scenery" : "Pause scenery",
                       systemImage: still ? "play" : "pause") { still.toggle() }
                Button("Reset desk position", systemImage: "arrow.counterclockwise", action: movement.reset)
            } label: {
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.callout.weight(.medium)).foregroundStyle(ink.engraving)
                    .frame(width: 32, height: 32)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
            .accessibilityLabel("Change view")
            .accessibilityValue(window.name)
            .accessibilityHint("Use actions to move the desk or reset its position.")
            .accessibilityActions {
                if movement.layout.horizontal.travel > 0 {
                    Button("Move left") { movement.move(CGSize(width: -72, height: 0)) }
                    Button("Move right") { movement.move(CGSize(width: 72, height: 0)) }
                }
                if movement.layout.vertical.travel > 0 {
                    Button("Move up") { movement.move(CGSize(width: 0, height: -72)) }
                    Button("Move down") { movement.move(CGSize(width: 0, height: 72)) }
                }
                Button("Reset desk position", action: movement.reset)
            }
            .deskControl()
        } else {
            fallback
        }
    }
}
