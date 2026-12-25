import Foundation
import PadCore

/// A player's own position and length, in seconds.
public struct VideoClock: Equatable, Sendable {
    public var position: Double, duration: Double
    public init?(_ p: Double, _ d: Double) { guard p.isFinite, d.isFinite, d >= 1, d < 360_000, p >= 0 else { return nil }; position = min(p, d); duration = d }
}

/// What has the keyboard in the app a video key would go to.
public enum VideoFocus: Equatable, Sendable {
    /// A known video player. `clock` only when it was asked for and the player publishes it. `step` is seconds per key, where that is known.
    case player(VideoClock?, step: Double?)
    case text, elsewhere, unknown
}

/// Decides from the focused control and what contains it whether a video has the keyboard. Known players only, by their
/// exact page names, so a page that merely mentions a player isn't one.
public enum VideoFocusRule {
    public struct Step: Equatable, Sendable { public var role: String, names: [String]; public init(role: String, names: [String]) { self.role = role; self.names = names } }
    public static let depth = 14, position = "ytp-progress-bar"
    static let players: Set<String> = ["html5-video-player", "movie_player", "html5-main-video", "video-js", "jwplayer", "plyr", "shaka-video-container", "bitmovinplayer-container", "mejs-container", "flowplayer", "watch-video"]
    static let youTube: Set<String> = ["html5-video-player", "movie_player", "html5-main-video"]
    static let typing: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox"]
    /// Controls that keep the arrow keys for themselves, even inside a player.
    static let greedy: Set<String> = ["AXSlider", "AXMenu", "AXMenuItem", "AXMenuItemRadio", "AXMenuItemCheckbox", "AXPopUpButton", "AXRadioButton", "AXTabGroup", "AXList"]
    public static func isPlayer(_ s: Step) -> Bool { s.names.contains { players.contains($0) } }
    /// `chain[0]` has the keyboard. The rest are its containers, outward.
    public static func judge(_ chain: [Step]) -> VideoFocus {
        guard let first = chain.first, !first.role.isEmpty else { return .unknown }
        if typing.contains(first.role) { return .text }
        if greedy.contains(first.role), !first.names.contains(position) { return .elsewhere }
        guard let p = chain.first(where: isPlayer) else { return .elsewhere }
        return .player(nil, step: p.names.contains { youTube.contains($0) } ? 5 : nil)
    }
}

/// A key a YouTube player understands: a tenth of the video, or a jump of five or ten seconds.
public enum SeekKey: Equatable, Sendable { case tenth(Int), five(Bool), ten(Bool)
    public var stroke: KeyStroke { switch self { case .tenth(let n): KeyStroke("\(n)"); case .five(let on): KeyStroke(on ? "right" : "left"); case .ten(let on): KeyStroke(on ? "l" : "j") } }
    func moved(_ p: Double, _ d: Double) -> Double { switch self { case .tenth(let n): d * Double(n) / 10; case .five(let on): min(max(p + (on ? 5 : -5), 0), d); case .ten(let on): min(max(p + (on ? 10 : -10), 0), d) } }
}

/// Spreads a track or video over the edge. The finger moves `target`, which is what is shown. The player is brought there
/// with as few keys as possible, and its own answers correct where Glide believes it is.
public struct SeekSpan: Equatable, Sendable {
    /// The share of the pad's width that covers everything, so the end is reached a little before the finger runs out of
    /// pad. Without the key a slide has to be surer before it counts, so it needs less.
    public static let width = 0.90, freeWidth = 0.80
    public private(set) var duration: Double, target: Double, believed: Double
    /// Nothing asked of the player is still unanswered.
    public private(set) var confirmed = true
    private var heardLast: Double, asked: Double
    public init(_ c: VideoClock) { duration = c.duration; target = c.position; believed = c.position; heardLast = c.position; asked = c.position }
    /// The finger moved on since the player was last told. While it rests the video simply plays, and is never pulled back.
    public var wants: Bool { let d = target - asked; return d >= 1 || d <= -1 }
    /// Stops one second before the end. Going past it would start the next video.
    public var last: Double { max(0, duration - 1) }
    public var shown: VideoClock { VideoClock(target, duration)! }

    /// `share` is how much of the width the finger moved, after sensitivity. Overshoot isn't remembered, so turning back works at once.
    public mutating func move(_ share: Double, free: Bool) {
        guard share.isFinite else { return }
        target = min(max(target + share / (free ? Self.freeWidth : Self.width) * duration, 0), last)
    }
    /// Another length means another video or an advertisement. Then nothing may be sent for the old one.
    public mutating func heard(_ c: VideoClock) -> Bool {
        let a = c.duration - duration; guard a <= 1, a >= -1 else { return false }
        let moved = c.position != heardLast; heardLast = c.position
        if confirmed || moved { believed = c.position; confirmed = true }
        return true
    }
    /// The shortest way to the target. Empty when it is as close as five second steps allow.
    public var plan: [SeekKey] {
        var best: [SeekKey] = [], cost = Int.max, error = Double.infinity
        let here = target - believed; if here < 2.5 && here > -2.5 { return [] }
        for n in -1..<10 {
            var keys: [SeekKey] = n < 0 ? [] : [.tenth(n)]; let base = n < 0 ? believed : duration * Double(n) / 10
            let gap = target - base, on = gap > 0; var fives = Int(((on ? gap : -gap) / 5).rounded())
            while on, fives > 0, base + Double(fives) * 5 > last { fives -= 1 }
            for _ in 0..<(fives / 2) { keys.append(.ten(on)) }; if fives % 2 == 1 { keys.append(.five(on)) }
            let miss = target - base - (on ? 5 : -5) * Double(fives), e = miss < 0 ? -miss : miss
            if keys.count < cost || keys.count == cost && e < error { best = keys; cost = keys.count; error = e }
        }
        return best
    }
    public mutating func told() { asked = target }
    public mutating func sent(_ k: SeekKey) { believed = k.moved(believed, duration); confirmed = false }
    /// Where the player is after everything was sent. What is shown from then on.
    public mutating func land() { target = min(believed, duration); asked = target }
    public mutating func settle(_ c: VideoClock) { duration = c.duration; target = c.position; believed = c.position; heardLast = c.position; asked = c.position; confirmed = true }
}

public enum TimeText {
    /// 0:56, 10:00, 1:02:03. The length decides how many places there are, so the column never moves.
    public static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "–" }
        let s = Int(seconds), h = s / 3600, m = s / 60 % 60, r = s % 60, two = { (n: Int) in (n < 10 ? "0" : "") + "\(n)" }
        return h > 0 ? "\(h):\(two(m)):\(two(r))" : "\(m):\(two(r))"
    }
    /// The widest text this length can need, for reserving space.
    public static func widest(_ duration: Double) -> String { duration >= 36_000 ? "00:00:00" : duration >= 3600 ? "0:00:00" : duration >= 600 ? "00:00" : "0:00" }
    /// What was asked for, when the player doesn't publish its time.
    public static func asked(_ steps: Int, step: Double?) -> String {
        let sign = steps < 0 ? "−" : "+", n = steps < 0 ? -steps : steps
        if let step { return "\(sign)\(Int(step) * n) s" }
        return "\(sign)\(n) \(n == 1 ? "step" : "steps")"
    }
}
