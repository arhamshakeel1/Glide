import Foundation

public enum ActionFamily: String, CaseIterable, Sendable {
    case playback = "Playback", display = "Display", macOS = "macOS", editing = "Editing"
    case navigation = "Navigation", open = "Open", custom = "Custom"
}
public enum ParamKind: Sendable { case none, level, key, text, app, file, folder, url, shortcut }
/// Whether an action must land in the app that was in front when the touch began.
public enum TargetPolicy: Sendable { case system, foregroundApp }
public enum ActionRisk: Int, Comparable, Sendable {
    case normal, sensitive
    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

public struct ActionSpec: Identifiable, Sendable {
    public let id: String, title: String, symbol: String
    public let family: ActionFamily, param: ParamKind, target: TargetPolicy, risk: ActionRisk
    /// Allowed in a custom slider pair. Actions with a lasting or costly effect are not repeatable.
    public let repeatable: Bool
    /// Fixed keystroke for actions that are delivered as a shortcut.
    public let key: KeyStroke?
}

public enum ActionCatalog {
    public static let all: [ActionSpec] = {
        func a(_ id: String, _ t: String, _ s: String, _ f: ActionFamily, _ p: ParamKind = .none, app: Bool = false,
               risk: ActionRisk = .normal, rep: Bool = true, key: String? = nil) -> ActionSpec {
            ActionSpec(id: id, title: t, symbol: s, family: f, param: p, target: app ? .foregroundApp : .system,
                       risk: risk, repeatable: rep, key: key.map(KeyStroke.init(parsing:)))
        }
        return [
            a("previousTrack", "Previous Track", "backward.fill", .playback),
            a("playPause", "Play or Pause", "playpause.fill", .playback, rep: false),
            a("nextTrack", "Next Track", "forward.fill", .playback),
            a("volumeUp", "Volume Up", "speaker.plus", .playback),
            a("volumeDown", "Volume Down", "speaker.minus", .playback),
            a("setVolume", "Set Volume", "speaker.wave.2", .playback, .level),
            a("toggleMute", "Mute or Unmute", "speaker.slash", .playback, rep: false),

            a("brightnessUp", "Brightness Up", "sun.max", .display),
            a("brightnessDown", "Brightness Down", "sun.min", .display),
            a("setBrightness", "Set Brightness", "sun.max.circle", .display, .level),
            a("sleepDisplay", "Sleep Display", "moon.zzz", .display, risk: .sensitive, rep: false),
            a("lockScreen", "Lock Screen", "lock", .display, risk: .sensitive, rep: false),
            a("screenshotScreen", "Screenshot of Screen", "camera.viewfinder", .display, rep: false),
            a("screenshotSelection", "Screenshot of Selection", "rectangle.dashed", .display, rep: false),
            a("screenshotWindow", "Screenshot of Window", "macwindow.badge.plus", .display, rep: false),
            a("screenshotToolbar", "Screenshot Toolbar", "camera.on.rectangle", .display, rep: false),

            a("missionControl", "Mission Control", "rectangle.3.group", .macOS, rep: false),
            a("appWindows", "Application Windows", "macwindow.on.rectangle", .macOS, rep: false),
            a("showDesktop", "Show Desktop", "menubar.dock.rectangle", .macOS, rep: false),
            a("spotlight", "Spotlight", "magnifyingglass", .macOS, rep: false),

            a("copy", "Copy", "doc.on.doc", .editing, app: true, rep: false, key: "cmd+c"),
            a("paste", "Paste", "doc.on.clipboard", .editing, app: true, rep: false, key: "cmd+v"),
            a("cut", "Cut", "scissors", .editing, app: true, rep: false, key: "cmd+x"),
            a("undo", "Undo", "arrow.uturn.backward", .editing, app: true, key: "cmd+z"),
            a("redo", "Redo", "arrow.uturn.forward", .editing, app: true, key: "cmd+shift+z"),
            a("selectAll", "Select All", "selection.pin.in.out", .editing, app: true, rep: false, key: "cmd+a"),

            a("newTab", "New Tab", "plus.square.on.square", .navigation, app: true, rep: false, key: "cmd+t"),
            a("closeTab", "Close Tab", "xmark.square", .navigation, app: true, rep: false, key: "cmd+w"),
            a("nextTab", "Next Tab", "arrow.right.square", .navigation, app: true),
            a("previousTab", "Previous Tab", "arrow.left.square", .navigation, app: true),
            a("back", "Back", "chevron.left", .navigation, app: true, key: "cmd+["),
            a("forward", "Forward", "chevron.right", .navigation, app: true, key: "cmd+]"),
            a("reload", "Reload", "arrow.clockwise", .navigation, app: true, rep: false, key: "cmd+r"),
            a("minimize", "Minimize Window", "minus.rectangle", .navigation, app: true, rep: false),
            a("fullScreen", "Toggle Full Screen", "arrow.up.left.and.arrow.down.right", .navigation, app: true, rep: false),
            a("hideApp", "Hide App", "eye.slash", .navigation, app: true, rep: false, key: "cmd+h"),
            a("nextWindow", "Next Window of App", "macwindow.stack", .navigation, app: true, key: "cmd+`"),
            a("previousApp", "Switch to Previous App", "rectangle.2.swap", .navigation, rep: false),
            a("reopenTab", "Reopen Closed Tab", "arrow.uturn.left.square", .navigation, app: true, rep: false, key: "cmd+shift+t"),
            a("reader", "Safari Reader", "doc.plaintext", .navigation, app: true, rep: false, key: "cmd+shift+r"),
            a("tabOverview", "Safari Tab Overview", "square.grid.2x2", .navigation, app: true, rep: false, key: "cmd+shift+\\"),

            a("tileFill", "Fill Desktop with Window", "macwindow", .navigation, app: true, rep: false, key: "fn+ctrl+f"),
            a("tileLeft", "Window to Left Half", "rectangle.lefthalf.filled", .navigation, app: true, rep: false, key: "fn+ctrl+left"),
            a("tileRight", "Window to Right Half", "rectangle.righthalf.filled", .navigation, app: true, rep: false, key: "fn+ctrl+right"),
            a("tileTop", "Window to Top Half", "rectangle.tophalf.filled", .navigation, app: true, rep: false, key: "fn+ctrl+up"),
            a("tileBottom", "Window to Bottom Half", "rectangle.bottomhalf.filled", .navigation, app: true, rep: false, key: "fn+ctrl+down"),
            a("tileCenter", "Center Window", "rectangle.center.inset.filled", .navigation, app: true, rep: false, key: "fn+ctrl+c"),
            a("tileRestore", "Window Back to Previous Size", "arrow.uturn.backward.square", .navigation, app: true, rep: false, key: "fn+ctrl+r"),

            a("openApp", "Open App", "app", .open, .app, rep: false),
            a("openFile", "Open File", "doc", .open, .file, rep: false),
            a("openFolder", "Open Folder", "folder", .open, .folder, rep: false),
            a("openURL", "Open Link", "link", .open, .url, rep: false),

            a("keystroke", "Keyboard Shortcut", "command", .custom, .key, app: true),
            a("typeText", "Type Text", "character.cursor.ibeam", .custom, .text, app: true, risk: .sensitive, rep: false),
            a("runShortcut", "Run Shortcut", "square.2.layers.3d", .custom, .shortcut, risk: .sensitive, rep: false),
        ]
    }()
    /// What to offer first in a layout for this app. Everything else stays one search away.
    public static func suggested(for bundleID: String?, repeatableOnly: Bool = false) -> [ActionSpec] {
        let id = (bundleID ?? "").lowercased(), ids: [String]
        if ["safari", "chrome", "brave", "firefox", "edgemac", "browser", "opera", "vivaldi", "kagi"].contains(where: { id.hasSuffix($0) || id.hasSuffix("." + $0) }) { ids = ["back", "forward", "reload", "newTab", "closeTab", "nextTab", "previousTab"] }
        else if ["music", "client", "tv", "vlc", "iina"].contains(where: { id.hasSuffix("." + $0) }) { ids = ["playPause", "previousTrack", "nextTrack", "toggleMute", "fullScreen"] }
        else if !id.isEmpty { ids = ["copy", "paste", "undo", "redo", "nextTab", "previousTab", "fullScreen"] }
        else { ids = ["playPause", "previousTrack", "nextTrack", "toggleMute", "missionControl", "screenshotSelection", "previousApp"] }
        return ids.compactMap { spec($0) }.filter { !repeatableOnly || $0.repeatable }
    }
    /// One line on what it does and where it works, for the moment before choosing it.
    public static func effect(_ s: ActionSpec) -> String {
        switch s.id {
        case "previousTrack", "playPause", "nextTrack": "Sends the media key. The player that macOS considers current answers."
        case "toggleMute": "Mutes the sound output, or turns it back on. Shows which."
        case "reader", "tabOverview": "Works in Safari only."
        case "openApp", "openFile", "openFolder", "openURL": "Opens it, whichever app is in front."
        case "typeText": "Types into the text field you are in, and nowhere else."
        case "runShortcut": "Runs one of your shortcuts from the Shortcuts app."
        case let i where i.hasPrefix("tile"): "Uses macOS window tiling on the front window. Needs macOS 15 or later."
        default: s.key.map { "Sends \($0.display) to the app in front." } ?? (s.target == .foregroundApp ? "Acts on the app in front." : "Works in every app.")
        }
    }
    private static let index = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
    public static func spec(_ id: String) -> ActionSpec? { index[id] }

    public static func title(for b: ActionBinding) -> String {
        guard let s = spec(b.id) else { return "Unsupported action (\(b.id))" }
        let base = L(s.title), p = b.params
        switch s.param {
        case .level: return p.value.map { "\(base) to \(Int(($0 * 100).rounded()))%" } ?? base
        case .key: return p.key?.display ?? base
        case .text: return p.text.map { "Type “\($0.prefix(18))\($0.count > 18 ? "…" : "")”" } ?? base
        case .app: return p.name.map { "Open \($0)" } ?? p.bundleID ?? base
        case .file, .folder: return p.path.map { "Open \(($0 as NSString).lastPathComponent)" } ?? base
        case .url: return p.url.flatMap { URL(string: $0)?.host }.map { "Open \($0)" } ?? base
        case .shortcut: return p.name.map { "Run “\($0)”" } ?? base
        case .none: return base
        }
    }

    /// nil when the binding can be executed as configured, otherwise what is missing.
    public static func problem(with b: ActionBinding) -> String? {
        guard let s = spec(b.id) else { return "This version of Glide doesn’t know the action “\(b.id)”. Choose another action to replace it." }
        let p = b.params
        switch s.param {
        case .none: return nil
        case .level: return p.value.map { $0.isFinite && (0...1).contains($0) } == true ? nil : "Choose a level."
        case .key: return p.key?.isValid == true ? nil : "Record a keyboard shortcut."
        case .text: return p.text?.isEmpty == false ? nil : "Enter the text to type."
        case .app: return p.bundleID?.isEmpty == false ? nil : "Choose an app."
        case .file: return p.path?.isEmpty == false ? nil : "Choose a file."
        case .folder: return p.path?.isEmpty == false ? nil : "Choose a folder."
        case .url: return p.url.flatMap(validatedURL) != nil ? nil : "Enter a complete http, https or mailto link."
        case .shortcut: return p.name?.isEmpty == false ? nil : "Choose a shortcut."
        }
    }

    public static func validatedURL(_ s: String) -> URL? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count <= 2048, !t.contains(where: { $0.isWhitespace || $0.isNewline }), let u = URL(string: t), let scheme = u.scheme?.lowercased() else { return nil }
        switch scheme {
        case "http", "https": return u.host?.isEmpty == false ? u : nil
        case "mailto": return t.count > 7 ? u : nil
        default: return nil
        }
    }
}

public enum SliderKind: String, CaseIterable, Codable, Sendable {
    case volume, brightness, keyboardLight, scroll, zoom, switchApps, switchTabs, switchDesktops, undoRedo, seek, skipVideo, mediaStrip, customPair
    public var title: String {
        switch self {
        case .volume: "Volume"; case .brightness: "Brightness"; case .keyboardLight: "Keyboard Light"; case .scroll: "Scroll"
        case .zoom: "Zoom"; case .switchApps: "Switch Apps"; case .switchTabs: "Switch Tabs"; case .switchDesktops: "Switch Desktops"
        case .undoRedo: "Undo and Redo"; case .seek: "Seek in Track"; case .skipVideo: "Skip Through Video"; case .mediaStrip: "Media Strip"; case .customPair: "Two Actions of Your Own"
        }
    }
    public var symbol: String {
        switch self {
        case .volume: "speaker.wave.2.fill"; case .brightness: "sun.max.fill"; case .keyboardLight: "light.max"; case .scroll: "arrow.up.and.down"
        case .zoom: "plus.magnifyingglass"; case .switchApps: "square.stack.3d.up"; case .switchTabs: "square.on.square"
        case .switchDesktops: "rectangle.split.3x1"; case .undoRedo: "arrow.uturn.backward.circle"; case .seek: "waveform"; case .skipVideo: "forward.frame"; case .mediaStrip: "playpause"; case .customPair: "plusminus"
        }
    }
    public var detail: String {
        switch self {
        case .volume: "Changes the current output device. Starts from its real level."
        case .brightness: "Changes the display the pointer is on, when that display supports it."
        case .keyboardLight: "Changes the keyboard backlight on Macs that have one."
        case .scroll: "Scrolls the window under the pointer."
        case .zoom: "Sends the app’s own Zoom In and Zoom Out shortcuts, usually ⌘+ and ⌘−. What zooms is up to the app."
        case .switchApps: "Steps through open apps in a fixed order."
        case .switchTabs: "Steps through tabs with the app’s own shortcut."
        case .switchDesktops: "Moves between desktops with the shortcuts set in System Settings."
        case .undoRedo: "Down undoes, up redoes, one change per step."
        case .seek: "Moves through the track in Music or Spotify. The whole edge is the whole track. macOS asks once before Glide can control them."
        case .skipVideo: "Moves through the video in front. On YouTube the whole edge is the whole video. Elsewhere it skips in the player’s own steps."
        case .mediaStrip: "Tap the left, middle or right third for previous, play or pause, and next. Slide to skip through a video, or to change track."
        case .customPair: "Runs one action each way."
        }
    }
    /// Fraction of the rail travelled per step at sensitivity 1.
    public var stepTravel: Double {
        switch self {
        case .volume, .brightness, .keyboardLight: 1.0 / 32
        case .scroll: 1.0 / 40
        case .zoom: 0.10
        case .switchApps, .switchTabs: 0.11
        case .switchDesktops: 0.25
        case .undoRedo: 0.14
        case .seek, .skipVideo, .mediaStrip: 0.05
        case .customPair: 0.2
        }
    }
    /// Shortest time between accepted steps. Extra travel is dropped, never queued.
    public var minimumInterval: Double {
        switch self {
        case .volume, .brightness, .keyboardLight, .scroll: 0
        case .zoom: 0.06
        case .switchApps, .switchTabs: 0.10
        case .switchDesktops: 0.45
        case .undoRedo: 0.22
        case .seek, .skipVideo, .mediaStrip: 0.05
        case .customPair: 0.25
        }
    }
    /// Allowed without holding the key, when the owner turns that on. Nothing that edits, switches or types.
    public var worksWithoutKey: Bool { switch self { case .volume, .brightness, .keyboardLight, .seek, .skipVideo, .mediaStrip: true; default: false } }
    /// Every small movement counts, not only whole steps.
    public var isContinuous: Bool { self == .scroll || spans }
    /// The whole edge stands for the whole track or video, where its length is known.
    public var spans: Bool { self == .seek || self == .skipVideo || self == .mediaStrip }
    /// Has a level that can take quarter steps.
    public var isGraded: Bool { self == .volume || self == .brightness || self == .keyboardLight }
    public var followsFocus: Bool { self == .switchApps || self == .switchDesktops }
    public var hasLevel: Bool { self == .volume || self == .brightness || self == .keyboardLight || self == .seek }
}

/// Localized string lookup. English text is the key.
public func L(_ s: String) -> String { Bundle.main.localizedString(forKey: s, value: s, table: nil) }
