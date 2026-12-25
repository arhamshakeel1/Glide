import Foundation
import PadCore

public enum CaptureState: Equatable, Sendable {
    case starting, ready, paused, permissionNeeded, noTrackpad, failed(String)
}
public enum SystemEvent: CaseIterable, Sendable { case willSleep, didWake, locked, unlocked, sessionResigned, sessionActive, trustChanged, devicesChanged }

/// Everything capture needs from the Mac. The live one is in MacCapture, tests use fakes.
public struct CaptureEnvironment {
    public var isTrusted: () -> Bool, tap: TapBackend, touch: TouchBackend
    /// Generic modifier flags right now, or nil when they can't be read.
    public var modifierFlags: @Sendable () -> UInt64?
    /// Starts watching sleep, lock, users, permission and hardware. Returns how to stop.
    public var watch: (@escaping (SystemEvent) -> Void) -> () -> Void
    public var every: (Double, @escaping () -> Void) -> () -> Void
    public var onMain: (@escaping () -> Void) -> Void
    public init(isTrusted: @escaping () -> Bool, tap: TapBackend, touch: TouchBackend, modifierFlags: @escaping @Sendable () -> UInt64?, watch: @escaping (@escaping (SystemEvent) -> Void) -> () -> Void, every: @escaping (Double, @escaping () -> Void) -> () -> Void, onMain: @escaping (@escaping () -> Void) -> Void) {
        self.isTrusted = isTrusted; self.tap = tap; self.touch = touch; self.modifierFlags = modifierFlags; self.watch = watch; self.every = every; self.onMain = onMain
    }
}

/// Decides when capture runs and tears it down on every lifecycle event. Main thread only.
public final class CaptureController {
    public let engine: InputEngine, provider: TouchProvider, processor: TapProcessor, tap: EventTap
    public private(set) var state: CaptureState = .starting { didSet { if state != oldValue { onStateChange?(state) } } }
    public var onStateChange: ((CaptureState) -> Void)?
    public var onDevicesChange: (([TouchDevice]) -> Void)?
    public private(set) var lastEvent = "Not started"
    private let env: CaptureEnvironment
    private var wantsCapture = false, started = false, stopped = false
    /// `ran` since the owner last turned it on. Losing something then is not the same as setting up for the first time.
    /// `lost` stays until a Resume succeeds, so nothing but the owner restarts capture.
    private var ran = false, lost = false
    /// Sleep and lock overlap: waking a locked Mac must not resume capture on the login screen.
    private var suspensions: Set<CancelReason> = [], sessionAway = false
    private var suspendedBySystem: Bool { !suspensions.isEmpty || sessionAway }
    private var stopWatching: (() -> Void)?, stopPolling: (() -> Void)?, pollInterval = 0.0

    public init(engine: InputEngine, environment: CaptureEnvironment) {
        self.engine = engine; env = environment
        processor = TapProcessor(engine: engine); tap = EventTap(backend: environment.tap, processor: processor, engine: engine); provider = TouchProvider(backend: environment.touch, engine: engine)
        // If a key release never arrives, the current modifier state still ends the hold.
        engine.stillHeld = { [weak processor, flags = environment.modifierFlags] in guard let processor, let f = flags() else { return true }; return processor.triggerIsDown(f) }
        engine.onLostRelease = { [weak processor] in processor?.resetModifiers() }
        // By the time this arrives the owner may have started a new run, which an old report must not stop.
        tap.onStop = { [weak self] why in environment.onMain { if let self, !self.tap.isRunning { self.tapStopped(why) } } }
    }

    /// Once, at launch. Honors a saved pause before anything is opened.
    public func start(enabled: Bool) {
        guard !started, !stopped else { return }
        started = true; stopWatching = env.watch { [weak self] in self?.handle($0) }
        setEnabled(enabled)
    }
    public func setEnabled(_ on: Bool) {
        guard !stopped else { return }
        wantsCapture = on; if !on || state != .ready { ran = false }
        if on, lost, !env.isTrusted() { latch("Permission is still missing", Self.lostText); return }
        if on { if state != .ready { state = .starting }; refresh() } else { tearDown(.paused); state = .paused; poll(nil) }
    }

    /// Re-evaluates permission and hardware, then starts or stops accordingly. Idempotent.
    public func refresh() {
        guard !stopped, wantsCapture, !suspendedBySystem else { return }
        guard env.isTrusted() else {
            if ran || lost { latch("Permission was removed", Self.lostText); return }
            tearDown(.permissionLost); state = .permissionNeeded; poll(2); return
        }
        if state == .ready && provider.isRunning && tap.isRunning { poll(5); return }
        if !provider.isRunning, let f = provider.start() {
            onDevicesChange?(provider.devices); tearDown(.deviceRemoved)
            if f == .noTrackpad { state = .noTrackpad; lastEvent = f.message; poll(nil) } else { latch(f.message, f.message) }
            return
        }
        onDevicesChange?(provider.devices)
        processor.resetModifiers()
        guard tap.start() else {
            if ran || lost { latch("macOS refused the event filter", Self.lostText); return }
            tearDown(.permissionLost)
            // Trust can read as granted for an older build of the app while the tap is still refused.
            state = .permissionNeeded
            lastEvent = "macOS refused the event filter even though access looks granted. Remove Glide from the list and add it again."
            poll(10); return
        }
        provider.forgetCounts(); engine.handle(.setEnabled(true))
        ran = true; lost = false; lastEvent = "Capture started"; state = .ready; poll(5)
    }

    /// Practice and the trackpad check read touches without the event filter and without permission.
    public func beginTouchObservation(_ owner: AnyObject, _ sink: @escaping @Sendable (TouchFrame, Bool) -> Void) -> TouchFailure? {
        guard !stopped else { return .unavailable("shutting down") }
        provider.addObserver(owner, sink)
        guard !provider.isRunning else { return nil }
        let f = provider.start(); onDevicesChange?(provider.devices)
        if f != nil { provider.removeObserver(owner) }
        return f
    }
    /// Ends only this owner's watch. The trackpad is closed when nobody needs it.
    public func endTouchObservation(_ owner: AnyObject) {
        if provider.removeObserver(owner), state != .ready, !provider.isObserved { provider.stop() }
    }

    private func tapStopped(_ why: EventTap.Stop) {
        guard !stopped, wantsCapture, state == .ready else { return }
        // macOS also turns the filter off when the permission goes away.
        if !env.isTrusted() { latch("Permission was removed", Self.lostText); return }
        latch(why == .disabledByUser ? "macOS turned the event filter off" : "The event filter timed out",
              why == .disabledByUser ? "macOS turned off Glide’s event filter. Choose Resume to turn it on again." : "Glide stopped after a delay so your trackpad stays responsive. Choose Resume to try again.", .tapDisabled)
    }
    static let lostText = "Glide lost its permission and stopped. Your trackpad works as usual. Quit Glide before you change the permission, then open it again. If the permission is back already, choose Resume."
    /// Stops for good until the owner chooses Resume. Waking, reconnecting or getting the permission back don't restart it.
    private func latch(_ event: String, _ message: String, _ r: CancelReason = .permissionLost) {
        tearDown(r); wantsCapture = false; lost = true; poll(nil)
        lastEvent = event; state = .failed(message)
    }
    private func tearDown(_ r: CancelReason) {
        // Ownership is dropped first, so events pass even while the rest shuts down.
        engine.handle(.cancel(r)); engine.handle(.setEnabled(false))
        tap.stop(); processor.resetModifiers()
        if !provider.isObserved { provider.stop() }
    }
    private func suspend(_ r: CancelReason) {
        lastEvent = "Suspended: \(r.rawValue)"; suspensions.insert(r); tearDown(r); poll(nil)
        if wantsCapture, state == .ready { state = .starting }
    }
    private func unsuspend(_ r: CancelReason) {
        guard suspensions.remove(r) != nil, !suspendedBySystem else { return }
        if wantsCapture { state = .starting; refresh() }
    }
    public func handle(_ e: SystemEvent) {
        guard !stopped else { return }
        switch e {
        case .willSleep: suspend(.sleep)
        case .locked: suspend(.lock)
        case .sessionResigned: sessionAway = true; suspend(.shutdown)
        case .didWake: unsuspend(.sleep)
        case .unlocked: unsuspend(.lock)
        case .sessionActive: sessionAway = false; unsuspend(.shutdown)
        case .trustChanged: refresh()
        case .devicesChanged: devicesChanged()
        }
    }
    private func devicesChanged() {
        engine.handle(.cancel(.deviceRemoved))
        guard provider.isRunning || state == .noTrackpad else { return }
        if suspendedBySystem && !provider.isObserved { return }
        let old = Set(provider.devices.map(\.id)), failure = provider.start()
        onDevicesChange?(provider.devices)
        for gone in old.subtracting(provider.devices.map(\.id)) { engine.handle(.deviceRemoved(gone)) }
        lastEvent = "Trackpads changed: \(provider.devices.count) connected"
        if let failure { if state == .ready { if failure == .noTrackpad { tearDown(.deviceRemoved); state = .noTrackpad; poll(nil) } else { latch(failure.message, failure.message, .deviceRemoved) } } }
        else if state == .noTrackpad { state = .starting; refresh() }
    }

    // A revoked permission with a live filter can stall input. macOS usually reports the change at once. This slow check
    // covers a missed report, so the gap can be as long as the interval plus the timer's tolerance.
    private func poll(_ interval: Double?) {
        guard interval ?? 0 != pollInterval else { return }
        stopPolling?(); stopPolling = nil; pollInterval = interval ?? 0
        if let interval { stopPolling = env.every(interval) { [weak self] in self?.recheck() } }
    }
    private func recheck() {
        switch state {
        case .ready: if !env.isTrusted() { refresh() } else if !tap.isAlive { tapStopped(.disabledByUser) }
        case .permissionNeeded: if env.isTrusted() { refresh() }
        default: break
        }
    }

    /// Final and idempotent.
    public func shutDown() {
        guard !stopped else { return }
        wantsCapture = false; provider.removeAllObservers(); tearDown(.shutdown); stopped = true
        poll(nil); stopWatching?(); stopWatching = nil
    }
    deinit { shutDown() }
}
