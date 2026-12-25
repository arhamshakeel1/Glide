import Foundation
import PadCore

public struct TouchDevice: Identifiable, Equatable, Sendable {
    public let id: UInt64, widthMM: Double, heightMM: Double, builtIn: Bool
    public init(id: UInt64, widthMM: Double, heightMM: Double, builtIn: Bool) { self.id = id; self.widthMM = widthMM; self.heightMM = heightMM; self.builtIn = builtIn }
    public var aspect: Double { heightMM > 0 ? widthMM / heightMM : 1.6 }
    public var name: String { builtIn ? "Built-in Trackpad" : "Magic Trackpad" }
}
public enum TouchFailure: Error, Equatable, Sendable {
    case unavailable(String), noTrackpad
    public var message: String {
        switch self {
        case .unavailable(let s): "This version of macOS doesn’t offer the touch data Glide needs (\(s)). Glide has turned itself off."
        case .noTrackpad: "No trackpad is connected."
        }
    }
}

/// Where touches come from. The live one is in MacCapture, tests use a fake.
public protocol TouchBackend: AnyObject {
    var devices: [TouchDevice] { get }
    /// `wants` is asked first with a mark of which fingers are down, so an idle frame costs almost nothing.
    /// `valid == false` marks a frame that failed validation. Nothing is delivered after `close()` returns.
    func open(wants: @escaping @Sendable (UInt64, Int) -> Bool, sink: @escaping @Sendable (TouchFrame, Bool) -> Void) -> TouchFailure?
    func close()
}

/// Hands touches to the engine and to any window that is watching.
public final class TouchProvider: @unchecked Sendable {
    private let backend: TouchBackend, engine: InputEngine
    private let lock = NSLock()
    private var observers: [ObjectIdentifier: @Sendable (TouchFrame, Bool) -> Void] = [:], counts: [UInt64: Int] = [:], generation: UInt64 = 0, running = false
    public private(set) var devices: [TouchDevice] = []
    public init(backend: TouchBackend, engine: InputEngine) { self.backend = backend; self.engine = engine }
    private func locked<T>(_ f: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return f() }
    public var isRunning: Bool { locked { running } }
    public var isObserved: Bool { locked { !observers.isEmpty } }

    /// Call on the main thread. Safe to call again after hardware changes.
    public func start() -> TouchFailure? {
        let g = locked { () -> UInt64 in generation &+= 1; running = true; counts = [:]; return generation }
        let f = backend.open(wants: { [weak self] d, n in self?.wants(d, n, g) ?? false }, sink: { [weak self] f, ok in self?.deliver(f, ok, g) })
        devices = backend.devices
        if f != nil { locked { running = false; generation &+= 1 } }
        return f
    }
    /// Adds one finger to a mark. The order doesn't matter, and no fingers is zero.
    public static func mark(_ m: Int, _ id: Int32) -> Int { m &+ (Int(id) &+ 0x1_0000_0001) &* 0x9E37_79B1 }
    public func stop() { locked { running = false; generation &+= 1; counts = [:] }; backend.close() }
    /// The engine starts counting fingers from nothing whenever it is turned on.
    public func forgetCounts() { locked { counts = [:] } }

    /// While the key isn't held the engine only needs to know when fingers come or go.
    private func wants(_ device: UInt64, _ n: Int, _ g: UInt64) -> Bool {
        let changed = locked { () -> Bool? in
            guard running, generation == g else { return false }
            let c = counts[device] != n; counts[device] = n
            return c || !observers.isEmpty ? true : nil
        }
        return changed ?? engine.isListening
    }
    private func deliver(_ f: TouchFrame, _ valid: Bool, _ g: UInt64) {
        guard let list = locked({ running && generation == g ? Array(observers.values) : nil }) else { return }
        engine.handle(.frame(valid ? f : TouchFrame(device: f.device, time: .nan, aspect: 1, contacts: [])))
        for o in list { o(f, valid) }
    }
    public func addObserver(_ owner: AnyObject, _ s: @escaping @Sendable (TouchFrame, Bool) -> Void) { locked { observers[ObjectIdentifier(owner)] = s } }
    @discardableResult public func removeObserver(_ owner: AnyObject) -> Bool { locked { observers.removeValue(forKey: ObjectIdentifier(owner)) != nil } }
    public func removeAllObservers() { locked { observers = [:] } }
    deinit { backend.close() }
}
