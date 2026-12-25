import Foundation
import PadCore
import os

/// Fixed size latency recorder. Written under the engine lock, never allocates.
public struct LatencyRing: Sendable {
    private var values = [Double](repeating: 0, count: 4096)
    private var next = 0
    public private(set) var total = 0
    public private(set) var worst = 0.0
    public init() {}
    public mutating func add(_ seconds: Double) {
        values[next] = seconds; next = (next + 1) & 4095; total += 1; worst = max(worst, seconds)
    }
    public func percentile(_ p: Double) -> Double {
        let n = min(total, 4096); guard n > 0 else { return 0 }
        let s = values.prefix(n).sorted()
        return s[min(n - 1, Int((Double(n) * p).rounded(.up)) - 1 < 0 ? 0 : Int((Double(n) * p).rounded(.up)) - 1)]
    }
}

public enum Clock {
    private static let scale: Double = { var i = mach_timebase_info(); mach_timebase_info(&i); return Double(i.numer) / Double(i.denom) / 1e9 }()
    /// Seconds since boot, the same base as system event and touch timestamps.
    public static var now: Double { Double(mach_absolute_time()) * scale }
}

/// Serializes every input into the reducer and hands effects, in order, to one queue.
/// Callers on the event tap and touch threads hold the lock for microseconds and never wait on
/// the main actor, recognition, disk or system services.
public final class InputEngine: @unchecked Sendable {
    public struct Counters: Sendable {
        public var frames = 0, pointerEvents = 0, suppressed = 0, cancellations = 0
        /// Times the queue was full. Each one cancelled the hold and discarded what was waiting.
        public var overloads = 0, discarded = 0
        public var lastCancel: CancelReason?
        public init() {}
    }
    private struct State {
        var reducer: EngineReducer
        var scratch: [EngineEffect] = []
        var mailbox: [EngineEffect] = []
        var draining = false
        var counters = Counters()
    }
    private let lock = NSLock()
    private var state: State
    private let now: @Sendable () -> Double, watchdog: Bool
    public let effectQueue = DispatchQueue(label: "glide.effects", qos: .userInteractive)
    /// Called on `effectQueue`, never concurrently.
    public var onEffect: (@Sendable (EngineEffect) -> Void)?
    private var ticker: DispatchSourceTimer?
    /// Asked a few times a second while the key is held. False means its release was missed.
    public var stillHeld: (@Sendable () -> Bool)?
    public var onLostRelease: (@Sendable () -> Void)?
    public static let pendingLimit = 512

    /// Starts disabled: everything passes until capture is turned on.
    public init(layout: ResolvedLayout, watchdog: Bool = true, now: @escaping @Sendable () -> Double = { Clock.now }) {
        state = State(reducer: EngineReducer(layout: layout)); self.now = now; self.watchdog = watchdog
        handle(.setEnabled(false))
    }
    private func locked<T>(_ f: (inout State) -> T) -> T { lock.lock(); defer { lock.unlock() }; return f(&state) }

    @discardableResult
    public func handle(_ input: EngineInput) -> PointerDecision {
        let (decision, drain) = locked { s -> (PointerDecision, Bool) in
            var out = s.scratch
            s.scratch = []
            out.removeAll(keepingCapacity: true)
            // Releases and cancellations always reach the state machine, however full the queue is.
            var decision = s.reducer.handle(input, &out)
            switch input {
            case .frame: s.counters.frames += 1
            case .pointer: s.counters.pointerEvents += 1
            case .cancel(let why): s.counters.lastCancel = why      // recorded even when nothing was owned
            default: break
            }
            if s.mailbox.count + out.count > Self.pendingLimit {
                // Too far behind to act safely. Drop the hold, raise the generation so work already handed out is
                // stale, and discard what is waiting instead of losing single commands. The event goes to macOS.
                s.counters.overloads += 1; s.counters.lastCancel = .overload; s.counters.discarded += s.mailbox.count + out.count
                s.mailbox.removeAll(keepingCapacity: true); out.removeAll(keepingCapacity: true)
                s.reducer.handle(.cancel(.overload), &out)
                out.removeAll { if case .disarmed = $0 { true } else { false } }
                out.append(.disarmed)       // its earlier copy may have been among the discarded
                decision = .pass
            }
            for e in out { if case .cancelled(let r) = e { s.counters.cancellations += 1; s.counters.lastCancel = r } }
            if case .pointer = input, decision == .suppress { s.counters.suppressed += 1 }
            // Only the newest position in the top row is worth showing. Everything else is kept, in order.
            if out.count == 1, case .preview = out[0], let last = s.mailbox.last, case .preview = last { s.mailbox[s.mailbox.count - 1] = out[0] }
            else { s.mailbox.append(contentsOf: out) }
            s.scratch = out
            let start = !s.mailbox.isEmpty && !s.draining
            if start { s.draining = true }
            return (decision, start)
        }
        if drain { effectQueue.async { [weak self] in self?.drain() } }
        return decision
    }

    private func drain() {
        while let e = locked({ s -> EngineEffect? in
            if s.mailbox.isEmpty { s.draining = false; return nil }
            return s.mailbox.removeFirst()
        }) {
            switch e { case .armed, .freeBegan: startTicker(); case .disarmed, .freeEnded: if !isListening { stopTicker() }; default: break }
            onEffect?(e)
        }
    }

    // The watchdog only runs while the chord is held, so there is no idle polling.
    private func startTicker() {
        guard watchdog, ticker == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: effectQueue)
        t.schedule(deadline: .now() + 0.1, repeating: 0.1, leeway: .milliseconds(30))
        t.setEventHandler { [weak self] in guard let self else { return }; self.tick() }
        t.resume(); ticker = t
    }
    func tick() {
        let t = now(); handle(.tick(time: t))
        if isKeyHeld, stillHeld?() == false { handle(.chord(false, time: t)); onLostRelease?() }
    }
    private func stopTicker() { ticker?.cancel(); ticker = nil }
    deinit { ticker?.cancel() }

    public func isCurrent(_ t: Ticket) -> Bool { locked { $0.reducer.isCurrent(t) } }
    public var counters: Counters { locked { $0.counters } }
    public var pending: Int { locked { $0.mailbox.count } }
    public var phase: EngineReducer.Phase { locked { $0.reducer.phase } }
    /// The key is held or an edge is being used without it, so every frame matters.
    public var isListening: Bool { locked { $0.reducer.chordHeld || $0.reducer.isFree } }
    public var isKeyHeld: Bool { locked { $0.reducer.chordHeld } }
    public var isEnabled: Bool { locked { $0.reducer.enabled } }
    public var ownsAnything: Bool { locked { $0.reducer.ownsContact || $0.reducer.ownsSyntheticButton } }
}
