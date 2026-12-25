// Stand-in for the live module of the same name. Every action is a refusal.
import Foundation
import GlideCore
import PadCore

public final class LiveSystem: SystemPort, @unchecked Sendable {
    public init() {}
    private func no(_ f: String = #function) -> Never { fatalError("\(f) was reached while drawing") }
    public var frontmost: Target { .none }
    public func typingInField(_ t: Target) -> Bool? { no() }
    public func videoFocus(_ t: Target, clock: Bool) -> VideoFocus { no() }
    /// Made up levels, so the panel can be looked at. Nothing is read.
    public nonisolated(unsafe) static var sample: (volume: Double?, display: Double?, muted: Bool) = (0.44, 0.88, false)
    public var isMuted: Bool? { Self.sample.muted }
    public func watchSound(_ changed: @escaping @Sendable () -> Void) -> () -> Void { {} }
    public func keystroke(_ k: KeyStroke) -> Outcome { no() }; public func systemShortcut(_ id: SystemShortcutID, thenSpace: Bool) -> Outcome { no() }; public func dock(_ name: String, fallback: SystemShortcutID) -> Outcome { no() }; public func media(_ key: Int32) -> Outcome { no() }
    public func level(_ k: LevelKind) -> Double? { k == .volume ? Self.sample.volume : k == .display ? Self.sample.display : nil }; public func setLevel(_ k: LevelKind, _ v: Double) -> Outcome { no() }; public func toggleMute() -> Outcome { no() }; public func sleepDisplay() -> Outcome { no() }; public func lockScreen() -> Outcome { no() }; public func minimize(_ t: Target) -> Outcome { no() }; public func toggleFullScreen(_ t: Target) -> Outcome { no() }
    public func runningApps() -> [AppRef] { [] }; public func previousApp() -> AppRef? { nil }; public func activate(_ a: AppRef) -> Outcome { no() }; public func openApp(bundleID: String) -> Outcome { no() }; public func openPath(_ path: String) -> Outcome { no() }; public func openURL(_ u: URL) -> Outcome { no() }
    public func type(_ text: String, into t: Target, while valid: () -> Bool) -> Outcome { no() }; public func runShortcut(_ name: String) -> Outcome { no() }; public func scroll(dx: Int32, dy: Int32, phase: Int64) { no() }; public var naturalScrolling: Bool { true }
    public func playback() -> (position: Double, duration: Double, player: String)? { no() }; public func seek(to seconds: Double, player: String) -> Outcome { no() }
    public static func shortcutNames() -> [String] { ["Morning", "Focus"] }
}
/// Never plays anything.
public final class HapticOutput: TickOutput, @unchecked Sendable { public init() {}; public func play(_ t: Tick, _ l: HapticLevel) { fatalError("a tick was asked for") }; public func cancel() {} }
public final class KeyboardMap: @unchecked Sendable { public static let shared = KeyboardMap(); public func refresh() {} }
public final class AppHistory: @unchecked Sendable { public static let shared = AppHistory(); public func start() {} }
public enum Capabilities {
    public struct Item: Identifiable, Sendable { public let id: String, title: String, available: Bool, detail: String }
    public static func problem(slider k: SliderKind) -> String? { k == .keyboardLight ? "This Mac’s keyboard has no adjustable backlight." : nil }
    public static func problem(action b: ActionBinding) -> String? { ActionCatalog.problem(with: b) }
    public static func all() -> [Item] { [Item(id: "volume", title: "Volume", available: true, detail: "Available"), Item(id: "keyboardLight", title: "Keyboard Light", available: false, detail: "This Mac’s keyboard has no adjustable backlight.")] }
}
