import AppKit
import ApplicationServices

public enum Permission {
    public static var trusted: Bool { AXIsProcessTrusted() }
    public static var canListen: Bool { CGPreflightListenEventAccess() }
    public static var canPost: Bool { CGPreflightPostEventAccess() }
    /// Shows the system request. The owner decides in System Settings.
    public static func request() { _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary) }
    public static func openSettings() { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!) }

    public struct Wording: Sendable { public let pane: String, steps: [String] }
    /// The pane was renamed twice in macOS 27. 27.3 names were read from this Mac’s own Settings strings.
    public static func wording(for v: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> Wording {
        if v.majorVersion > 27 || (v.majorVersion == 27 && v.minorVersion >= 3) {
            return Wording(pane: "System & App Protection Override", steps: [
                "Open Privacy & Security, then System & App Protection Override.",
                "Click +, then choose Glide.",
                "Click Override System Protections. The other button, Choose Apps, limits Glide to single apps and isn’t enough for the pad."])
        }
        if v.majorVersion == 27 {
            return Wording(pane: "Device Control and Data Access", steps: ["Open Privacy & Security, then Device Control and Data Access.", "Turn on Glide. If it isn’t listed, click + and choose it."])
        }
        return Wording(pane: "Accessibility", steps: ["Open Privacy & Security, then Accessibility.", "Turn on Glide. If it isn’t listed, click + and choose it."])
    }
}
