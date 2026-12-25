import AppKit
import AudioToolbox
import CoreAudio
import GlideCore
import PadCore
import TouchBridge

/// The current default output device. Looked up on every use so device changes need no listener.
public struct AudioOutput: Sendable {
    let device: AudioObjectID
    public init?() {
        var id = AudioObjectID(0), size = UInt32(MemoryLayout<AudioObjectID>.size)
        var a = Self.address(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &id) == noErr, id != 0 else { return nil }
        device = id
    }
    private static func address(_ s: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioDevicePropertyScopeOutput, _ e: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: s, mScope: scope, mElement: e)
    }
    /// Main volume where offered, otherwise the individual channels.
    private var volumeAddresses: [AudioObjectPropertyAddress] {
        func settable(_ a: AudioObjectPropertyAddress) -> Bool {
            var a = a, ok = DarwinBoolean(false)
            return AudioObjectHasProperty(device, &a) && AudioObjectIsPropertySettable(device, &a, &ok) == noErr && ok.boolValue
        }
        let main = Self.address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        if settable(main) { return [main] }
        let one = Self.address(kAudioDevicePropertyVolumeScalar)
        if settable(one) { return [one] }
        return (1...2).map { Self.address(kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyScopeOutput, $0) }.filter(settable)
    }
    public var canSetVolume: Bool { !volumeAddresses.isEmpty }
    public var volume: Double? {
        let v = volumeAddresses.compactMap { a -> Double? in
            var a = a, f = Float32(0), n = UInt32(4)
            return AudioObjectGetPropertyData(device, &a, 0, nil, &n, &f) == noErr && f.isFinite ? Double(f) : nil
        }
        return v.isEmpty ? nil : v.reduce(0, +) / Double(v.count)
    }
    /// Returns the level the device actually accepted.
    public func setVolume(_ v: Double) -> Double? {
        let list = volumeAddresses
        guard !list.isEmpty, v.isFinite else { return nil }
        for a in list {
            var a = a, f = Float32(min(max(v, 0), 1))
            guard AudioObjectSetPropertyData(device, &a, 0, nil, 4, &f) == noErr else { return nil }
        }
        return volume
    }
    public var isMuted: Bool? {
        var a = Self.address(kAudioDevicePropertyMute), m = UInt32(0), n = UInt32(4)
        guard AudioObjectHasProperty(device, &a), AudioObjectGetPropertyData(device, &a, 0, nil, &n, &m) == noErr else { return nil }
        return m != 0
    }
    public func setMuted(_ on: Bool) -> Bool {
        var a = Self.address(kAudioDevicePropertyMute), m = UInt32(on ? 1 : 0), ok = DarwinBoolean(false)
        guard AudioObjectIsPropertySettable(device, &a, &ok) == noErr, ok.boolValue else { return false }
        return AudioObjectSetPropertyData(device, &a, 0, nil, 4, &m) == noErr
    }
    public var name: String {
        var a = Self.address(kAudioObjectPropertyName, kAudioObjectPropertyScopeGlobal), s: Unmanaged<CFString>?, n = UInt32(MemoryLayout<CFString?>.size)
        guard AudioObjectGetPropertyData(device, &a, 0, nil, &n, &s) == noErr, let s else { return "Output" }
        return s.takeRetainedValue() as String
    }
}

/// Reports that the sound output, its level or its mute changed. It only listens, and asks for nothing by itself.
final class SoundWatch: @unchecked Sendable {
    private let queue = DispatchQueue(label: "glide.sound", qos: .utility), changed: @Sendable () -> Void
    private var device: AudioObjectID?, stopped = false
    private static var output: AudioObjectPropertyAddress { AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain) }
    private static var parts: [AudioObjectPropertyAddress] { [kAudioDevicePropertyMute, kAudioHardwareServiceDeviceProperty_VirtualMainVolume].map { AudioObjectPropertyAddress(mSelector: $0, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain) } }
    /// One block each for the whole life of the watch, because taking a listener away needs the very same block.
    private lazy var moved: AudioObjectPropertyListenerBlock = { [weak self] _, _ in guard let self, !self.stopped else { return }; self.follow(); self.changed() }
    private lazy var heard: AudioObjectPropertyListenerBlock = { [weak self] _, _ in if let self, !self.stopped { self.changed() } }
    init(_ f: @escaping @Sendable () -> Void) { changed = f; queue.async { [self] in guard !stopped else { return }; var a = Self.output; AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &a, queue, moved); follow() } }
    private func follow() {
        let now = AudioOutput()?.device; guard now != device else { return }
        leave(); device = now
        if let now { for var a in Self.parts where AudioObjectHasProperty(now, &a) { AudioObjectAddPropertyListenerBlock(now, &a, queue, heard) } }
    }
    private func leave() { if let device { for var a in Self.parts where AudioObjectHasProperty(device, &a) { AudioObjectRemovePropertyListenerBlock(device, &a, queue, heard) } }; device = nil }
    func stop() { queue.sync { guard !stopped else { return }; stopped = true; leave(); var a = Self.output; AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &a, queue, moved) } }
}

public enum DisplayControl {
    /// The display under the pointer.
    public static var target: CGDirectDisplayID {
        guard let p = CGEvent(source: nil)?.location else { return CGMainDisplayID() }
        var id = CGDirectDisplayID(0), n = UInt32(0)
        return CGGetDisplaysWithPoint(p, 1, &id, &n) == .success && n > 0 ? id : CGMainDisplayID()
    }
    public static func level(_ d: CGDirectDisplayID) -> Double? { var f = Float(0); return sb_display_can_change(d) && sb_display_get(d, &f) ? Double(f) : nil }
    public static func set(_ v: Double, _ d: CGDirectDisplayID) -> Double? { sb_display_set(d, Float(v)) ? min(max(v, 0), 1) : nil }
}
public enum KeyboardLight {
    public static var available: Bool { sb_keyboard_available() }
    public static var level: Double? { var f = Float(0); return sb_keyboard_get(&f) ? Double(f) : nil }
    public static func set(_ v: Double) -> Double? { sb_keyboard_set(Float(v)) ? min(max(v, 0), 1) : nil }
}

/// Runs a system tool with separate arguments, a deadline and no shell.
public enum Tool {
    public struct Output: Sendable { public let status: Int32, text: String, error: String, timedOut: Bool }
    public static func run(_ path: String, _ args: [String], timeout: Double) -> Output {
        let p = Process(), out = Pipe(), err = Pipe()
        p.executableURL = URL(fileURLWithPath: path); p.arguments = args
        p.standardOutput = out; p.standardError = err; p.standardInput = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in done.signal() }
        do { try p.run() } catch { return Output(status: -1, text: "", error: error.localizedDescription, timedOut: false) }
        // Drain while running so a full pipe can't stall the child.
        let group = DispatchGroup()
        let box = Box()
        for (pipe, isErr) in [(out, false), (err, true)] {
            DispatchQueue.global(qos: .userInitiated).async(group: group) {
                let d = (try? pipe.fileHandleForReading.readToEnd()) ?? Data()
                box.lock.lock(); if isErr { box.err = d } else { box.out = d }; box.lock.unlock()
            }
        }
        let late = done.wait(timeout: .now() + timeout) == .timedOut
        if late { p.terminate(); _ = done.wait(timeout: .now() + 1) }
        _ = group.wait(timeout: .now() + 1)
        box.lock.lock(); defer { box.lock.unlock() }
        return Output(status: late ? -2 : p.terminationStatus, text: String(decoding: box.out.prefix(65536), as: UTF8.self),
                      error: String(decoding: box.err.prefix(4096), as: UTF8.self), timedOut: late)
    }
    private final class Box: @unchecked Sendable { let lock = NSLock(); var out = Data(), err = Data() }
}
