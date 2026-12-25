import MacCapture
import AppKit
import Combine
import MacActions
import MacInput
import PadCore
import SwiftUI

@MainActor public final class AppController: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation, NSPopoverDelegate {
    public private(set) var model: AppModel!
    var statusItem: NSStatusItem?
    let popover = NSPopover()
    /// Tests only. Says what is about to close the panel.
    var closing: ((String) -> Void)?
    var window: NSWindow?, onboarding: NSWindow?, help: NSWindow?
    private var bag = Set<AnyCancellable>()
    private var pendingFiles: [URL] = []
    private var signals: [DispatchSourceSignal] = []
    private var outside: [Any] = [], switched: NSObjectProtocol?

    /// Tests hand in a model without live services. The app never does.
    private let given: (() -> AppModel)?
    public override init() { given = nil; super.init() }
    init(model: @escaping () -> AppModel) { given = model; super.init() }

    public func applicationWillFinishLaunching(_ n: Notification) {
        NSApp.setActivationPolicy(.accessory)
        NSWindow.allowsAutomaticWindowTabbing = false
    }
    public func applicationDidFinishLaunching(_ n: Notification) {
        if given == nil, let id = Bundle.main.bundleIdentifier, let other = Self.earlierCopy(id) {
            // One copy owns the trackpad. Hand over and leave, before anything is opened.
            DistributedNotificationCenter.default().postNotificationName(.glideOpenSettings, object: nil, deliverImmediately: true)
            other.activate(); exit(0)
        }
        model = given?() ?? AppModel(defaults: .standard, folder: LibraryStore.standardFolder, port: LiveSystem(), environment: .live())
        NSApp.mainMenu = MainMenu.build(target: self)
        model.start()
        setUpStatusItem()
        let c = NotificationCenter.default
        c.addObserver(forName: .glideShowOnboarding, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.showOnboarding() } }
        c.addObserver(forName: .glideShowHelp, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.showHelp(nil) } }
        DistributedNotificationCenter.default().addObserver(forName: .glideOpenSettings, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.showSettings(nil) } }
        for s in [SIGTERM, SIGINT] {      // an external kill must still release the trackpad cleanly
            signal(s, SIG_IGN); let src = DispatchSource.makeSignalSource(signal: s, queue: .main); src.setEventHandler { NSApp.terminate(nil) }; src.resume(); signals.append(src)
        }
        if !model.prefs.onboarded { showOnboarding() }
        pendingFiles.forEach(openFile); pendingFiles = []
    }
    /// When two copies start together exactly one stays: the one that started first, or the lower process number.
    private static func earlierCopy(_ id: String) -> NSRunningApplication? {
        let me = NSRunningApplication.current, mine = (me.launchDate ?? .distantFuture, me.processIdentifier)
        return NSRunningApplication.runningApplications(withBundleIdentifier: id).first { $0.processIdentifier != getpid() && !$0.isTerminated && ($0.launchDate ?? .distantPast, $0.processIdentifier) < mine }
    }
    private var quitting = false
    public func applicationShouldTerminate(_ a: NSApplication) -> NSApplication.TerminateReply { quitting = true; return .terminateNow }
    public func applicationWillTerminate(_ n: Notification) { model?.shutDown() }
    public func applicationShouldTerminateAfterLastWindowClosed(_ a: NSApplication) -> Bool { false }
    public func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows v: Bool) -> Bool { showSettings(nil); return false }
    public func applicationDidBecomeActive(_ n: Notification) { model?.capture.refresh() }
    public func application(_ a: NSApplication, open urls: [URL]) { if model == nil { pendingFiles += urls } else { urls.forEach(openFile) } }
    private func openFile(_ u: URL) { open(.layouts); model.open(u) }

    // MARK: Status item

    private func setUpStatusItem() {
        popover.behavior = .applicationDefined; popover.animates = false; popover.delegate = self
        model.prefs.$showStatusItem.receive(on: RunLoop.main).sink { [weak self] on in self?.setStatusItem(on) }.store(in: &bag)
        model.$levels.map { $0.muted == true }.removeDuplicates().dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in self?.updateStatusItem() }.store(in: &bag)
        model.$captureState.receive(on: RunLoop.main).sink { [weak self] _ in self?.updateStatusItem() }.store(in: &bag)
    }
    private func setStatusItem(_ on: Bool) {
        if on, statusItem == nil {
            let i = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength); i.autosaveName = "Glide"
            i.button?.target = self; i.button?.action = #selector(toggleSurface); i.button?.setAccessibilityLabel("Glide"); statusItem = i; updateStatusItem()
        } else if !on, let i = statusItem { NSStatusBar.system.removeStatusItem(i); statusItem = nil }
    }
    private func updateStatusItem() {
        let s = StatusText(model.captureState), b = statusItem?.button
        let mute = model.levels.muted == true, t = s.title + (mute ? ", sound muted" : "")
        b?.image = GlideIcon.status(model.captureState, muted: mute); b?.toolTip = "Glide: \(t)"; b?.setAccessibilityValue(t)
        b?.appearsDisabled = model.captureState == .paused
    }
    @objc func toggleSurface() {
        if popover.isShown { closing?("icon pressed again"); popover.performClose(nil); return }
        guard let b = statusItem?.button else { return }
        let host = NSHostingController(rootView: surface()); host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        let before = model.frontApp.pid      // the last app in front that isn’t Glide
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: b.bounds, of: b, preferredEdge: .minY); popover.contentViewController?.view.window?.makeKey()
        watchOutside(returning: before)
    }
    /// macOS may decline to bring an accessory app forward. A transient popover would then vanish at once,
    /// so the surface closes itself on a click elsewhere or an app switch instead of on losing focus.
    private func watchOutside(returning before: pid_t) {
        stopWatching(); let opened = Clock.now
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: clicks, handler: { [weak self] _ in MainActor.assumeIsolated { self?.clicked(at: NSEvent.mouseLocation) } }) { outside.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: clicks, handler: { [weak self] e in MainActor.assumeIsolated {
            if let self, let w = e.window, [self.window, self.onboarding, self.help].contains(where: { $0 === w }) { self.closing?("click in own window"); self.popover.performClose(nil) } }
            return e }) { outside.append(m) }
        switched = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            let pid = (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            MainActor.assumeIsolated { if pid != getpid(), !(pid == before && Clock.now - opened < 1) { self?.closing?("another app came to the front"); self?.popover.performClose(nil) } }
        }
    }
    /// A click reported by the system-wide watcher. While Glide's event filter runs, macOS reports clicks on the panel here
    /// too, so where it was decides. Closing on such a click would take the panel away before its button could act.
    func clicked(at p: NSPoint) {
        let own = [popover.contentViewController?.view.window?.frame, statusItem?.button?.window?.frame]       // the icon toggles by itself
        guard popover.isShown, !own.contains(where: { $0?.contains(p) == true }) else { return }
        closing?("click elsewhere"); popover.performClose(nil)
    }
    private func stopWatching() { outside.forEach(NSEvent.removeMonitor); outside = []; if let switched { NSWorkspace.shared.notificationCenter.removeObserver(switched) }; switched = nil }
    func surface() -> StatusSurface { StatusSurface(model: model, prefs: model.prefs, open: { [weak self] in self?.popover.performClose(nil); self?.open($0) }, dismiss: { [weak self] in self?.popover.performClose(nil) }) }
    public func popoverDidClose(_ n: Notification) {
        popover.contentViewController = nil; stopWatching()
        // Give the keyboard back to the app that was in front, unless a menu item is about to open one of our windows.
        DispatchQueue.main.async { [self] in if NSApp.isActive, !popover.isShown, ![window, onboarding, help].contains(where: { $0?.isVisible == true }) { NSApp.hide(nil); NSApp.unhideWithoutActivation() } }
    }

    // MARK: Windows

    public func open(_ p: Pane) { model.pane = p; showSettings(nil) }
    @objc public func showSettings(_ s: Any?) {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 620), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            w.contentViewController = NSHostingController(rootView: RootView(model: model, prefs: model.prefs)); w.setContentSize(NSSize(width: 900, height: 620)); w.contentMinSize = NSSize(width: 700, height: 520)
            w.title = "Glide"; w.titleVisibility = .hidden; w.titlebarAppearsTransparent = true; w.isReleasedWhenClosed = false; w.delegate = self; w.center()
            w.setFrameAutosaveName("GlideSettings")
            window = w
        }
        present(window!)
    }
    private func present(_ w: NSWindow) {
        NSApp.setActivationPolicy(.regular)     // a Dock icon and menu bar only while a window is open
        if w.isMiniaturized { w.deminiaturize(nil) }
        w.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
        w.orderFrontRegardless()        // macOS may decline to switch apps, and a window behind others looks like nothing happened
    }
    @objc func showOnboarding() {
        if onboarding == nil {
            let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
            w.contentViewController = NSHostingController(rootView: OnboardingView(model: model, prefs: model.prefs, close: { [weak w] in w?.close() })); w.title = "Welcome to Glide"; w.isReleasedWhenClosed = false; w.delegate = self; w.setContentSize(NSSize(width: 580, height: 560)); w.center(); onboarding = w
        }
        present(onboarding!)
    }
    @objc func showHelp(_ s: Any?) { presentHelp("start") }
    @objc func showTroubleshooting(_ s: Any?) { presentHelp("trouble") }
    func presentHelp(_ topic: String) {
        let w = help ?? { let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false); w.title = "Glide Help"; w.isReleasedWhenClosed = false; w.delegate = self; w.center(); help = w; return w }()
        w.contentViewController = NSHostingController(rootView: HelpView(selection: topic, key: model.prefs.trigger.spoken)); w.setContentSize(NSSize(width: 660, height: 420)); present(w)
    }
    public func windowWillReturnUndoManager(_ w: NSWindow) -> UndoManager? { w === window ? model.undo : nil }
    public func windowWillClose(_ n: Notification) {
        let w = n.object as? NSWindow
        if w === onboarding { if !quitting { model.prefs.onboarded = true }      // quitting half way isn't finishing
            onboarding = nil }
        if w === help { help = nil }
        if w === window { model.flush(); model.practicing = false; w?.contentViewController = nil; window = nil }   // releases all live views
        DispatchQueue.main.async { [self] in if window == nil && onboarding == nil && help == nil { NSApp.setActivationPolicy(.accessory) } }
    }

    // MARK: Menu commands

    @objc func about(_ s: Any?) { open(.privacy) }
    @objc func newLayout(_ s: Any?) { showSettings(nil); if let a = Panels.app() { model.pane = .layouts; model.addLayout(forApp: a.id, name: a.name) } }
    @objc func duplicateLayout(_ s: Any?) { model.duplicateEditing() }
    @objc func importLayout(_ s: Any?) { showSettings(nil); LayoutFiles.importFile(model) }
    @objc func exportLayout(_ s: Any?) { LayoutFiles.export(model) }
    @objc func practice(_ s: Any?) { open(.practice) }
    @objc func toggleSidebar(_ s: Any?) { NotificationCenter.default.post(name: .glideToggleSidebar, object: nil) }
    @objc func togglePause(_ s: Any?) { model.setEnabled(model.isPaused) }
    @objc func gettingStarted(_ s: Any?) { showOnboarding() }
    @objc func undoEdit(_ s: Any?) { if let u = editingText { u.undo() } else { model.undo.undo() } }
    @objc func redoEdit(_ s: Any?) { if let u = editingText { u.redo() } else { model.undo.redo() } }
    private var editingText: UndoManager? { ((NSApp.keyWindow?.firstResponder as? NSTextView).flatMap(\.undoManager)).flatMap { $0 !== model.undo && ($0.canUndo || $0.canRedo) ? $0 : nil } }
    public func validateMenuItem(_ i: NSMenuItem) -> Bool {
        let settings = window?.isKeyWindow == true && window?.attachedSheet == nil
        switch i.action {
        case #selector(duplicateLayout), #selector(exportLayout), #selector(toggleSidebar): return settings
        case #selector(togglePause): i.title = model.isPaused ? "Resume Glide" : "Pause Glide"; return true
        case #selector(undoEdit): let u = editingText ?? model.undo; i.title = u.canUndo && editingText == nil ? u.undoMenuItemTitle : "Undo"; return (settings || editingText != nil) && u.canUndo
        case #selector(redoEdit): let u = editingText ?? model.undo; i.title = u.canRedo && editingText == nil ? u.redoMenuItemTitle : "Redo"; return (settings || editingText != nil) && u.canRedo
        default: return true
        }
    }
}

@MainActor enum MainMenu {
    static func build(target t: AppController) -> NSMenu {
        let main = NSMenu()
        func item(_ title: String, _ a: Selector?, _ k: String = "", _ m: NSEvent.ModifierFlags = .command, own: Bool = true) -> NSMenuItem { let i = NSMenuItem(title: title, action: a, keyEquivalent: k); i.keyEquivalentModifierMask = m; if own { i.target = t }; return i }
        func menu(_ title: String, _ items: [NSMenuItem]) -> NSMenu { let i = NSMenuItem(), m = NSMenu(title: title); items.forEach(m.addItem); i.submenu = m; i.title = title; main.addItem(i); return m }
        let sep = NSMenuItem.separator
        let services = NSMenuItem(title: "Services", action: nil, keyEquivalent: ""); let sm = NSMenu(); services.submenu = sm; NSApp.servicesMenu = sm
        _ = menu("Glide", [item("About Glide", #selector(AppController.about)), sep(), item("Settings…", #selector(AppController.showSettings), ","), item("Pause Glide", #selector(AppController.togglePause), "p", [.command, .option]), sep(), services, sep(),
            item("Hide Glide", #selector(NSApplication.hide), "h", own: false), item("Hide Others", #selector(NSApplication.hideOtherApplications), "h", [.command, .option], own: false), item("Show All", #selector(NSApplication.unhideAllApplications), own: false), sep(), item("Quit Glide", #selector(NSApplication.terminate), "q", own: false)])
        _ = menu("File", [item("New Layout…", #selector(AppController.newLayout), "n"), item("Duplicate Layout", #selector(AppController.duplicateLayout), "d"), sep(), item("Import…", #selector(AppController.importLayout), "o"), item("Export…", #selector(AppController.exportLayout), "e", [.command, .shift]), sep(), item("Close", #selector(NSWindow.performClose), "w", own: false)])
        _ = menu("Edit", [item("Undo", #selector(AppController.undoEdit), "z"), item("Redo", #selector(AppController.redoEdit), "Z"), sep(), item("Cut", #selector(NSText.cut), "x", own: false), item("Copy", #selector(NSText.copy), "c", own: false), item("Paste", #selector(NSText.paste), "v", own: false), item("Select All", #selector(NSText.selectAll), "a", own: false)])
        _ = menu("View", [item("Show or Hide Sidebar", #selector(AppController.toggleSidebar), "s", [.command, .control]), item("Practice", #selector(AppController.practice), "p", [.command, .shift])])
        NSApp.windowsMenu = menu("Window", [item("Minimize", #selector(NSWindow.performMiniaturize), "m", own: false), item("Zoom", #selector(NSWindow.performZoom), own: false), sep(), item("Bring All to Front", #selector(NSApplication.arrangeInFront), own: false)])
        NSApp.helpMenu = menu("Help", [item("Glide Help", #selector(AppController.showHelp), "?"), item("Getting Started", #selector(AppController.gettingStarted)), item("Troubleshooting", #selector(AppController.showTroubleshooting))])
        return main
    }
}

public enum GlideIcon {
    /// Trackpad outline with a trailing finger. Template image for the menu bar.
    static func status(_ s: CaptureState, muted: Bool = false) -> NSImage {
        let img = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { r in
            NSColor.black.setStroke(); NSColor.black.setFill()
            let pad = NSBezierPath(roundedRect: NSRect(x: 1.75, y: 3.25, width: 14.5, height: 11.5), xRadius: 2.6, yRadius: 2.6); pad.lineWidth = 1.4; pad.stroke()
            switch s {
            case .ready where muted:        // a small speaker, crossed out
                let b = NSBezierPath(); b.move(to: NSPoint(x: 5.2, y: 7.8)); b.line(to: NSPoint(x: 6.7, y: 7.8)); b.line(to: NSPoint(x: 9, y: 5.9)); b.line(to: NSPoint(x: 9, y: 12.1)); b.line(to: NSPoint(x: 6.7, y: 10.2)); b.line(to: NSPoint(x: 5.2, y: 10.2)); b.close(); b.fill()
                let x = NSBezierPath(); x.move(to: NSPoint(x: 10.7, y: 7.7)); x.line(to: NSPoint(x: 13.2, y: 10.3)); x.move(to: NSPoint(x: 13.2, y: 7.7)); x.line(to: NSPoint(x: 10.7, y: 10.3)); x.lineWidth = 1.3; x.lineCapStyle = .round; x.stroke()
            case .ready, .starting:
                let t = NSBezierPath(); t.move(to: NSPoint(x: 5, y: 6)); t.curve(to: NSPoint(x: 11.6, y: 10.6), controlPoint1: NSPoint(x: 6, y: 9.5), controlPoint2: NSPoint(x: 9, y: 8)); t.lineWidth = 1.4; t.lineCapStyle = .round; t.stroke()
                NSBezierPath(ovalIn: NSRect(x: 10.4, y: 9.4, width: 3.4, height: 3.4)).fill()
            case .paused: for x in [6.6, 9.8] { NSBezierPath(rect: NSRect(x: x, y: 6.5, width: 1.7, height: 5)).fill() }
            default: NSBezierPath(rect: NSRect(x: 8.2, y: 8.2, width: 1.6, height: 4)).fill(); NSBezierPath(ovalIn: NSRect(x: 8.05, y: 5.5, width: 1.9, height: 1.9)).fill()
            }
            return true
        }
        img.isTemplate = true; return img
    }
    /// The icon this copy of the app came with.
    @MainActor static var app: NSImage { Bundle.main.url(forResource: "AppIcon", withExtension: "icns").flatMap { NSImage(contentsOf: $0) } ?? NSApp.applicationIconImage }
}
