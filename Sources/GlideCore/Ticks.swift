import Foundation

/// How much touch feedback a slide gives. macOS has no strength setting, so the levels differ in how often and how many
/// taps are played, and in which of Apple's patterns is used.
public enum HapticLevel: String, CaseIterable, Sendable { case off, light, medium, strong
    public var title: String { rawValue.capitalized }
    public var next: HapticLevel { switch self { case .off: .light; case .light: .medium; case .medium: .strong; case .strong: .off } }
    /// Said as it is, without promising a strength.
    public var effect: String {
        switch self {
        case .off: "The trackpad stays still."
        case .light: "One tap every eighth of the way, on each new button and at the ends."
        case .medium: "One tap every sixteenth of the way, on each new button and at the ends."
        case .strong: "Two quick taps every sixteenth of the way, on each new button and at the ends."
        }
    }
    var marks: Double { self == .light ? 8 : 16 }
    /// Never closer together than this, however fast the finger is.
    var spacing: Double { self == .strong ? 0.12 : 0.06 }
}
public enum Tick: Equatable, Sendable { case step, cell, end }

/// Where ticks go. The live one is in MacActions. Checks and Practice have none.
public protocol TickOutput: AnyObject, Sendable {
    func play(_ t: Tick, _ l: HapticLevel)
    /// Drops anything that hasn't been felt yet.
    func cancel()
}

/// Decides when something deserves a tick. It only answers for the one gesture that is active, and never owes one later.
public struct TickPlanner: Sendable {
    public var level = HapticLevel.off
    private var generation: UInt64?, lastTime = -1.0, lastStep: Int?, cell: Int?, ended = false
    public init(_ l: HapticLevel = .off) { level = l }

    public mutating func begin(_ g: UInt64) { if g != generation { generation = g; lastStep = nil; cell = nil; ended = false } }
    /// `value` is what the slide just reached, 0 to 1.
    public mutating func reached(_ value: Double, atLimit: Bool, generation g: UInt64, time: Double) -> Tick? {
        guard level != .off, g == generation, value.isFinite else { return nil }
        if atLimit { if ended { return nil }; guard ready(time) else { return nil }; ended = true; return .end }
        ended = false
        let step = Int((value * level.marks).rounded()); defer { lastStep = step }
        guard let old = lastStep, old != step, ready(time) else { return nil }
        return .step
    }
    /// A step without a level behind it, such as one skip in a video.
    public mutating func stepped(generation g: UInt64, time: Double) -> Tick? { level != .off && g == generation && ready(time) ? .step : nil }
    /// Another button of the top row. The first one touched is silent.
    public mutating func entered(_ i: Int, time: Double) -> Tick? {
        guard level != .off, generation != nil else { return nil }
        defer { cell = i }
        guard let old = cell, old != i, ready(time) else { return nil }
        return .cell
    }
    private mutating func ready(_ t: Double) -> Bool { guard t.isFinite, lastTime < 0 || t - lastTime >= level.spacing else { return false }; lastTime = t; return true }
    /// Every way a gesture can stop. Nothing is owed afterwards.
    public mutating func stop() { generation = nil; lastStep = nil; cell = nil; ended = false }
}
