import Foundation
import GlideCore
import PadCore

/// What this Mac can and can't do right now, for Diagnostics and the editor.
public enum Capabilities {
    public struct Item: Identifiable, Sendable { public let id: String, title: String, available: Bool, detail: String }
    public static func problem(slider k: SliderKind) -> String? {
        switch k {
        case .volume: guard let o = AudioOutput() else { return "No sound output is connected." }; return o.canSetVolume ? nil : "“\(o.name)” has a fixed level."
        case .brightness: return DisplayControl.level(DisplayControl.target) == nil ? "The display under the pointer doesn’t allow brightness changes." : nil
        case .keyboardLight: return KeyboardLight.level == nil ? "This Mac’s keyboard has no adjustable backlight." : nil
        case .switchDesktops: return SystemShortcut.lookup(.spaceLeft) == nil || SystemShortcut.lookup(.spaceRight) == nil ? "Turn on “Move left/right a space” in Keyboard Shortcuts › Mission Control." : nil
        default: return nil
        }
    }
    public static func problem(action b: ActionBinding) -> String? {
        if let p = ActionCatalog.problem(with: b) { return p }
        switch b.id {
        case "volumeUp", "volumeDown", "setVolume": return problem(slider: .volume)
        case "toggleMute": return AudioOutput()?.isMuted == nil ? "This output can’t be muted from the Mac." : nil
        case "brightnessUp", "brightnessDown", "setBrightness": return problem(slider: .brightness)
        case "spotlight": return SystemShortcut.lookup(.spotlight) == nil ? "Spotlight’s shortcut is turned off in Keyboard Shortcuts." : nil
        case "screenshotScreen": return SystemShortcut.lookup(.screenshotScreen) == nil ? "This screenshot shortcut is turned off in Keyboard Shortcuts." : nil
        case "screenshotSelection", "screenshotWindow": return SystemShortcut.lookup(.screenshotSelection) == nil ? "This screenshot shortcut is turned off in Keyboard Shortcuts." : nil
        case "screenshotToolbar": return SystemShortcut.lookup(.screenshotToolbar) == nil ? "This screenshot shortcut is turned off in Keyboard Shortcuts." : nil
        case "openApp": return NSWorkspaceBridge.installed(b.params.bundleID) ? nil : "This app isn’t installed on this Mac."
        case "openFile", "openFolder": return FileManager.default.fileExists(atPath: ((b.params.path ?? "") as NSString).expandingTildeInPath) ? nil : "This item was moved or deleted."
        case "keystroke": return b.params.key.flatMap(KeyboardMap.shared.keyCode(for:)) == nil ? "The current keyboard layout can’t type this shortcut." : nil
        default: return nil
        }
    }
    public static func all() -> [Item] {
        [SliderKind.volume, .brightness, .keyboardLight, .switchDesktops].map { k in
            let p = problem(slider: k); return Item(id: k.rawValue, title: k.title, available: p == nil, detail: p ?? "Available")
        }
    }
}
import AppKit
enum NSWorkspaceBridge { static func installed(_ id: String?) -> Bool { id.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) } != nil } }
