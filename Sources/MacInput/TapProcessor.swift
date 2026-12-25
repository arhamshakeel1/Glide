import Foundation
import PadCore

/// Marks events Glide would post, so they never feed back into recognition.
public let glideEventTag: Int64 = 0x476C_6964

/// The few plain values Glide needs from a system event. Tests build these by hand. No system type is involved.
public struct RawEvent: Sendable {
    public enum Kind: Sendable { case flagsChanged, keyDown, moved, leftDown, leftUp, leftDragged, rightDown, rightUp, other }
    public var kind: Kind, flags: UInt64, keyCode: Int64, sourcePID: Int64, subtype: Int64, userData: Int64, time: Double
    public init(_ kind: Kind, time: Double, flags: UInt64 = 0, keyCode: Int64 = 0, sourcePID: Int64 = 0, subtype: Int64 = 3, userData: Int64 = 0) {
        self.kind = kind; self.time = time; self.flags = flags; self.keyCode = keyCode; self.sourcePID = sourcePID; self.subtype = subtype; self.userData = userData
    }
}

/// Pure translation from events to engine inputs. It decides, and never moves the pointer or changes an event.
public final class TapProcessor: @unchecked Sendable {
    private let engine: InputEngine
    private let lock = NSLock()
    private var tracker = ChordTracker()
    public init(engine: InputEngine) { self.engine = engine }

    private func tracked<T>(_ f: (inout ChordTracker) -> T) -> T { lock.lock(); defer { lock.unlock() }; return f(&tracker) }
    public func setTrigger(_ t: Trigger) { tracked { $0.trigger = t }; engine.handle(.cancel(.typing)) }
    /// Compares only which kinds of modifier are down. Used to notice a missed release.
    public func triggerIsDown(_ flags: UInt64) -> Bool {
        let t = tracked { $0.trigger }
        return [(t.command != .off, UInt64(0x100000)), (t.option != .off, 0x80000), (t.control != .off, 0x40000), (t.shift != .off, 0x20000), (t.fn, 0x800000)].allSatisfy { !$0.0 || flags & $0.1 != 0 }
    }
    public func resetModifiers() { tracked { $0.reset() } }

    /// Trackpad events carried subtype 3 on macOS 27.3. Anything unrecognized is treated as unknown and passes.
    public static func source(of e: RawEvent) -> PointerSource {
        if e.sourcePID != 0 { return .synthetic }
        switch e.subtype { case 3: return .trackpad; case 0, 1, 2: return .external; default: return .unknown }
    }

    public func process(_ e: RawEvent) -> PointerDecision {
        if e.userData == glideEventTag || !e.time.isFinite { return .pass }
        func pointer(_ k: PointerKind) -> PointerDecision { engine.handle(.pointer(k, Self.source(of: e), time: e.time)) }
        switch e.kind {
        case .flagsChanged:
            guard e.sourcePID == 0 else { return .pass }
            let held = HeldModifiers(eventFlags: e.flags)
            if let change = tracked({ $0.update(held) }) {
                if !change && !held.isEmpty { engine.handle(.typing(escape: false, time: e.time)) }   // an extra key joined
                engine.handle(.chord(change, time: e.time))
            }
            if held.isEmpty { engine.handle(.chord(false, time: e.time)) }
        case .keyDown:
            guard e.sourcePID == 0 else { return .pass }
            tracked { $0.spoil() }
            // Only compared with Escape. Nothing is stored.
            engine.handle(.typing(escape: e.keyCode == 53, time: e.time))
        case .moved: return .pass      // the pointer always moves normally
        case .leftDown: return pointer(.leftDown)
        case .leftUp: return pointer(.leftUp)
        case .leftDragged: return pointer(.leftDragged)
        case .rightDown: return pointer(.otherDown)
        case .rightUp: return pointer(.otherUp)
        case .other: break
        }
        return .pass
    }
}
