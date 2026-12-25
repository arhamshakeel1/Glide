// Stand-in for the live module of the same name. It has no way to ask for, open or change anything.
import Foundation
import MacInput
import PadCore

public enum Permission {
    public nonisolated(unsafe) static var trusted = true
    public static let canListen = true, canPost = true
    public static func request() { fatalError("a view asked for permission while being drawn") }
    public static func openSettings() { fatalError("a view opened Settings while being drawn") }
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
extension CaptureEnvironment { public static func live() -> CaptureEnvironment { fatalError("live capture isn't part of this program") } }
