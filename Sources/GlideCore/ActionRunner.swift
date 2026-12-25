import Foundation
import PadCore

public struct AppBindings {
    /// Apps whose tab order is not on ⌃⇥, or where ⌃⇥ means "recently used".
    static let bracketTabs: Set<String> = ["com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "com.apple.dt.Xcode", "com.apple.Terminal", "com.apple.finder", "com.apple.Safari"]
    public static func tab(next: Bool, bundleID: String?) -> KeyStroke {
        if let b = bundleID, bracketTabs.contains(b) { return KeyStroke(next ? "]" : "[", command: true, shift: true) }
        return KeyStroke("tab", control: true, shift: !next)
    }
    /// Apps where ⌘+ and ⌘− mean something else, such as text size in Pages.
    static let zoomKeys: [String: (String, String)] = [
        "com.apple.iWork.Pages": ("cmd+shift+.", "cmd+shift+,"), "com.apple.iWork.Keynote": ("cmd+shift+.", "cmd+shift+,"),
        "com.apple.iWork.Numbers": ("cmd+shift+.", "cmd+shift+,"), "com.apple.Notes": ("cmd+shift+.", "cmd+shift+,"),
        "com.adobe.PremierePro": ("=", "-"), "com.adobe.AfterEffects": (".", ","), "com.apple.logic10": ("cmd+right", "cmd+left"),
        "com.microsoft.Excel": ("cmd+opt+=", "cmd+opt+-"),
    ]
    public static func zoom(in up: Bool, bundleID: String?) -> KeyStroke {
        let pair = bundleID.flatMap { id in zoomKeys.first { id == $0.key || id.hasPrefix($0.key + ".") }?.value } ?? ("cmd+=", "cmd+-")
        return KeyStroke(parsing: up ? pair.0 : pair.1)
    }
    /// Exact browser identifiers. Helpers, web apps and lookalikes are not browsers here.
    static let browsers = ["com.apple.Safari", "com.apple.SafariTechnologyPreview", "com.google.Chrome", "com.brave.Browser", "org.mozilla.firefox", "com.microsoft.edgemac", "company.thebrowser.Browser", "company.thebrowser.dia", "com.operasoftware.Opera", "com.vivaldi.Vivaldi", "com.kagi.kagimacOS", "org.chromium.Chromium"]
    static let skipKeys: [String: String] = ["com.colliderli.iina": "", "com.apple.TV": "cmd+shift+", "org.videolan.vlc": "cmd+opt+"]
    /// Skipping sends arrow keys, which would move a text cursor or selection elsewhere. So only known video players, and
    /// browsers once the owner has allowed them.
    public static func skip(forward: Bool, bundleID: String?, browsers allowed: Bool) -> KeyStroke? {
        guard let id = bundleID else { return nil }
        let prefix = skipKeys[id] ?? (allowed && browsers.contains(id) ? "" : nil)
        return prefix.map { KeyStroke(parsing: $0 + (forward ? "right" : "left")) }
    }
    static let safari: Set<String> = ["com.apple.Safari", "com.apple.SafariTechnologyPreview"]
}

/// Maps bindings and slider steps to the system port. Runs on one serial queue.
public final class ActionRunner: @unchecked Sendable {
    public let port: SystemPort
    /// Read again at every step, right before a key would be sent.
    var browserVideo: @Sendable () -> Bool = { false }
    /// Whether the owner lets Glide read the time of the focused video.
    var videoTime: @Sendable () -> Bool = { false }
    public init(port: SystemPort) { self.port = port }

    /// `valid` is evaluated immediately before anything is sent.
    public func run(_ b: ActionBinding, target: Target, valid: () -> Bool = { true }) -> Outcome {
        guard let spec = ActionCatalog.spec(b.id) else { return .unavailable(ActionCatalog.problem(with: b)!) }
        if let p = ActionCatalog.problem(with: b) { return .unavailable("\(L(spec.title)): \(p)") }
        guard valid() else { return .stale }
        if spec.target == .foregroundApp {
            let now = port.frontmost
            guard now.pid == target.pid, now.pid != 0 else { return .stale }
        }
        let p = b.params
        switch b.id {
        case "previousTrack": return port.media(18)
        case "playPause": return port.media(16)
        case "nextTrack": return port.media(17)
        case "volumeUp": return nudge(.volume, 1.0 / 16)
        case "volumeDown": return nudge(.volume, -1.0 / 16)
        case "setVolume": return port.setLevel(.volume, p.value!)
        case "toggleMute": return port.toggleMute()
        case "brightnessUp": return nudge(.display, 1.0 / 16)
        case "brightnessDown": return nudge(.display, -1.0 / 16)
        case "setBrightness": return port.setLevel(.display, p.value!)
        case "sleepDisplay": return port.sleepDisplay()
        case "lockScreen": return port.lockScreen()
        case "screenshotScreen": return port.systemShortcut(.screenshotScreen, thenSpace: false)
        case "screenshotSelection": return port.systemShortcut(.screenshotSelection, thenSpace: false)
        case "screenshotWindow": return port.systemShortcut(.screenshotSelection, thenSpace: true)
        case "screenshotToolbar": return port.systemShortcut(.screenshotToolbar, thenSpace: false)
        case "missionControl": return port.dock("com.apple.expose.awake", fallback: .missionControl)
        case "appWindows": return port.dock("com.apple.expose.front.awake", fallback: .appWindows)
        case "showDesktop": return port.dock("com.apple.showdesktop.awake", fallback: .showDesktop)
        case "spotlight": return port.systemShortcut(.spotlight, thenSpace: false)
        case "nextTab", "previousTab": return port.keystroke(AppBindings.tab(next: b.id == "nextTab", bundleID: target.bundleID))
        case "minimize": return port.minimize(target)
        case "fullScreen": return port.toggleFullScreen(target)
        case "previousApp":
            guard let a = port.previousApp() else { return .failed("No other app is open.") }
            return port.activate(a)
        case "reader", "tabOverview":
            guard AppBindings.safari.contains(target.bundleID ?? "") else { return .unavailable("This works in Safari only.") }
            return port.keystroke(spec.key!)
        case "openApp": return port.openApp(bundleID: p.bundleID!)
        case "openFile", "openFolder": return port.openPath(p.path!)
        case "openURL": return port.openURL(ActionCatalog.validatedURL(p.url!)!)
        case "keystroke": return port.keystroke(p.key!)
        case "typeText": return port.type(p.text!, into: target, while: valid)
        case "runShortcut": return port.runShortcut(p.name!)
        default:
            guard let key = spec.key else { return .unavailable("“\(L(spec.title))” has no executor.") }
            return port.keystroke(key)
        }
    }
    private func nudge(_ k: LevelKind, _ d: Double) -> Outcome {
        guard let now = port.level(k) else { return port.setLevel(k, 0.5).problem.map(Outcome.unavailable) ?? .unavailable("The current level can’t be read.") }
        let v = min(max(now + d, 0), 1)
        return v == now ? .limit(now) : port.setLevel(k, v)
    }

    // MARK: Sliders

    /// State for one slide, created at its first movement. Only ever touched on the one queue its slider runs on.
    public final class Slide: @unchecked Sendable {
        public let kind: SliderKind, rail: RailID, target: Target, config: Rail
        var wanted: Double?, accepted: Double?
        var apps: [AppRef] = [], index = 0
        var track: (position: Double, duration: Double, player: String)?
        var scrollCarry = 0.0, scrolled = false
        /// Steps sent so far, right minus left. The honest number to show where the real time isn't known.
        public internal(set) var count = 0
        var swiped = 0, changedTrack = false
        /// Set while the length is known: a YouTube video in a browser, or a track in Music or Spotify.
        var span: SeekSpan?, lastSent = -10.0
        /// Seconds per key, where that is known.
        public internal(set) var seconds: Double?
        init(kind: SliderKind, rail: RailID, target: Target, config: Rail) { self.kind = kind; self.rail = rail; self.target = target; self.config = config }
    }
    /// Returns nil with a reason when the slider can't work here.
    public func begin(_ kind: SliderKind, rail: RailID, config: Rail, target: Target) -> (Slide, Outcome) {
        let s = Slide(kind: kind, rail: rail, target: target, config: config)
        switch kind {
        case .volume, .brightness, .keyboardLight:
            let k = Self.levelKind(kind)
            guard let v = port.level(k) else { return (s, port.setLevel(k, .nan)) }
            s.wanted = v; s.accepted = v
            return (s, .level(v))
        case .switchApps:
            s.apps = port.runningApps()
            s.index = s.apps.firstIndex { $0.pid == port.frontmost.pid } ?? 0
            return (s, s.apps.count > 1 ? .done : .unavailable("Only one app is open."))
        case .seek:
            s.track = port.playback()
            guard let t = s.track, let c = VideoClock(t.position, t.duration) else { return (s, .unavailable("Seeking works while Music or Spotify has a track open, once you allow Glide to control it.")) }
            s.span = SeekSpan(c); return (s, .time(c))
        case .skipVideo, .mediaStrip:
            if kind == .mediaStrip, config.swipeTracks { return (s, .done) }
            guard AppBindings.skip(forward: true, bundleID: target.bundleID, browsers: browserVideo()) != nil else {
                // Outside a player a slide along the bottom simply does nothing. Only a browser says that it needs a switch.
                return (s, target.bundleID.map(AppBindings.browsers.contains) == true ? .unavailable(Self.browsersOff) : .stale)
            }
            if port.typingInField(target) == true { return (s, .unavailable(Self.textActive)) }
            guard let id = target.bundleID, AppBindings.browsers.contains(id) else { return (s, .done) }
            // A browser's name proves nothing about where its keys go, so the player itself has to have the keyboard.
            guard case .player(let c, let step) = port.videoFocus(target, clock: videoTime()) else { return (s, .unavailable(Self.focusVideo)) }
            s.seconds = step
            if let c, step != nil { s.span = SeekSpan(c); return (s, .time(c)) }
            return (s, .done)
        default: return (s, .done)
        }
    }
    static let focusVideo = "Focus the video first. Click it once, then slide. Nothing was sent."
    static let textActive = "A text field is active, so nothing was sent. Click the video first."
    static let browsersOff = "Skipping in browsers is off. Turn it on in Edges."
    /// Reasons a slide found no video. They wait in the menu panel and never pop up, because Glide can't tell a page
    /// without a video from one whose video isn't selected.
    static let hushed: Set<String> = [focusVideo, textActive, browsersOff]
    private static func levelKind(_ k: SliderKind) -> LevelKind { k == .volume ? .volume : k == .brightness ? .display : .keyboard }

    public func step(_ s: Slide, steps: Int, delta: Double, valid: () -> Bool) -> Outcome {
        guard valid() else { return .stale }
        let up = steps > 0
        if !s.kind.followsFocus, [.zoom, .switchTabs, .undoRedo, .skipVideo].contains(s.kind) || s.kind == .mediaStrip && !s.config.swipeTracks, port.frontmost.pid != s.target.pid || s.target.pid == 0 { return .stale }
        switch s.kind {
        case .volume, .brightness, .keyboardLight:
            guard steps != 0 else { return .done }
            let k = Self.levelKind(s.kind)
            guard let now = port.level(k), var from = s.wanted else { return port.setLevel(k, .nan) }
            // Someone else changed it, or the output device did. Continue from the real level.
            if let a = s.accepted, abs(now - a) > 0.03 { from = now }
            let v = min(max(from + Double(steps) / 32, 0), 1)
            if abs(v - from) < 1e-6 { return .limit(now) }
            let r = port.setLevel(k, v)
            if r.succeeded { s.wanted = v; s.accepted = port.level(k) ?? v }
            return r
        case .scroll:
            // One step is 1/40 of the rail and about 36 points of content.
            s.scrollCarry += delta * 36
            let px = s.scrollCarry.rounded(.towardZero)
            guard px != 0 else { return .done }
            s.scrollCarry -= px
            let sign: Double = port.naturalScrolling ? -1 : 1
            let v = Int32(max(-4000, min(4000, px * sign)))
            // Horizontal content follows the finger to the right with natural scrolling, as on the pad itself.
            s.rail == .bottom ? port.scroll(dx: -v, dy: 0, phase: s.scrolled ? 2 : 1) : port.scroll(dx: 0, dy: v, phase: s.scrolled ? 2 : 1)
            s.scrolled = true
            return .done
        case .zoom: return steps == 0 ? .done : port.keystroke(AppBindings.zoom(in: up, bundleID: s.target.bundleID))
        case .switchTabs: return steps == 0 ? .done : port.keystroke(AppBindings.tab(next: up, bundleID: s.target.bundleID))
        case .mediaStrip where s.config.swipeTracks:
            // One track for a whole swipe, however long it is.
            s.swiped += steps
            guard !s.changedTrack, s.swiped >= 3 || s.swiped <= -3 else { return .stale }
            s.changedTrack = true; s.count = s.swiped.signum()
            return port.media(s.count > 0 ? 17 : 18)
        case .skipVideo, .mediaStrip:
            guard steps != 0, let k = AppBindings.skip(forward: up, bundleID: s.target.bundleID, browsers: browserVideo()) else { return .stale }
            // Asked again before every single key: a click into a comment meanwhile must end it.
            if let id = s.target.bundleID, AppBindings.browsers.contains(id) {
                guard case .player = port.videoFocus(s.target, clock: false) else { return .unavailable(Self.focusVideo) }
                guard valid(), port.frontmost.pid == s.target.pid else { return .stale }
            }
            let r = port.keystroke(k); if r.succeeded { s.count += up ? 1 : -1 }; return r
        case .undoRedo: return steps == 0 ? .done : port.keystroke(KeyStroke("z", command: true, shift: up))
        case .switchDesktops: return steps == 0 ? .done : port.systemShortcut(up ? .spaceRight : .spaceLeft, thenSpace: false)
        case .switchApps:
            guard steps != 0, !s.apps.isEmpty else { return .done }
            let i = s.index + steps.signum()
            guard s.apps.indices.contains(i) else { return .limit(nil) }
            s.index = i
            return port.activate(s.apps[i])
        case .seek: return .done        // handled by `drag`
        case .customPair:
            guard steps != 0 else { return .done }
            guard let b = up ? s.config.positive : s.config.negative else { return .unavailable("Choose an action for this direction.") }
            guard ActionCatalog.spec(b.id)?.repeatable == true else { return .unavailable("“\(ActionCatalog.title(for: b))” can’t be repeated from a slider.") }
            return run(b, target: s.target, valid: valid)
        }
    }
    /// While sliding, the player follows about three times a second. That is often enough to see where you are, and leaves
    /// it time to load.
    static let follow = 0.3
    /// For a slider whose edge stands for the whole length. `share` is the part of the pad's width moved since the last
    /// call. `last` is the lift: whatever is still missing is sent then. Returns what to show.
    func drag(_ s: Slide, share: Double, free: Bool, last: Bool, now: Double, valid: () -> Bool) -> Outcome {
        guard valid(), s.span != nil else { return .stale }
        s.span!.move(share, free: free)
        guard s.span!.wants, last || now - s.lastSent >= Self.follow else {
            if last, s.kind != .seek, s.count > 0, now - s.lastSent < 1 { s.span!.land() }       // as close as the player's steps allow
            return .time(s.span!.shown)
        }
        s.lastSent = now
        if s.kind == .seek {
            guard let t = s.track else { return .stale }
            let v = s.span!.target; if v == t.position { return .time(s.span!.shown) }
            let r = port.seek(to: v, player: t.player); guard r.succeeded else { return r }
            s.track!.position = v; s.span!.told(); return .time(s.span!.shown)
        }
        guard videoTime(), browserVideo() else { return .stale }
        guard port.frontmost.pid == s.target.pid, s.target.pid != 0 else { return .stale }
        guard case .player(let c?, _) = port.videoFocus(s.target, clock: true) else { return .unavailable(Self.focusVideo) }
        guard s.span!.heard(c) else { return .unavailable("The video changed, so nothing more was sent. Slide again.") }
        if let bad = send(s, valid) { return bad }
        if last { s.span!.land() }
        return .time(s.span!.shown)
    }
    /// Nil when everything went out.
    private func send(_ s: Slide, _ valid: () -> Bool) -> Outcome? {
        for k in s.span!.plan {
            // Asked again before every single key: a click into a comment meanwhile must end it.
            guard case .player = port.videoFocus(s.target, clock: false) else { return .unavailable(Self.focusVideo) }
            guard valid(), port.frontmost.pid == s.target.pid else { return .stale }
            let r = port.keystroke(k.stroke); guard r.succeeded else { return r }
            s.count += 1; s.span!.sent(k)
        }
        s.span!.told(); return nil
    }
    /// A moment after a slide in a video ended: what the player says now, if it is still the one being watched.
    /// If the player ended up somewhere else, because it had told an old time before, it is corrected once.
    func settled(_ s: Slide, valid: () -> Bool = { true }) -> VideoClock? {
        guard s.kind != .seek, s.span != nil, videoTime(), browserVideo(), port.frontmost.pid == s.target.pid, case .player(let c?, _) = port.videoFocus(s.target, clock: true) else { return nil }
        let off = c.position - s.span!.target
        if s.count > 0, off > 4 || off < -4, s.span!.heard(c), s.span!.confirmed { if send(s, valid) == nil { s.span!.land(); return s.span!.shown } }
        s.span?.settle(c); return c
    }
    public func end(_ s: Slide) {
        if s.kind == .scroll, s.scrolled { port.scroll(dx: 0, dy: 0, phase: 4) }
    }
}
