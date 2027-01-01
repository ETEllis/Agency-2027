import SwiftUI

/// Color order follows the positions in the ten-role studio. Tint pairs carry
/// the same role identity on a quiet node, an active handoff and the time axis.
private let spectrum: [UInt32] = [
    0xF3E9D8, 0x37D6ED, 0xAD87FF, 0x5E94FE, 0xFF625B,
    0xCDDF59, 0x39D3AD, 0xF5B447, 0xFF87AE, 0xD6977A
]
private let daytime: [UInt32] = [
    0x4A5866, 0x006A7C, 0x6B3AAC, 0x2357A7, 0xAB322B,
    0x5C6316, 0x00694F, 0x8A5300, 0xA42A5C, 0x844823
]
private func laneInk(_ index: Int, _ ink: StudioInk) -> Color {
    let values = ink.dark ? spectrum : daytime
    return Color(hex: values[index % values.count])
}

/// Two complementary cuts meet along an optically recessed seam. In the
/// graph, the bright side is always derived from the selected event.
struct Medallion: View {
    enum Mode: Equatable {
        case emblem, resting, left, right, both, single(Bool)
    }
    let index: Int
    let mode: Mode
    let diameter: CGFloat
    @Environment(\.studioInk) private var ink
    @Environment(\.accessibilityReduceTransparency) private var opaque

    private static let stones: [(UInt32, UInt32, UInt32)] = [
        (0xF8F9F7, 0xA7BCCA, 0x394E61), (0xACF6F0, 0x17B7CF, 0x064D70),
        (0xEDD6FF, 0x9760EB, 0x482A72), (0xC8E4FF, 0x4479FB, 0x182C7E),
        (0xFFD0BF, 0xEE5844, 0x6C201E), (0xF2FCAD, 0xBCCF45, 0x444510),
        (0xBAFBE3, 0x21B692, 0x084940), (0xFFF0A9, 0xF7B342, 0x92531A),
        (0xFFD6EA, 0xF474A5, 0x812555), (0xFFE0D0, 0xCA8668, 0x723F31)
    ]

    private var active: Bool { mode == .left || mode == .right || mode == .both || mode == .single(true) }
    private var paired: Bool {
        if case .single = mode { return false }
        return true
    }
    private var shade: (UInt32, UInt32, UInt32) { Self.stones[index % Self.stones.count] }

    var body: some View {
        Canvas { g, size in
            let a = Color(hex: shade.0), b = Color(hex: shade.1), c = Color(hex: shade.2)
            g.scaleBy(x: size.width / 100, y: size.height / 100)
            let orb = Path(ellipseIn: CGRect(x: 2, y: 2, width: 96, height: 96))
            let cut = Self.boundary(index)
            var inside = cut
            inside.addLine(to: CGPoint(x: -4, y: 106))
            inside.addLine(to: CGPoint(x: -4, y: -6))
            inside.closeSubpath()

            var body = g
            body.clip(to: orb)
            let dark: Color = Color(hex: 0x0D1421)
            body.fill(orb, with: .radialGradient(
                Gradient(stops: [.init(color: b, location: 0), .init(color: c, location: 0.7), .init(color: dark, location: 1)]),
                center: CGPoint(x: 66, y: 47), startRadius: 0, endRadius: 68
            ))
            if paired {
                body.fill(inside, with: .linearGradient(
                    Gradient(stops: [
                        .init(color: a, location: 0), .init(color: b, location: 0.51),
                        .init(color: c, location: 0.86), .init(color: a, location: 1)
                    ]), startPoint: CGPoint(x: 32, y: 3), endPoint: CGPoint(x: 12, y: 104)
                ))
            }
            // Bright return on the lower rim, shadow at the middle and a
            // refracted reflection of the studio window.
            let caustic = Path(ellipseIn: CGRect(x: -6, y: 57, width: 120, height: 46))
            body.fill(caustic, with: .radialGradient(
                Gradient(colors: [a.opacity(0.84), b.opacity(0.44), .clear]),
                center: CGPoint(x: 70, y: 96), startRadius: 0, endRadius: 44
            ))
            body.fill(orb, with: .radialGradient(
                Gradient(stops: [.init(color: .clear, location: 0), .init(color: dark.opacity(0.23), location: 0.68), .init(color: a.opacity(0.43), location: 1)]),
                center: CGPoint(x: 50, y: 50), startRadius: 30, endRadius: 49
            ))
            if paired && (mode == .right || mode == .left) {
                var shadow = body
                if mode == .left { shadow.clip(to: inside, style: FillStyle(), options: .inverse) }
                else { shadow.clip(to: inside) }
                shadow.fill(orb, with: .color(dark.opacity(0.52)))
            }
            if paired {
                var highlight = body
                highlight.translateBy(x: 1.9, y: 0)
                highlight.stroke(cut, with: .color(a.opacity(0.94)), style: .init(lineWidth: 4.5, lineJoin: .round))
                body.stroke(cut, with: .color(c.opacity(0.65)), style: .init(lineWidth: 7, lineJoin: .round))
                body.stroke(cut, with: .color(dark.opacity(0.9)), style: .init(lineWidth: 3, lineJoin: .round))
            }
            var window = Path()
            window.move(to: CGPoint(x: 14, y: 43))
            window.addCurve(to: CGPoint(x: 62, y: 10), control1: CGPoint(x: 18, y: 16), control2: CGPoint(x: 44, y: 4))
            window.addQuadCurve(to: CGPoint(x: 14, y: 43), control: CGPoint(x: 31, y: 16))
            body.fill(window, with: .linearGradient(
                Gradient(colors: [.white.opacity(0.98), .white.opacity(0.18)]),
                startPoint: CGPoint(x: 17, y: 24), endPoint: CGPoint(x: 57, y: 10)
            ))
            var rim = Path()
            rim.addArc(center: CGPoint(x: 50,y: 50), radius: 43, startAngle: .degrees(19), endAngle: .degrees(88), clockwise: false)
            body.stroke(rim, with: .color(a.opacity(0.65)), style: .init(lineWidth: 1.8, lineCap: .round))
            g.stroke(orb, with: .linearGradient(Gradient(colors: [.white.opacity(0.92), c, a.opacity(0.84)]),
                                               startPoint: CGPoint(x: 35, y: 1), endPoint: CGPoint(x: 68, y: 100)), lineWidth: 2.1)
        }
        .frame(width: diameter, height: diameter)
        .overlay {
            if ink.strong { Circle().strokeBorder(ink.printInk, lineWidth: 1.3) }
        }
        .opacity(!opaque && !ink.strong && (mode == .resting || mode == .single(false)) ? 0.72 : 1)
        .shadow(color: .black.opacity(mode == .emblem ? 0.19 : 0.44), radius: diameter * 0.07, x: -1, y: diameter * 0.064)
        .shadow(color: Color(hex: shade.1).opacity(active && !opaque && !ink.strong ? (ink.dark ? 0.52 : 0.21) : 0), radius: diameter * 0.34)
        .accessibilityHidden(true)
    }

    private static func boundary(_ index: Int) -> Path {
        var p = Path()
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        p.move(to: point(50, -6))
        switch index % 10 {
        case 0: p.addLine(to: point(50, 106))
        case 1: p.move(to: point(65,-6)); p.addLine(to: point(36,106))
        case 2: p.addCurve(to: point(47,106), control1: point(104,39), control2: point(7,67))
        case 3:
            p.addCurve(to: point(50,106), control1: point(14,16), control2: point(14,84))
        case 4:
            p.move(to: point(63,-6)); p.addLine(to: point(33,53))
            p.addLine(to: point(62,49)); p.addLine(to: point(32,106))
        case 5:
            p.addLine(to: point(50,31)); p.addLine(to: point(35,47))
            p.addLine(to: point(59,62)); p.addLine(to: point(59,106))
        case 6:
            p.addLine(to: point(50,29)); p.addLine(to: point(69,29))
            p.addLine(to: point(69,55)); p.addLine(to: point(39,55)); p.addLine(to: point(39,106))
        case 7:
            p.move(to: point(38,-6)); p.addLine(to: point(38,52))
            p.addLine(to: point(69,52)); p.addLine(to: point(69,106))
        case 8:
            p.addLine(to: point(50,34)); p.addLine(to: point(68,34))
            p.addLine(to: point(68,62)); p.addLine(to: point(50,62)); p.addLine(to: point(50,106))
        default:
            p.addLine(to: point(50,65)); p.addLine(to: point(32,65)); p.addLine(to: point(32,106))
        }
        return p
    }
}

private struct PairGlyph: View {
    let index: Int
    let people: [Agent]
    let active: String?
    let receiving: String?

    private var light: Medallion.Mode {
        let selected = people.enumerated().compactMap { i,p in p.id == active || p.id == receiving ? i : nil }
        if people.count == 1 { return .single(!selected.isEmpty) }
        if selected.count >= 2 { return .both }
        if let i = selected.first { return i == 0 ? .left : .right }
        return .resting
    }

    var body: some View {
        Medallion(index: index, mode: light, diameter: 39)
    }
}

/// One brief glint traverses an actual handoff. A stationary ledger never pulses.
private struct RouteFlash: View {
    let source: CGPoint
    let destination: CGPoint
    let eventID: String
    let color: Color

    var body: some View {
        Circle().fill(color)
            .frame(width: 5, height: 5)
            .shadow(color: color, radius: 3)
            .shadow(color: color.opacity(0.68), radius: 8)
            .keyframeAnimator(initialValue: CGFloat(1), trigger: eventID) { view, fraction in
                view
                    .offset(x: source.x + (destination.x - source.x) * fraction - 2.5,
                            y: source.y + (destination.y - source.y) * fraction - 2.5)
                    .opacity(fraction < 0.99 ? 1 : 0)
            } keyframes: { _ in
                MoveKeyframe(0)
                LinearKeyframe(1, duration: 0.53)
            }
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct TeamMap: View {
    @Environment(Studio.self) private var studio
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.studioInk) private var ink
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.dynamicTypeSize) private var typeSize
    let trace: Trace
    let event: RunEvent?
    @Binding var roleID: String?
    var condensed = false
    @State private var scale = 1.0
    @GestureState private var pinch: CGFloat = 1
    @State private var origin: CGSize = .zero
    @GestureState private var translation: CGSize = .zero
    private var zoom: CGFloat { min(max(scale * pinch, 1), 4) }
    private var offset: CGSize {
        CGSize(width:origin.width+translation.width, height:origin.height+translation.height)
    }
    private var selectedRole: OfficeRole? { roleID.flatMap { trace.role($0) } }
    private var tall: Bool { trace.team.roles.map(\.y).max() ?? 0 != trace.team.roles.map(\.y).min() ?? 0 }
    private var graphHeight: CGFloat {
        if typeSize.isAccessibilitySize { return tall ? 550 : 215 }
        if !tall { return 164 }
        return trace.team.roles.count >= 9 ? (condensed ? 410 : 484) : (condensed ? 300 : 342)
    }

    private func select(_ id: String?) {
        guard roleID != id else { return }
        roleID = id
        StudioFeedback.shared.signal(.select)
    }

    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            GeometryReader { box in
                let size = box.size
                let roles = trace.team.roles
                let points = roles.map { place($0,in:size) }
                ZStack(alignment:.topLeading) {
                    Rectangle().fill(
                        RadialGradient(colors: opaque ? [ink.instrument, ink.instrument] : ink.chartSurface,
                                       center: .center, startRadius: 0, endRadius: max(size.width, size.height) * 0.6)
                    )
                    Canvas { g, _ in
                        for edge in trace.team.edges where edge.count == 2 {
                            let a = edge[0]-1, b = edge[1]-1
                            guard points.indices.contains(a), points.indices.contains(b) else { continue }
                            let selected = roles[a].id == roleID || roles[b].id == roleID
                            var route = Path()
                            route.move(to:points[a]);route.addLine(to:points[b])
                            let opacity = selected ? 0.81 : (ink.strong || opaque ? 0.62 : (ink.dark ? 0.24 : 0.34))
                            g.stroke(route, with: .color(ink.printInk.opacity(opacity)), lineWidth: selected ? 1.55 : (ink.strong ? 1.35 : 0.9))
                        }
                        if let event, let a = trace.indexes[event.actor], let b = trace.indexes[event.target], a != b {
                            let from = points[a], to = points[b]
                            var line = Path()
                            line.move(to:from);line.addLine(to:to)
                            let color = event.reversal ? ink.warning : ink.relay
                            let pattern: [CGFloat] = event.reversal ? [5, 5] : []
                            if !opaque && !ink.strong {
                                g.drawLayer { reflected in
                                    reflected.addFilter(.blur(radius: 3.5))
                                    reflected.stroke(line, with: .color(color.opacity(ink.dark ? 0.7 : 0.26)),
                                                     style: .init(lineWidth: 4, lineCap: .round, dash: pattern))
                                }
                            }
                            g.stroke(line, with: .color(color), style: .init(lineWidth: 1.8, lineCap: .round, dash: pattern))
                            let theta = atan2(to.y-from.y,to.x-from.x)
                            let x = 0.43*from.x + 0.57*to.x, y = 0.43*from.y + 0.57*to.y
                            var notches = Path()
                            for distance in [-2.3, 2.3] {
                                let tip = CGPoint(x: x + distance * cos(theta), y: y + distance * sin(theta))
                                notches.move(to: CGPoint(x: tip.x - 4.6 * cos(theta + 0.74), y: tip.y - 4.6 * sin(theta + 0.74)))
                                notches.addLine(to: tip)
                                notches.addLine(to: CGPoint(x: tip.x - 4.6 * cos(theta - 0.74), y: tip.y - 4.6 * sin(theta - 0.74)))
                            }
                            g.stroke(notches, with: .color(color), style: .init(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                        }
                    }.allowsHitTesting(false)
                    if !reduce && !opaque, let event, let a = trace.indexes[event.actor], let b = trace.indexes[event.target], a != b {
                        RouteFlash(source: points[a], destination: points[b], eventID: event.id,
                                   color: event.reversal ? ink.warning : laneInk(a, ink))
                    }
                    ForEach(Array(roles.enumerated()), id:\.element.id) { i,role in
                        let focus = trace.role(event?.actor ?? "")?.id == role.id || trace.role(event?.target ?? "")?.id == role.id
                        let selected = roleID == role.id
                        Button {
                            select(selected ? nil : role.id)
                        } label: {
                            VStack(spacing:7) {
                                PairGlyph(index:i, people:role.partners, active:event?.actor, receiving:event?.target)
                                    .frame(width:39,height:39)
                                    .overlay {
                                        if selected || focus {
                                            Circle().stroke(selected ? ink.printInk : laneInk(i, ink), style: StrokeStyle(lineWidth: 1.4, dash: selected ? [] : [29, 5]))
                                                .padding(-4)
                                        }
                                    }
                                    .scaleEffect(focus || selected ? 1.08 : 1)
                                    .animation(reduce ? nil : .snappy(duration: 0.22), value: focus || selected)
                                Text(role.name).font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.75)
                                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                                    .foregroundStyle(ink.printInk).padding(.horizontal,4).padding(.vertical,2)
                                    .background(ink.instrument.opacity(opaque || ink.strong ? 1 : 0.91), in: .rect(cornerRadius: 5))
                            }.frame(width: min(114, max(78, size.width * 0.30))).contentShape(Rectangle())
                        }.buttonStyle(.plain).position(x:points[i].x,y:points[i].y+11)
                            .accessibilityLabel("\(role.name), \(role.partners.map(\.name).joined(separator:", "))")
                            .accessibilityValue(focus ? "In selected event" : "Quiet at selected event")
                            .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .rotation3DEffect(.degrees(reduce ? 0 : ((selectedRole?.x ?? 0.5) - 0.5) * 6), axis: (0,1,0))
                .animation(reduce ? nil : .easeOut(duration:0.2),value:roleID)
                .contentShape(Rectangle())
                .simultaneousGesture(MagnifyGesture().updating($pinch) { value,state,_ in
                    state = value.magnification
                }.onEnded { value in
                    scale = min(4,max(1,scale * value.magnification))
                    if scale == 1 { origin = .zero }
                })
                .gesture(DragGesture(minimumDistance: zoom > 1 ? 5 : 10000)
                    .updating($translation) { value,state,_ in state = value.translation }
                    .onEnded { value in
                        let w = size.width*(zoom-1)/2, h = size.height*(zoom-1)/2
                        origin = CGSize(width:min(w,max(-w,origin.width+value.translation.width)),height:min(h,max(-h,origin.height+value.translation.height)))
                    },including: zoom > 1 ? .all : .subviews)
                .clipShape(.rect(cornerRadius:19))
            }.frame(height:graphHeight)
            let controls = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                : AnyLayout(HStackLayout(spacing: 8))
            controls {
                Text("\(trace.team.people.count) people · \(trace.team.edges.count) paths").font(.subheadline)
                if !typeSize.isAccessibilitySize { Spacer() }
                HStack(spacing:2) {
                    Button { adjust(-0.5) } label:{ Label("Zoom out",systemImage:"minus").labelStyle(.iconOnly).symbolControl() }.disabled(scale <= 1)
                    Button { scale = 1; origin = .zero } label: { Label("Reset view", systemImage:"arrow.counterclockwise").labelStyle(.iconOnly).symbolControl() }
                    Button { adjust(0.5) } label:{ Label("Zoom in",systemImage:"plus").labelStyle(.iconOnly).symbolControl() }.disabled(scale >= 4)
                }.buttonStyle(.plain).padding(.horizontal,5).deskMaterial()
            }
            if let selectedRole {
                VStack(alignment:.leading,spacing:8) {
                    Text(selectedRole.name).font(.headline)
                    if !trace.routes(from:selectedRole).isEmpty {
                        Text("Routes · " + trace.routes(from:selectedRole).map(\.name).joined(separator:", ")).font(.subheadline).foregroundStyle(.secondary)
                    }
                    ForEach(selectedRole.partners) { agent in
                        NavigationLink(value: Destination.member(agent.id)) {
                            VStack(alignment:.leading,spacing:4) {
                                Label(agent.name,systemImage:"person.crop.circle")
                                Text(agent.mission).font(.subheadline).foregroundStyle(.primary)
                                if let last = trace.events.last(where:{ $0.actor == agent.id && $0.seq <= (event?.seq ?? Int.max) }) {
                                    Text(studio.state.route(last, team: trace.team) + " · " + last.text.subject).font(.caption).foregroundStyle(.secondary)
                                }
                            }.multilineTextAlignment(.leading).frame(maxWidth:.infinity,alignment:.leading)
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
            DisclosureGroup("People and permissions") {
                ForEach(trace.team.roles) { role in
                    Button(role.name + " · " + role.partners.map(\.name).joined(separator:", ")) { select(role.id) }
                        .frame(maxWidth:.infinity,minHeight:44,alignment:.leading)
                }
            }
        }
    }
    private func adjust(_ change: Double) {
        scale = min(4,max(1,scale+change))
        origin = .zero
    }
    private func place(_ role: OfficeRole,in size: CGSize) -> CGPoint {
        let hx = max(1,size.width-94), hy = size.height-72
        let visibleX = size.width * (zoom - 1) * 0.5
        let visibleY = size.height * (zoom - 1) * 0.5
        let x = size.width/2+(role.x-0.5)*hx*zoom+min(visibleX,max(-visibleX,offset.width))
        let y = size.height/2-11+(role.y-0.5)*hy*zoom+min(visibleY,max(-visibleY,offset.height))
        return CGPoint(x:x,y:y)
    }
}

struct WovenTimeline: View {
    let trace: Trace
    @Binding var cursor: Int
    var condensed = false
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .caption) private var rowText: CGFloat = 17
    @Environment(\.studioInk) private var ink
    @State private var expanded = false
    private var rows: Int { trace.team.roles.count }
    private var pitch: CGFloat { max(rowText + 8, rows < 5 ? 44 : (condensed ? 26 : 30)) }
    private var height: CGFloat { CGFloat(max(1, rows)) * pitch + 36 }
    private var width: CGFloat { expanded ? max(840,CGFloat(trace.events.count)*27) : 0 }
    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            HStack(spacing:0) {
                VStack(alignment:.leading,spacing:0) {
                    ForEach(Array(trace.team.roles.enumerated()), id: \.element.id) { i,role in
                        HStack(spacing: 6) {
                            Circle().fill(laneInk(i, ink)).frame(width: 6, height: 6).accessibilityHidden(true)
                            Text(role.name).lineLimit(1).truncationMode(.tail)
                                .font(.caption.weight(.medium)).foregroundStyle(ink.printInk)
                                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                                .accessibilityLabel(role.name)
                        }
                        .frame(width: typeSize.isAccessibilitySize ? 125 : 87, height: pitch, alignment: .leading)
                    }
                }.padding(.leading,10)
                if expanded {
                    ScrollView(.horizontal) { chart.frame(width:width,height:height) }
                } else { chart.frame(height:height) }
            }.frame(height:height).background(ink.instrument, in: .rect(cornerRadius:16))
            HStack {
                Text("\(trace.events.count) events").font(.caption.monospacedDigit()).foregroundStyle(ink.muted)
                Spacer()
                Button(expanded ? "Fit" : "Expand",systemImage:expanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") {
                    expanded.toggle()
                }
            }
            DisclosureGroup("How to read the timeline") {
                Text("Each strand is one teammate. Bends mark exchanges, with more light on the sender. A link joins participants. Rings mark files and checks. A red cross records a setback. Spacing mixes elapsed time with event order so simultaneous changes stay selectable.").font(.subheadline).foregroundStyle(ink.muted)
            }
        }
    }

    private var chart: some View {
        GeometryReader { geo in
            Canvas { [pitch, ink, opaque] g, size in
                let count = trace.events.count
                let span = max(1,size.width - 26)
                let xs = trace.positions.map { 10 + $0 * span }
                func y(_ role: Int) -> CGFloat { (CGFloat(role) + 0.5) * pitch + 18 }
                for (i,role) in trace.team.roles.enumerated() {
                    let color = laneInk(i, ink), center = y(i)
                    let indices = trace.lanes[i]
                    for (partner,agent) in role.partners.enumerated() {
                        let sign = partner % 2 == 0 ? -1.0 : 1.0
                        let base = center + (CGFloat(partner)-CGFloat(role.partners.count-1)/2)*3
                        var path = Path()
                        path.move(to:CGPoint(x:4,y:base))
                        for (offset,k) in indices.enumerated() {
                            let event = trace.events[k]
                            let sending = event.actor == agent.id, involved = sending || event.target == agent.id
                            let x = xs[k]
                            let previous = offset > 0 ? xs[indices[offset-1]] : 0
                            let next = offset+1<indices.count ? xs[indices[offset+1]] : span+23
                            // Only a logged exchange opens the pair. Both halves
                            // leave and rejoin their own baselines with flat tangents.
                            let r = max(0.35, min(16, min(x - previous, next - x) * 0.49))
                            let left = x - r, right = x + r
                            let peak = x + (sending ? 0.18 : -0.18) * r
                            let height = sending ? 8.7 : (involved ? 6.0 : 3.5)
                            let apex = base + sign * min(height, r * (sending ? 0.59 : 0.4))
                            path.addLine(to: CGPoint(x: left, y: base))
                            var bend = Path()
                            bend.move(to: CGPoint(x: left, y: base))
                            bend.addCurve(to: CGPoint(x: peak, y: apex),
                                          control1: CGPoint(x: left + (peak - left) * 0.43, y: base),
                                          control2: CGPoint(x: peak - 0.45 * r, y: apex))
                            bend.addCurve(to: CGPoint(x: right, y: base),
                                          control1: CGPoint(x: peak + 0.45 * r, y: apex),
                                          control2: CGPoint(x: right - (right - peak) * 0.43, y: base))
                            path.addPath(bend)
                            if involved {
                                let live = k <= cursor
                                if live && k == cursor && !opaque && !ink.strong {
                                    g.drawLayer { glow in
                                        glow.addFilter(.blur(radius: 3))
                                        glow.stroke(bend, with: .color(color.opacity(ink.dark ? 0.9 : 0.24)), lineWidth: 5)
                                    }
                                }
                                let tint = Gradient(colors: [color, ink.printInk, color])
                                var reflection = g
                                reflection.opacity = live ? 1 : (ink.strong || opaque ? 0.8 : 0.51)
                                reflection.stroke(bend, with: .linearGradient(tint,
                                    startPoint: CGPoint(x: x-r, y: base), endPoint: CGPoint(x: x+r, y: base)),
                                    style: .init(lineWidth: sending ? 2.7 : 1.55, lineCap: .round))
                            }
                        }
                        path.addLine(to:CGPoint(x:size.width-7,y:base))
                        let traceColor = partner % 2 == 0 ? color : ink.printInk
                        g.stroke(path, with: .color(traceColor.opacity(ink.strong || opaque ? 1 : (ink.dark ? 0.74 : 0.87))), lineWidth: ink.strong ? 1.6 : 1.14)
                    }
                }
                for k in 0..<count {
                    let e = trace.events[k]
                    guard let index = trace.indexes[e.actor] ?? trace.indexes[e.target] else { continue }
                    let x = xs[k], center = y(index)
                    if let dest = trace.indexes[e.target], dest != index {
                        var link = Path()
                        link.move(to:CGPoint(x:x,y:center));link.addLine(to:CGPoint(x:x,y:y(dest)))
                        g.stroke(link, with: .color(ink.printInk.opacity(k == cursor ? 1 : (ink.strong || opaque ? 0.59 : 0.31))), lineWidth: k == cursor ? 2 : 0.9)
                    }
                    if e.reversal {
                        var cross = Path()
                        cross.move(to:CGPoint(x:x-4,y:center-4));cross.addLine(to:CGPoint(x:x+4,y:center+4))
                        cross.move(to:CGPoint(x:x+4,y:center-4));cross.addLine(to:CGPoint(x:x-4,y:center+4))
                        g.stroke(cross,with:.color(ink.warning),lineWidth:2.3)
                    } else if e.reviewed || e.kind == "decision" {
                        let circle = Path(ellipseIn:CGRect(x:x-3.7,y:center-3.7,width:7.4,height:7.4))
                        g.fill(circle,with:.color(ink.instrument))
                        g.stroke(circle, with: .color(e.kind == "decision" ? ink.gold : ink.printInk), lineWidth: ink.strong ? 2 : 1.4)
                    }
                }
                if xs.indices.contains(cursor) {
                    let shade = CGRect(x: xs[cursor], y: 0, width: max(0, size.width-xs[cursor]), height: height)
                    if !opaque && !ink.strong { g.fill(Path(shade), with: .color(ink.instrument.opacity(ink.dark ? 0.38 : 0.22))) }
                    let x = xs[cursor]
                    var indicator = Path(); indicator.move(to:CGPoint(x:x,y:9));indicator.addLine(to:CGPoint(x:x,y:height-9))
                    g.stroke(indicator,with:.color(ink.gold),lineWidth:1.3)
                    g.fill(Path(ellipseIn:CGRect(x:x-2.5,y:6,width:5,height:5)),with:.color(ink.gold))
                }
            }
            .contentShape(Rectangle())
            .gesture(SpatialTapGesture().onEnded { value in
                if let nearest = trace.closest((value.location.x-10)/max(1,geo.size.width-26)) { cursor = nearest }
            })
            .simultaneousGesture(DragGesture(minimumDistance: 4).onChanged { gesture in
                guard !expanded, abs(gesture.translation.width) > abs(gesture.translation.height) else { return }
                if let nearest = trace.closest((gesture.location.x-10)/max(1,geo.size.width-26)), nearest != cursor {
                    cursor = nearest
                }
            })
            .accessibilityHidden(true)
        }
    }
}
