import SwiftUI
import Combine

enum OfficeWindow: String, CaseIterable, Identifiable, Sendable {
    case observatory, coast, seoul, anafi, bernina, kyoto, wadi
    static let preference = "agency.office.window"
    static let pauseKey = "agency.window.still"
    var id: String { rawValue }

    var name: String {
        switch self {
        case .observatory: "Observatory"
        case .coast: "Coast"
        case .seoul: "Seoul at night"
        case .anafi: "Anafi ferry"
        case .bernina: "Bernina Express"
        case .kyoto: "Kyoto garden"
        case .wadi: "Wadi Rum"
        }
    }

    var symbol: String {
        switch self {
        case .observatory: "moon.stars"
        case .coast: "water.waves"
        case .seoul: "building.2"
        case .anafi: "ferry"
        case .bernina: "tram"
        case .kyoto: "leaf"
        case .wadi: "sun.horizon"
        }
    }

    func artwork(portrait: Bool, dark: Bool) -> String {
        switch self {
        case .observatory: "Orbit"
        case .coast: "Coast" + (portrait ? "-portrait" : "") + (dark ? "-night" : "")
        default: rawValue.capitalized
        }
    }

    // Stable integer IDs shared with the Metal scene renderer.
    func sceneID(portrait: Bool) -> Int {
        switch self {
        case .observatory: 0
        case .coast: portrait ? 2 : 1
        case .seoul: 3
        case .anafi: 4
        case .bernina: 5
        case .kyoto: 6
        case .wadi: 7
        }
    }

    var focalPoint: CGFloat {
        switch self {
        case .seoul: 0.685
        case .anafi: 0.723
        case .kyoto: 0.645
        case .bernina: 0.67
        case .wadi: 0.80
        default: 0.50
        }
    }
}

/// Integrate a first-order velocity response on a monotonic clock. An exact
/// integral over each interval avoids a position jump when the target changes.
struct OrbitClock {
    private var carried = 0.0
    private var start: TimeInterval?
    private var velocity: Double
    private var target: Double
    private let easing = 1.2

    init(speed: Double = 1) {
        velocity = speed
        target = speed
    }

    private func interval(to time: TimeInterval) -> Double {
        max(0, time - (start ?? time))
    }

    func elapsed(at time: TimeInterval) -> TimeInterval {
        let dt = interval(to: time)
        return carried + target * dt + (velocity - target) * easing * (-expm1(-dt / easing))
    }

    func speed(at time: TimeInterval) -> Double {
        target + (velocity - target) * exp(-interval(to: time) / easing)
    }

    private mutating func checkpoint(at time: TimeInterval) {
        guard start != nil else { return }
        carried = elapsed(at: time)
        velocity = speed(at: time)
        start = time
    }

    mutating func setSpeed(_ value: Double, at time: TimeInterval) {
        guard value.isFinite, value >= 0, value != target else { return }
        checkpoint(at: time)
        target = value
    }

    mutating func setRunning(_ running: Bool, at time: TimeInterval) {
        if running, start == nil { start = time }
        else if !running {
            checkpoint(at: time)
            start = nil
        }
    }
}

enum OrbitPace {
    static let idle = 0.55
    static let held = 0.24

    /// This input is exclusively the already-authorized office snapshot.
    static func target(online: Bool, visible: [Job]) -> Double {
        guard online else { return held }
        var current: Job?
        var waiting = false
        for job in visible {
            switch job.status {
            case "running":
                if let other = current {
                    let stamp = job.updated.instant ?? .distantPast
                    let previous = other.updated.instant ?? .distantPast
                    if stamp < previous { continue }
                }
                current = job
            case "queued", "waiting", "paused", "offline": waiting = true
            default: break
            }
        }
        guard let current else { return waiting ? held : idle }
        let progress = Double(min(100, max(0, current.progress))) / 100
        return 0.9 + 2.45 * progress * progress
    }
}

/// World coordinates are expressed in panel widths and heights. Only the
/// image lookup wraps. Foreground stars travel continuously across the join.
struct OrbitCamera: Sendable {
    static let stride = 0.92
    static let period = 3 * stride
    static let guardBand = 0.17
    static let aperture = 0.8

    let travel, x, y, roll: Double

    init(time: Double) {
        travel = 0.163 + 0.0045 * time + 0.007 * sin(0.23 * time) + 0.0025 * sin(0.61 * time)
        x = Self.wrap(travel)
        y = 0.524 + 0.057 * sin(0.151 * time - 0.18) + 0.011 * sin(0.53 * time)
        roll = 0.15 * sin(0.128 * time - 0.52) + 0.024 * sin(0.47 * time) + 0.007 * sin(0.97 * time)
    }

    static func wrap(_ x: Double) -> Double {
        let wrapped = x.truncatingRemainder(dividingBy: period)
        return wrapped < 0 ? wrapped + period : wrapped
    }

    static func coverage(at radius: Double) -> Double {
        // The broadest field still fits inside the image at maximum pitch.
        aperture + 0.011 * min(1, max(0, radius)) * min(1, max(0, radius))
    }
}

struct ObservatoryWall: View {
    @Environment(\.studioInk) private var ink

    var body: some View {
        let colors = ink.dark ? [0x25272A, 0x191C20, 0x111317] : [0xFFFAEE, 0xEDE9DF, 0xD1CBC1]
        ZStack {
            LinearGradient(colors: colors.map { Color(hex: UInt32($0)) },
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [.white.opacity(ink.dark ? 0.042 : 0.42), .clear],
                           center: UnitPoint(x: 0.74, y: 0.19), startRadius: 0, endRadius: 680)
            if !ink.strong { SurfaceGrain(finish: .limestone).opacity(0.75) }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The glass is fixed in the bulkhead. Only the sky behind it moves.
struct ObservatoryWindow: View {
    @Environment(Studio.self) private var studio
    let diameter: CGFloat
    var eye: CGSize = .zero
    @Environment(\.scenePhase) private var phase
    @Environment(\.appearsActive) private var active
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.studioInk) private var ink
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @AppStorage(OfficeWindow.pauseKey) private var paused = false
    @State private var clock = OrbitClock(speed: OrbitPace.idle)
    private var pace: Double { OrbitPace.target(online: studio.online, visible: studio.state.jobs) }

    private var canMove: Bool { !reduced && !lowPower }
    private var running: Bool { canMove && phase == .active && active && !paused }
    private var inside: CGFloat { diameter * 0.893 }
    private var status: String {
        if reduced { return "Still while Reduce Motion is on" }
        if lowPower { return "Still while Low Power Mode is on" }
        return running ? "Moving" : "Paused"
    }

    var body: some View {
        Button {
            if canMove { paused.toggle() }
        } label: {
            ZStack {
                bevel
                if let sky = OrbitAtlas.image {
                    TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: !running)) { _ in
                        let time = clock.elapsed(at: ProcessInfo.processInfo.systemUptime)
                        OrbitalField(photo: sky, time: time, eye: canMove && !paused ? eye : .zero, reflections: !opaque && !ink.strong)
                    }
                    .frame(width: inside, height: inside)
                    .clipShape(.circle)
                }
                Circle()
                    .strokeBorder(
                        AngularGradient(colors: [
                            .white.opacity(0.34), .black.opacity(0.74), .black.opacity(0.55),
                            Color(hex: 0xD6EAF9).opacity(0.64), .white.opacity(0.34)
                        ], center: .center),
                        lineWidth: max(1, diameter * 0.0034)
                    )
                    .frame(width: inside, height: inside)
            }
            .frame(width: diameter, height: diameter)
            .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Observatory window")
        .accessibilityValue(status)
        .accessibilityHint(canMove ? (paused ? "Resume the orbit" : "Pause the orbit") : status)
        .help(canMove ? (paused ? "Resume orbit" : "Pause orbit") : status)
        .onChange(of: running, initial: true) {
            clock.setRunning(running, at: ProcessInfo.processInfo.systemUptime)
        }
        .onChange(of: pace, initial: true) {
            clock.setSpeed(pace, at: ProcessInfo.processInfo.systemUptime)
        }
        .onDisappear { clock.setRunning(false, at: ProcessInfo.processInfo.systemUptime) }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)
            .receive(on: RunLoop.main)) { _ in
                lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            }
    }

    private var bevel: some View {
        let d = diameter
        let metal = [0x8A8D8F, 0xE0E0DD, 0x9FA09D, 0x797973, 0xD6D3CB, 0xF9F8F1,
                     0xB0AEAA, 0xE8E6E1, 0xFDFCF7, 0x868984, 0x8A8D8F]
        return ZStack {
            Circle()
                .fill(LinearGradient(colors: [Color(hex: 0x6B6B67), Color(hex: 0xF7F5F1)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .shadow(color: .black.opacity(ink.dark ? 0.6 : 0.22), radius: 0.015 * d, x: -1, y: d * 0.011)
                .shadow(color: .black.opacity(0.16), radius: d * 0.047, x: -3, y: d * 0.028)
                .shadow(color: .white.opacity(ink.dark ? 0.12 : 0.68), radius: d * 0.004, x: 0, y: -0.005 * d)
            Circle()
                .fill(AngularGradient(colors: metal.map { Color(hex: UInt32($0)) }, center: .center))
                .overlay {
                    Circle().strokeBorder(
                        LinearGradient(colors: [.white.opacity(0.85), .clear, .black.opacity(0.25)],
                                       startPoint: .top, endPoint: .bottom), lineWidth: d * 0.006)
                }
                .padding(d * 0.004)
            // A few hairlines pick up the direction of the turned metal.
            ForEach(0..<6, id: \.self) { k in
                Circle().strokeBorder(k.isMultiple(of: 2) ? .white.opacity(0.19) : .black.opacity(0.11), lineWidth: 0.55)
                    .padding(d * (0.012 + CGFloat(k) * 0.0028))
            }
            Circle()
                .fill(LinearGradient(colors: [Color(hex: 0x56585B), Color(hex: 0xA1A3A1), .white],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .padding(d * 0.030)
            Circle().fill(Color(hex: 0x07090A)).padding(d * 0.041)
        }
        .frame(width: d, height: d)
    }
}

/// Precompose once, never on the animation clock. The last and first
/// photographs are repeated at both ends so the viewport can straddle zero.
@MainActor
private enum OrbitAtlas {
    static let image: CGImage? = make()

    private static func make() -> CGImage? {
        let tiles = ["Orbit", "Reach", "Veil"].compactMap { OfficeArtwork.read($0) }
        guard tiles.count == 3, let first = tiles.first,
              tiles.allSatisfy({ $0.width == first.width && $0.height == first.height }),
              first.width == 3 * first.height else { return nil }
        let band = OrbitCamera.guardBand
        let width = Double(first.width), height = Double(first.height)
        let total = Int(ceil(width * (OrbitCamera.period + 2 * band)))
        let grey = CGColorSpaceCreateDeviceGray()
        guard let mask = CGContext(data: nil, width: first.width, height: 1, bitsPerComponent: 8,
                                   bytesPerRow: 0, space: grey, bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let fade = CGGradient(colorSpace: grey, colorComponents: [0, 1, 1, 1],
                                    locations: [0, 1], count: 2),
              let rgb = CGColorSpace(name: CGColorSpace.sRGB),
              let atlas = CGContext(data: nil, width: total, height: first.height, bitsPerComponent: 8,
                                    bytesPerRow: 0, space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        mask.drawLinearGradient(fade, start: .zero,
                                end: CGPoint(x: width * (1 - OrbitCamera.stride), y: 0),
                                options: .drawsAfterEndLocation)
        guard let feather = mask.makeImage() else { return nil }
        atlas.interpolationQuality = .high
        for n in -1...tiles.count {
            let position = (band + Double(n) * OrbitCamera.stride) * width
            let rect = CGRect(x: position, y: 0, width: width, height: height)
            atlas.saveGState()
            if n >= 0 { atlas.clip(to: rect, mask: feather) }
            atlas.draw(tiles[(n + tiles.count) % tiles.count], in: rect)
            atlas.restoreGState()
        }
        return atlas.makeImage()
    }
}

/// The photograph, foreground stars and meniscus share the same camera.
private struct OrbitalField: View {
    let photo: CGImage
    let time: TimeInterval
    let eye: CGSize
    let reflections: Bool

    private struct Star: Sendable {
        let x, y, depth, radius, light: Double
        init(_ n: Int) {
            x = Double((n * 1247 + n * n * 319) % 7127) / 7127 * OrbitCamera.period
            y = Double((n * 8389 + n * n * 59) % 8243) / 8243
            depth = n.isMultiple(of: 7) ? 1.8 : (n.isMultiple(of: 3) ? 3.8 : 7.2)
            radius = 0.24 + Double(n * 19 % 13) / 29
            light = 0.22 + Double(n * 71 % 29) / 42
        }
    }
    private static let stars = (0..<492).map(Star.init)

    var body: some View {
        let camera = OrbitCamera(time: time)
        let aspect = Double(photo.width) / Double(photo.height)
        let artwork = Image(decorative: photo, scale: 1)
        let stars = Self.stars
        let bright = reflections
        Canvas(opaque: false, rendersAsynchronously: true) { context, size in
            let d = min(size.width, size.height)
            guard d > 0 else { return }
            let center = CGPoint(x: d * 0.5, y: d * 0.5)
            let bounds = CGRect(origin: .zero, size: size)
            let source = context.resolve(artwork)
            func circle(_ ratio: CGFloat) -> Path {
                let padding = d * (1 - ratio) / 2
                return Path(ellipseIn: bounds.insetBy(dx: padding, dy: padding))
            }
            func project(_ band: Double, into layer: inout GraphicsContext) {
                let imageHeight = d / OrbitCamera.coverage(at: band)
                let edge = band * band
                let refract = edge * (0.015 + 0.038 * camera.roll)
                layer.translateBy(x: center.x, y: center.y)
                layer.rotate(by: .radians(camera.roll + refract))
                let rect = CGRect(x: d * eye.width * 0.013 - (camera.x + OrbitCamera.guardBand) * 3 * imageHeight,
                                  y: d * eye.height * 0.013 - camera.y * imageHeight,
                                  width: aspect * imageHeight, height: imageHeight)
                layer.draw(source, in: rect)
            }
            context.clip(to: circle(1))
            var field = context
            project(0, into: &field)
            // Thin annuli bend only the outer 8% of the field. The effects
            // are in the lens's frame, independent of image roll and pan.
            for k in 0..<7 {
                let band = Double(k + 1) / 7
                let outer = 0.916 + 0.084 * band
                var annulus = circle(outer)
                annulus.addPath(circle(outer - 0.013))
                var layer = context
                layer.clip(to: annulus, style: FillStyle(eoFill: true))
                project(band, into: &layer)
            }

            let bankX = cos(camera.roll), bankY = sin(camera.roll)
            for star in stars {
                let perspective = 1 + 0.52 / star.depth
                let shift = (camera.travel - 0.163) * perspective
                let offset = OrbitCamera.wrap(star.x - shift + OrbitCamera.period * 0.5) - OrbitCamera.period * 0.5
                let worldX = offset * 3 / OrbitCamera.aperture + eye.width * 0.013 * perspective
                guard abs(worldX) <= 0.502 else { continue }
                let worldY = eye.height * 0.013 * perspective + (star.y - 0.5 - (camera.y - 0.5) * perspective) / OrbitCamera.aperture
                let distance = hypot(worldX, worldY)
                guard distance < 0.494 else { continue }
                let lens = 1 - 0.012 * pow(max(0, (distance - 0.44) / 0.06), 2.0)
                let x = center.x + d * lens * (worldX * bankX - worldY * bankY)
                let y = center.y + d * lens * (worldX * bankY + worldY * bankX)
                let r = star.radius * (1 + 0.66 / star.depth)
                let frame = CGRect(x: x-r, y: y-r, width: 2*r, height: 2*r)
                let brightness = star.light * min(1, (0.494-distance) * 20)
                context.fill(Path(ellipseIn: frame), with: .color(.white.opacity(brightness)))
            }
            let rim = Gradient(stops: [
                .init(color: .clear, location: 0),
                .init(color: .black.opacity(0.21), location: 0.53),
                .init(color: .black.opacity(0.55), location: 0.78),
                .init(color: Color(hex: 0xB1DDF5).opacity(0.2), location: 0.96),
                .init(color: .black.opacity(0.75), location: 1)
            ])
            context.fill(circle(1), with: .radialGradient(rim, center: center,
                                                        startRadius: d * 0.423, endRadius: d * 0.5))
            if bright {
                let phase = (camera.y - 0.524) * 92 + camera.roll * 26
                let highlight = Gradient(colors: [.white.opacity(0.26), .clear])
                let light = CGPoint(x: d * (0.14 + camera.roll * 0.3), y: d * 0.06)
                context.fill(circle(1), with: .radialGradient(highlight, center: light, startRadius: 0, endRadius: d * 0.33))
                for (start, end, distance, strength) in [(201.0, 267.0, 0.485, 0.53), (21, 66, 0.49, 0.48), (210, 242, 0.46, 0.15)] {
                    var arc = Path()
                    arc.addArc(center: center, radius: d * distance, startAngle: .degrees(start + phase),
                               endAngle: .degrees(end + phase), clockwise: false)
                    context.stroke(arc, with: .color(.white.opacity(strength)),
                                   style: .init(lineWidth: d * 0.0026, lineCap: .round))
                }
            }
        }.allowsHitTesting(false)
    }
}
