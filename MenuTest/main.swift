// Runs Glide's real menu bar code with stand-ins for everything live, opens its own panel and windows, and records what
// stays open. It reads no touches, sends nothing and saves nothing.
import AppKit
import Combine
import GlideCore
@testable import GlideUI
import MacActions
import MacCapture
import MacInput
import PadCore
import SwiftUI

setvbuf(stdout, nil, _IOLBF, 0)
final class MemoryDefaults: UserDefaults {
    private var d: [String: Any] = [:]
    override func object(forKey k: String) -> Any? { d[k] }
    override func set(_ v: Any?, forKey k: String) { d[k] = v }
    override func set(_ v: Bool, forKey k: String) { d[k] = v }
    override func removeObject(forKey k: String) { d[k] = nil }
    override func string(forKey k: String) -> String? { d[k] as? String }
    override func data(forKey k: String) -> Data? { d[k] as? Data }
    override func bool(forKey k: String) -> Bool { d[k] as? Bool ?? false }
    override func stringArray(forKey k: String) -> [String]? { d[k] as? [String] }
}
final class NoTap: TapBackend { var isAlive = true; func open(_ l: TapLink) -> Bool { true }; func close() {} }
final class NoTouch: TouchBackend { let devices = [TouchDevice(id: 1, widthMM: 143, heightMM: 85, builtIn: true)]; func open(wants: @escaping @Sendable (UInt64, Int) -> Bool, sink: @escaping @Sendable (TouchFrame, Bool) -> Void) -> TouchFailure? { nil }; func close() {} }

@MainActor func makeModel(_ out: URL, trusted: Bool = true) -> AppModel {
    AppModel(defaults: MemoryDefaults(suiteName: nil)!, folder: out.appendingPathComponent("none", isDirectory: true), port: LiveSystem(),
             environment: CaptureEnvironment(isTrusted: { trusted }, tap: NoTap(), touch: NoTouch(), modifierFlags: { nil }, watch: { _ in {} }, every: { _, _ in {} }, onMain: { $0() }))
}
@MainActor final class Runner {
    let c: AppController, t0 = ProcessInfo.processInfo.systemUptime; var failed = 0
    init() { c = AppController(model: { let m = makeModel(URL(fileURLWithPath: "/nonexistent")); m.prefs.onboarded = true; return m }) }
    func say(_ s: String) { print(String(format: "%6.2f  ", ProcessInfo.processInfo.systemUptime - t0) + s) }
    func check(_ n: String, _ ok: Bool) { if !ok { failed += 1 }; say((ok ? "ok    " : "WRONG ") + n) }
    func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
    var panel: String { let w = c.popover.contentViewController?.view.window; return "shown \(c.popover.isShown) visible \(w?.isVisible ?? false) key \(w?.isKeyWindow ?? false) app active \(NSApp.isActive) frame \(w.map { "\(Int($0.frame.minX)),\(Int($0.frame.minY)) \(Int($0.frame.width))x\(Int($0.frame.height))" } ?? "-")" }
    func run() async {
        let n = NotificationCenter.default
        for (name, text) in [(NSPopover.didShowNotification, "panel did show"), (NSPopover.willCloseNotification, "panel will close"), (NSPopover.didCloseNotification, "panel did close"), (NSApplication.didBecomeActiveNotification, "app active"), (NSApplication.didResignActiveNotification, "app inactive"), (NSApplication.didHideNotification, "app hidden")] { n.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.say("      " + text) } } }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] x in let own = (x.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier == getpid(); MainActor.assumeIsolated { self?.say("      front app is now \(own ? "this test" : "another app")") } }
        let watch = c.model.$pane.dropFirst().sink { [weak self] p in self?.say("      page → \(p)") }; defer { watch.cancel() }
        c.closing = { [weak self] in self?.say("      BECAUSE " + $0) }
        await wait(1); say("icon at \(String(describing: c.statusItem?.button?.window?.frame))")
        for i in 1...1 { c.toggleSurface(); await wait(1); check("panel \(i) stays open", c.popover.isShown); if c.popover.isShown { c.toggleSurface() }; await wait(0.5) }
        // The buttons in the order they are drawn, top to bottom, then left to right, found by where they are.
        func buttons(_ v: NSView) -> [NSButton] { ((v as? NSButton).map { [$0] } ?? []) + v.subviews.flatMap(buttons) }
        func sliders(_ v: NSView) -> [NSSlider] { ((v as? NSSlider).map { [$0] } ?? []) + v.subviews.flatMap(sliders) }
        // Every control of the panel, clicked the way a person does: press, the system-wide report, release.
        func click(_ w: NSWindow, _ p: NSPoint) async {
            func e(_ t: NSEvent.EventType) -> NSEvent { NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)! }
            NSApp.postEvent(e(.leftMouseDown), atStart: false); c.clicked(at: w.convertPoint(toScreen: p)); await wait(0.08); NSApp.postEvent(e(.leftMouseUp), atStart: false)
        }
        func openPanel() async -> (NSView, NSWindow)? { for _ in 0..<4 { if !c.popover.isShown { c.toggleSurface() }; await wait(0.6); if c.popover.isShown, let v = c.popover.contentViewController?.view, let w = v.window { return (v, w) } }; return nil }
        func mid(_ x: NSView) -> NSPoint { x.convert(NSPoint(x: x.bounds.midX, y: x.bounds.midY), to: nil) }
        func at(_ v: NSView, _ x: CGFloat, _ y: CGFloat) -> NSPoint { let t = v.convert(NSPoint(x: 0, y: v.isFlipped ? 0 : v.bounds.maxY), to: nil); return NSPoint(x: t.x + x, y: t.y - y) }
        func low(_ v: NSView, _ x: CGFloat) -> NSPoint { at(v, x, v.bounds.height - 33) }       // the footer's middle
        for (title, pane) in [("Settings", Pane.feedback), ("Right edge", .edges)] {
            var done = false
            for _ in 0..<3 where !done {        // someone may be using the Mac meanwhile
                c.model.pane = title == "Settings" ? .feedback : .shapes; guard let (v, w) = await openPanel() else { continue }
                await click(w, title == "Settings" ? low(v, 140) : at(v, 157, 302))
                await wait(0.8); done = c.window?.isVisible == true && c.model.pane == pane; if !done { say("      again: window \(c.window?.isVisible ?? false), page \(c.model.pane)") }
            }
            let me = NSWorkspace.shared.frontmostApplication; check("clicking “\(title)” opens its page", done); check("in front (front \(me?.processIdentifier == getpid() ? "this" : "other"), active \(NSApp.isActive))", me?.processIdentifier == getpid() && c.window?.isKeyWindow == true); c.window?.close(); await wait(0.4)
        }
        // Both sliders are there at once, for the edge that is chosen. The panel keeps its size.
        if let (v, w) = await openPanel() {
            let size = w.frame.size; check("sensitivity and width are there at once", sliders(v).count == 2); await click(w, at(v, 157, 241)); await wait(0.5); check("another edge shows its own, and nothing moves", sliders(v).count == 2 && w.frame.size == size && c.popover.isShown); await click(w, at(v, 267, 171)); await wait(0.5)
            if let sl = sliders(v).first {
                func e(_ t: NSEvent.EventType, _ x: CGFloat) -> NSEvent { NSEvent.mouseEvent(with: t, location: sl.convert(NSPoint(x: x, y: sl.bounds.midY), to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)! }
                let before = c.model.activeLayout; NSApp.postEvent(e(.leftMouseDown, sl.bounds.width * 0.55), atStart: false); c.clicked(at: w.convertPoint(toScreen: mid(sl)))
                for x in stride(from: 0.60, through: 0.85, by: 0.05) { NSApp.postEvent(e(.leftMouseDragged, sl.bounds.width * x), atStart: false) }; NSApp.postEvent(e(.leftMouseUp, sl.bounds.width * 0.85), atStart: false); await wait(0.4)
                check("dragging it changes the sensitivity, and the panel stays", c.model.activeLayout.right.sensitivity != before.right.sensitivity && c.popover.isShown)
                var u = 0; while c.model.undo.canUndo && c.model.activeLayout != before && u < 20 { c.model.undo.undo(); u += 1 }; check("one undo brings it back (\(u))", u == 1)
            }
            await click(w, at(v, 282, 37)); await wait(0.4); check("Pause pauses in place", c.model.captureState == .paused && c.popover.isShown); await click(w, at(v, 282, 37)); await wait(0.4); check("and Resume resumes", c.model.captureState == .ready && c.popover.isShown)
        } else { check("the panel opened", false) }
        if c.popover.isShown { c.toggleSurface() }; await wait(0.3)
        // Quick changes of page: each one replaces the last, and nothing is left half faded or slow.
        c.showSettings(nil); await wait(0.6); let t1 = ProcessInfo.processInfo.systemUptime
        for i in 0..<60 { c.model.pane = Pane.allCases[(i * 3) % Pane.allCases.count]; await wait(0.03) }; c.model.pane = .edges; await wait(0.5)
        func scrolls(_ v: NSView) -> Int { (v is NSScrollView ? 1 : 0) + v.subviews.map(scrolls).reduce(0, +) }
        check("60 quick page changes end on one page (\(c.window?.contentView.map(scrolls) ?? -1) scroll views, \(Int((ProcessInfo.processInfo.systemUptime - t1) * 1000)) ms)", c.model.pane == .edges && (c.window?.contentView.map(scrolls) ?? 9) <= 3); c.window?.close(); await wait(0.4)
        // Open and close again and again: nothing may be left behind.
        let windows = NSApp.windows.count
        for _ in 0..<20 { c.toggleSurface(); await wait(0.08); if c.popover.isShown { c.toggleSurface() }; await wait(0.08) }
        await wait(0.6); check("20 times open and closed leaves no window behind (\(windows) → \(NSApp.windows.count))", NSApp.windows.count <= windows + 1 && !c.popover.isShown && c.popover.contentViewController == nil)
        c.toggleSurface(); await wait(0.6); if let w = c.popover.contentViewController?.view.window { c.clicked(at: NSPoint(x: w.frame.minX - 200, y: w.frame.midY)) }; await wait(0.3); check("a click elsewhere still closes it", !c.popover.isShown)
        say("FINISHED \(failed) wrong"); NSApp.terminate(nil)
    }
}
let app = NSApplication.shared, r = MainActor.assumeIsolated { Runner() }
app.delegate = MainActor.assumeIsolated { r.c }
DispatchQueue.main.async { Task { @MainActor in await r.run() } }
DispatchQueue.global().asyncAfter(deadline: .now() + 60) { print("TIMEOUT"); exit(2) }
app.run()
