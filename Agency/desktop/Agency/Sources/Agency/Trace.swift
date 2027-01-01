import Foundation

/// The sequence is authoritative, even if clocks disagree after a reconnect.
/// Each gap is 60% elapsed time and 40% sequence distance. Intervals with
/// identical timestamps remain selectable and equal-time events retain order.
struct Trace: Sendable {
    let team: Preset
    let events: [RunEvent]
    let positions: [Double]
    let lanes: [[Int]]
    let indexes: [String:Int]

    init(_ team: Preset, _ events: [RunEvent]) {
        self.team = team
        self.events = events
        var indexes: [String:Int] = [:]
        for (i, role) in team.roles.enumerated() {
            indexes[role.id] = i
            for person in role.partners { indexes[person.id] = i }
        }
        self.indexes = indexes
        var lanes = Array(repeating:[Int](), count:team.roles.count)
        var stamps = [Double]()
        var last = 0.0
        for (i,e) in events.enumerated() {
            if let source = indexes[e.actor] { lanes[source].append(i) }
            if let target = indexes[e.target], target != indexes[e.actor] { lanes[target].append(i) }
            last = max(last, e.at.instant?.timeIntervalSince1970 ?? last)
            stamps.append(last)
        }
        self.lanes = lanes
        let start = stamps.first ?? 0
        let duration = last - start
        let steps = Double(max(1,events.count - 1))
        positions = stamps.enumerated().map { i, value in
            let index = Double(i)/steps
            return duration == 0 ? index : 0.6*(value-start)/duration + 0.4*index
        }
    }

    func closest(_ x: Double) -> Int? {
        guard !positions.isEmpty else { return nil }
        var lo = 0, hi = positions.count - 1
        while lo < hi {
            let mid = (hi+lo)/2
            if positions[mid] < x { lo = mid+1 } else { hi = mid }
        }
        if lo == 0 { return 0 }
        return x - positions[lo-1] < positions[lo] - x ? lo-1 : lo
    }
    func event(at i: Int) -> RunEvent? { events.indices.contains(i) ? events[i] : nil }
    func role(_ id: String) -> OfficeRole? { indexes[id].map { team.roles[$0] } }
    func routes(from role: OfficeRole) -> [OfficeRole] {
        guard let idx = indexes[role.id] else { return [] }
        return team.edges.compactMap { edge in
            guard edge.count == 2,edge.contains(idx+1) else { return nil }
            let target = edge[0] == idx+1 ? edge[1] : edge[0]
            return team.roles.indices.contains(target-1) ? team.roles[target-1] : nil
        }
    }
}

extension RunEvent {
    var reversal: Bool { ["failed","return","conflict","denied","error","blocked","challenge","retry"].contains(kind) }
    var reviewed: Bool { ["artifact","complete","verified","approval","checkpoint"].contains(kind) }
    var shortRoute: String { target.isEmpty ? actor : actor + " → " + target }
}


/// Layout is a function of the space offered by the current window. A narrow
/// outer display and a small multitasking tile have the same obligations.
struct InstrumentLayout: Equatable, Sendable {
    enum Arrangement: Equatable, Sendable { case focused, stacked, linked }
    let arrangement: Arrangement
    let margin: CGFloat
    let gap: CGFloat
    let mapWidth: CGFloat
    let usableWidth: CGFloat
    let short: Bool

    init(size: CGSize, compact: Bool, largeText: Bool, accessibleText: Bool) {
        let width = max(0, size.width)
        let height = max(0, size.height)
        let inset: CGFloat = width < 380 ? 14 : (compact || width < 740 ? 18 : (width < 1000 ? 24 : 38))
        let spacing: CGFloat = width < 1000 ? 20 : 36
        let available = min(1290, max(0, width - 2 * inset))
        let mapMinimum: CGFloat = largeText ? 356 : 304
        let timeMinimum: CGFloat = largeText ? 426 : 352
        margin = inset
        gap = spacing
        usableWidth = available
        short = height < 580
        if !accessibleText && available >= mapMinimum + timeMinimum + spacing {
            arrangement = .linked
            mapWidth = min(available - timeMinimum - spacing, max(mapMinimum, available * 0.39))
        } else if !accessibleText && available >= 500 && height >= 735 {
            arrangement = .stacked
            mapWidth = available
        } else {
            arrangement = .focused
            mapWidth = available
        }
    }

    static func stackedOffice(available: CGFloat, accessibleText: Bool) -> Bool {
        // Editor, focusable controls, gap and unobstructed view through the lens.
        accessibleText || available < 391 + 215 + 54
    }
}

/// A system-reported active division, expressed in the current container's
/// coordinates. Nothing here identifies a model, orientation or screen size.
struct WorkspaceDivision: Equatable, Sendable {
    let sideBySide: Bool
    let first: CGSize
    let second: CGSize
    let gap: CGFloat

    init?(size: CGSize, reserved: [CGRect]) {
        guard size.width.isFinite, size.height.isFinite,
              size.width > 0, size.height > 0 else { return nil }
        for rect in reserved where !rect.isNull && !rect.isInfinite {
            let vertical = rect.height > rect.width
            let length = vertical ? size.width : size.height
            let cross = vertical ? size.height : size.width
            let start = vertical ? rect.minX : rect.minY
            let end = vertical ? rect.maxX : rect.maxY
            let lower = vertical ? rect.minY : rect.minX
            let upper = vertical ? rect.maxY : rect.maxX
            // Ignore barriers outside this scene and partial cutouts that
            // don't actually divide the work surface.
            guard min(upper,cross) - max(lower,0) >= cross * 0.80 else { continue }
            let padding: CGFloat = 8
            let a = start - padding, b = length - end - padding
            guard min(a,b) >= (vertical ? 272 : 145) else { continue }
            sideBySide = vertical
            first = vertical ? CGSize(width:a, height:cross) : CGSize(width:cross, height:a)
            second = vertical ? CGSize(width:b, height:cross) : CGSize(width:cross, height:b)
            gap = length - a - b
            return
        }
        return nil
    }
}
