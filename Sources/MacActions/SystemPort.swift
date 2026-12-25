import AppKit
import ApplicationServices
import Carbon.HIToolbox
import GlideCore
import PadCore
import TouchBridge

/// Most recently used apps, kept from activation notifications.
public final class AppHistory: @unchecked Sendable {
    public static let shared = AppHistory()
    private let lock = NSLock()
    private var pids: [pid_t] = []
    private var tokens: [NSObjectProtocol] = []
    public func start() {
        guard tokens.isEmpty else { return }
        let c = NSWorkspace.shared.notificationCenter
        if let a = NSWorkspace.shared.frontmostApplication { note(a) }
        tokens.append(c.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: nil) { [weak self] n in
            if let a = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication { self?.note(a) }
        })
    }
    private func note(_ a: NSRunningApplication) {
        guard a.activationPolicy == .regular, a.processIdentifier != getpid() else { return }
        lock.lock(); pids.removeAll { $0 == a.processIdentifier }; pids.insert(a.processIdentifier, at: 0); pids = Array(pids.prefix(20)); lock.unlock()
    }
    public var previous: NSRunningApplication? {
        lock.lock(); let list = pids; lock.unlock()
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        return list.lazy.filter { $0 != front }.compactMap { NSRunningApplication(processIdentifier: $0) }.first { !$0.isTerminated }
    }
}

public final class LiveSystem: SystemPort, @unchecked Sendable {
    public init() {}
    static let needsAccess = "Glide needs permission to send this. Open Privacy & Diagnostics to grant it."
    private var canPost: Bool { AXIsProcessTrusted() || CGPreflightPostEventAccess() }

    public var frontmost: Target {
        let a = NSWorkspace.shared.frontmostApplication
        return Target(pid: a?.processIdentifier ?? 0, bundleID: a?.bundleIdentifier)
    }
    public func typingInField(_ t: Target) -> Bool? {
        guard AXIsProcessTrusted() else { return nil }
        let app = AXUIElementCreateApplication(t.pid); AXUIElementSetMessagingTimeout(app, 0.15)
        var f: CFTypeRef?, v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &f) == .success, let f, CFGetTypeID(f) == AXUIElementGetTypeID() else { return nil }
        guard AXUIElementCopyAttributeValue(f as! AXUIElement, kAXRoleAttribute as CFString, &v) == .success, let role = v as? String else { return nil }
        return [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role)
    }
    private static func text(_ e: AXUIElement, _ a: String) -> String? { var v: CFTypeRef?; return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v as? String : nil }
    private static func number(_ e: AXUIElement, _ a: String) -> Double? { var v: CFTypeRef?; return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? (v as? NSNumber)?.doubleValue : nil }
    private static func pageNames(_ e: AXUIElement) -> [String] { var v: CFTypeRef?; AXUIElementCopyAttributeValue(e, "AXDOMClassList" as CFString, &v); return (v as? [String] ?? []) + [text(e, "AXDOMIdentifier") ?? ""] }
    /// Walks from the focused control up to its page, reading only what kind of control each step is and its page name. No
    /// text, title, address or history is asked for. With `clock`, the player's own position control gives three numbers.
    public func videoFocus(_ t: Target, clock: Bool) -> VideoFocus {
        guard AXIsProcessTrusted() else { return .unknown }
        let app = AXUIElementCreateApplication(t.pid); AXUIElementSetMessagingTimeout(app, 0.15)
        var f: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &f) == .success, let f, CFGetTypeID(f) == AXUIElementGetTypeID() else { return .unknown }
        var e = f as! AXUIElement, chain: [VideoFocusRule.Step] = [], player: AXUIElement?
        // A browser that answers slowly is a browser nothing can be known about.
        let end = ProcessInfo.processInfo.systemUptime + 0.25
        for _ in 0..<VideoFocusRule.depth {
            guard ProcessInfo.processInfo.systemUptime < end else { return .unknown }
            AXUIElementSetMessagingTimeout(e, 0.1)
            let s = VideoFocusRule.Step(role: Self.text(e, kAXRoleAttribute) ?? "", names: Self.pageNames(e)); chain.append(s)
            if VideoFocusRule.isPlayer(s) { player = e; break }
            var p: CFTypeRef?
            guard s.role != "AXWebArea", AXUIElementCopyAttributeValue(e, kAXParentAttribute as CFString, &p) == .success, let p, CFGetTypeID(p) == AXUIElementGetTypeID() else { break }
            e = p as! AXUIElement
        }
        let answer = VideoFocusRule.judge(chain)
        guard case .player(_, let step?) = answer, clock, let player, let c = Self.clock(in: player) else { return answer }
        return .player(c, step: step)
    }
    /// The position control inside a player, found within a small, fixed amount of looking.
    private static func clock(in player: AXUIElement) -> VideoClock? {
        var queue = [player], seen = 0; let end = ProcessInfo.processInfo.systemUptime + 0.2
        while !queue.isEmpty, seen < 160, ProcessInfo.processInfo.systemUptime < end {
            let e = queue.removeFirst(); seen += 1; AXUIElementSetMessagingTimeout(e, 0.1)
            if text(e, kAXRoleAttribute) == kAXSliderRole, pageNames(e).contains(VideoFocusRule.position) {
                guard let p = number(e, kAXValueAttribute), let d = number(e, kAXMaxValueAttribute), number(e, kAXMinValueAttribute) ?? 0 == 0 else { return nil }
                return VideoClock(p, d)
            }
            var k: CFTypeRef?; AXUIElementCopyAttributeValue(e, kAXChildrenAttribute as CFString, &k); queue += k as? [AXUIElement] ?? []
        }
        return nil
    }
    public var isMuted: Bool? { AudioOutput()?.isMuted }
    public func watchSound(_ changed: @escaping @Sendable () -> Void) -> () -> Void { let w = SoundWatch(changed); return { w.stop() } }
    public func keystroke(_ k: KeyStroke) -> Outcome {
        guard canPost else { return .unavailable(Self.needsAccess) }
        guard let code = KeyboardMap.shared.keyCode(for: k) else { return .unavailable("The current keyboard layout has no “\(k.key)” key.") }
        KeySynth.post(KeySynth.events(code: code, flags: KeySynth.flags(for: k, code: code)))
        return .done
    }
    public func systemShortcut(_ id: SystemShortcutID, thenSpace: Bool) -> Outcome {
        guard canPost else { return .unavailable(Self.needsAccess) }
        guard let s = SystemShortcut.lookup(id) else { return .unavailable("This shortcut is turned off in System Settings › Keyboard › Keyboard Shortcuts.") }
        KeySynth.post(KeySynth.events(code: s.code, flags: CGEventFlags(rawValue: s.flags)))
        if thenSpace { Thread.sleep(forTimeInterval: 0.35); KeySynth.post(KeySynth.events(code: 49, flags: [])) }
        return .done
    }
    public func dock(_ name: String, fallback: SystemShortcutID) -> Outcome {
        sb_dock_notify(name) ? .done : systemShortcut(fallback, thenSpace: false)
    }
    public func media(_ key: Int32) -> Outcome {
        guard canPost else { return .unavailable(Self.needsAccess) }
        KeySynth.post(KeySynth.mediaEvents(key)); return .done
    }
    public func level(_ k: LevelKind) -> Double? {
        switch k {
        case .volume: AudioOutput().flatMap { $0.isMuted == true ? 0 : $0.volume }
        case .display: DisplayControl.level(DisplayControl.target)
        case .keyboard: KeyboardLight.level
        }
    }
    public func setLevel(_ k: LevelKind, _ v: Double) -> Outcome {
        switch k {
        case .volume:
            guard let o = AudioOutput() else { return .unavailable("No sound output is connected.") }
            guard o.canSetVolume else { return .unavailable("“\(o.name)” has a fixed level. Change it on the device itself.") }
            if v > 0, o.isMuted == true { _ = o.setMuted(false) }
            return o.setVolume(v).map(Outcome.level) ?? .failed("“\(o.name)” didn’t accept the new level.")
        case .display:
            return DisplayControl.set(v, DisplayControl.target).map(Outcome.level) ?? .unavailable("This display doesn’t let the Mac change its brightness. Use its own buttons.")
        case .keyboard:
            return KeyboardLight.set(v).map(Outcome.level) ?? .unavailable("This keyboard has no adjustable backlight.")
        }
    }
    public func toggleMute() -> Outcome {
        guard let o = AudioOutput() else { return .unavailable("No sound output is connected.") }
        guard let m = o.isMuted, o.setMuted(!m) else { return .unavailable("“\(o.name)” can’t be muted from the Mac.") }
        return .note(m ? "Sound on" : "Muted")
    }
    public func sleepDisplay() -> Outcome {
        let r = Tool.run("/usr/bin/pmset", ["displaysleepnow"], timeout: 3)
        return r.status == 0 ? .done : .failed("The display didn’t go to sleep.")
    }
    public func lockScreen() -> Outcome { sb_lock_screen() ? .done : .unavailable("This version of macOS doesn’t let Glide lock the screen. Use ⌃⌘Q in a Keyboard Shortcut action instead.") }

    private func focusedWindow(_ t: Target) -> AXUIElement? {
        let app = AXUIElementCreateApplication(t.pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        var w: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &w) == .success, let w, CFGetTypeID(w) == AXUIElementGetTypeID() else { return nil }
        return (w as! AXUIElement)
    }
    public func minimize(_ t: Target) -> Outcome {
        guard AXIsProcessTrusted() else { return .unavailable(Self.needsAccess) }
        guard let w = focusedWindow(t) else { return .failed("There’s no window to minimize.") }
        return AXUIElementSetAttributeValue(w, kAXMinimizedAttribute as CFString, kCFBooleanTrue) == .success ? .done : .unavailable("This window can’t be minimized.")
    }
    public func toggleFullScreen(_ t: Target) -> Outcome {
        guard AXIsProcessTrusted() else { return .unavailable(Self.needsAccess) }
        guard let w = focusedWindow(t) else { return .failed("There’s no window to change.") }
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(w, "AXFullScreen" as CFString, &v) == .success, let now = v as? Bool else { return .unavailable("This window doesn’t support full screen.") }
        return AXUIElementSetAttributeValue(w, "AXFullScreen" as CFString, (!now) as CFBoolean) == .success ? .done : .unavailable("This window doesn’t support full screen.")
    }
    /// Launch order never changes while stepping, which avoids bouncing between two recent apps.
    public func runningApps() -> [AppRef] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && !$0.isTerminated && $0.processIdentifier != getpid() }
            .sorted { ($0.launchDate ?? .distantPast, $0.processIdentifier) < ($1.launchDate ?? .distantPast, $1.processIdentifier) }
            .map { AppRef(pid: $0.processIdentifier, name: $0.localizedName ?? "App") }
    }
    public func previousApp() -> AppRef? { AppHistory.shared.previous.map { AppRef(pid: $0.processIdentifier, name: $0.localizedName ?? "App") } }
    public func activate(_ a: AppRef) -> Outcome {
        guard let app = NSRunningApplication(processIdentifier: a.pid), !app.isTerminated else { return .failed("\(a.name) is no longer open.") }
        if app.isHidden { app.unhide() }
        // Background apps are often refused by activate() since macOS 14, accessibility is honoured.
        let ax = AXUIElementCreateApplication(a.pid)
        AXUIElementSetMessagingTimeout(ax, 0.5)
        if AXIsProcessTrusted(), AXUIElementSetAttributeValue(ax, kAXFrontmostAttribute as CFString, kCFBooleanTrue) == .success { return .note(a.name) }
        return app.activate() ? .note(a.name) : .failed("\(a.name) couldn’t be brought forward.")
    }
    public func openApp(bundleID: String) -> Outcome {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return .unavailable("That app isn’t installed. Choose another in the layout.") }
        return open(url, app: true)
    }
    public func openPath(_ path: String) -> Outcome {
        let p = (path as NSString).expandingTildeInPath
        guard FileManager.default.fileExists(atPath: p) else { return .unavailable("“\((p as NSString).lastPathComponent)” was moved or deleted. Choose it again in the layout.") }
        guard FileManager.default.isReadableFile(atPath: p) else { return .unavailable("macOS doesn’t allow access to “\((p as NSString).lastPathComponent)”.") }
        return open(URL(fileURLWithPath: p), app: false)
    }
    public func openURL(_ u: URL) -> Outcome { open(u, app: false) }
    private func open(_ url: URL, app: Bool) -> Outcome {
        let done = DispatchSemaphore(value: 0)
        final class Slot: @unchecked Sendable { var failure: String? }
        let slot = Slot()
        let c = NSWorkspace.OpenConfiguration()
        let finish: @Sendable (NSRunningApplication?, Error?) -> Void = { _, e in slot.failure = e?.localizedDescription; done.signal() }
        if app { NSWorkspace.shared.openApplication(at: url, configuration: c, completionHandler: finish) }
        else { NSWorkspace.shared.open(url, configuration: c, completionHandler: finish) }
        if done.wait(timeout: .now() + 8) == .timedOut { return .note("Still opening…") }
        return slot.failure.map(Outcome.failed) ?? .done
    }

    /// Only a plainly editable, non secure field that has focus in the intended app is accepted.
    public func type(_ text: String, into t: Target, while valid: () -> Bool) -> Outcome {
        guard AXIsProcessTrusted() else { return .unavailable(Self.needsAccess) }
        guard !IsSecureEventInputEnabled() else { return .unavailable("A password field or secure app is active, so nothing was typed.") }
        let app = AXUIElementCreateApplication(t.pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        var f: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &f) == .success, let f, CFGetTypeID(f) == AXUIElementGetTypeID() else {
            return .unavailable("Glide couldn’t confirm a text field is active, so nothing was typed.")
        }
        let el = f as! AXUIElement
        func string(_ a: String) -> String? { var v: CFTypeRef?; AXUIElementCopyAttributeValue(el, a as CFString, &v); return v as? String }
        let role = string(kAXRoleAttribute), sub = string(kAXSubroleAttribute)
        guard sub != kAXSecureTextFieldSubrole as String else { return .unavailable("That’s a password field, so nothing was typed.") }
        guard let role, [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role) else { return .unavailable("Click in a text field first. Nothing was typed.") }
        let parts = KeySynth.chunks(text)
        for (i, c) in parts.enumerated() {
            guard valid(), frontmost.pid == t.pid, !IsSecureEventInputEnabled() else {
                return i == 0 ? .stale : .failed("Stopped after \(parts.prefix(i).map(\.count).reduce(0, +)) characters because the app changed.")
            }
            KeySynth.post(KeySynth.textEvents(c))
            Thread.sleep(forTimeInterval: 0.004)
        }
        return .done
    }
    public func runShortcut(_ name: String) -> Outcome {
        let r = Tool.run("/usr/bin/shortcuts", ["run", "--", name], timeout: 60)
        if r.timedOut { return .failed("“\(name)” was still running after a minute and was stopped. It may have partly finished.") }
        return r.status == 0 ? .note("Ran “\(name)”") : .failed("“\(name)” didn’t finish. Open Shortcuts to check it.")
    }
    public static func shortcutNames() -> [String] {
        Tool.run("/usr/bin/shortcuts", ["list"], timeout: 8).text.split(separator: "\n").map(String.init).sorted()
    }
    public func scroll(dx: Int32, dy: Int32, phase: Int64) { if canPost, let e = KeySynth.scrollEvent(dx: dx, dy: dy, phase: phase) { KeySynth.post([e]) } }
    public var naturalScrolling: Bool { UserDefaults.standard.object(forKey: "com.apple.swipescrolldirection") as? Bool ?? true }

    static let players = [("com.apple.Music", "duration of current track"), ("com.spotify.client", "(duration of current track) / 1000")]
    /// Players are never launched. Prefers the one that is playing.
    public func playback() -> (position: Double, duration: Double, player: String)? {
        for wantPlaying in [true, false] {
            for (id, duration) in Self.players where !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty {
                let script = "tell application id \"\(id)\" to return (player state as text) & \"|\" & ((player position) * 1000 div 1) & \"|\" & ((\(duration)) * 1000 div 1)"
                let r = Tool.run("/usr/bin/osascript", ["-e", script], timeout: 3)
                let p = r.text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "|")
                guard r.status == 0, p.count == 3, let pos = Double(p[1]), let dur = Double(p[2]), dur > 0 else { continue }
                if !wantPlaying || p[0] == "playing" { return (pos / 1000, dur / 1000, id) }
            }
        }
        return nil
    }
    public func seek(to s: Double, player: String) -> Outcome {
        guard Self.players.contains(where: { $0.0 == player }), s.isFinite else { return .failed("That player isn’t supported.") }
        let ms = Int(max(0, s) * 1000)
        let r = Tool.run("/usr/bin/osascript", ["-e", "tell application id \"\(player)\" to set player position to (\(ms) / 1000)"], timeout: 3)
        return r.status == 0 ? .done : .failed(r.error.contains("-1743") ? "Allow Glide to control the player in Privacy & Security › Automation." : "The player didn’t accept the new position.")
    }
}
