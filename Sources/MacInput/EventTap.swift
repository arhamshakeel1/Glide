import Foundation
import PadCore

/// Where events come from. The live one is in MacCapture, tests use a fake.
public protocol TapBackend: AnyObject {
    /// False when macOS switched the filter off without saying so.
    var isAlive: Bool { get }
    /// Keeps `link` alive for as long as a callback could still arrive.
    func open(_ link: TapLink) -> Bool
    func close()
}

/// What a backend may hold. It belongs to one run of the tap and does not keep the tap alive, so a callback that
/// arrives after a stop, a restart or the tap's release passes the event through and touches nothing.
public final class TapLink: @unchecked Sendable {
    public let generation: UInt64
    private weak var tap: EventTap?
    init(_ tap: EventTap, _ generation: UInt64) { self.tap = tap; self.generation = generation }
    public func event(_ e: RawEvent) -> PointerDecision { tap?.receive(e, generation) ?? .pass }
    public func interrupted(_ why: EventTap.Stop) { tap?.interrupted(why, generation) }
}

public final class EventTap: @unchecked Sendable {
    public enum Stop: Sendable { case disabledByUser, timedOut }
    private enum State { case stopped, opening, running }
    private let backend: TapBackend, processor: TapProcessor, engine: InputEngine
    /// One start or stop at a time. Never held while an event is being decided.
    private let lifecycle = NSRecursiveLock()
    private let lock = NSLock()
    private var state = State.stopped, generation: UInt64 = 0
    /// Called on whichever thread reported the interruption.
    public var onStop: ((Stop) -> Void)?

    public init(backend: TapBackend, processor: TapProcessor, engine: InputEngine) { self.backend = backend; self.processor = processor; self.engine = engine }
    private func locked<T>(_ f: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return f() }
    public var isRunning: Bool { locked { state == .running } }
    public var isAlive: Bool { isRunning && backend.isAlive }

    public func start() -> Bool {
        lifecycle.lock(); defer { lifecycle.unlock() }
        if isRunning { return true }
        let g = locked { () -> UInt64 in generation &+= 1; state = .opening; return generation }
        let opened = backend.open(TapLink(self, g))
        let ok = locked { () -> Bool in
            guard generation == g, state == .opening else { return false }     // interrupted while opening
            state = opened ? .running : .stopped
            if !opened { generation &+= 1 }
            return opened
        }
        if !ok { backend.close() }
        return ok
    }
    /// Idempotent. From the first line on, late callbacks pass everything through.
    public func stop() {
        locked { state = .stopped; generation &+= 1 }
        lifecycle.lock(); defer { lifecycle.unlock() }
        backend.close()
    }
    fileprivate func receive(_ e: RawEvent, _ g: UInt64) -> PointerDecision {
        guard locked({ state == .running && generation == g }) else { return .pass }
        let d = processor.process(e)
        // A stop that lands in between wins.
        return locked { state == .running && generation == g } ? d : .pass
    }
    /// Never restarts by itself. The owner has to turn capture on again.
    fileprivate func interrupted(_ why: Stop, _ g: UInt64) {
        let current = locked { () -> Bool in guard generation == g, state != .stopped else { return false }; state = .stopped; generation &+= 1; return true }
        guard current else { return }
        engine.handle(.cancel(.tapDisabled)); processor.resetModifiers()
        onStop?(why)
    }
    deinit { backend.close() }
}
