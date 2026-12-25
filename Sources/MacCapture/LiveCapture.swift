import AppKit
import CoreGraphics
import IOKit
import MacInput
import PadCore
import TouchBridge

/// The system event filter, on its own thread. It sees modifier changes, key presses and the left and right buttons.
/// Pointer movement isn't asked for, so moving the pointer never wakes Glide.
public final class SystemTap: TapBackend, @unchecked Sendable {
    /// One per run, retained for the callback and released on the filter's thread after its loop has ended.
    private final class Run: @unchecked Sendable {
        let link: TapLink, ready = DispatchSemaphore(value: 0), done = DispatchSemaphore(value: 0)
        private let lock = NSLock(); private var port: CFMachPort?, loop: CFRunLoop?, stopping = false; weak var thread: Thread?      // its block keeps this run alive, not the other way round
        init(_ l: TapLink) { link = l }
        func locked<T>(_ f: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return f() }
        /// False when `close` came first.
        func publish(_ p: CFMachPort, _ l: CFRunLoop) -> Bool { locked { if stopping { return false }; port = p; loop = l; return true } }
        func stop() { let (p, l) = locked { () -> (CFMachPort?, CFRunLoop?) in stopping = true; return (port, loop) }; if let p { CGEvent.tapEnable(tap: p, enable: false); CFMachPortInvalidate(p) }; if let l { CFRunLoopStop(l) } }
        func clear() { locked { port = nil; loop = nil } }
        var enabled: Bool { locked { port }.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }
        var opened: Bool { locked { port != nil && !stopping } }
    }
    private let lock = NSLock(); private var run: Run?
    public init() {}
    private func locked<T>(_ f: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return f() }
    public var isAlive: Bool { locked { run }?.enabled ?? false }
    private static let mask: CGEventMask = [CGEventType.flagsChanged, .keyDown, .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp].reduce(0) { $0 | (1 << $1.rawValue) }

    public func open(_ link: TapLink) -> Bool {
        close(); let r = Run(link); locked { run = r }
        let t = Thread {
            let ref = Unmanaged.passRetained(r); defer { r.clear(); ref.release(); r.done.signal() }
            guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: Self.mask, callback: { _, type, event, ref in
                guard let ref else { return Unmanaged.passUnretained(event) }
                return Unmanaged<Run>.fromOpaque(ref).takeUnretainedValue().link.receive(type, event) ? Unmanaged.passUnretained(event) : nil
            }, userInfo: ref.toOpaque()), let source = CFMachPortCreateRunLoopSource(nil, port, 0) else { r.ready.signal(); return }
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
            guard r.publish(port, CFRunLoopGetCurrent()) else { CFMachPortInvalidate(port); r.ready.signal(); return }
            CGEvent.tapEnable(tap: port, enable: true); r.ready.signal()
            CFRunLoopRun()
            CFMachPortInvalidate(port)
        }
        t.name = "glide.tap"; t.qualityOfService = .userInteractive; r.thread = t; t.start()
        guard r.ready.wait(timeout: .now() + 2) == .success, r.opened, r.enabled else { close(); return false }
        return true
    }
    /// Hands all input back to macOS at once. Waits briefly for the thread, unless it is that thread asking.
    public func close() {
        guard let r = locked({ () -> Run? in let v = run; run = nil; return v }) else { return }
        r.stop(); if Thread.current !== r.thread { _ = r.done.wait(timeout: .now() + 1) }
    }
    deinit { close() }
}
private extension TapLink {
    /// True lets the event through.
    func receive(_ type: CGEventType, _ e: CGEvent) -> Bool {
        let kind: RawEvent.Kind
        switch type {
        case .tapDisabledByTimeout: interrupted(.timedOut); return true
        case .tapDisabledByUserInput: interrupted(.disabledByUser); return true
        case .flagsChanged: kind = .flagsChanged; case .keyDown: kind = .keyDown
        case .leftMouseDown: kind = .leftDown; case .leftMouseUp: kind = .leftUp; case .leftMouseDragged: kind = .leftDragged
        case .rightMouseDown: kind = .rightDown; case .rightMouseUp: kind = .rightUp
        default: return true
        }
        return event(RawEvent(kind, time: Clock.now, flags: e.flags.rawValue, keyCode: kind == .keyDown ? e.getIntegerValueField(.keyboardEventKeycode) : 0, sourcePID: e.getIntegerValueField(.eventSourceUnixProcessID),
                              subtype: e.getIntegerValueField(.mouseEventSubtype), userData: e.getIntegerValueField(.eventSourceUserData))) == .pass
    }
}

// BEGIN TOUCH READER (Scripts/trial.py takes exactly this part)
/// Finger positions through the private touch bridge.
public final class Multitouch: TouchBackend, @unchecked Sendable {
    /// Fixed for the life of the process, so a late callback always finds it. Its contents are swapped under a lock.
    private final class Hub: @unchecked Sendable {
        static let shared = Hub()
        private let lock = NSLock(); private var wants: (@Sendable (UInt64, Int) -> Bool)?, sink: (@Sendable (TouchFrame, Bool) -> Void)?, aspects: [UInt64: Double] = [:]
        func set(_ w: (@Sendable (UInt64, Int) -> Bool)?, _ s: (@Sendable (TouchFrame, Bool) -> Void)?) { lock.lock(); wants = w; sink = s; lock.unlock() }
        func setAspects(_ a: [UInt64: Double]) { lock.lock(); aspects = a; lock.unlock() }
        func receive(_ device: UInt64, _ raw: UnsafePointer<TBContact>?, _ count: Int32, _ time: Double) {
            lock.lock(); let w = wants, s = sink, a = aspects[device] ?? 1.6; lock.unlock()
            guard let w, let s else { return }
            // 3 making and 4 touching are on the surface. Hover, break and linger are not.
            // One finger replacing another counts as a change too, so the mark is built from the finger numbers.
            var n = 0, mark = 0; if let raw { for i in 0..<Int(max(0, count)) where raw[i].state == 3 || raw[i].state == 4 { n += 1; mark = TouchProvider.mark(mark, raw[i].identifier) } }
            guard count < 0 || w(device, mark) else { return }
            var list: [TouchContact] = []; list.reserveCapacity(n)
            if let raw { for i in 0..<Int(max(0, count)) where raw[i].state == 3 || raw[i].state == 4 { list.append(TouchContact(id: raw[i].identifier, position: Vec2(hardwareX: Double(raw[i].x), y: Double(raw[i].y)))) } }
            s(TouchFrame(device: device, time: time, aspect: a, contacts: list), count >= 0)
        }
    }
    public private(set) var devices: [TouchDevice] = []
    public init() {}
    public func open(wants: @escaping @Sendable (UInt64, Int) -> Bool, sink: @escaping @Sendable (TouchFrame, Bool) -> Void) -> TouchFailure? {
        close(); Hub.shared.set(wants, sink)
        let status = tb_start({ device, contacts, count, time, _ in Hub.shared.receive(device, contacts, count, time) }, nil)
        var raw = [TBDeviceInfo](repeating: TBDeviceInfo(), count: Int(TB_MAX_DEVICES))
        devices = raw.withUnsafeMutableBufferPointer { b in Array(b.prefix(Int(tb_devices(b.baseAddress, Int32(b.count))))) }.map { TouchDevice(id: $0.deviceID, widthMM: Double($0.widthHundredthsMM) / 100, heightMM: Double($0.heightHundredthsMM) / 100, builtIn: $0.builtIn) }
        Hub.shared.setAspects(Dictionary(devices.map { ($0.id, $0.aspect) }, uniquingKeysWith: { a, _ in a }))
        if status == TB_OK { return nil }
        close()
        switch status {
        case TB_NO_DEVICE: return .noTrackpad
        case TB_MISSING_SYMBOL: return .unavailable("missing " + String(cString: tb_missing_symbol()))
        case TB_NO_FRAMEWORK: return .unavailable("framework not found")
        default: return .unavailable("the trackpad did not start")
        }
    }
    public func close() { Hub.shared.set(nil, nil); tb_stop() }
}

// END TOUCH READER
/// Sleep, lock, user switching, permission and trackpads coming and going.
private final class SystemWatcher {
    private var tokens: [(NotificationCenter, NSObjectProtocol)] = [], port: IONotificationPortRef?, iterators: [io_iterator_t] = [], rescan: DispatchWorkItem?
    private let report: (SystemEvent) -> Void
    init(_ r: @escaping (SystemEvent) -> Void) {
        report = r
        func on(_ c: NotificationCenter, _ n: Notification.Name, _ e: SystemEvent, delay: Double = 0) {
            tokens.append((c, c.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in
                if delay == 0 { self?.report(e) } else { DispatchQueue.main.asyncAfter(deadline: .now() + delay) { self?.report(e) } }
            }))
        }
        let ws = NSWorkspace.shared.notificationCenter, d = DistributedNotificationCenter.default()
        on(ws, NSWorkspace.willSleepNotification, .willSleep); on(ws, NSWorkspace.screensDidSleepNotification, .willSleep)
        on(ws, NSWorkspace.didWakeNotification, .didWake, delay: 0.5); on(ws, NSWorkspace.screensDidWakeNotification, .didWake, delay: 0.5)
        on(ws, NSWorkspace.sessionDidResignActiveNotification, .sessionResigned); on(ws, NSWorkspace.sessionDidBecomeActiveNotification, .sessionActive)
        on(d, .init("com.apple.screenIsLocked"), .locked); on(d, .init("com.apple.screenIsUnlocked"), .unlocked)
        // Asked at once and again shortly after, because the answer can lag behind the report.
        on(d, .init("com.apple.accessibility.api"), .trustChanged); on(d, .init("com.apple.accessibility.api"), .trustChanged, delay: 0.3)
        guard let p = IONotificationPortCreate(kIOMainPortDefault) else { return }
        IONotificationPortSetDispatchQueue(p, .main); port = p
        let callback: IOServiceMatchingCallback = { ref, iterator in
            while case let s = IOIteratorNext(iterator), s != 0 { IOObjectRelease(s) }
            if let ref { Unmanaged<SystemWatcher>.fromOpaque(ref).takeUnretainedValue().devicesMoved() }
        }
        for kind in [kIOFirstMatchNotification, kIOTerminatedNotification] {
            var it: io_iterator_t = 0
            if IOServiceAddMatchingNotification(p, kind, IOServiceMatching("AppleMultitouchDevice"), callback, Unmanaged.passUnretained(self).toOpaque(), &it) == KERN_SUCCESS {
                while case let s = IOIteratorNext(it), s != 0 { IOObjectRelease(s) }; iterators.append(it)
            }
        }
    }
    private func devicesMoved() { rescan?.cancel(); let w = DispatchWorkItem { [weak self] in self?.report(.devicesChanged) }; rescan = w; DispatchQueue.main.asyncAfter(deadline: .now() + 0.7, execute: w) }
    func stop() {
        tokens.forEach { $0.0.removeObserver($0.1) }; tokens = []; rescan?.cancel()
        iterators.forEach { IOObjectRelease($0) }; iterators = []; if let port { IONotificationPortDestroy(port) }; port = nil
    }
    deinit { stop() }
}

extension CaptureEnvironment {
    public static func live() -> CaptureEnvironment {
        CaptureEnvironment(isTrusted: { AXIsProcessTrusted() }, tap: SystemTap(), touch: Multitouch(), modifierFlags: {
            // Held if either view says so. Shortcuts Glide sends carry their own flags and can show up in the session's view.
            CGEventSource.flagsState(.hidSystemState).union(CGEventSource.flagsState(.combinedSessionState)).rawValue },
            watch: { r in let w = SystemWatcher(r); return { w.stop() } },
            every: { s, f in let t = Timer(timeInterval: s, repeats: true) { _ in f() }; t.tolerance = s * 0.3; RunLoop.main.add(t, forMode: .common); return { t.invalidate() } },
            onMain: { f in DispatchQueue.main.async(execute: f) })
    }
}
