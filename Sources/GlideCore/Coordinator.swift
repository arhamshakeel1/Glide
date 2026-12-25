import Foundation
import MacInput
import PadCore
import os

public enum FeedbackMark: Equatable, Sendable { case plain, good, bad }
/// What the indicator shows. One value, replaced as a whole.
public enum Feedback: Equatable, Sendable {
    case none
    case armed
    /// A slide without the key is over. What it showed stays for a moment.
    case settled
    case level(symbol: String, title: String, value: Double, atLimit: Bool)
    case direction(symbol: String, title: String, up: Bool, detail: String?)
    /// A real position in a track or video.
    case time(symbol: String, VideoClock)
    /// Skips asked for so far, where the player doesn't say where it is.
    case skip(steps: Int, step: Double?)
    case muted(Bool)
    /// The top row: the button under the finger, where the finger is, and whether it has been chosen.
    case buttons(Int?, at: Double?, done: Bool)
    case stroke([Vec2], label: String?, FeedbackMark)
    /// A tap that did something.
    case did(symbol: String, title: String)
    case notice(String)
}

/// Runs on the engine's effect queue. Turns effects into actions and feedback, and rechecks every
/// ticket immediately before anything leaves Glide.
public final class Coordinator: @unchecked Sendable {
    let engine: InputEngine, runner: ActionRunner
    private let clock: @Sendable () -> Double
    /// Slow actions must not pile up behind the owner.
    public static let actionLimit = 32
    private let waiting = OSAllocatedUnfairLock(initialState: 0)
    private let actions = DispatchQueue(label: "glide.actions", qos: .userInteractive)
    private let seeking = DispatchQueue(label: "glide.seek", qos: .userInitiated)
    private let slow = DispatchQueue(label: "glide.slow", qos: .userInitiated, attributes: .concurrent)

    public struct Options: Sendable { public var muted = false; fileprivate(set) var browserVideo = false, videoTime = false }
    private let options = OSAllocatedUnfairLock(initialState: Options())
    public func update(_ f: @Sendable (inout Options) -> Void) { options.withLock(f) }

    /// Changing it ends the current hold, so nothing started under the old choice is sent.
    public func setBrowserVideo(_ on: Bool) {
        guard options.withLock({ o -> Bool in let c = o.browserVideo != on; o.browserVideo = on; return c }) else { return }
        engine.handle(.cancel(.settingChanged))
    }

    /// Reading a video's time needs its own yes. Turning it off drops what is under way.
    public func setVideoTime(_ on: Bool) {
        guard options.withLock({ o -> Bool in let c = o.videoTime != on; o.videoTime = on; return c }) else { return }
        engine.handle(.cancel(.settingChanged))
    }

    /// Nil makes every tick impossible. Set once, before capture starts.
    public var ticks: TickOutput?
    private let planner = OSAllocatedUnfairLock(initialState: TickPlanner())
    public func setHaptics(_ l: HapticLevel) { planner.withLock { $0.level = l; $0.stop() }; ticks?.cancel() }
    private func tick(_ f: @Sendable (inout TickPlanner) -> Tick?) {
        guard let ticks else { return }
        let (t, l) = planner.withLock { (f(&$0), $0.level) }
        if let t { ticks.play(t, l) }
    }
    private func quiet() { planner.withLock { $0.stop() }; ticks?.cancel() }

    /// Main queue. Feedback is latest value only, so a burst never becomes a backlog.
    public var onFeedback: ((Feedback, ResolvedLayout?) -> Void)?
    public var onProblem: ((String) -> Void)?
    public var onHandled: ((String) -> Void)?
    private struct Pending { var value: Feedback?, layout: ResolvedLayout?, scheduled = false }
    private let pending = OSAllocatedUnfairLock(initialState: Pending())
    let dispatchLatency = OSAllocatedUnfairLock(initialState: LatencyRing()), hudLatency = OSAllocatedUnfairLock(initialState: LatencyRing())

    /// Steps wait here while an earlier one is being applied, and are merged.
    /// One per slide, so a late job can only ever touch its own. Read and changed under the `slide` lock.
    private final class Slide: @unchecked Sendable { var state: ActionRunner.Slide?, ticket: Ticket, steps = 0, delta = 0.0, scheduled = false, usable = true; init(_ t: Ticket) { ticket = t } }
    private let slide = OSAllocatedUnfairLock<Slide?>(initialState: nil)
    private var armedLayout: ResolvedLayout?
    private var touched: Region?, rowX: Double?

    public init(engine: InputEngine, runner: ActionRunner, now: @escaping @Sendable () -> Double = { Clock.now }) {
        self.engine = engine; self.runner = runner; clock = now
        runner.videoTime = { [weak self] in self?.options.withLock { $0.videoTime } ?? false }
        runner.browserVideo = { [weak self] in self?.options.withLock { $0.browserVideo } ?? false }
        engine.onEffect = { [weak self] in self?.handle($0) }
    }

    private func show(_ f: Feedback, _ l: ResolvedLayout? = nil, since: Double? = nil) {
        let schedule = pending.withLock { p -> Bool in p.value = f; if let l { p.layout = l }; let s = !p.scheduled; p.scheduled = true; return s }
        guard schedule else { return }
        DispatchQueue.main.async { [self] in
            let (v, l) = pending.withLock { p -> (Feedback?, ResolvedLayout?) in let r = (p.value, p.layout); p.value = nil; p.scheduled = false; return r }
            if let v { onFeedback?(v, l) }
            if let since { hudLatency.withLock { $0.add(clock() - since) } }
        }
    }

    private func handle(_ e: EngineEffect) {
        let o = options.withLock { $0 }
        switch e {
        case .armed(let l): armedLayout = l; show(.armed, l)
        case .disarmed: quiet(); touched = nil; show(.none)
        case .touched(let r): touched = r; rowX = nil; if !o.muted { planner.withLock { $0.stop(); $0.begin(0) } }
        case .preview(let i, let x):
            rowX = x; show(.buttons(i, at: x, done: false))
            if !o.muted { let now = clock(); tick { $0.entered(i, time: now) } }
        case .cancelled: quiet(); if touched != nil { show(.armed) }; touched = nil
        case .contactEnded: quiet(); touched = nil
        case .freeBegan: break
        case .freeEnded: quiet(); show(.settled)
        case .corner(let c, let t):
            guard let a = t.layout.layout.corners?[c] else { return }
            if a.id != "toggleMute" || o.muted { show(.did(symbol: ActionCatalog.spec(a.id)?.symbol ?? "questionmark", title: ActionCatalog.title(for: a)), t.layout, since: t.time) }      // muting shows what became of it instead
            perform(a, t, o)
        case .edgeTap(_, let t): perform(ActionBinding("toggleMute"), t, o)       // the sign in the corner says what became of it
        case .stripTap(_, let third, let t):
            let a = ActionBinding(["previousTrack", "playPause", "nextTrack"][min(max(third, 0), 2)])
            show(.did(symbol: ActionCatalog.spec(a.id)?.symbol ?? "playpause", title: ActionCatalog.title(for: a)), t.layout, since: t.time)
            perform(a, t, o)
        case .strokeChanged(let p): show(.stroke(p, label: nil, .plain), since: clock())
        case .button(let i, let t):
            let b = t.layout.layout.buttons[i].action
            show(.buttons(i, at: rowX, done: true), t.layout, since: t.time)
            perform(b, t, o)
        case .stroke(let p, let aspect, let t):
            switch t.layout.recognizer.recognize(p, aspect: aspect) {
            case .match(let id, _):
                guard let s = t.layout.layout.shapes.first(where: { $0.id == id }) else { return }
                show(.stroke(p, label: ActionCatalog.title(for: s.action), .good), t.layout, since: t.time)
                perform(s.action, t, o)
            case .rejected(let why, _, _): show(.stroke(p, label: why, .bad), t.layout, since: t.time)
            }
        case .slideBegan(let r, let t):
            guard !o.muted, let spec = t.layout.railSpecs[r] else { return }
            let mine = Slide(t); slide.withLock { $0 = mine }; planner.withLock { $0.begin(t.generation) }
            queue(spec.kind).async { [self] in
                guard engine.isCurrent(t) else { return }
                let (s, first) = runner.begin(spec.kind, rail: r, config: t.layout.layout[rail: r], target: t.target)
                slide.withLock { _ in mine.state = s; mine.usable = first.problem == nil && first != .stale }
                // The video was found this time, so an older reason no longer holds.
                if spec.kind == .skipVideo || spec.kind == .mediaStrip, first.problem == nil, first != .stale { DispatchQueue.main.async { [self] in onHandled?(spec.kind.title) } }
                switch first {
                case .unavailable(let p), .failed(let p): problem(p)
                case .level(let v): show(.level(symbol: spec.kind.symbol, title: spec.kind.title, value: v, atLimit: false), t.layout); tick { $0.reached(v, atLimit: false, generation: t.generation, time: t.time) }
                case .time(let c): show(.time(symbol: spec.kind.symbol, c), t.layout)
                default: break
                }
            }
        case .slide(let r, let steps, let delta, let t):
            guard !o.muted, let spec = t.layout.railSpecs[r] else { return }
            let mine = slide.withLock { s -> Slide? in
                guard let s else { return nil }
                s.steps += steps; s.delta += delta; s.ticket = t
                if s.scheduled { return nil }; s.scheduled = true; return s
            }
            if let mine { queue(spec.kind).async { [self] in apply(spec.kind, mine) } }
        case .slideEnded(let r, let t):
            // Every way a slide can stop comes through here. After a normal lift the last steps still count, so a quick
            // flick isn't cut short. After a cancellation their ticket is stale and they are dropped. Either way the
            // slide is then closed on its own queue, so a scroll is always ended properly.
            let ended = slide.withLock { s -> Slide? in let v = s; s = nil; return v }
            quiet()
            guard let ended, let kind = t.layout.railSpecs[r]?.kind else { return }
            queue(kind).async { [self] in
                apply(kind, ended, last: true)
                guard let s = slide.withLock({ _ in ended.state }) else { return }
                runner.end(s)
                guard s.span != nil, kind != .seek, engine.isCurrent(t) else { return }
                later?(Self.settleTime) { [weak self] in guard let self else { return }; self.queue(kind).async { self.confirm(kind, s, t) } }
            }
        }
    }
    static let settleTime = 0.3
    /// Runs something after a moment, in the app on the main queue. Without it nothing happens later.
    public var later: ((Double, @escaping @Sendable () -> Void) -> Void)?
    /// The player's own answer, once it has had time to move. Nothing newer may be on show by then.
    func confirm(_ kind: SliderKind, _ s: ActionRunner.Slide, _ t: Ticket) {
        guard slide.withLock({ $0 == nil }), engine.isCurrent(t), let c = runner.settled(s, valid: { [engine] in engine.isCurrent(t) }) else { return }
        show(.time(symbol: kind.symbol, c), t.layout)
    }
    private func queue(_ k: SliderKind) -> DispatchQueue { k == .seek ? seeking : actions }

    private func apply(_ kind: SliderKind, _ mine: Slide, last: Bool = false) {
        guard let (state, ticket, steps, delta) = slide.withLock({ _ -> (ActionRunner.Slide, Ticket, Int, Double)? in
            mine.scheduled = false
            guard mine.usable, let st = mine.state, mine.steps != 0 || mine.delta != 0 || last && st.span != nil else { return nil }
            let r = (st, mine.ticket, mine.steps, mine.delta); mine.steps = 0; mine.delta = 0; return r
        }) else { return }
        dispatchLatency.withLock { $0.add(clock() - ticket.time) }
        let r = state.span != nil ? runner.drag(state, share: delta * kind.stepTravel, free: ticket.free, last: last, now: clock()) { engine.isCurrent(ticket) } : runner.step(state, steps: steps, delta: delta) { engine.isCurrent(ticket) }
        switch r {
        case .stale: return
        case .level(let v):
            show(.level(symbol: kind.symbol, title: kind.title, value: v, atLimit: false), ticket.layout, since: ticket.time)
            tick { $0.reached(v, atLimit: v <= 0 || v >= 1, generation: ticket.generation, time: ticket.time) }
        case .time(let c):
            show(.time(symbol: kind.symbol, c), ticket.layout, since: ticket.time)
            tick { $0.reached(c.position / c.duration, atLimit: c.position <= 0 || c.position >= c.duration - 1, generation: ticket.generation, time: ticket.time) }
        case .limit(let v):
            tick { $0.reached(v ?? 1, atLimit: true, generation: ticket.generation, time: ticket.time) }
            if let v { show(.level(symbol: kind.symbol, title: kind.title, value: v, atLimit: true), ticket.layout) }
            else { show(.direction(symbol: kind.symbol, title: kind.title, up: steps > 0, detail: "End of list"), ticket.layout) }
            return
        case .done, .note:
            guard steps != 0 || kind == .scroll else { return }
            if kind != .scroll { tick { $0.stepped(generation: ticket.generation, time: ticket.time) } }
            if kind == .skipVideo || kind == .mediaStrip && !state.config.swipeTracks { show(.skip(steps: state.count, step: state.seconds), ticket.layout, since: ticket.time); return }
            var detail: String?; if case .note(let n) = r { detail = n }
            if kind == .mediaStrip { detail = state.count > 0 ? "Next track" : "Previous track" }
            if kind == .customPair { detail = (steps > 0 ? state.config.positive : state.config.negative).map(ActionCatalog.title(for:)) }
            show(.direction(symbol: kind.symbol, title: kind.title, up: steps == 0 ? delta > 0 : steps > 0, detail: detail), ticket.layout)
        case .unavailable(let p), .failed(let p): slide.withLock { _ in mine.usable = false }; problem(p); return
        }
    }

    private func perform(_ b: ActionBinding, _ t: Ticket, _ o: Options) {
        guard !o.muted else { return }
        guard waiting.withLock({ n -> Bool in if n >= Self.actionLimit { return false }; n += 1; return true }) else { engine.handle(.cancel(.overload)); return }
        let q = ["runShortcut", "openApp", "openFile", "openFolder", "openURL"].contains(b.id) ? slow : actions
        q.async { [self] in
            defer { waiting.withLock { $0 -= 1 } }
            dispatchLatency.withLock { $0.add(clock() - t.time) }
            // Work that could not start within a second is no longer what the user meant.
            let r = runner.run(b, target: t.target) { engine.isCurrent(t) && clock() - t.time < 1.0 + (b.id == "typeText" ? 10 : 0) }
            let title = ActionCatalog.title(for: b)
            if b.id == "toggleMute", r.succeeded, let m = runner.port.isMuted { show(.muted(m)) }
            if let p = r.problem { problem(p) } else if r.succeeded { DispatchQueue.main.async { [self] in onHandled?(title) } }
        }
    }
    /// A button in Glide's own panel. The owner asked directly, so no hold is needed.
    public func press(_ b: ActionBinding) {
        actions.async { [self] in
            // A level has no lift to end it, so it leaves by itself a moment later.
            func after() { later?(0.05) { [weak self] in self?.show(.settled) } }
            let r = runner.run(b, target: runner.port.frontmost); if let p = r.problem { problem(p); return }
            let kind: SliderKind? = b.id.hasPrefix("volume") ? .volume : b.id.hasPrefix("brightness") ? .brightness : nil
            switch r {
            case .level(let v): if let kind { show(.level(symbol: kind.symbol, title: kind.title, value: v, atLimit: v <= 0 || v >= 1)); after() }
            case .limit(let v?): if let kind { show(.level(symbol: kind.symbol, title: kind.title, value: v, atLimit: true)); after() }
            default: if b.id == "toggleMute", let m = runner.port.isMuted { show(.muted(m)) } else { show(.did(symbol: ActionCatalog.spec(b.id)?.symbol ?? "command", title: ActionCatalog.title(for: b))) }
            }
        }
    }
    /// Offline checks only. Keeps the action queue busy until signalled.
    func stall(_ s: DispatchSemaphore) { actions.async { s.wait() } }
    /// Offline checks only. Waits until everything handed over so far has been looked at.
    func settle() { for _ in 0..<3 { engine.effectQueue.sync {}; actions.sync {}; seeking.sync {}; slow.sync(flags: .barrier) {} } }
    private func problem(_ p: String) { if !ActionRunner.hushed.contains(p) { show(.notice(p)) }; DispatchQueue.main.async { [self] in onProblem?(p) } }
}
