import Foundation

/// UI frame: origin top left, x right, y down, both 0...1. Hardware frames are converted once in `Vec2(hardwareX:y:)`.
public struct Vec2: Codable, Equatable, Hashable, Sendable {
    public var x: Double, y: Double
    public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
    public init(hardwareX x: Double, y: Double) { self.x = x; self.y = 1 - y }
    public static func - (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x - b.x, a.y - b.y) }
    public static func + (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x + b.x, a.y + b.y) }
    public var length: Double { (x * x + y * y).squareRoot() }
    public var isFinite: Bool { x.isFinite && y.isFinite }
    // Encoded as [x, y] to keep exported shapes compact.
    public init(from d: Decoder) throws {
        var c = try d.unkeyedContainer()
        x = try c.decode(Double.self); y = try c.decode(Double.self)
    }
    public func encode(to e: Encoder) throws {
        var c = e.unkeyedContainer()
        try c.encode((x * 10000).rounded() / 10000); try c.encode((y * 10000).rounded() / 10000)
    }
}

public struct UnitRect: Equatable, Sendable {
    public var x: Double, y: Double, w: Double, h: Double
    public init(_ x: Double, _ y: Double, _ w: Double, _ h: Double) { self.x = x; self.y = y; self.w = w; self.h = h }
    public var maxX: Double { x + w }
    public var maxY: Double { y + h }
    /// Half open, except that the outer pad edge is inclusive so x == 1 and y == 1 always belong somewhere.
    public func contains(_ p: Vec2) -> Bool {
        p.x >= x && (p.x < maxX || (maxX >= 1 && p.x <= 1)) && p.y >= y && (p.y < maxY || (maxY >= 1 && p.y <= 1))
    }
    public var center: Vec2 { Vec2(x + w / 2, y + h / 2) }
}

public enum RailID: String, Codable, CaseIterable, Sendable { case left, right, bottom, top
    /// The finger moves left and right on it.
    public var isHorizontal: Bool { self == .bottom || self == .top }
}

public enum Region: Equatable, Sendable {
    case slot(Int)
    case rail(RailID)
    case draw
    case native
}

public struct PadGeometry: Codable, Equatable, Sendable {
    public var top: Double, side: Double, bottom: Double
    public init(top: Double = 0.16, side: Double = 0.10, bottom: Double = 0.12) { self.top = top; self.side = side; self.bottom = bottom }
    public static let topRange = 0.10...0.30, sideRange = 0.06...0.20, bottomRange = 0.08...0.24
    public var clamped: PadGeometry {
        func c(_ v: Double, _ r: ClosedRange<Double>, _ d: Double) -> Double { v.isFinite ? min(max(v, r.lowerBound), r.upperBound) : d }
        return PadGeometry(top: c(top, Self.topRange, 0.16), side: c(side, Self.sideRange, 0.10), bottom: c(bottom, Self.bottomRange, 0.12))
    }
}

/// The single geometry implementation behind rendering, hit testing, practice and accessibility.
///
/// The sides run the full height and own the corners. The top row and the bottom lie between them, and take the whole
/// width where a side is off. The top is either buttons or one slider, never both. When the bottom is off the drawing
/// area reaches the bottom edge, so an upward swipe can start low.
public struct RegionMap: Equatable, Sendable {
    public let slots: [UnitRect]
    public let rails: [RailID: UnitRect]
    public let draw: UnitRect?
    public let topBand: UnitRect
    public let middle: UnitRect

    public init(geometry g0: PadGeometry, topEnabled: Bool, weights: [Double], enabledRails: Set<RailID>, drawEnabled: Bool) {
        let g = g0.clamped
        let topSlides = enabledRails.contains(.top), hasTop = topEnabled && !weights.isEmpty && !topSlides
        let bottomOn = enabledRails.contains(.bottom), y1 = bottomOn ? 1 - g.bottom : 1
        let from = enabledRails.contains(.left) ? g.side : 0, to = enabledRails.contains(.right) ? 1 - g.side : 1
        topBand = UnitRect(from, 0, to - from, g.top)
        middle = UnitRect(g.side, g.top, 1 - 2 * g.side, y1 - g.top)
        var s: [UnitRect] = []
        if hasTop {
            let fractions = Self.fractions(weights)
            var x = from
            for (i, f) in fractions.enumerated() {
                let w = i == fractions.count - 1 ? to - x : f * (to - from)
                s.append(UnitRect(x, 0, w, g.top)); x += w
            }
        }
        slots = s
        var r: [RailID: UnitRect] = [:]
        if enabledRails.contains(.left) { r[.left] = UnitRect(0, 0, g.side, 1) }
        if enabledRails.contains(.right) { r[.right] = UnitRect(1 - g.side, 0, g.side, 1) }
        if bottomOn { r[.bottom] = UnitRect(from, 1 - g.bottom, to - from, g.bottom) }
        if topSlides { r[.top] = topBand }
        rails = r
        draw = drawEnabled ? middle : nil
    }

    public static let minimumSlotFraction = 0.15
    /// One to three buttons honour their weights with a floor, four to eight are always equal.
    public static func fractions(_ weights: [Double]) -> [Double] {
        let n = weights.count
        guard n > 0 else { return [] }
        let equal = Array(repeating: 1 / Double(n), count: n)
        guard n <= 3 else { return equal }
        let clean = weights.map { $0.isFinite && $0 > 0 ? $0 : 0 }
        let total = clean.reduce(0, +)
        guard total > 0, total.isFinite else { return equal }
        var f = clean.map { $0 / total }
        for _ in 0..<n {
            let low = f.indices.filter { f[$0] <= minimumSlotFraction }
            let high = f.indices.filter { f[$0] > minimumSlotFraction }
            guard !low.isEmpty, !high.isEmpty else { break }
            let room = 1 - Double(low.count) * minimumSlotFraction, sum = high.reduce(0) { $0 + f[$1] }
            low.forEach { f[$0] = minimumSlotFraction }
            high.forEach { f[$0] = f[$0] / sum * room }
        }
        return f
    }

    /// In a corner a side and the edge next to it meet. The side owns the spot, and this is the one that takes over when the
    /// finger moves along it instead.
    public func neighbor(of r: RailID, at p: Vec2) -> RailID? {
        guard !r.isHorizontal else { return nil }
        if let b = rails[.bottom], p.y >= b.y { return .bottom }
        if let t = rails[.top], p.y < t.maxY { return .top }
        return nil
    }
    /// Along the top row, past its ends: the side next to it still means the last button there.
    public func nearestSlot(_ p: Vec2) -> Int? {
        if case .slot(let i) = hit(p) { return i }
        guard let a = slots.first, p.y >= 0, p.y < a.maxY, p.x >= 0, p.x <= 1 else { return nil }
        return p.x < a.x ? 0 : slots.count - 1
    }
    /// A place on the pad as a share of the top row, for showing the row by itself.
    public func alongRow(_ x: Double) -> Double { topBand.w > 0 ? min(max((x - topBand.x) / topBand.w, 0), 1) : 0 }
    /// The row's buttons as shares of its own width.
    public var rowCells: [UnitRect] { slots.map { UnitRect((($0.x - topBand.x) / topBand.w), 0, $0.w / topBand.w, $0.h) } }
    public func hit(_ p: Vec2) -> Region {
        if let i = slots.firstIndex(where: { $0.contains(p) }) { return .slot(i) }
        for id in [RailID.top, .bottom, .left, .right] where rails[id]?.contains(p) == true { return .rail(id) }
        if let d = draw, d.contains(p) { return .draw }
        return .native
    }
}
