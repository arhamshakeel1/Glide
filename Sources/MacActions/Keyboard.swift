import AppKit
import Carbon.HIToolbox
import GlideCore
import PadCore
import os

/// Finds key codes for characters in the current keyboard layout so ⌘Z stays ⌘Z on AZERTY or Dvorak.
/// Text Input Sources must be read on the main thread, so the table is cached and refreshed on change.
public final class KeyboardMap: @unchecked Sendable {
    public static let shared = KeyboardMap()
    private let tables = OSAllocatedUnfairLock(initialState: (plain: [String: UInt16](), command: [String: UInt16]()))
    private var token: NSObjectProtocol?

    /// Main thread.
    public func refresh() {
        dispatchPrecondition(condition: .onQueue(.main))
        if token == nil {
            token = DistributedNotificationCenter.default().addObserver(forName: .init(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil, queue: .main) { [weak self] _ in self?.refresh() }
        }
        func table(_ src: TISInputSource?, _ modifiers: UInt32) -> [String: UInt16] {
            guard let src, let raw = TISGetInputSourceProperty(src, kTISPropertyUnicodeKeyLayoutData) else { return [:] }
            let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
            var out: [String: UInt16] = [:]
            data.withUnsafeBytes { buf in
                guard let layout = buf.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return }
                for code in UInt16(0)..<51 where code != 36 && code != 48 && code != 49 {
                    var dead: UInt32 = 0, n = 0, chars = [UniChar](repeating: 0, count: 4)
                    let e = UCKeyTranslate(layout, code, UInt16(kUCKeyActionDown), modifiers, UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, 4, &n, &chars)
                    guard e == noErr, n > 0 else { continue }
                    let s = String(utf16CodeUnits: chars, count: n).lowercased()
                    if out[s] == nil { out[s] = code }
                }
            }
            return out
        }
        let current = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue()
        let ascii = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue()
        var plain = table(current, 0), command = table(current, UInt32(cmdKey >> 8))
        plain.merge(table(ascii, 0)) { a, _ in a }
        command.merge(table(ascii, UInt32(cmdKey >> 8))) { a, _ in a }
        let result = (plain, command)
        tables.withLock { $0 = result }
    }
    public func keyCode(for k: KeyStroke) -> UInt16? {
        if let n = KeyStroke.namedKeys[k.key] { return n.code }
        let key = k.key.lowercased()
        return tables.withLock { t in k.command ? (t.command[key] ?? t.plain[key]) : t.plain[key] }
    }
}

/// Builds Glide's own keyboard events. Flags are absolute, so a physically held trigger never leaks in.
public enum KeySynth {
    static func source() -> CGEventSource? { CGEventSource(stateID: .privateState) }
    static let arrows: Set<UInt16> = [123, 124, 125, 126]

    public static func flags(for k: KeyStroke, code: UInt16) -> CGEventFlags {
        var f = CGEventFlags()
        if k.command { f.insert(.maskCommand) }
        if k.option { f.insert(.maskAlternate) }
        if k.control { f.insert(.maskControl) }
        if k.shift { f.insert(.maskShift) }
        if k.fn { f.insert(.maskSecondaryFn) }
        if arrows.contains(code) { f.insert([.maskSecondaryFn, .maskNumericPad]) }
        return f
    }
    /// Always a matched down and up.
    public static func events(code: UInt16, flags: CGEventFlags) -> [CGEvent] {
        let src = source()
        let pair = [true, false].compactMap { CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: $0) }
        guard pair.count == 2 else { return [] }
        pair.forEach { $0.flags = flags; $0.setIntegerValueField(.eventSourceUserData, value: 0x476C_6964) }
        return pair
    }
    public static func textEvents(_ chunk: [UniChar]) -> [CGEvent] {
        let pair = events(code: 0, flags: [])
        pair.forEach { e in chunk.withUnsafeBufferPointer { e.keyboardSetUnicodeString(stringLength: $0.count, unicodeString: $0.baseAddress) } }
        return pair
    }
    /// Splits without breaking a character across events. CGEvent accepts about 20 UTF-16 units.
    public static func chunks(_ text: String, limit: Int = 16) -> [[UniChar]] {
        var out: [[UniChar]] = [], cur: [UniChar] = []
        for ch in text {
            let u = Array(String(ch).utf16)
            if !cur.isEmpty && cur.count + u.count > limit { out.append(cur); cur = [] }
            cur += u
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }
    /// NX system defined key, the same event the keyboard's own media keys send.
    public static func mediaEvents(_ key: Int32) -> [CGEvent] {
        [0xA, 0xB].compactMap { state in
            let e = NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(state << 8)), timestamp: 0,
                                       windowNumber: 0, context: nil, subtype: 8, data1: Int(key) << 16 | state << 8, data2: -1)?.cgEvent
            e?.setIntegerValueField(.eventSourceUserData, value: 0x476C_6964)
            return e
        }
    }
    public static func scrollEvent(dx: Int32, dy: Int32, phase: Int64) -> CGEvent? {
        let e = CGEvent(scrollWheelEvent2Source: source(), units: .pixel, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0)
        e?.flags = []       // a held Command would turn scrolling into zooming in many apps
        e?.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        e?.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        e?.setIntegerValueField(.eventSourceUserData, value: 0x476C_6964)
        return e
    }
    static func post(_ events: [CGEvent]) { events.forEach { $0.post(tap: .cgSessionEventTap) } }
}

/// Shortcuts the owner may have changed in System Settings > Keyboard.
public struct SystemShortcut: Equatable, Sendable {
    public typealias ID = SystemShortcutID
    public let code: UInt16, flags: UInt64
    static let defaults: [ID: (UInt16, CGEventFlags)] = [
        .screenshotScreen: (20, [.maskCommand, .maskShift]), .screenshotSelection: (21, [.maskCommand, .maskShift]),
        .screenshotToolbar: (23, [.maskCommand, .maskShift]), .missionControl: (126, .maskControl), .appWindows: (125, .maskControl),
        .showDesktop: (103, []), .spotlight: (49, .maskCommand), .spaceLeft: (123, .maskControl), .spaceRight: (124, .maskControl)]

    /// nil when the shortcut is switched off.
    public static func lookup(_ id: ID, in table: [String: Any]? = UserDefaults(suiteName: "com.apple.symbolichotkeys")?.dictionary(forKey: "AppleSymbolicHotKeys")) -> SystemShortcut? {
        let d = defaults[id]!
        var fallback = d.1
        if KeySynth.arrows.contains(d.0) { fallback.insert([.maskSecondaryFn, .maskNumericPad]) }
        guard let entry = table?["\(id.rawValue)"] as? [String: Any] else { return SystemShortcut(code: d.0, flags: fallback.rawValue) }
        guard (entry["enabled"] as? NSNumber)?.boolValue == true else { return nil }
        guard let value = entry["value"] as? [String: Any], let p = value["parameters"] as? [NSNumber], p.count >= 3, (0...127).contains(p[1].intValue) else {
            return SystemShortcut(code: d.0, flags: fallback.rawValue)
        }
        return SystemShortcut(code: UInt16(p[1].intValue), flags: p[2].uint64Value)
    }
}
