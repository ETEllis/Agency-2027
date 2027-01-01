import SwiftUI
import ImageIO
import CoreText

enum StudioAppearance: String, Identifiable, CaseIterable, Sendable {
    case system, light, dark
    static let preference = "agency.office.appearance"
    var id: String { rawValue }
    var title: String {
        switch self { case .system: "System"; case .light: "Light"; case .dark: "Dark" }
    }
    var scheme: ColorScheme? {
        switch self { case .system: nil; case .light: .light; case .dark: .dark }
    }
}

extension GeometryProxy {
    var workspaceDivision: WorkspaceDivision? {
        #if os(iOS) && AGENCY_RESERVED_REGIONS
        if #available(iOS 27.1, *) {
            return WorkspaceDivision(size: size, reserved: reservedRegions(kind: .division).map(\.frame))
        }
        #endif
        return nil
    }
}

struct StudioInk {
    let dark: Bool
    let strong: Bool
    init(_ appearance: ColorScheme, _ contrast: ColorSchemeContrast = .standard) {
        dark = appearance == .dark
        strong = contrast == .increased
    }

    var paper: Color { dark ? Color(hex: 0x101114) : Color(hex: 0xF6F3EA) }
    var layer: Color { dark ? Color(hex: 0x1C1E20) : Color(hex: 0xFFFDF8) }
    var wash: Color { dark ? Color(hex: 0x252B2E) : Color(hex: 0xECE7DC) }
    var ink: Color { strong ? .primary : Color(hex: dark ? 0xE8E3D6 : 0x171A20) }
    var muted: Color { strong ? ink : Color(hex: dark ? 0xB8B7B0 : 0x5B5C5A) }
    var line: Color { ink.opacity(strong ? 0.48 : 0.14) }
    var gold: Color { Color(hex: dark ? (strong ? 0xFFDA91 : 0xE2B76D) : (strong ? 0x633505 : 0x83530E)) }
    var relay: Color { Color(hex: dark ? (strong ? 0x9FFBF6 : 0x79CCC8) : (strong ? 0x003E47 : 0x145C69)) }
    var verified: Color { Color(hex: dark ? (strong ? 0xCEFFAE : 0x9ECE86) : (strong ? 0x294118 : 0x455F2F)) }
    var warning: Color { Color(hex: dark ? (strong ? 0xFFB5AC : 0xFF9387) : (strong ? 0x77190E : 0x9F3728)) }
    var instrument: Color { Color(hex: dark ? (strong ? 0x000000 : 0x090D10) : (strong ? 0xFFFFFF : 0xFFFEFA)) }
    var printInk: Color { Color(hex: dark ? (strong ? 0xFFFFFF : 0xF4F2EA) : (strong ? 0x000000 : 0x192128)) }
    var runSurface: [Color] {
        if strong { return [instrument, instrument] }
        return dark
            ? [Color(hex: 0x101417), Color(hex: 0x080B0D), Color(hex: 0x101314)]
            : [Color(hex: 0xF7F5EE), Color(hex: 0xF0EFE8), Color(hex: 0xFAF8F2)]
    }
    var chartSurface: [Color] {
        if strong { return [instrument, instrument] }
        return dark
            ? [Color(hex: 0x131D22), Color(hex: 0x0C1014), Color(hex: 0x090C0E)]
            : [Color(hex: 0xFFFFFD), Color(hex: 0xF9F8F4), Color(hex: 0xEDEEE9)]
    }
    func state(_ status: String) -> Color {
        switch status {
        case "done","complete","approval","approved","verified": verified
        case "failed","denied","cancelled","error","return","conflict","blocked": warning
        case "waiting","pending","decision","paused": gold
        default: relay
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

extension EnvironmentValues {
    @Entry var studioInk = StudioInk(.light)
}

extension View {
    func deskMaterial() -> some View {
        self.glassEffect(.regular, in: .capsule)
    }
    func commandLabel() -> some View {
        font(.caption.weight(.semibold)).tracking(1.15).textCase(.uppercase)
    }
    @ViewBuilder func editorSheet() -> some View {
        #if os(macOS)
        frame(minWidth: 480, idealWidth: 560, minHeight: 460, idealHeight: 620)
        #else
        self
        #endif
    }
    @ViewBuilder func rawInput() -> some View {
        #if os(iOS)
        textInputAutocapitalization(.never).autocorrectionDisabled()
        #else
        autocorrectionDisabled()
        #endif
    }
    @ViewBuilder func inlineTitle() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }
    @ViewBuilder func symbolControl() -> some View {
        #if os(iOS)
        frame(minWidth: 44, minHeight: 44)
        #else
        frame(minWidth: 30, minHeight: 30)
        #endif
    }
}

struct Mark: View {
    @Environment(\.studioInk) private var ink
    var size: CGFloat = 38

    var body: some View {
        SignatureA()
            .stroke(style: StrokeStyle(lineWidth: size * 7.55 / 52, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size * 48 / 52)
            .foregroundStyle(ink.dark ? Color.white : Color(hex: 0x101114))
            .accessibilityHidden(true)
    }
}

/// These are uncompiled resources. SwiftUI's asset-name lookup can silently
/// produce an empty image for a standalone JPEG inside a macOS application.
@MainActor
enum OfficeArtwork {
    private static var cached: [String: CGImage] = [:]

    static func read(_ name: String) -> CGImage? {
        if let image = cached[name] { return image }
        #if SWIFT_PACKAGE
        let bundle = Bundle.module
        #else
        let bundle = Bundle.main
        #endif
        guard let url = bundle.url(forResource: name, withExtension: "jpg"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        if cached.count > 1 { cached.removeAll(keepingCapacity: true) }
        cached[name] = image
        return image
    }
}

/// The view through either window stays fixed as work scrolls. The mobile
/// editor scrolls below the porthole so the lens never intercepts a text gesture.
struct OfficeStage<Content: View>: View {
    @Environment(\.studioInk) private var ink
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage(OfficeWindow.preference) private var window: OfficeWindow = .observatory
    @ViewBuilder var content: (_ available: CGFloat, _ vertical: Bool) -> Content

    var body: some View {
        GeometryReader { container in
            let w = container.size.width
            let h = container.size.height
            let upright = InstrumentLayout.stackedOffice(available: w, accessibleText: typeSize.isAccessibilitySize)
            let side = upright ? (w < 440 ? 14.0 : max(28, (w - 570) / 2)) : max(28, min(w * 0.051, 124))
            let available = max(1, upright ? w - side * 2 : min(680, max(391, w * 0.50 - side)))
            let headroom = upright ? (window == .observatory ? 17 : min(330, h * 0.308)) : max(30, min(78, h * 0.07))
            let upper = upright && window == .observatory ? min(345, w * 0.61, h * 0.30) : 0
            let space = max(0, w - side - available)
            let diameter = min(646, max(0, space - side * 1.5), max(0, h * 0.78))
            ZStack(alignment: .topLeading) {
                if window == .observatory {
                    ObservatoryWall().ignoresSafeArea()
                } else {
                    scene(vertical: upright).ignoresSafeArea()
                }
                if let split = container.workspaceDivision {
                    foldedOffice(split)
                } else {
                VStack(spacing: 0) {
                    if upper > 0 {
                        ObservatoryWindow(diameter: upper)
                            .frame(width: w).padding(.top, 10)
                    }
                    ScrollView {
                        content(available, upright)
                            .frame(width: available, alignment: .leading)
                            .frame(minHeight: max(1, h - 2 * headroom - upper - (upper > 0 ? 10 : 0)),
                                   alignment: upright ? .topLeading : .leading)
                            .padding(.leading, side)
                            .padding(.top, headroom)
                            .padding(.bottom, upright ? 40 : headroom)
                            .frame(width: w, alignment: .leading)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .scrollDismissesKeyboard(.interactively)
                    .scrollEdgeEffectStyle(.soft, for: .vertical)
                }
                if window == .observatory && !upright && diameter > 0 {
                    // Fix the porthole in window coordinates, not the scroll view.
                    ObservatoryWindow(diameter: diameter)
                        .offset(x: side + available + (space - diameter) / 2, y: (h - diameter) / 2)
                }
                }
            }
            .frame(width: w, height: h)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ink.paper)
    }

    @ViewBuilder
    private func foldedOffice(_ split: WorkspaceDivision) -> some View {
        // On a table, keep the keyboard and writing below the fold. In a
        // book, give the brief one uninterrupted page and the lens the other.
        let page = split.sideBySide ? split.first : split.second
        let view = split.sideBySide ? split.second : split.first
        let span = min(620, max(1, page.width - 28))
        let editor = ScrollView {
            content(span, true)
                .frame(width: span, alignment: .leading)
                .frame(minHeight: max(1, page.height-28))
                .padding(.vertical, 14)
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: page.width, height: page.height)
        let sky = ZStack {
            if window == .observatory {
                ObservatoryWindow(diameter: min(646, min(view.width, view.height) * 0.84))
            }
        }
        .frame(width: view.width, height: view.height)
        if split.sideBySide {
            HStack(spacing: split.gap) { editor; sky }
        } else {
            VStack(spacing: split.gap) { sky; editor }
        }
    }

    private func scene(vertical: Bool) -> some View {
        GeometryReader { surface in
            let w = surface.size.width
            let h = surface.size.height
            let resource = "Coast" + (vertical ? "-portrait" : "") + (ink.dark ? "-night" : "")
            let paintedHeight = vertical ? max(h, w * 2.11) : h
            let crop = vertical ? max(0, paintedHeight - h) * 0.229 : 0
            ZStack(alignment: .top) {
                if let bitmap = OfficeArtwork.read(resource) {
                    Image(decorative: bitmap, scale: 1)
                        .resizable().scaledToFill()
                        .frame(width: w, height: paintedHeight)
                        .offset(y: -crop)
                }
                if !vertical {
                    let tint = ink.dark ? Color(hex: 0x14171A) : Color(hex: 0xFFE8C8)
                    LinearGradient(stops: [
                        .init(color: tint.opacity(0.19), location: 0),
                        .init(color: tint.opacity(0.1), location: 0.36),
                        .init(color: .clear, location: 0.566)
                    ], startPoint: .leading, endPoint: .trailing)
                }
            }
            .frame(width: w, height: h, alignment: .top).clipped()
            .allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

/// A local presentation preference. Never encoded into an office or team.
enum OfficeFinish: String, CaseIterable, Identifiable, Sendable {
    case limestone, crystal, sea, titanium
    static let preference = "agency.office.finish"
    var id: String { rawValue }
    var name: String {
        switch self {
        case .limestone: "Limestone"
        case .crystal: "Crystal"
        case .sea: "Sea glass"
        case .titanium: "Titanium"
        }
    }
    var symbol: String {
        switch self {
        case .limestone: "circle.dotted"
        case .crystal: "diamond"
        case .sea: "water.waves"
        case .titanium: "line.3.horizontal"
        }
    }

    func gradient(dark: Bool) -> LinearGradient {
        let tones: [UInt32]
        switch self {
        case .limestone: tones = dark ? [0x34383A, 0x202328] : [0xECE9E0, 0xD6D1C6]
        case .crystal: tones = dark ? [0x505964, 0x232B34] : [0xFAFDFF, 0xCEDDE6]
        case .sea: tones = dark ? [0x245C60, 0x112F35] : [0xC4EADE, 0x87C5C1]
        case .titanium:
            tones = dark ? [0x373C42, 0x51565B, 0x262C32, 0x414448] : [0xE2E6E8, 0xF5F5F6, 0xA9B2BB, 0xD6DBDE]
        }
        return LinearGradient(colors: tones.map { Color(hex: $0) },
                              startPoint: self == .titanium ? .top : .topLeading,
                              endPoint: self == .titanium ? .bottom : .bottomTrailing)
    }

    func paper(dark: Bool) -> Color {
        switch self {
        case .limestone: Color(hex: dark ? 0x171B1E : 0xFAF8F2)
        case .crystal: Color(hex: dark ? 0x121B23 : 0xF6FAFE)
        case .sea: Color(hex: dark ? 0x112B2E : 0xF2FBF6)
        case .titanium: Color(hex: dark ? 0x171B21 : 0xF6F7F9)
        }
    }

    func control(opaque: Bool) -> Glass {
        if opaque { return .regular.interactive() }
        switch self {
        case .crystal: return .clear.interactive()
        case .sea: return .regular.tint(Color(hex: 0x49CBB6).opacity(0.24)).interactive()
        case .limestone, .titanium: return .regular.interactive()
        }
    }
}

/// A deterministic, stationary pattern. Drawing is batched by tone rather than
/// invoking the renderer for each fiber. It never encodes activity or progress.
struct SurfaceGrain: View {
    let finish: OfficeFinish
    var body: some View {
        Canvas { g, size in
            guard size.width > 0, size.height > 0 else { return }
            if finish == .limestone {
                var flecks = Path()
                var light = Path()
                let count = min(3800, Int(size.width * size.height / 54))
                for n in 0..<count {
                    let x = CGFloat((n * 239 + n * n * 13) % 6479) / 6479 * size.width
                    let y = CGFloat((n * 719 + n * n * 37) % 9391) / 9391 * size.height
                    let length = n % 5 == 0 ? 1.7 : 0.7
                    flecks.addRect(CGRect(x: x, y: y, width: length, height: 0.5))
                    light.addRect(CGRect(x: x, y: y + 0.6, width: length, height: 0.48))
                }
                g.fill(flecks, with: .color(.black.opacity(0.13)))
                g.fill(light, with: .color(.white.opacity(0.25)))
            } else if finish == .titanium {
                var grooves = Path()
                var highlights = Path()
                for n in 0..<min(1800, Int(size.height * 2)) {
                    let y = CGFloat(n) * 0.52
                    let x = CGFloat(n * 71 % 157) / 157 * size.width
                    let run = size.width * (0.25 + CGFloat(n * 13 % 41) / 50)
                    grooves.addRect(CGRect(x: x - run * 0.8, y: y, width: run, height: 0.26))
                    highlights.addRect(CGRect(x: x - run * 0.1, y: y + 0.26, width: run, height: 0.26))
                }
                g.fill(grooves, with: .color(.black.opacity(0.2)))
                g.fill(highlights, with: .color(.white.opacity(0.36)))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct MaterialFace: View {
    let finish: OfficeFinish
    var radius: CGFloat
    @Environment(\.studioInk) private var ink
    @Environment(\.accessibilityReduceTransparency) private var opaque
    private var transparent: Bool { !opaque && !ink.strong && (finish == .crystal || finish == .sea) }
    private var surfaceAlpha: Double {
        if opaque || ink.strong { return 1 }
        switch finish {
        case .crystal: return 0.49
        case .sea: return 0.72
        case .limestone: return 0.96
        case .titanium: return 1
        }
    }
    private var rim: LinearGradient {
        let shade = Color(hex: ink.dark ? 0x05070D : 0x5D3B1C)
        if transparent {
            let edge = finish == .sea ? Color(hex: 0xB4FFF2) : Color.white
            return LinearGradient(colors: [.white, edge.opacity(0.28), .white.opacity(0.87),
                                            edge.opacity(0.27), .white.opacity(0.91)],
                                  startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        return LinearGradient(colors: [.white.opacity(ink.dark ? 0.21 : 0.98), shade.opacity(0.12)],
                              startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            if transparent { shape.fill(.ultraThinMaterial) }
            shape.fill(finish.gradient(dark: ink.dark)).opacity(surfaceAlpha)
            if !ink.strong && (finish == .titanium || finish == .limestone) {
                SurfaceGrain(finish: finish).clipShape(shape)
            }
            if transparent {
                shape.strokeBorder(.white.opacity(0.19), lineWidth: 5)
                shape.inset(by: 3).strokeBorder(.black.opacity(0.11), lineWidth: 0.6)
            }
            shape.strokeBorder(rim, lineWidth: transparent ? 1.45 : 1)
        }
        .accessibilityHidden(true).allowsHitTesting(false)
    }
}

struct Letterstock: ViewModifier {
    @Environment(\.studioInk) private var ink
    @AppStorage(OfficeFinish.preference) private var finish: OfficeFinish = .limestone
    private var depth: Color { Color(hex: ink.dark ? 0x05070D : 0x5D3B1C) }
    func body(content: Content) -> some View {
        content.background {
            MaterialFace(finish: finish, radius: 34)
                .shadow(color: depth.opacity(0.22), radius: 2.2, x: -0.5, y: 2)
                .shadow(color: depth.opacity(0.17), radius: 15, x: -5, y: 12)
                .shadow(color: depth.opacity(0.10), radius: 32, x: -9, y: 22)
        }
    }
}

struct FinishSwatches: View {
    @AppStorage(OfficeFinish.preference) private var finish: OfficeFinish = .limestone
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.studioInk) private var ink
    @ScaledMetric(relativeTo: .body) private var span: CGFloat = 82
    @Namespace private var choice

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: span), spacing: 8)], spacing: 10) {
                ForEach(OfficeFinish.allCases) { sample in
                    Button {
                        guard finish != sample else { return }
                        withAnimation(reduce ? nil : .snappy(duration: 0.24)) { finish = sample }
                        StudioFeedback.shared.signal(.mode)
                    } label: {
                        VStack(spacing: 6) {
                            ZStack {
                                MaterialFace(finish: sample, radius: 13)
                                Image(systemName: sample.symbol)
                                    .font(.title3).foregroundStyle(ink.ink)
                                if finish == sample {
                                    RoundedRectangle(cornerRadius: 13)
                                        .strokeBorder(ink.relay, lineWidth: 2)
                                        .overlay(alignment: .bottomTrailing) {
                                            Image(systemName: "checkmark.circle.fill")
                                                .symbolRenderingMode(.palette)
                                                .foregroundStyle(ink.paper, ink.relay)
                                                .padding(4)
                                        }
                                        .matchedGeometryEffect(id: "finish", in: choice)
                                }
                            }
                            .frame(height: 50)
                            Text(sample.name).font(.caption.weight(finish == sample ? .semibold : .regular))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.vertical, 5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(sample.name)
                    .accessibilityAddTraits(sample == finish ? .isSelected : [])
                    .help(sample.name)
                }
            }
        }
    }
}

private struct SignatureA: Shape {
    func path(in rect: CGRect) -> Path {
        // Match the web wordmark's 52×48 path, including the curved crossbar.
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * rect.width / 52, y: rect.minY + y * rect.height / 48)
        }
        var p = Path()
        p.move(to: point(4, 43))
        p.addLine(to: point(19.8, 7.5))
        p.addCurve(to: point(26, 3.4), control1: point(21, 4.6), control2: point(23, 3.4))
        p.addCurve(to: point(32.2, 7.5), control1: point(29, 3.4), control2: point(31, 4.6))
        p.addLine(to: point(48, 43))
        p.move(to: point(4, 43))
        p.addQuadCurve(to: point(24.4, 30.4), control: point(9, 27))
        p.addQuadCurve(to: point(43.4, 25), control: point(39.8, 33.8))
        return p
    }
}

/// Use the same bespoke wordmark as the website. Registration is confined
/// to this process and does not add the font to the user's library.
private enum AgencyType {
    static let postScriptName = "AgencySignature-Regular"
    static let available: Bool = {
        #if SWIFT_PACKAGE
        let bundle = Bundle.module
        #else
        let bundle = Bundle.main
        #endif
        guard let url = bundle.url(forResource: "AgencySignature", withExtension: "ttf") else { return false }
        return CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }()
}

struct Signature: View {
    @ScaledMetric(relativeTo: .headline) private var typeSize: CGFloat = 23
    var body: some View {
        let size = min(typeSize, 30)
        let cap = size * 0.76
        Group {
            if AgencyType.available {
                Text(verbatim: "Agency")
                    .font(.custom(AgencyType.postScriptName, fixedSize: size))
                    .fontWeight(.regular)
                    .tracking(0)
                    .lineLimit(1)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: -size * 0.045) {
                    SignatureA()
                        .stroke(style: StrokeStyle(lineWidth: cap * 7.55 / 48, lineCap: .round, lineJoin: .round))
                        .frame(width: cap * 52 / 48, height: cap)
                        .alignmentGuide(.firstTextBaseline) { $0.height * 46.775 / 48 }
                    Text(verbatim: "gency")
                        .font(.system(size: size, weight: .semibold))
                        .kerning(-size * 0.051)
                        .lineLimit(1)
                }
            }
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Agency")
    }
}

extension StudioInk {
    var engraving: Color { Color(hex: dark ? 0xF1E9DD : 0x271F18) }
    var etched: Color { strong ? engraving : Color(hex: dark ? 0xD2CBC2 : 0x493520) }
    static let enamel = Color(hex: 0xF59448)
}

struct StatusWord: View {
    @Environment(\.studioInk) private var ink
    let word: String
    var icon: String {
        switch word {
        case "done","complete","approved","verified": "checkmark.circle.fill"
        case "failed","denied","error": "exclamationmark.triangle.fill"
        case "return": "arrow.uturn.backward"
        case "paused": "pause.circle"
        case "waiting","pending": "hand.raised"
        case "cancelled": "xmark.circle"
        case "running": "waveform"
        default: "circle.dotted"
        }
    }
    var body: some View {
        Label(word.capitalized, systemImage: icon)
            .font(.caption.weight(.semibold)).foregroundStyle(ink.state(word))
    }
}

struct SheetTitle: ToolbarContent {
    @Environment(\.dismiss) private var dismiss
    var body: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
    }
}

struct NativePage<Content: View>: View {
    @Environment(\.studioInk) private var ink
    @Environment(Studio.self) private var studio
    @ViewBuilder let content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) { content }
                .frame(maxWidth: 940, alignment: .leading)
                .padding(.horizontal, 20).padding(.vertical, 18)
                .frame(maxWidth:.infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(ink.paper)
        .refreshable { await studio.refresh(force: true) }
    }
}
