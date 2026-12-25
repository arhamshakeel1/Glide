import Foundation
import PadCore

public enum Outcome: Equatable, Sendable {
    case done
    case level(Double)
    case limit(Double?)
    case note(String)               // succeeded, with something to show
    case time(VideoClock)           // a real position in the track or video
    case unavailable(String)        // this Mac, app or permission can't do it
    case failed(String)             // tried and did not work
    case stale                      // the hold or app changed first, nothing was sent
    public var succeeded: Bool { switch self { case .done, .level, .note, .time: true; default: false } }
    public var problem: String? { switch self { case .unavailable(let s), .failed(let s): s; default: nil } }
}
public enum LevelKind: Sendable { case volume, display, keyboard }
public struct AppRef: Equatable, Sendable { public let pid: Int32, name: String; public init(pid: Int32, name: String) { self.pid = pid; self.name = name } }

/// Everything actions do to the Mac goes through here. Tests and Practice substitute a recorder.
public protocol SystemPort: AnyObject, Sendable {
    var frontmost: Target { get }
    /// Whether typing would go into a text field of this app. Only the kind of control is asked, never its text. Nil when unknown.
    func typingInField(_ t: Target) -> Bool?
    /// Whether a known video player has the keyboard in a browser. Looks only at the kind and page name of the focused
    /// control and what contains it. `clock` also asks that player for its own position and length.
    func videoFocus(_ t: Target, clock: Bool) -> VideoFocus
    func keystroke(_ k: KeyStroke) -> Outcome
    func systemShortcut(_ id: SystemShortcutID, thenSpace: Bool) -> Outcome
    func dock(_ name: String, fallback: SystemShortcutID) -> Outcome
    func media(_ key: Int32) -> Outcome
    func level(_ k: LevelKind) -> Double?
    func setLevel(_ k: LevelKind, _ v: Double) -> Outcome
    func toggleMute() -> Outcome
    var isMuted: Bool? { get }
    /// Calls back whenever the output, its level or its mute changes, whoever changed it. Returns how to stop.
    func watchSound(_ changed: @escaping @Sendable () -> Void) -> () -> Void
    func sleepDisplay() -> Outcome
    func lockScreen() -> Outcome
    func minimize(_ t: Target) -> Outcome
    func toggleFullScreen(_ t: Target) -> Outcome
    func runningApps() -> [AppRef]
    func previousApp() -> AppRef?
    func activate(_ a: AppRef) -> Outcome
    func openApp(bundleID: String) -> Outcome
    func openPath(_ path: String) -> Outcome
    func openURL(_ u: URL) -> Outcome
    func type(_ text: String, into t: Target, while valid: () -> Bool) -> Outcome
    func runShortcut(_ name: String) -> Outcome
    func scroll(dx: Int32, dy: Int32, phase: Int64)
    var naturalScrolling: Bool { get }
    func playback() -> (position: Double, duration: Double, player: String)?
    func seek(to seconds: Double, player: String) -> Outcome
}

/// System shortcuts an action can ask for. Looking them up is live code.
public enum SystemShortcutID: Int, Sendable {
    case screenshotScreen = 28, screenshotSelection = 30, missionControl = 32, appWindows = 33, showDesktop = 36
    case spotlight = 64, spaceLeft = 79, spaceRight = 81, screenshotToolbar = 184
}
