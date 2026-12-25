// Draws Glide's real windows into PNG files with made up data. No window is shown, nothing is captured and nothing is sent.
import AppKit
import GlideCore
@testable import GlideUI
import MacActions
import MacCapture
import MacInput
import PadCore
import SwiftUI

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
@MainActor func pump(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }

@MainActor final class Stage {
    let out: URL; var count = 0, only: String?
    init(_ o: URL, _ f: String?) { out = o; only = f }
    /// Lays the view out in a window that is never put on screen.
    func shot<V: View>(_ name: String, _ v: V, _ size: NSSize? = nil, dark: Bool = false, settle: Double = 0.25) {
        if let only, !name.hasPrefix(only) { return }
        let look = NSAppearance(named: dark ? .darkAqua : .aqua)
        let h = NSHostingController(rootView: v), w = NSWindow(contentRect: NSRect(origin: .zero, size: size ?? NSSize(width: 400, height: 300)), styleMask: size == nil ? [.borderless] : [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.appearance = look; w.backgroundColor = .windowBackgroundColor; w.contentViewController = h; w.toolbarStyle = .unified; if name.hasPrefix("window") { w.titleVisibility = .hidden; w.titlebarAppearsTransparent = true }
        if let size { w.setContentSize(size) } else { w.setContentSize(h.view.fittingSize) }
        w.layoutIfNeeded(); pump(settle); w.layoutIfNeeded()
        guard let view = w.contentView?.superview ?? w.contentView, let r = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { print("NO IMAGE \(name)"); return }
        look?.performAsCurrentDrawingAppearance { view.cacheDisplay(in: view.bounds, to: r) }
        var tall = false; func look2(_ v: NSView) { if let s = v as? NSScrollView, s.frame.height > view.bounds.height + 1 { tall = true }; v.subviews.forEach(look2) }; look2(view)
        try! r.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name + ".png")); count += 1
        print("\(name) \(Int(view.bounds.width))x\(Int(view.bounds.height)) pt, \(r.pixelsWide)x\(r.pixelsHigh) px\(tall ? " OVERFLOW" : "")"); w.contentViewController = nil
    }
}

extension Stage {
    /// A strip of moments during one change, for judging a transition. Still off screen.
    func film<V: View>(_ name: String, _ v: V, _ size: NSSize, dark: Bool = true, at times: [Double] = [0.02, 0.06, 0.10, 0.14, 0.20, 0.30], _ change: () -> Void) {
        if let only, !name.hasPrefix(only) { return }; guard only != nil else { return }
        let look = NSAppearance(named: dark ? .darkAqua : .aqua), h = NSHostingController(rootView: v), w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.appearance = look; w.titleVisibility = .hidden; w.titlebarAppearsTransparent = true; w.contentViewController = h; w.setContentSize(size); w.layoutIfNeeded(); pump(0.6)
        guard let view = w.contentView?.superview else { return }
        let start = ProcessInfo.processInfo.systemUptime; change(); var shots: [(Double, NSBitmapImageRep)] = []
        for t in times { let left = start + t - ProcessInfo.processInfo.systemUptime; if left > 0 { pump(left) } else { pump(0.001) }; if let r = view.bitmapImageRepForCachingDisplay(in: view.bounds) { let now = ProcessInfo.processInfo.systemUptime - start; look?.performAsCurrentDrawingAppearance { view.cacheDisplay(in: view.bounds, to: r) }; shots.append((now, r)) } }
        for (i, x) in shots.enumerated() { try! x.1.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent("\(name)-\(i).png")) }; count += 1
        print("\(name) \(Int(size.width))x\(Int(size.height)) pt, " + shots.map { "\(Int($0.0 * 1000))ms" }.joined(separator: " ")); w.contentViewController = nil
    }
}

let args = CommandLine.arguments
guard args.count >= 2 else { print("usage: OUTPUT [PREFIX]"); exit(64) }
NSApplication.shared.setActivationPolicy(.prohibited)
@MainActor func drawAll() {
    let out = URL(fileURLWithPath: args[1], isDirectory: true), s = Stage(out, args.count > 2 ? args[2] : nil)
    let m = makeModel(out); m.capture.start(enabled: true); m.prefs.onboarded = true
    var five = PadLayout.standard; five.buttons = [.init(.init("screenshotSelection"), title: "Screenshot"), .init(.init("previousTrack"), title: "Rewind"), .init(.init("playPause")), .init(.init("nextTrack"), title: "Fast Forward"), .init(.init("showDesktop"))]; five.bottom = Rail(.mediaStrip); five.name = "Everything"
    m.edit("x") { let id = $0.id; $0 = five; $0.id = id }
    @MainActor func panel(_ m: AppModel) -> StatusSurface { StatusSurface(model: m, prefs: m.prefs, open: { _ in }, dismiss: {}) }
    for dark in [false, true] { s.shot("panel-\(dark ? "dark" : "light")", panel(m), dark: dark); s.shot("panel-part-\(dark ? "dark" : "light")", StatusSurface(model: m, prefs: m.prefs, open: { _ in }, dismiss: {}, part: .rail(.bottom)), dark: dark) }
    m.setEnabled(false); s.shot("panel-paused", panel(m), dark: true); m.setEnabled(true); LiveSystem.sample.muted = true; s.shot("panel-muted", panel(m), dark: true, settle: 0.6); LiveSystem.sample.muted = false
    let lost = makeModel(out, trusted: false); lost.capture.start(enabled: true); lost.edit("x") { $0.name = "A layout with a very long name that has to be cut somewhere" }; s.shot("panel-permission", panel(lost))
    m.setFreeEdges([.left, .right]); m.setBrowserVideo(true); s.shot("panel-free", panel(m))
    @MainActor func root(_ p: Pane, _ size: NSSize, _ tag: String, dark: Bool = false) { m.pane = p; m.flush(); m.banner = nil; s.shot("window-\(p.rawValue)-\(tag)", RootView(model: m, prefs: m.prefs), size, dark: dark, settle: 0.4) }
    for p in Pane.allCases { root(p, NSSize(width: 900, height: 620), "light"); root(p, NSSize(width: 700, height: 520), "small") }
    for p in Pane.allCases { root(p, NSSize(width: 900, height: 620), "dark", dark: true) }
    m.edit("x") { $0[rail: .top].enabled = true }; root(.layouts, NSSize(width: 900, height: 620), "slider"); s.shot("panel-topslider", panel(m)); m.edit("x") { $0[rail: .top].enabled = false }
    @MainActor func env(_ v: some View) -> some View { v.environmentObject(m).environmentObject(m.prefs) }
    s.shot("detail-edge", env(EdgesPane(detail: .edge(.bottom))), NSSize(width: 688, height: 620)); s.shot("detail-side", env(EdgesPane(detail: .edge(.right))), NSSize(width: 688, height: 620), dark: true); s.shot("detail-top", env(EdgesPane(detail: .edge(.top))), NSSize(width: 688, height: 620)); s.shot("detail-templates", env(LayoutsPane(templates: true)), NSSize(width: 688, height: 620)); s.shot("detail-corners", env(EdgesPane(detail: .corners)), NSSize(width: 688, height: 420)); s.shot("detail-custom", env(ActivationPane(custom: true)), NSSize(width: 688, height: 620)); s.shot("detail-health", env(PrivacyPane(details: true)), NSSize(width: 688, height: 860)); s.shot("picker", env(ActionPicker(binding: .constant(ActionBinding("playPause")))))
    m.selection = .rail(.bottom); root(.layouts, NSSize(width: 900, height: 620), "strip"); root(.layouts, NSSize(width: 680, height: 500), "strip-small"); m.selection = .button(m.editing.buttons[2].id); root(.layouts, NSSize(width: 900, height: 620), "button"); m.selection = nil
    for w in [834, 846] { root(.layouts, NSSize(width: w, height: 620), "at\(w)") }
    for i in 0..<4 { s.shot("intro-\(i + 1)", OnboardingView(model: m, prefs: m.prefs, step: i, close: {})) }
    s.shot("help", HelpView(selection: "feel", key: m.prefs.trigger.spoken), NSSize(width: 660, height: 420))
    s.shot("import", ImportReview(candidate: ImportCandidate(layout: five, source: "shared.glidelayout")).environmentObject(m).environmentObject(m.prefs))
    // The indicator, all states side by side at the same scale.
    @MainActor func hud(_ f: Feedback, _ l: PadLayout, strong: Bool = false) -> some View { let h = HUDState(); h.layout = l; h.strong = strong; h.feedback = f; return HUDView(state: h) }
    func many(_ n: Int, _ long: Bool = false) -> PadLayout { var l = PadLayout.standard; let ids = ["screenshotSelection", "previousTrack", "playPause", "nextTrack", "showDesktop", "toggleMute", "lockScreen", "missionControl"]; l.buttons = (0..<n).map { .init(.init(ids[$0])) }; if long { l.buttons[0].title = "Bildschirmfoto der gesamten ausgewählten Fläche aufnehmen" }; return l }
    for dark in [false, true] {
        s.shot("hud-row-\(dark ? "dark" : "light")", VStack(spacing: 8) { ForEach(0..<5, id: \.self) { i in hud(.buttons(i, at: (Double(i) + 0.5) / 5, done: i == 2), five) } }.padding(12), dark: dark)
        s.shot("hud-level-\(dark ? "dark" : "light")", VStack(spacing: 8) { ForEach([0.0, 0.09, 0.1, 0.99, 1, .nan], id: \.description) { v in hud(.level(symbol: SliderKind.volume.symbol, title: "Volume", value: v, atLimit: v == 1), five) }; hud(.skip(steps: -1, step: 5), five); hud(.skip(steps: 12, step: nil), five); hud(.muted(true), five); hud(.muted(false), five); hud(.did(symbol: "playpause.fill", title: "Play or Pause"), five); hud(.notice("Focus the video first. Click it once, then slide. Nothing was sent."), five) }.padding(12), dark: dark)
    }
    for dark in [false, true] { s.shot("hud-set-\(dark ? "dark" : "light")", VStack(spacing: 8) { hud(.level(symbol: SliderKind.brightness.symbol, title: "", value: 0.88, atLimit: false), five); hud(.level(symbol: SliderKind.volume.symbol, title: "", value: 0.44, atLimit: false), five); hud(.level(symbol: SliderKind.keyboardLight.symbol, title: "", value: 1, atLimit: true), five); ForEach([(128.0, 190.0), (56, 190), (599, 700), (600, 700), (3723, 7300)], id: \.0) { p, d in hud(.time(symbol: SliderKind.skipVideo.symbol, VideoClock(p, d)!), five) }; hud(.direction(symbol: SliderKind.switchTabs.symbol, title: "Switch Tabs", up: true, detail: nil), five) }.padding(12).background(Scene()), dark: dark) }
    s.shot("hud-count", VStack(spacing: 8) { ForEach(1..<9, id: \.self) { n in hud(.buttons(n - 1, at: 0.99, done: false), many(n)) } }.padding(12))
    s.shot("hud-long", VStack(spacing: 8) { hud(.buttons(0, at: 0.15, done: false), many(5, true)); hud(.buttons(2, at: 0.5, done: false), five, strong: true) }.padding(12))
    m.setFreeEdges([.left, .right]); m.flush(); m.banner = nil; m.pane = .activation; let win = NSSize(width: 900, height: 620)
    s.film("film-tile", RootView(model: m, prefs: m.prefs), win) { m.setAlone(false) }
    s.film("film-back", RootView(model: m, prefs: m.prefs), win) { m.setAlone(true) }
    s.film("film-page", RootView(model: m, prefs: m.prefs), win) { m.pane = .edges }
    s.film("film-page2", RootView(model: m, prefs: m.prefs), win) { m.pane = .general }
    s.film("film-panel", StatusSurface(model: m, prefs: m.prefs, open: { _ in }, dismiss: {}).fixedSize(), NSSize(width: 316, height: 470)) { m.setEnabled(false) }
    print("RENDERED \(s.count)")
}
MainActor.assumeIsolated { drawAll() }
