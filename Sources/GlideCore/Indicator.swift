import Foundation
import PadCore

/// What the indicator does and where things go, without any window. The window code only follows this.
public enum IndicatorMode: Sendable { case compact, hidden }

/// Decides what a new piece of feedback does. Every decision ends the timers of the one before.
public struct IndicatorState: Sendable {
    public enum Step: Equatable, Sendable { case show, keep, hide }
    public private(set) var visible = false, showing = Feedback.none, token = 0
    public init() {}

    /// `after` is when to call `due` with the current token, if at all.
    public mutating func handle(_ f: Feedback, _ mode: IndicatorMode) -> (step: Step, after: Double?) {
        token &+= 1
        var notice = false; if case .notice = showing, visible { notice = true }
        // A failure stays readable for a moment even though the key was released. Everything else goes at once.
        if f == .none { return notice ? (.keep, 1.8) : gone() }
        if mode == .hidden { return gone() }
        if f == .settled { return visible ? (.keep, notice ? 1.8 : 0.7) : (.keep, nil) }
        if f == .armed {
            guard visible else { return (.keep, nil) }
            if notice { return (.keep, 1.8) }
            // Nothing was chosen, so a highlighted button must not linger as if it had been.
            if case .buttons(_, _, done: false) = showing { return gone() }
            return (.keep, 0.7)
        }
        showing = f; visible = true
        if case .notice = f { return (.show, 2.4) }
        return (.show, f.isFinal ? 0.9 : nil)
    }
    /// A timer fired. False when something newer has happened since.
    public mutating func due(_ t: Int) -> Bool { guard t == token, visible else { return false }; _ = gone(); return true }
    private mutating func gone() -> (step: Step, after: Double?) { visible = false; showing = .none; return (.hide, nil) }
}
extension Feedback {
    public var isFinal: Bool { switch self { case .buttons(_, _, let d): d; case .stroke(_, _, let m): m != .plain; case .did, .muted: true; default: false } }
}

/// The top row strip, in points. It uses the pad's own slots, so what is lit is what is chosen.
public struct RowStrip: Equatable, Sendable {
    public static let width = 360.0, inset = 10.0, track = 42.0, captionLine = 17.0, rail = 3.0, tick = 8.0, minimumCell = 44.0
    public static func height(lines: Int) -> Double { inset + track + 4 + captionLine * Double(lines) + 5 + rail + 11 }
    public var viewport: Double { Self.width - 2 * Self.inset }
    /// Left edge and width of every button in the strip, which can be wider than what is visible.
    public let cells: [UnitRect], content: Double
    public let slots: [UnitRect]
    public init(slots: [UnitRect]) {
        self.slots = slots; let v = Self.width - 2 * Self.inset, least = slots.reduce(1.0) { Swift.min($0, $1.w) }
        let c = max(v, least > 0 ? Self.minimumCell / least : v); content = c
        cells = slots.map { UnitRect($0.x * c, 0, $0.w * c, Self.track) }
    }
    /// How far the strip is scrolled for a finger at `x`. Follows the finger, stops at the ends, and always keeps the lit button whole.
    public func offset(selected: Int?, x: Double?) -> Double {
        let most = max(0, content - viewport); guard most > 0 else { return 0 }
        var o = min(max(x ?? 0, 0), 1) * most
        if let i = selected, cells.indices.contains(i) { let c = cells[i]; if x == nil { o = c.x + c.w / 2 - viewport / 2 }; o = min(max(o, c.x + c.w - viewport), c.x) }
        return min(max(o, 0), most)
    }
    /// Left edge of the small position mark within the visible width.
    public func tickX(_ x: Double) -> Double { min(max(x, 0), 1) * (viewport - Self.tick) }
}

public enum IndicatorSizes {
    public static func base(_ f: Feedback, lines: Int) -> (w: Double, h: Double) {
        if case .notice = f { return (300, 56) }
        switch f { case .buttons: return (RowStrip.width, RowStrip.height(lines: lines)); case .stroke: return (200, 150); default: return (Capsule.width, Capsule.height) }
    }
    /// The parts of the capsule. Measured on the reference and rounded to whole points. The bar starts and ends at the same place for every slider, and the text has its own column.
    public enum Capsule { public static let width = 264.0, height = 50.0, icon = 24.0, iconInset = 16.0, gap = 10.0, bar = 8.0, trailing = 20.0
        /// Percentages need one width, times need what their length calls for.
        public static func column(_ widest: String) -> Double { max(44, Double(widest.count) * 8.6 + 2) }
        public static func track(_ column: Double) -> Double { width - iconInset - icon - gap - gap - column - trailing }
    }
    /// One or two caption lines for a whole layout, so the strip never changes height while the finger moves.
    public static func lines(widest: Double) -> Int { widest > RowStrip.width - 2 * RowStrip.inset - 4 ? 2 : 1 }

    public enum Place: Sendable { case bottom, center, top }
    /// Lower left corner of the panel. `visible` already leaves out the Dock, menu bar and notch. The y axis points up.
    public static func place(_ w: Double, _ h: Double, at place: Place, mouse: Vec2, visible v: UnitRect, pixels: Double) -> Vec2 {
        var x = v.x + v.w / 2 - w / 2, y = v.y + 48
        switch place {
        case .center: y = v.y + v.h / 2 - h / 2
        case .top: y = v.y + v.h - h - 24
        case .bottom: break
        }
        if mouse.x >= x - 16, mouse.x <= x + w + 16, mouse.y >= y - 16, mouse.y <= y + h + 16 { y = place == .top ? mouse.y - h - 32 : mouse.y + 32 }
        x = min(max(x, v.x + 8), max(v.x + 8, v.x + v.w - w - 8)); y = min(max(y, v.y + 8), max(v.y + 8, v.y + v.h - h - 8))
        let p = pixels.isFinite && pixels > 0 ? pixels : 1
        return Vec2((x * p).rounded() / p, (y * p).rounded() / p)
    }
}

/// Which of the two families a slider's color belongs to: light is warm, sound and media are cool.
public enum IndicatorTone: Sendable { case warm, cool, plain
    public init(symbol: String) { switch SliderKind.allCases.first(where: { $0.symbol == symbol }) { case .brightness, .keyboardLight: self = .warm; case .volume, .seek, .skipVideo, .mediaStrip: self = .cool; default: self = .plain } }
}

/// A level as shown. Zero is an empty bar, and a level that can't be read says so.
public enum LevelReadout {
    public static func fill(_ v: Double) -> Double { v.isFinite ? min(max(v, 0), 1) : 0 }
    public static func text(_ v: Double) -> String { v.isFinite ? "\(Int((fill(v) * 100).rounded()))%" : "–" }
}
