import Foundation

/// A stroke reduced to 64 evenly spaced points, centred and uniformly scaled, with the
/// descriptors used for cheap rejection. Direction and orientation are preserved.
public struct StrokeForm: Sendable {
    public static let count = 64
    public let points: [Vec2]
    /// Path length divided by the longer side. A line is 1, a circle about 3.1.
    public let winding: Double
    /// Gap between the ends relative to the longer side.
    public let gap: Double
    /// Sharpest turn in degrees over a short window. Separates circles from polygons.
    public let sharpest: Double
    /// Total turning above what a round stroke needs, in degrees. A circle is near 0, a square near 700.
    public let cornering: Double
    public var isClosed: Bool { gap < 0.22 && winding > 2 }

    public enum Defect: String, Error, Sendable {
        case empty = "Nothing was drawn.", tooSmall = "That was too small. Use more of the pad.", tooFew = "That was too quick to read. Draw a little slower."
    }

    public static func make(_ raw: [Vec2], aspect: Double, minimumSize: Double = 0.07) -> Result<StrokeForm, Defect> {
        var pts: [Vec2] = []
        pts.reserveCapacity(raw.count)
        let a = aspect.isFinite && aspect > 0 ? aspect : 1
        for p in raw where p.isFinite {
            let q = Vec2(p.x, p.y / a)
            if let l = pts.last, (q - l).length < 1e-6 { continue }
            pts.append(q)
        }
        guard !pts.isEmpty else { return .failure(.empty) }
        let size = extent(pts)
        guard size >= minimumSize else { return .failure(.tooSmall) }
        guard pts.count >= 5 else { return .failure(.tooFew) }
        return .success(StrokeForm(cleaned: pts))
    }
    /// Stored exemplars are already normalized.
    public init?(exemplar: [Vec2]) {
        guard exemplar.count >= 2, exemplar.allSatisfy(\.isFinite), Self.extent(exemplar) > 1e-6 else { return nil }
        self.init(cleaned: exemplar)
    }
    private init(cleaned: [Vec2]) {
        let r = Self.resample(cleaned, Self.count)
        let size = Self.extent(r)
        var length = 0.0
        for i in 1..<r.count { length += (r[i] - r[i - 1]).length }
        let cx = r.reduce(0) { $0 + $1.x } / Double(r.count), cy = r.reduce(0) { $0 + $1.y } / Double(r.count)
        points = r.map { Vec2(($0.x - cx) / size, ($0.y - cy) / size) }
        winding = length / size
        gap = (r[0] - r[r.count - 1]).length / size
        var sharp = 0.0, corner = 0.0
        let k = 4
        for i in k..<(r.count - k) {
            let u = r[i] - r[i - k], v = r[i + k] - r[i]
            guard u.length > 1e-9, v.length > 1e-9 else { continue }
            let t = abs(atan2(u.x * v.y - u.y * v.x, u.x * v.x + u.y * v.y)) * 180 / .pi
            sharp = max(sharp, t)
            corner += max(0, t - 38)
        }
        sharpest = sharp
        cornering = corner
    }
    public static func extent(_ p: [Vec2]) -> Double {
        var x0 = Double.infinity, x1 = -x0, y0 = x0, y1 = -x0
        for q in p { x0 = min(x0, q.x); x1 = max(x1, q.x); y0 = min(y0, q.y); y1 = max(y1, q.y) }
        return max(x1 - x0, y1 - y0)
    }
    static func resample(_ p: [Vec2], _ n: Int) -> [Vec2] {
        var total = 0.0
        for i in 1..<p.count { total += (p[i] - p[i - 1]).length }
        guard total > 0 else { return Array(repeating: p[0], count: n) }
        let step = total / Double(n - 1)
        var out = [p[0]]; out.reserveCapacity(n)
        var travelled = 0.0
        for i in 1..<p.count {
            let seg = (p[i] - p[i - 1]).length
            while seg > 0, out.count < n - 1, travelled + seg >= Double(out.count) * step {
                let t = (Double(out.count) * step - travelled) / seg
                out.append(Vec2(p[i - 1].x + (p[i].x - p[i - 1].x) * t, p[i - 1].y + (p[i].y - p[i - 1].y) * t))
            }
            travelled += seg
        }
        while out.count < n { out.append(p[p.count - 1]) }
        return out
    }

    /// 1 is identical, 0 is unrelated.
    public func similarity(_ o: StrokeForm) -> Double {
        // Partial and scribbled strokes differ in length long before they differ in average position.
        let ratio = abs(log(winding / o.winding))
        guard ratio < 0.36 else { return 0 }
        guard abs(sharpest - o.sharpest) < 62 else { return 0 }
        if isClosed && o.isClosed && abs(cornering - o.cornering) > 190 { return 0 }
        var best = Self.aligned(points, o.points, shift: 0, reversed: false)
        if isClosed && o.isClosed {
            for s in stride(from: 0, to: Self.count, by: 2) {
                best = min(best, Self.aligned(points, o.points, shift: s, reversed: false), Self.aligned(points, o.points, shift: s, reversed: true))
            }
        } else if isClosed != o.isClosed && abs(gap - o.gap) > 0.3 { return 0 }
        return max(0, 1 - best / 0.6 - ratio * 0.12)
    }
    /// Mean point distance after the best rotation within ±15°. Larger rotations would merge directions.
    private static func aligned(_ a: [Vec2], _ b: [Vec2], shift: Int, reversed: Bool) -> Double {
        let n = a.count
        var dot = 0.0, cross = 0.0
        @inline(__always) func at(_ i: Int) -> Vec2 { b[reversed ? (n - 1 - i + shift) % n : (i + shift) % n] }
        for i in 0..<n { let p = a[i], q = at(i); dot += p.x * q.x + p.y * q.y; cross += p.x * q.y - p.y * q.x }
        let t = min(max(atan2(cross, dot), -.pi / 12), .pi / 12), c = cos(t), s = sin(t)
        var sum = 0.0
        for i in 0..<n {
            let p = a[i], q = at(i)
            let dx = p.x * c - p.y * s - q.x, dy = p.x * s + p.y * c - q.y
            sum += (dx * dx + dy * dy).squareRoot()
        }
        return sum / Double(n)
    }
}

public struct Recognizer: Sendable {
    public static let minimumScore = 0.84, minimumMargin = 0.05
    public static let consistencyScore = 0.80, conflictScore = 0.82
    struct Entry: Sendable { let id: UUID, name: String, forms: [StrokeForm] }
    let entries: [Entry]
    public init(shapes: [PadShape]) {
        entries = shapes.map { Entry(id: $0.id, name: $0.name, forms: $0.samples.compactMap(StrokeForm.init(exemplar:))) }.filter { !$0.forms.isEmpty }
    }
    public enum Outcome: Equatable, Sendable {
        case match(UUID, score: Double)
        case rejected(String, nearest: UUID?, score: Double)
    }
    public func recognize(_ raw: [Vec2], aspect: Double) -> Outcome {
        switch StrokeForm.make(raw, aspect: aspect) {
        case .failure(let d): return .rejected(d.rawValue, nearest: nil, score: 0)
        case .success(let f): return recognize(f)
        }
    }
    public func recognize(_ f: StrokeForm) -> Outcome {
        let ranked = rank(f)
        guard let best = ranked.first else { return .rejected("No shapes are taught in this layout.", nearest: nil, score: 0) }
        guard best.score >= Self.minimumScore else {
            return .rejected(best.score > 0.6 ? "Closest was “\(best.name)”, but not close enough." : "No shape matched.", nearest: best.score > 0.6 ? best.id : nil, score: best.score)
        }
        if ranked.count > 1, best.score - ranked[1].score < Self.minimumMargin {
            return .rejected("Could be “\(best.name)” or “\(ranked[1].name)”.", nearest: best.id, score: best.score)
        }
        return .match(best.id, score: best.score)
    }
    func rank(_ f: StrokeForm) -> [(id: UUID, name: String, score: Double)] {
        entries.map { e in (e.id, e.name, e.forms.map { f.similarity($0) }.max() ?? 0) }.sorted { $0.2 > $1.2 }
    }
    /// The most similar other shape if it is close enough to be confused.
    public func conflict(for forms: [StrokeForm], excluding id: UUID? = nil) -> (name: String, score: Double)? {
        forms.flatMap { rank($0) }.filter { $0.id != id && $0.score >= Self.conflictScore }.max { $0.score < $1.score }.map { ($0.name, $0.score) }
    }
}

/// Collects samples for one shape. Never runs actions.
public struct ShapeTrainer: Sendable {
    public private(set) var forms: [StrokeForm] = []
    public init(existing: [[Vec2]] = []) { forms = existing.compactMap(StrokeForm.init(exemplar:)) }
    public static let required = 3, maximum = 8
    public var isComplete: Bool { forms.count >= Self.required }
    public var samples: [[Vec2]] { forms.map(\.points) }
    /// Returns a reason when the sample was refused.
    public mutating func add(_ raw: [Vec2], aspect: Double) -> String? {
        guard forms.count < Self.maximum else { return "\(Self.maximum) examples is the most a shape can have." }
        switch StrokeForm.make(raw, aspect: aspect) {
        case .failure(let d): return d.rawValue
        case .success(let f):
            if let best = forms.map({ f.similarity($0) }).max(), best < Recognizer.consistencyScore {
                return "That looked different from sample 1. Draw it the same way, or clear to start again."
            }
            forms.append(f); return nil
        }
    }
    public mutating func removeLast() { _ = forms.popLast() }
    public mutating func clear() { forms = [] }
}

/// Editable example shapes, produced from their geometric definitions.
public enum ShapeLibrary {
    public static func path(_ corners: [(Double, Double)], perSegment n: Int = 24) -> [Vec2] {
        var out: [Vec2] = []
        for i in 1..<corners.count {
            let a = corners[i - 1], b = corners[i]
            for k in 0..<n { let t = Double(k) / Double(n); out.append(Vec2(a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t)) }
        }
        out.append(Vec2(corners.last!.0, corners.last!.1))
        return out
    }
    public static func circle(start: Double = -.pi / 2, sweep: Double = 2 * .pi, rx: Double = 0.5, ry: Double = 0.5) -> [Vec2] {
        (0...72).map { let t = start + sweep * Double($0) / 72; return Vec2(0.5 + rx * cos(t), 0.5 + ry * sin(t)) }
    }
    static func normalized(_ p: [Vec2]) -> [Vec2] { StrokeForm(exemplar: p)?.points ?? [] }
    public static var circleSamples: [[Vec2]] { [circle(), circle(rx: 0.5, ry: 0.43), circle(rx: 0.43, ry: 0.5)].map(normalized) }
    public static var checkSamples: [[Vec2]] {
        [path([(0, 0.55), (0.35, 0.95), (1, 0)]), path([(0, 0.6), (0.3, 0.9), (0.9, 0)]), path([(0, 0.45), (0.38, 0.8), (1, 0)])].map(normalized)
    }
    public static var zSamples: [[Vec2]] {
        [path([(0, 0), (1, 0), (0, 1), (1, 1)]), path([(0, 0), (0.85, 0.03), (0, 1), (0.9, 1)]), path([(0, 0.05), (1, 0), (0.05, 0.75), (1, 0.78)])].map(normalized)
    }
    public static func swipeSamples(dx: Double, dy: Double) -> [[Vec2]] {
        [0, 0.08, -0.08].map { b in normalized(path([(0, 0), (dx - dy * b, dy + dx * b)])) }
    }
    public static var upSamples: [[Vec2]] { swipeSamples(dx: 0, dy: -1) }
    public static var downSamples: [[Vec2]] { swipeSamples(dx: 0, dy: 1) }
    public static var leftSamples: [[Vec2]] { swipeSamples(dx: -1, dy: 0) }
    public static var rightSamples: [[Vec2]] { swipeSamples(dx: 1, dy: 0) }
    public static var caretSamples: [[Vec2]] { [path([(0, 0.8), (0.5, 0), (1, 0.8)]), path([(0, 0.9), (0.45, 0), (0.9, 0.9)]), path([(0, 0.7), (0.52, 0), (1, 0.66)])].map(normalized) }
    public static var lSamples: [[Vec2]] { [path([(0, 0), (0, 1), (0.7, 1)]), path([(0, 0), (0.03, 0.9), (0.75, 0.92)]), path([(0.02, 0), (0, 1), (0.6, 0.97)])].map(normalized) }

    public static func starterShapes() -> [PadShape] {
        [PadShape("Circle", .init("missionControl"), samples: circleSamples),
         PadShape("Check mark", .init("openApp", .init(bundleID: "com.apple.Notes", name: "Notes")), samples: checkSamples),
         PadShape("Z", .init("undo"), samples: zSamples),
         PadShape("Swipe up", .init("newTab"), samples: upSamples)]
    }
}
