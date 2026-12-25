// Offline checks for Glide 1.5.0. The app's own decision code with fake touches, keys, system events, clock and Mac.
// Foundation only. Opens nothing, reads no device, sends nothing. Run through Scripts/offline-check.sh.
import Foundation
@testable import GlideCore
@testable import MacInput
@testable import PadCore

final class FakeClock: @unchecked Sendable { private let l = NSLock(); private var t = 1000.0; var now: Double { l.lock(); defer { l.unlock() }; return t }; func advance(_ d: Double) { l.lock(); t += d; l.unlock() } }
final class FakeTap: TapBackend, @unchecked Sendable { var opens = 0, closes = 0, allow = true, isAlive = true, links: [TapLink] = [], onOpen: ((TapLink) -> Void)?
    func open(_ l: TapLink) -> Bool { opens += 1; links.append(l); onOpen?(l); return allow }
    func close() { closes += 1 } }
/// Asks `wants` first and builds a frame only then, exactly like the live reader.
final class FakeTouch: TouchBackend, @unchecked Sendable { var devices = [TouchDevice(id: 1, widthMM: 143, heightMM: 85, builtIn: true)], broken = false, opens = 0, isOpen = false, built = 0
    var runs: [(wants: @Sendable (UInt64, Int) -> Bool, sink: @Sendable (TouchFrame, Bool) -> Void)] = []
    func open(wants: @escaping @Sendable (UInt64, Int) -> Bool, sink: @escaping @Sendable (TouchFrame, Bool) -> Void) -> TouchFailure? { opens += 1; if broken { return .unavailable("the trackpad did not start") }; if devices.isEmpty { return .noTrackpad }; isOpen = true; runs.append((wants, sink)); return nil }
    func close() { isOpen = false }
    func send(_ f: TouchFrame, valid: Bool = true, run: Int? = nil) { guard let r = run.map({ runs[$0] }) ?? runs.last else { return }; guard !valid || r.wants(f.device, f.contacts.reduce(0) { TouchProvider.mark($0, $1.id) }) else { return }; built += 1; r.sink(f, valid) } }
/// Records what would have been sent. Nothing leaves this object.
final class Recorder: SystemPort, @unchecked Sendable {
    var field: Bool?; func typingInField(_ t: Target) -> Bool? { field }
    /// The focused video, as a player that answers every key at once.
    var video = VideoFocus.player(nil, step: 5), player: VideoClock?, stale: VideoClock?, song: (Double, Double)?, clockAsked = 0, muted = false
    func videoFocus(_ t: Target, clock: Bool) -> VideoFocus { if clock { clockAsked += 1 }; if case .player(_, let s) = video { return .player(clock ? stale ?? player : nil, step: s) }; return video }
    var isMuted: Bool? { muted }; func watchSound(_ f: @escaping @Sendable () -> Void) -> () -> Void { {} }
    let hold = DispatchSemaphore(value: 0); private let l = NSLock(); private var c: [String] = [], lvl = 0.5, front = Target(pid: 42, bundleID: "test"), block = false
    private func s<T>(_ f: () -> T) -> T { l.lock(); defer { l.unlock() }; return f() }
    var calls: [String] { s { c } }; var blocking: Bool { get { s { block } } set { s { block = newValue } } }; var frontmost: Target { get { s { front } } set { s { front = newValue } } }; var volume: Double { s { lvl } }
    private func add(_ n: String) -> Outcome { s { c.append(n) }; if blocking { hold.wait() }; return .done }
    func keystroke(_ k: KeyStroke) -> Outcome { if let p = player { let by = ["right": 5.0, "left": -5, "l": 10, "j": -10][k.key]; player = VideoClock(min(max(by.map { p.position + $0 } ?? p.duration * Double((0..<10).first { "\($0)" == k.key } ?? 0) / 10, 0), p.duration), p.duration) }; return add("key " + k.display) }; func systemShortcut(_ id: SystemShortcutID, thenSpace: Bool) -> Outcome { add("system") }; func dock(_ n: String, fallback: SystemShortcutID) -> Outcome { add("dock") }; func media(_ k: Int32) -> Outcome { add("media \(k)") }
    func level(_ k: LevelKind) -> Double? { s { lvl } }; func setLevel(_ k: LevelKind, _ v: Double) -> Outcome { s { lvl = v }; _ = add("level"); return .level(v) }
    func toggleMute() -> Outcome { muted.toggle(); return add("mute") }; func sleepDisplay() -> Outcome { add("sleep") }; func lockScreen() -> Outcome { add("lock") }; func minimize(_ t: Target) -> Outcome { add("min") }; func toggleFullScreen(_ t: Target) -> Outcome { add("full") }
    func runningApps() -> [AppRef] { [] }; func previousApp() -> AppRef? { nil }; func activate(_ a: AppRef) -> Outcome { add("activate") }; func openApp(bundleID: String) -> Outcome { add("app") }; func openPath(_ p: String) -> Outcome { add("path") }; func openURL(_ u: URL) -> Outcome { add("url") }
    func type(_ t: String, into: Target, while valid: () -> Bool) -> Outcome { add("type") }; func runShortcut(_ n: String) -> Outcome { add("shortcut") }; func scroll(dx: Int32, dy: Int32, phase: Int64) { _ = add("scroll \(phase)") }; var naturalScrolling: Bool { true }
    func playback() -> (position: Double, duration: Double, player: String)? { song.map { ($0.0, $0.1, "m") } }; func seek(to t: Double, player: String) -> Outcome { song?.0 = t; return add("seek") }
}
final class Mac: @unchecked Sendable { var trusted = true, flags: UInt64 = 0, events: ((SystemEvent) -> Void)?, watching = 0, timers: [(Double, () -> Void)] = [] }

var passed = 0, failures: [String] = [], section = ""
func check(_ n: String, _ ok: Bool, _ note: @autoclosure () -> String = "") { if ok { passed += 1 } else { failures.append("\(section): \(n) \(note())") } }
func scenario(_ n: String, _ f: () -> Void) { section = n; f() }

final class World {
    let clock = FakeClock(), mac = Mac(), tap = FakeTap(), touch = FakeTouch(), port = Recorder(), e: InputEngine, c: CaptureController, co: Coordinator, layout: ResolvedLayout; var finger: Int32 = 0
    static let app = Target(pid: 42, bundleID: "test")
    init(_ l: PadLayout = .standard, start: Bool = true) {
        let k = clock, m = mac; layout = ResolvedLayout(l, revision: 1); e = InputEngine(layout: layout, watchdog: false, now: { k.now })
        c = CaptureController(engine: e, environment: CaptureEnvironment(isTrusted: { m.trusted }, tap: tap, touch: touch, modifierFlags: { m.flags }, watch: { f in m.events = f; m.watching += 1; return { m.events = nil; m.watching -= 1 } }, every: { s, f in m.timers.append((s, f)); let n = m.timers.count - 1; return { m.timers[n].1 = {} } }, onMain: { $0() }))
        co = Coordinator(engine: e, runner: ActionRunner(port: port), now: { k.now }); e.handle(.focus(Self.app, layout)); if start { c.start(enabled: true) }
    }
    @discardableResult func send(_ k: RawEvent.Kind, flags: UInt64 = 0, key: Int64 = 0, pid: Int64 = 0, subtype: Int64 = 3, link: TapLink? = nil, tag: Int64 = 0) -> PointerDecision { (link ?? tap.links.last)?.event(RawEvent(k, time: clock.now, flags: flags, keyCode: key, sourcePID: pid, subtype: subtype, userData: tag)) ?? .pass }
    func hold(_ d: Bool, _ f: UInt64 = 0x100010) { clock.advance(0.01); mac.flags = d ? f : 0; send(.flagsChanged, flags: d ? f : 0) }
    func frame(_ p: [(Double, Double)], device: UInt64 = 1, valid: Bool = true, run: Int? = nil, dt: Double = 0.01) { clock.advance(dt); touch.send(TouchFrame(device: device, time: clock.now, aspect: 1.68, contacts: p.enumerated().map { TouchContact(id: finger + Int32($0.offset), position: Vec2($0.element.0, $0.element.1)) }), valid: valid, run: run) }
    func down(_ x: Double, _ y: Double, device: UInt64 = 1) { finger += 10; frame([(x, y)], device: device) }
    func lift(device: UInt64 = 1) { frame([], device: device) }
    func slide(_ from: (Double, Double) = (0.98, 0.8), _ to: (Double, Double) = (0.98, 0.3), n: Int = 20) { down(from.0, from.1); for i in 1...n { let k = Double(i) / Double(n); frame([(from.0 + (to.0 - from.0) * k, from.1 + (to.1 - from.1) * k)]) } }
    func tapTop(_ x: Double = 0.5) { down(x, 0.05); lift() }
    func settle() { co.settle() }
    var native: Bool { !e.ownsAnything && send(.leftDown) == .pass && send(.leftUp) == .pass && send(.moved) == .pass }
}

let arguments = Array(CommandLine.arguments.dropFirst())
guard arguments.count == 2, arguments[1].count == 32, ["--run", "--prove-failure"].contains(arguments[0]) else { print("unknown mode"); exit(64) }
let run = arguments[1]
if arguments[0] == "--prove-failure" {
    // Negative control: something being sent must make these checks fail.
    scenario("negative control") { let w = World(); w.hold(true); w.tapTop(); w.settle(); check("nothing is sent", w.port.calls.isEmpty) }
    print("negative control \(run): \(failures.count == 1 ? "caught" : "missed")"); exit(failures.count == 1 ? 3 : 1)
}
let probe = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent("sandbox-probe")
if (try? Data("x".utf8).write(to: probe)) == nil { print("sandbox \(run): write refused") } else { print("sandbox \(run): NOT ACTIVE"); exit(70) }

scenario("the original workflow") {
    let w = World(); check("ready at launch", w.c.state == .ready && w.tap.opens == 1 && w.touch.opens == 1); w.hold(true); w.slide(); w.settle(); check("right edge raises the volume", w.port.volume > 0.6, "\(w.port.volume)"); w.lift()
    let v = w.port.volume; w.slide((0.98, 0.3), (0.98, 0.6)); w.lift(); w.settle(); check("and lowers it", w.port.volume < v)
    w.tapTop(); check("the tap's own click is held back once", w.send(.leftDown) == .suppress && w.send(.leftUp) == .suppress && w.send(.leftDown) == .pass); w.send(.leftUp); w.settle(); check("play or pause once", w.port.calls.filter { $0.hasPrefix("media") } == ["media 16"])
    w.down(0.5, 0.05); check("a press counts too", w.send(.leftDown) == .suppress && w.send(.leftUp) == .suppress); w.lift(); w.settle(); check("once", w.port.calls.filter { $0.hasPrefix("media") }.count == 2)
    let circle = ShapeLibrary.circle(rx: 0.16, ry: 0.27).map { Vec2($0.x, $0.y + 0.08) }; w.finger += 10; for p in circle { w.frame([(p.x, p.y)]) }; w.lift(); w.settle(); check("a circle opens Mission Control", w.port.calls.last == "dock", "\(w.port.calls.suffix(2))")
    let n = w.port.calls.count; w.hold(false); w.slide(); w.lift(); w.tapTop(); w.settle(); check("nothing without the key", w.port.calls.count == n && w.native)
    let l = World(); l.hold(true); l.slide((0.02, 0.8), (0.02, 0.4)); l.settle(); check("left edge changes brightness", l.port.calls.contains("level"))
}
scenario("the pointer always moves") {
    let w = World(); w.hold(true); w.down(0.98, 0.8); check("resting", w.send(.moved) == .pass); w.slide(); check("sliding", w.send(.moved) == .pass); w.lift(); w.down(0.5, 0.05); check("on a button", w.send(.moved) == .pass)
    check("a mouse is untouched", w.send(.leftDown, subtype: 0) == .pass && w.send(.leftUp, subtype: 0) == .pass); check("other apps' events are untouched", w.send(.leftDown, pid: 9) == .pass && w.send(.leftUp, pid: 9) == .pass)
}
scenario("accidental activation") {
    func quiet(_ n: String, _ f: (World) -> Void) { let w = World(); w.hold(true); f(w); w.lift(); w.settle(); check(n, w.port.calls.isEmpty, "\(w.port.calls)") }
    quiet("pushing inward from the edge") { $0.slide((0.98, 0.5), (0.6, 0.45)) }; quiet("inward from the left") { $0.slide((0.03, 0.5), (0.5, 0.52)) }; quiet("resting on the edge") { w in w.down(0.98, 0.5); for i in 0..<80 { w.frame([(0.98 + 0.002 * sin(Double(i)), 0.5 + 0.004 * cos(Double(i)))]) } }
    quiet("finger was there first") { w in w.hold(false); w.down(0.98, 0.8); w.hold(true); for i in 1...20 { w.frame([(0.98, 0.8 - Double(i) * 0.02)]) } }; quiet("long press on a button") { w in w.down(0.5, 0.05); for _ in 0..<80 { w.frame([(0.5, 0.05)]) } }
    quiet("typing with the key held") { w in w.send(.keyDown, key: 8); w.slide() }; quiet("Escape") { w in w.send(.keyDown, key: 53); w.slide() }
    for (n, f) in [("left Command", UInt64(0x100008)), ("both", 0x100018), ("with Shift", 0x120014), ("Option", 0x80040)] { let w = World(); w.hold(true, f); w.slide(); w.lift(); w.tapTop(); w.settle(); check(n, w.port.calls.isEmpty) }
    let d = World(); d.hold(true); d.slide((0.98, 0.8), (0.95, 0.4)); d.settle(); check("a slightly slanted slide still works", d.port.calls.contains("level"))
    let g = World(); g.send(.leftDown); g.hold(true); g.slide(); g.settle(); check("a drag in progress is left alone", g.port.calls.isEmpty)
}
scenario("release and cancel") {
    var scrolling = PadLayout.standard; scrolling.right = Rail(.scroll)
    func stops(_ n: String, _ f: (World) -> Void) {
        for l in [PadLayout.standard, scrolling] {
            let w = World(l); w.hold(true); w.slide((0.98, 0.8), (0.98, 0.6), n: 10); w.settle(); let before = w.port.calls.count; check("\(n) began", before > 0); f(w); w.settle(); let after = w.port.calls.count
            for i in 1...15 { w.frame([(0.98, 0.6 - Double(i) * 0.015)]) }; w.settle(); check("\(n) stops it", w.port.calls.count == after)
            if l == scrolling { check("\(n) ends the scroll once", w.port.calls.last == "scroll 4" && w.port.calls.filter { $0 == "scroll 4" }.count == 1, "\(w.port.calls.suffix(3))") }
        }
    }
    stops("release") { $0.hold(false) }; stops("second finger") { $0.frame([(0.98, 0.6), (0.5, 0.5)]) }; stops("typing") { $0.send(.keyDown, key: 8) }; stops("app switch") { $0.e.handle(.focus(Target(pid: 7, bundleID: nil), $0.layout)) }; stops("bad frame") { $0.frame([(0.98, 0.6)], valid: false) }
    stops("frames stop") { $0.clock.advance(0.5); $0.e.tick() }; stops("missed release") { $0.mac.flags = 0; $0.e.tick() }; stops("pause") { $0.c.setEnabled(false) }; stops("sleep") { $0.mac.events?(.willSleep) }; stops("lock") { $0.mac.events?(.locked) }; stops("permission removed") { $0.mac.trusted = false; $0.mac.events?(.trustChanged) }
    stops("filter timeout") { $0.tap.links.last!.interrupted(.timedOut) }; stops("trackpad unplugged") { $0.touch.devices = []; $0.mac.events?(.devicesChanged) }; stops("quit") { $0.c.shutDown() }
    let m = World(); m.hold(true); m.mac.flags = 0; m.e.tick(); check("a missed release disarms", !m.e.isListening); m.hold(true); m.tapTop(); m.settle(); check("and the next hold works", m.port.calls == ["media 16"])
    let k = World(); k.hold(true); k.e.tick(); check("a held key stays armed", k.e.isListening); let u = World(); u.hold(true); u.down(0.5, 0.05); u.hold(false); u.lift(); u.settle(); check("released before lifting sends nothing", u.port.calls.isEmpty)
    let q = World(); q.port.blocking = true; q.hold(true); q.tapTop(0.1); q.tapTop(0.5); q.tapTop(0.9); q.e.effectQueue.sync {}; q.hold(false); q.port.blocking = false; for _ in 0..<5 { q.port.hold.signal() }; q.settle(); check("work waiting at release is dropped", q.port.calls.count <= 1, "\(q.port.calls)")
}
scenario("launch, pause and wake") {
    let p = World(start: false); check("nothing before start", p.tap.opens == 0 && p.touch.opens == 0 && !p.e.isEnabled); p.c.start(enabled: false); check("a saved pause opens nothing", p.c.state == .paused && p.tap.opens == 0 && p.touch.opens == 0); for e in SystemEvent.allCases { p.mac.events?(e) }; check("and nothing resumes it", p.c.state == .paused && p.tap.opens == 0 && p.touch.opens == 0)
    p.c.setEnabled(true); check("Resume starts it", p.c.state == .ready && p.tap.opens == 1); p.c.start(enabled: true); check("start is once", p.tap.opens == 1 && p.mac.watching == 1); p.c.setEnabled(true); p.c.refresh(); check("refresh is idle when all is well", p.tap.opens == 1 && p.touch.opens == 1)
    for (a, b) in [(SystemEvent.willSleep, SystemEvent.didWake), (.locked, .unlocked), (.sessionResigned, .sessionActive)] { let w = World(); w.mac.events?(a); check("\(a) stops", !w.e.isEnabled && !w.tap.links.isEmpty && !w.touch.isOpen && w.send(.leftDown) == .pass); w.mac.events?(b); check("\(b) resumes", w.c.state == .ready && w.tap.opens == 2); w.hold(true); w.tapTop(); w.settle(); check("works after \(b)", w.port.calls == ["media 16"]) }
    let o = World(); o.mac.events?(.locked); o.mac.events?(.willSleep); o.mac.events?(.didWake); check("waking a locked Mac stays off", o.tap.opens == 1 && !o.touch.isOpen); o.mac.events?(.unlocked); check("unlocking resumes", o.c.state == .ready)
    let t = World(start: false); t.mac.trusted = false; t.c.start(enabled: true); check("asks for permission", t.c.state == .permissionNeeded && t.tap.opens == 0 && !t.touch.isOpen); t.mac.trusted = true; t.mac.timers.last!.1(); check("starts once granted", t.c.state == .ready); t.mac.trusted = false; t.mac.timers.last!.1(); if case .failed = t.c.state { check("stops once removed", t.tap.closes > 0) } else { check("stops once removed", false) }
    let n = World(start: false); n.touch.devices = []; n.c.start(enabled: true); check("no trackpad", n.c.state == .noTrackpad); n.touch.devices = [TouchDevice(id: 5, widthMM: 160, heightMM: 115, builtIn: false)]; n.mac.events?(.devicesChanged); check("connecting one starts", n.c.state == .ready && n.tap.opens == 1)
    let f = World(); f.tap.links.last!.interrupted(.timedOut); if case .failed = f.c.state { check("a timeout stops and says so", f.tap.opens == 1) } else { check("a timeout stops", false) }; f.mac.events?(.didWake); check("no silent restart", f.tap.opens == 1); f.c.setEnabled(true); check("Resume works", f.c.state == .ready && f.tap.opens == 2)
    let a = World(); a.tap.isAlive = false; a.mac.timers.last!.1(); if case .failed = a.c.state { check("a filter that died is noticed", true) } else { check("a filter that died is noticed", false) }
    let s = World(); s.c.shutDown(); s.c.shutDown(); s.c.setEnabled(true); s.c.refresh(); check("quit is final", s.tap.opens == 1 && !s.touch.isOpen && s.mac.watching == 0 && !s.e.isEnabled)
    let r = World(start: false); r.tap.allow = false; r.c.start(enabled: true); check("a refused filter leaves nothing open", r.c.state == .permissionNeeded && !r.touch.isOpen && !r.e.isEnabled)
}
scenario("found in review") {
    let slow = World(), quick = World(); slow.hold(true); quick.hold(true)
    slow.slide((0.98, 0.7), (0.98, 0.4)); slow.settle(); slow.lift(); slow.settle()
    quick.port.blocking = true; let held = DispatchSemaphore(value: 0); quick.co.stall(held); quick.slide((0.98, 0.7), (0.98, 0.4)); quick.lift(); quick.e.effectQueue.sync {}; quick.port.blocking = false; held.signal(); quick.settle()
    check("a quick flick isn't cut short", abs(quick.port.volume - slow.port.volume) < 0.001 && slow.port.volume > 0.55, "\(quick.port.volume) and \(slow.port.volume)")
    let c = World(); c.hold(true); let gate = DispatchSemaphore(value: 0); c.co.stall(gate); c.slide((0.98, 0.7), (0.98, 0.4)); c.hold(false); c.e.effectQueue.sync {}; gate.signal(); c.settle(); check("but a cancelled one is", c.port.volume == 0.5 && c.port.calls.isEmpty, "\(c.port.calls)")
    let s = World(); s.down(0.3, 0.5); let b = s.touch.built; s.finger += 10; s.frame([(0.98, 0.5)]); check("one finger replacing another is seen", s.touch.built == b + 1); s.hold(true); for i in 1...10 { s.frame([(0.98, 0.5 - Double(i) * 0.03)]) }; s.settle(); check("and isn't a new touch", s.port.calls.isEmpty)
}
// The bottom edge is only ever set up by hand here, as an owner would.
var videoLayout: PadLayout { var l = PadLayout.standard; l.bottom = Rail(.skipVideo); return l }
scenario("skipping through a video") {
    func front(_ id: String?, _ l: PadLayout = videoLayout, browsers: Bool) -> World { let w = World(l), t = Target(pid: 42, bundleID: id); if browsers { w.co.setBrowserVideo(true) }; w.port.frontmost = t; w.e.handle(.focus(t, w.layout)); w.hold(true); return w }
    func swipe(_ w: World, _ a: Double, _ b: Double) { w.down(a, 0.95); for i in 1...40 { w.frame([(a + (b - a) * Double(i) / 40, 0.95)], dt: 0.02); w.settle() }; w.lift(); w.settle() }
    func said(_ w: World) -> Hits { let h = Hits(); w.co.onProblem = { h.add($0) }; return h }
    func main() { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    let native = [("com.colliderli.iina", "key ←", "key →"), ("com.apple.TV", "key ⇧⌘←", "key ⇧⌘→"), ("org.videolan.vlc", "key ⌥⌘←", "key ⌥⌘→")]
    for (id, back, on, opted) in native.map({ ($0.0, $0.1, $0.2, false) }) + AppBindings.browsers.map({ ($0, "key ←", "key →", true) }) {
        let w = front(id, browsers: opted); swipe(w, 0.3, 0.7); let n = w.port.calls.count; check("V02 \(id) forward", n >= 5 && n <= 8 && Set(w.port.calls) == [on], "\(w.port.calls)")
        swipe(w, 0.7, 0.3); check("V02 \(id) back", w.port.calls.count > n && Set(w.port.calls.dropFirst(n)) == [back], "\(w.port.calls.dropFirst(n))")
    }
    for id in AppBindings.browsers { let w = front(id, browsers: false), h = said(w); swipe(w, 0.3, 0.7); main(); check("V01 \(id) gets no keys until allowed", w.port.calls.isEmpty && h.all.count == 1 && h.all[0].hasPrefix("Skipping in browsers is off"), "\(w.port.calls) \(h.all)") }
    if let imported = try? LayoutFile.decode(LayoutFile.encode(videoLayout)) { let w = front("com.google.Chrome", imported, browsers: false); swipe(w, 0.3, 0.7); check("V01 an imported layout isn't permission", w.port.calls.isEmpty) } else { check("imported", false) }
    for id in ["com.google.Chrome.helper", "com.google.Chrome.app.abc", "com.google.ChromeRemote", "com.apple.finder", "com.apple.TextEdit", "com.microsoft.Excel", "com.apple.QuickTimePlayerX", "com.apple.Music", nil] { let w = front(id, browsers: true), h = said(w); swipe(w, 0.3, 0.7); main(); check("V03 no keys to \(id ?? "nothing")", w.port.calls.isEmpty); check("V03 and no message either", h.all.isEmpty, "\(h.all)") }
    let c = front("com.google.Chrome", browsers: true); c.down(0.3, 0.95); for i in 1...10 { c.frame([(0.3 + Double(i) * 0.02, 0.95)], dt: 0.02) }; c.settle(); let n = c.port.calls.count; c.hold(false); for i in 1...10 { c.frame([(0.5 + Double(i) * 0.02, 0.95)], dt: 0.02) }; c.settle(); check("V04 release stops it", n > 0 && c.port.calls.count == n)
    let s = front("com.google.Chrome", browsers: true); s.port.frontmost = Target(pid: 9, bundleID: "com.apple.TextEdit"); swipe(s, 0.3, 0.7); check("V04 nothing reaches another app", s.port.calls.isEmpty)
    let p = front("com.google.Chrome", browsers: true), gate = DispatchSemaphore(value: 0); p.co.stall(gate); p.down(0.3, 0.95); for i in 1...10 { p.frame([(0.3 + Double(i) * 0.03, 0.95)], dt: 0.02) }; p.e.effectQueue.sync {}; p.co.setBrowserVideo(false); p.co.setBrowserVideo(true); gate.signal(); p.settle(); check("V04 a changed setting drops what was waiting", p.port.calls.isEmpty && !p.e.isListening, "\(p.port.calls)")
    for i in 1...10 { p.frame([(0.6 + Double(i) * 0.02, 0.95)], dt: 0.02) }; p.settle(); check("V04 and needs a new hold", p.port.calls.isEmpty); p.lift(); p.hold(false); p.hold(true); swipe(p, 0.3, 0.7); check("V04 which works", !p.port.calls.isEmpty)
    let f = front("com.google.Chrome", browsers: true), g2 = DispatchSemaphore(value: 0); f.co.stall(g2); f.down(0.3, 0.95); for i in 1...10 { f.frame([(0.3 + Double(i) * 0.03, 0.95)], dt: 0.02) }; f.e.effectQueue.sync {}; let other = Target(pid: 9, bundleID: "com.apple.TextEdit"); f.port.frontmost = other; f.e.handle(.focus(other, f.layout)); g2.signal(); f.settle(); check("V04 switching apps drops what was waiting", f.port.calls.isEmpty)
    let u = front("com.google.Chrome", browsers: true); u.down(0.5, 0.95); for i in 1...10 { u.frame([(0.5, 0.95 - Double(i) * 0.03)]) }; u.lift(); u.settle(); check("moving up from the bottom isn't a skip", u.port.calls.isEmpty)
    let q = front("com.google.Chrome", browsers: true); q.down(0.2, 0.95); for i in 1...6 { q.frame([(0.2 + Double(i) * 0.1, 0.95)]) }; q.lift(); q.settle(); check("V05 a fast swipe can't pile up", q.port.calls.count <= 3 && !q.port.calls.isEmpty, "\(q.port.calls.count)")
    let v = front("com.google.Chrome", browsers: true); v.down(0.5, 0.95); for i in 1...60 { v.frame([(i % 20 < 10 ? 0.3 + Double(i % 10) * 0.04 : 0.7 - Double(i % 10) * 0.04, 0.95)]) }; v.settle(); check("V05 reversals stay within the rate", v.port.calls.count <= 14 && Set(v.port.calls) == ["key ←", "key →"], "\(v.port.calls.count)")
}
scenario("layouts are never changed by themselves") {
    check("L01 the bottom starts off", !PadLibrary.factory.layouts[0].bottom.enabled && !PadLayout.standard.bottom.enabled); check("L01 the video slider can be chosen", SliderKind.allCases.contains(.skipVideo))
    // What a launch does to a file is decode it. There is no other step, and the builder refuses the old one by name.
    func trip(_ l: PadLibrary) -> PadLibrary? { (try? LibraryStore.decode(LibraryStore.encode(l)))?.0 }
    // Compared as stored, because saving rounds shape outlines.
    func same(_ a: PadLibrary?, _ b: PadLibrary) -> Bool { a.flatMap(trip) == trip(b) }
    var custom = Rail(.customPair, enabled: false, inverted: true, sensitivity: 1.7, negative: .init("previousTab"), positive: .init("nextTab"), stepDistance: 0.35); var lib = PadLibrary(layouts: [.standard, .standard.reidentified(name: "Second")]); lib.layouts[0].bottom = custom
    check("L02 a disabled custom slider keeps every field", same(trip(lib), lib) && trip(lib)?.layouts[0].bottom == custom); custom.enabled = true; lib.layouts[0].bottom = Rail(.scroll); lib.layouts[1].bottom = custom; check("L03 used edges, both layouts and their order stay", same(trip(lib), lib))
    lib.layouts[0].bottom = Rail(.skipVideo); check("L03 an existing video slider stays", same(trip(lib), lib))
    var chosen = PadLibrary.factory; let before = chosen; chosen.layouts[0].bottom = Rail(.skipVideo); let after = trip(chosen); check("L04 choosing it survives a restart, once", same(after, chosen) && after?.layouts.count == 1); var rest = after!; rest.layouts[0].bottom = before.layouts[0].bottom; check("L04 and nothing else changed", same(rest, before))
    let newer = #"{"schemaVersion":99,"layouts":[]}"#; do { _ = try LibraryStore.decode(Data(newer.utf8)); check("L03 a newer file is refused", false) } catch LayoutFileError.fromNewerVersion(let v) { check("L03 a newer file is refused, not rewritten", v == 99) } catch { check("L03 a newer file is refused", false) }
}
scenario("losing the permission") {
    func failed(_ w: World) -> Bool { if case .failed = w.c.state { true } else { false } }
    func quiet(_ n: String, _ w: World) { let k = w.port.calls.count; w.hold(false); w.hold(true); w.tapTop(); w.slide(); w.settle(); check(n, w.port.calls.count == k && w.native && !w.e.isEnabled) }
    for (n, notice) in [("report", { (w: World) in w.mac.events?(.trustChanged) }), ("slow check", { w in w.mac.timers.last!.1() }), ("filter report", { w in w.tap.links.last!.interrupted(.disabledByUser) }), ("wake", { w in w.mac.events?(.willSleep); w.mac.events?(.didWake) })] {
        let w = World(), g = DispatchSemaphore(value: 0); w.hold(true); w.slide((0.98, 0.8), (0.98, 0.6)); w.settle(); w.co.stall(g); w.slide((0.98, 0.6), (0.98, 0.4)); w.e.effectQueue.sync {}; let k = w.port.calls.count; w.mac.trusted = false; notice(w); g.signal(); w.settle()
        check("C01 \(n): stops, passes input, sends nothing more", failed(w) && !w.e.isEnabled && !w.touch.isOpen && w.port.calls.count == k && w.native, "\(w.c.state) \(w.port.calls.count - k)")
        let opens = w.tap.opens; w.mac.trusted = true; for e in SystemEvent.allCases + SystemEvent.allCases { w.mac.events?(e) }; w.mac.timers.forEach { $0.1() }; w.c.refresh(); check("C02 \(n): nothing but Resume restarts it", failed(w) && w.tap.opens == opens && !w.touch.isOpen); quiet("C02 \(n): stays quiet", w)
        w.mac.trusted = false; w.c.setEnabled(true); check("C02 \(n): Resume without permission stays stopped", failed(w) && w.tap.opens == opens); w.mac.trusted = true; w.mac.timers.forEach { $0.1() }; w.mac.events?(.trustChanged); check("C02 \(n): and doesn't start later by itself", failed(w) && w.tap.opens == opens)
        w.mac.flags = 0x100010; w.finger += 10; w.c.setEnabled(true); check("C02 \(n): Resume works", w.c.state == .ready && w.tap.opens == opens + 1); let m = w.port.calls.count; w.frame([(0.5, 0.05)]); w.lift(); w.settle(); check("C02 \(n): a key held from before does nothing", w.port.calls.count == m)
        w.hold(false); w.hold(true); w.tapTop(); w.settle(); check("C02 \(n): a new hold works", w.port.calls.count == m + 1)
    }
    let t = World(); t.hold(true); t.tap.links.last!.interrupted(.timedOut); let o = t.tap.opens; for e in SystemEvent.allCases { t.mac.events?(e) }; t.mac.timers.forEach { $0.1() }; check("C02 a timeout waits for Resume", failed(t) && t.tap.opens == o); let old = t.tap.links.last!; t.c.setEnabled(true); t.hold(false); t.hold(true); old.interrupted(.timedOut); check("C02 a late report from the old run is ignored", t.c.state == .ready && old.event(RawEvent(.keyDown, time: t.clock.now, keyCode: 53)) == .pass && t.e.isListening)
    let setup = World(start: false); setup.mac.trusted = false; setup.c.start(enabled: true); check("C05 first setup still waits and starts", setup.c.state == .permissionNeeded); setup.mac.trusted = true; setup.mac.events?(.trustChanged); check("C05 when granted", setup.c.state == .ready)
    let p = World(start: false); p.c.start(enabled: false); p.mac.trusted = false; for e in SystemEvent.allCases { p.mac.events?(e) }; p.mac.trusted = true; for e in SystemEvent.allCases { p.mac.events?(e) }; check("C05 a pause stays a pause", p.c.state == .paused && p.tap.opens == 0 && p.touch.opens == 0)
    let d = World(); let had = d.touch.devices; d.touch.devices = []; d.mac.events?(.devicesChanged); d.touch.devices = had; d.mac.events?(.devicesChanged); check("C05 reconnecting a trackpad still works", d.c.state == .ready)
    let r = World(); r.c.setEnabled(true); r.mac.trusted = false; r.mac.events?(.trustChanged); check("C02 turning it on twice doesn't hide a loss", failed(r))
    // The bridge reports a session it couldn't drain as a failed start. Nothing may be reused.
    let q = World(); q.hold(true); q.down(0.98, 0.8); let late = q.touch.runs.count - 1; q.c.setEnabled(false); q.touch.broken = true; q.c.setEnabled(true); check("C03 an undrained trackpad stops Glide", failed(q) && !q.e.isEnabled); let k = q.port.calls.count; for i in 1...10 { q.frame([(0.98, 0.8 - Double(i) * 0.03)], run: late) }; q.mac.events?(.didWake); q.settle(); check("C03 late frames do nothing", q.port.calls.count == k && failed(q)); q.touch.broken = false; q.c.setEnabled(true); check("C03 Resume works once it has drained", q.c.state == .ready)
    var scrolling = PadLayout.standard; scrolling.right = Rail(.scroll); let s = World(scrolling); s.hold(true); s.slide((0.98, 0.8), (0.98, 0.6)); s.settle(); s.e.handle(.cancel(.sleep)); s.e.handle(.cancel(.lock)); s.mac.events?(.willSleep); s.lift(); s.frame([(0.98, 0.3)]); s.settle(); check("C04 one end, nothing after it", s.port.calls.filter { $0 == "scroll 4" }.count == 1 && s.port.calls.last == "scroll 4", "\(s.port.calls.suffix(3))")
}
// The nine traces of the design kit: milliseconds, event, x. The finger is in the middle of the top row.
let traces: [(name: String, weights: [Double], steps: [(Double, String, Double)], preview: [Int]?, commits: [Int])] = [
    ("quick tap", [1, 1, 1, 1, 1], [(0, "down", 0.5), (90, "lift", 0)], [2], [2]),
    ("cross then reverse", [1, 1, 1, 1, 1], [(0, "down", 0.1), (80, "move", 0.32), (160, "move", 0.7), (220, "move", 0.52), (300, "lift", 0)], [0, 1, 3, 2], [2]),
    ("slow deliberate", [1, 1, 1, 1, 1], [(0, "down", 0.12), (150, "move", 0.29), (300, "move", 0.41), (450, "move", 0.56), (600, "move", 0.75), (750, "move", 0.94), (800, "lift", 0)], nil, [4]),
    ("jitter", [1, 1, 1, 1, 1], [(0, "down", 0.32), (70, "move", 0.401), (110, "move", 0.398), (150, "move", 0.42), (180, "move", 0.399), (220, "lift", 0)], [1, 2], [2]),
    ("exit stays cancelled", [1, 1, 1, 1, 1], [(0, "down", 0.12), (90, "move", 0.5), (100, "belowBand", 0.52), (160, "move", 0.72), (190, "lift", 0)], nil, []),
    ("spent contact", [1, 1, 1, 1, 1], [(0, "down", 0.11), (100, "move", 0.89), (115, "leftDown", 0), (140, "leftUp", 0), (170, "move", 0.44), (190, "lift", 0)], nil, [4]),
    ("trigger lost", [1, 1, 1, 1, 1], [(0, "down", 0.44), (120, "move", 0.7), (125, "disarm", 0), (150, "lift", 0)], nil, []),
    ("weighted", [3, 1], [(0, "down", 0.15), (100, "move", 0.6), (170, "move", 0.93), (190, "lift", 0)], [0, 1], [1]),
    ("stationary", [1, 1, 1, 1, 1], [(0, "down", 0.31), (200, "move", 0.31), (400, "move", 0.31), (600, "move", 0.31), (700, "lift", 0)], nil, []),
]
/// Which button an effect points at, before anything is chosen.
func pointed(_ e: EngineEffect) -> Int? { if case .preview(let i, _) = e { i } else { nil } }
scenario("sliding across the top row") {
    for t in traces {
        var l = PadLayout.standard; l.buttons = t.weights.map { PadButton(.init("playPause"), weight: $0) }; l.left.enabled = false; l.right.enabled = false; var r = EngineReducer(layout: ResolvedLayout(l, revision: 1)), out: [EngineEffect] = [], seen: [Int] = [], chosen: [Int] = [], clicks: [PointerDecision] = []
        func at(_ ms: Double) -> Double { 100 + ms / 1000 }
        r.handle(.chord(true, time: 99.9), &out)
        for (ms, e, x) in t.steps { out = []
            switch e {
            case "down", "move", "belowBand": r.handle(.frame(TouchFrame(device: 1, time: at(ms), aspect: 1.68, contacts: [TouchContact(id: 7, position: Vec2(x, e == "belowBand" ? 0.3 : 0.08))])), &out)
            case "lift": r.handle(.frame(TouchFrame(device: 1, time: at(ms), aspect: 1.68, contacts: [])), &out)
            case "leftDown": clicks.append(r.handle(.pointer(.leftDown, .trackpad, time: at(ms)), &out)); case "leftUp": clicks.append(r.handle(.pointer(.leftUp, .trackpad, time: at(ms)), &out))
            case "disarm": r.handle(.chord(false, time: at(ms)), &out)
            default: check("unknown step", false)
            }
            for o in out { if let i = pointed(o), seen.isEmpty || seen[seen.count - 1] != i { seen.append(i) }; if case .button(let i, _) = o { chosen.append(i) } }
        }
        check("G01 \(t.name): chooses", "\(chosen)" == "\(t.commits)", "\(chosen)"); if let p = t.preview { check("G01 \(t.name): shows", "\(seen)" == "\(p)", "\(seen)") }
        if !clicks.isEmpty { check("G01 \(t.name): its click is held back as a pair", clicks == [.suppress, .suppress]) }
    }
}
/// Five buttons that each send their own key, so the choice can be read back.
func rowLayout(_ n: Int = 5) -> PadLayout { var l = PadLayout.standard; l.buttons = (0..<n).map { i in var b = ActionBinding("keystroke"); b.params.key = KeyStroke("\(i)", command: true); return PadButton(b) }; return l }
scenario("the top row, end to end") {
    func row(_ w: World, _ xs: [Double], y: Double = 0.08, dt: Double = 0.02) { w.down(xs[0], y); for x in xs.dropFirst() { w.frame([(x, y)], dt: dt) } }
    func sent(_ w: World) -> String { w.settle(); return w.port.calls.joined(separator: ",") }
    let slideTo4 = [0.1, 0.2, 0.32, 0.5, 0.72, 0.9]
    do { let w = World(rowLayout()); w.hold(true); row(w, slideTo4); w.settle(); check("a preview sends nothing", w.port.calls.isEmpty && w.e.phase == .tracking(4)); w.lift(); check("lifting chooses once", sent(w) == "key ⌘4", sent(w)); w.hold(false); w.lift(); check("and only once", sent(w) == "key ⌘4") }
    do { let w = World(rowLayout()); w.hold(true); for _ in 0..<20 { row(w, [0.1, 0.5, 0.9, 0.5, 0.1]); w.lift(); w.settle() }; check("many slides, one each", w.port.calls.count == 20 && Set(w.port.calls) == ["key ⌘0"]) }
    // G02
    do { let w = World(rowLayout()); row(w, slideTo4); w.hold(true); w.frame([(0.5, 0.08)]); w.lift(); check("G02 finger down before the key", sent(w).isEmpty) }
    do { let w = World(rowLayout()); row(w, slideTo4); w.lift(); check("G02 without the key", sent(w).isEmpty) }
    do { let w = World(rowLayout()); w.hold(true); w.down(0.5, 0.5); for y in [0.4, 0.3, 0.2, 0.1, 0.05] { w.frame([(0.5, y)]) }; w.frame([(0.9, 0.05)]); w.lift(); w.settle(); check("G02 drifting in from below", !w.port.calls.contains("key ⌘4") && !w.port.calls.contains("key ⌘2"), sent(w)) }
    do { let w = World(rowLayout()); w.hold(true); w.down(0.02, 0.4); for y in [0.3, 0.2, 0.1] { w.frame([(0.02, y)]) }; for x in [0.2, 0.5] { w.frame([(x, 0.08)]) }; w.lift(); w.settle(); check("G02 from a side slider", w.port.calls.allSatisfy { !$0.hasPrefix("key") }) }
    do { var l = rowLayout(); l.topEnabled = false; let w = World(l); w.hold(true); row(w, slideTo4); w.lift(); check("G02 top row off", sent(w).isEmpty && w.native) }
    do { let w = World(rowLayout()); w.send(.leftDown); w.hold(true); row(w, slideTo4); w.lift(); check("G02 a click already held", sent(w).isEmpty) }
    // G03, G04
    func cancels(_ n: String, _ f: (World) -> Void) { let w = World(rowLayout()); w.hold(true); row(w, slideTo4); f(w); w.settle(); let owned = w.e.ownsAnything; w.frame([(0.5, 0.08)]); w.lift(); check("G03 \(n)", sent(w).isEmpty && !owned, "\(sent(w)) \(owned)") }
    cancels("second finger") { $0.frame([(0.9, 0.08), (0.2, 0.5)]) }; cancels("another finger takes over") { $0.finger += 10; $0.frame([(0.9, 0.08)]) }; cancels("second trackpad") { $0.down(0.5, 0.5, device: 2) }; cancels("frames stop") { $0.clock.advance(0.5); $0.e.tick() }; cancels("bad frame") { $0.frame([(0.9, 0.08)], valid: false) }; cancels("no number") { $0.frame([(.nan, 0.08)]) }; cancels("below the row") { $0.frame([(0.9, 0.2)]) }
    cancels("key released") { $0.hold(false) }; cancels("typing") { $0.send(.keyDown, key: 8) }; cancels("Escape") { $0.send(.keyDown, key: 53) }; cancels("right click") { $0.send(.rightDown) }; cancels("pause") { $0.c.setEnabled(false) }; cancels("sleep") { $0.mac.events?(.willSleep) }; cancels("lock") { $0.mac.events?(.locked) }; cancels("permission lost") { $0.mac.trusted = false; $0.mac.events?(.trustChanged) }; cancels("filter timeout") { $0.tap.links.last!.interrupted(.timedOut) }; cancels("unplugged") { $0.touch.devices = []; $0.mac.events?(.devicesChanged) }; cancels("quit") { $0.c.shutDown() }
    cancels("another app") { let t = Target(pid: 7, bundleID: nil); $0.port.frontmost = t; $0.e.handle(.focus(t, $0.layout)) }; cancels("the layout was edited") { $0.e.handle(.focus(World.app, ResolvedLayout(rowLayout(3), revision: 9))) }
    do { let w = World(rowLayout()); w.hold(true); row(w, [0.1, 0.5]); w.e.handle(.focus(World.app, w.layout)); w.lift(); check("the same layout again changes nothing", sent(w) == "key ⌘2", sent(w)) }
    for (n, f) in [("app switch", { (w: World) in let t = Target(pid: 7, bundleID: nil); w.port.frontmost = t; w.e.handle(.focus(t, w.layout)) }), ("key release", { w in w.hold(false) }), ("layout edit", { w in w.e.handle(.focus(World.app, ResolvedLayout(rowLayout(3), revision: 9))) })] { let w = World(rowLayout()), g = DispatchSemaphore(value: 0); w.hold(true); w.co.stall(g); row(w, slideTo4); w.lift(); w.e.effectQueue.sync {}; f(w); g.signal(); check("G04 \(n) after lifting drops it", sent(w).isEmpty, sent(w)) }
    // G05, G06
    do { let w = World(rowLayout()); w.hold(true); row(w, slideTo4); w.lift(); let a = w.send(.leftDown), b = w.send(.leftUp), c = w.send(.leftDown), d = w.send(.leftUp); check("G05 the tap's click is held back once, the next is yours", a == .suppress && b == .suppress && c == .pass && d == .pass && sent(w) == "key ⌘4") }
    do { let w = World(rowLayout()); w.hold(true); row(w, slideTo4); let a = w.send(.leftDown), m = w.send(.leftDragged); w.frame([(0.3, 0.08)]); let b = w.send(.leftUp); w.settle(); w.hold(false); w.lift(); check("G05 a press chooses once and stays paired", a == .suppress && m == .suppress && b == .suppress && sent(w) == "key ⌘4", sent(w)); check("G05 and the next click is yours", w.send(.leftDown) == .pass && w.send(.leftUp) == .pass) }
    do { let w = World(rowLayout()); w.hold(true); let a = w.send(.leftDown); row(w, slideTo4); w.lift(); let b = w.send(.leftUp); check("G06 a press that came first stays yours", a == .pass && b == .pass && sent(w).isEmpty) }
    do { let w = World(rowLayout()); w.hold(true); row(w, slideTo4); w.lift(); w.clock.advance(0.4); check("G06 a later click is yours", w.send(.leftDown) == .pass && w.send(.leftUp) == .pass) }
    do { let w = World(rowLayout()); w.hold(true); row(w, slideTo4); check("G06 a mouse is untouched", w.send(.leftDown, subtype: 0) == .pass && w.send(.leftUp, subtype: 0) == .pass) }
    // G07
    do { let w = World(rowLayout()); w.hold(true); row(w, [0.1, 0.5]); w.frame([(1.4, 0.08)]); w.lift(); check("G07 outside the pad", sent(w).isEmpty); w.down(0.899, 0); w.lift(); check("G07 the very end", sent(w) == "key ⌘4", sent(w)) }
    do { var l = rowLayout(); l.buttons[2].action = ActionBinding("fromTheFuture"); let w = World(l), h = Hits(); w.co.onProblem = { h.add($0) }; w.hold(true); row(w, [0.1, 0.5]); w.lift(); w.settle(); RunLoop.main.run(until: Date().addingTimeInterval(0.01)); check("G07 an unavailable button never becomes its neighbour", w.port.calls.isEmpty && h.all.count == 1, "\(w.port.calls) \(h.all)") }
    // G08: both sides of each time limit
    for (rest, ok) in [(1.4, true), (1.6, false)] { let w = World(rowLayout()); w.hold(true); row(w, slideTo4); for i in 0..<Int(rest * 50) { w.frame([(0.9 + (i % 2 == 0 ? 0.003 : -0.003), 0.08)], dt: 0.02) }; w.lift(); check("G08 resting \(rest) s after a slide", (sent(w) == "key ⌘4") == ok, sent(w)) }
    for (wait, ok) in [(0.55, true), (0.7, false)] { let w = World(rowLayout()); w.hold(true); w.down(0.1, 0.08); for _ in 0..<Int(wait * 50) { w.frame([(0.1, 0.08)], dt: 0.02) }; w.frame([(0.3, 0.08)]); w.frame([(0.5, 0.08)]); w.lift(); check("G08 starting to slide after \(wait) s", (sent(w) == "key ⌘2") == ok, sent(w)) }
    do { let w = World(rowLayout()); w.hold(true); w.down(0.1, 0.08); for i in 1...200 { w.frame([(0.5 - 0.4 * cos(Double(i) * 0.05), 0.08)], dt: 0.02) }; w.lift(); check("G08 a slow slide can take seconds", w.port.calls.count == 0 && sent(w).hasPrefix("key"), sent(w)) }
    do { let w = World(rowLayout()); w.hold(true); row(w, slideTo4); w.clock.advance(0.2); w.e.tick(); check("still sliding", w.e.ownsAnything); w.lift(); check("a short gap in frames is fine", sent(w) == "key ⌘4") }
    // Taps stay exactly as tolerant as before.
    for (n, q, ok) in [("a small wobble", (0.52, 0.09), true), ("a clear drop within the row", (0.505, 0.145), false)] { let w = World(rowLayout()); w.hold(true); w.down(0.5, 0.08); w.frame([(q.0, q.1)]); w.lift(); check("tap with \(n)", (sent(w) == "key ⌘2") == ok, sent(w)) }
    // G10: Practice mutes the real pad and only describes.
    do { let w = World(rowLayout()); w.co.update { $0.muted = true }; w.hold(true); row(w, slideTo4); w.lift(); row(w, [0.5]); w.lift(); check("G10 muted: nothing is sent", sent(w).isEmpty) }
    // Only the newest position waits in the queue.
    do { let w = World(rowLayout()), g = DispatchSemaphore(value: 0); w.e.effectQueue.async { g.wait() }; w.hold(true); w.down(0.1, 0.08); let n = w.e.pending; for i in 1...2000 { w.frame([(0.5 + 0.39 * sin(Double(i) * 0.03), 0.08)]) }; check("P01 thousands of positions don't pile up", w.e.pending <= n + 1 && w.e.counters.overloads == 0, "\(w.e.pending)"); w.frame([(0.5, 0.08)]); w.lift(); g.signal(); check("and the choice isn't lost", sent(w) == "key ⌘2", sent(w)) }
}
scenario("one map for hitting and showing") {
    let rows: [[Double]] = [[1], [1, 1], [3, 1], [1, 2, 1], [8, 1, 1], [1, 1, 1, 1], [1, 1, 1, 1, 1], [1, 1, 1, 1, 1, 1], [1, 1, 1, 1, 1, 1, 1], [1, 1, 1, 1, 1, 1, 1, 1]]
    for weights in rows {
        var l = PadLayout.standard; l.buttons = weights.map { PadButton(.init("playPause"), weight: $0) }; let m = l.regionMap, s = RowStrip(slots: m.rowCells); var bad = 0, hidden = 0, jumps = 0, last = -1.0
        for i in 0...1000 { let p = m.topBand.x + m.topBand.w * (Double(i) + 0.5) / 1002, x = m.alongRow(p); guard case .slot(let k) = m.hit(Vec2(p, 0.05)) else { bad += 1; continue }
            let c = s.cells[k], o = s.offset(selected: k, x: x); if x * s.content < c.x - 1e-6 || x * s.content > c.x + c.w + 1e-6 { bad += 1 }; if c.x < o - 1e-6 || c.x + c.w > o + s.viewport + 1e-6 { hidden += 1 }; if last >= 0 && abs(o - last) > s.content / 100 { jumps += 1 }; last = o }
        check("H01 \(weights.count) buttons \(weights[0]): lit is hit", bad == 0, "\(bad)"); check("H03 \(weights.count): always whole", hidden == 0, "\(hidden)"); check("H03 \(weights.count): scrolls smoothly", jumps == 0, "\(jumps)")
        check("H01 \(weights.count): cells are readable", s.cells.allSatisfy { $0.w >= RowStrip.minimumCell - 1e-9 }); if weights.count <= 5 && weights[0] < 8 { check("H02 \(weights.count) fit without scrolling", s.content == s.viewport && s.offset(selected: 0, x: 0.99) == 0) }
        check("H03 \(weights.count): ends", s.offset(selected: weights.count - 1, x: 1) <= s.content - s.viewport + 1e-9 && s.offset(selected: 0, x: 0) == 0 && s.tickX(0) == 0 && s.tickX(1) == s.viewport - RowStrip.tick)
    }
    // The strip's height and centres depend on the layout, never on which button is lit.
    for n in 1...2 { let h = IndicatorSizes.base(.buttons(nil, at: nil, done: false), lines: n).h; check("H02 \(n) lines: one height for every state", (0..<5).allSatisfy { IndicatorSizes.base(.buttons($0, at: 0.3, done: $0 % 2 == 0), lines: n).h == h }) }; check("H02 about 92 points", RowStrip.height(lines: 1) == 92 && IndicatorSizes.lines(widest: 90) == 1 && IndicatorSizes.lines(widest: 500) == 2)
}
scenario("levels") {
    for (v, t, f) in [(0.0, "0%", 0.0), (0.09, "9%", 0.09), (0.1, "10%", 0.1), (0.99, "99%", 0.99), (1, "100%", 1), (-0.2, "0%", 0), (1.4, "100%", 1), (.nan, "–", 0), (.infinity, "–", 0)] { check("H04 \(v)", LevelReadout.text(v) == t && LevelReadout.fill(v) == f, LevelReadout.text(v)) }
}
scenario("showing and hiding") {
    func b(_ i: Int?, _ d: Bool = false) -> Feedback { .buttons(i, at: 0.5, done: d) }
    var s = IndicatorState(); check("starts hidden", !s.visible); let a = s.handle(b(1), .compact); check("a touch shows it, with no timer", a.step == .show && a.after == nil); let done = s.handle(b(1, true), .compact); check("a choice lingers", done.after == 0.9); let old = s.token
    _ = s.handle(b(3), .compact); check("H05 an old timer can't hide a new touch", !s.due(old) && s.visible); check("H05 a cancelled choice goes at once", s.handle(.armed, .compact).step == .hide && !s.visible); check("H05 timers after hiding do nothing", !s.due(s.token))
    _ = s.handle(b(1, true), .compact); let k = s.token; check("H05 the timer that belongs to it works", s.due(k) && !s.visible); _ = s.handle(.notice("x"), .compact); check("a problem outlives the key", s.handle(.none, .compact).step == .keep && s.visible && s.due(s.token)); check("hidden mode shows nothing", s.handle(b(1), .hidden).step == .hide && !s.visible)
}
scenario("where it goes") {
    let bases = [Feedback.notice("x"), .buttons(1, at: 0.5, done: false), .stroke([], label: nil, .plain), .level(symbol: "", title: "", value: 1, atLimit: false), .muted(true), .skip(steps: 1, step: 5)]
    for v in [UnitRect(0, 60, 1440, 815), UnitRect(-1920, 200, 1920, 1055), UnitRect(1440, -300, 1280, 700), UnitRect(0, 0, 600, 400)] { for near in [IndicatorSizes.Place.bottom, .center, .top] { for px in [1.0, 2] { var bad = 0
        for f in bases { for n in 1...2 { let z = IndicatorSizes.base(f, lines: n)
            for mx in 0...4 { for my in 0...4 { let o = IndicatorSizes.place(z.w, z.h, at: near, mouse: Vec2(v.x + v.w * Double(mx) / 4, v.y + v.h * Double(my) / 4), visible: v, pixels: px); if o.x < v.x || o.y < v.y || o.x + z.w > v.x + v.w || o.y + z.h > v.y + v.h || (o.x * px).rounded() != o.x * px || (o.y * px).rounded() != o.y * px { bad += 1 } } } } }
        check("H06 \(v.x),\(v.y) \(near) \(px)x", bad == 0, "\(bad)") } } }
}
scenario("edges without the key") {
    let all: Set<RailID> = [.left, .right, .bottom]
    func free(_ l: PadLayout = .standard, _ e: Set<RailID>? = nil) -> World { let w = World(l); w.e.handle(.freeEdges(e ?? all)); w.clock.advance(1); return w }
    func levels(_ w: World) -> Int { w.settle(); return w.port.calls.filter { $0 == "level" }.count }
    do { let w = World(); w.slide(); w.lift(); w.settle(); check("T05 off unless turned on", w.port.calls.isEmpty && !w.e.isListening) }
    do { let w = free(); w.slide(); check("T06 a clear slide works", levels(w) > 0 && w.port.volume > 0.55, "\(w.port.volume)"); w.lift(); w.settle(); let v = w.port.volume; w.slide((0.98, 0.3), (0.98, 0.7)); w.lift(); w.settle(); check("T06 and back", w.port.volume < v && !w.e.isListening && w.native) }
    do { let w = free(), k = World(); w.slide((0.98, 0.7), (0.98, 0.4)); w.lift(); w.settle(); k.hold(true); k.slide((0.98, 0.7), (0.98, 0.4)); k.lift(); k.settle(); check("T06 it asks for more movement than with the key", w.port.volume < k.port.volume && w.port.volume > 0.5) }
    func native(_ n: String, _ l: PadLayout = .standard, _ e: Set<RailID>? = nil, _ f: (World) -> Void) { let w = free(l, e); f(w); w.settle(); w.lift(); w.settle(); check("T06 \(n) stays native", w.port.calls.isEmpty && w.native && !w.e.isListening, "\(w.port.calls.prefix(3))") }
    native("resting") { w in w.down(0.98, 0.5); for i in 0..<100 { w.frame([(0.98 + 0.002 * sin(Double(i)), 0.5 + 0.004 * cos(Double(i)))]) } }
    native("a rest, then a slide") { w in w.down(0.98, 0.8); for _ in 0..<60 { w.frame([(0.98, 0.8)]) }; for i in 1...20 { w.frame([(0.98, 0.8 - Double(i) * 0.02)]) } }
    native("inward") { $0.slide((0.98, 0.5), (0.6, 0.45)) }; native("diagonal") { $0.slide((0.98, 0.7), (0.8, 0.45)) }; native("starting just inside") { $0.slide((0.92, 0.8), (0.92, 0.3)) }; native("the middle") { $0.slide((0.5, 0.8), (0.5, 0.3)) }; native("crossing in from the middle") { w in w.down(0.8, 0.5); for i in 1...10 { w.frame([(0.8 + Double(i) * 0.019, 0.5)]) }; for i in 1...20 { w.frame([(0.99, 0.5 - Double(i) * 0.015)]) } }
    native("two fingers") { w in w.finger += 10; w.frame([(0.98, 0.8), (0.9, 0.8)]); for i in 1...20 { w.frame([(0.98, 0.8 - Double(i) * 0.02), (0.9, 0.8 - Double(i) * 0.02)]) } }; native("a palm, then a finger") { w in w.down(0.4, 0.9); w.frame([(0.4, 0.9), (0.98, 0.8)]); for i in 1...20 { w.frame([(0.4, 0.9), (0.98, 0.8 - Double(i) * 0.02)]) } }; native("another trackpad in use") { w in w.down(0.5, 0.5, device: 2); w.slide(); w.lift(device: 2) }
    native("right after typing") { w in w.send(.keyDown, key: 8); w.slide() }; native("while a button is held") { w in w.send(.leftDown); w.slide(); w.send(.leftUp) }; native("an edge that isn't chosen", .standard, [.left]) { $0.slide() }; native("a tap") { w in w.down(0.98, 0.5); w.lift() }; native("the top row") { $0.slide((0.1, 0.05), (0.9, 0.05)) }
    do { var l = PadLayout.standard; for k in SliderKind.allCases where !k.worksWithoutKey { l.right = k == .customPair ? .pair(.init("nextTab"), .init("previousTab")) : Rail(k); native("\(k.rawValue)", l) { $0.slide() } } }
    do { var l = PadLayout.standard; l.bottom = Rail(.volume); l.left.enabled = false; l.right.enabled = false; native("the bottom corners, with no side beside them", l) { $0.slide((0.05, 0.97), (0.6, 0.97)) }; let w = free(l); w.slide((0.3, 0.97), (0.7, 0.97)); check("T06 the bottom edge works away from its corners", levels(w) > 0) }
    func ends(_ n: String, _ f: (World) -> Void) { let w = free(); w.slide((0.98, 0.8), (0.98, 0.6), n: 15); w.settle(); let k = w.port.calls.count; f(w); w.settle(); let owned = w.e.ownsAnything || w.e.isListening && !w.e.isKeyHeld; for i in 1...10 { w.frame([(0.98, 0.6 - Double(i) * 0.02)]) }; w.settle(); check("T14 \(n) ends it for good", k > 0 && w.port.calls.count == k && !owned, "\(k) \(w.port.calls.count) \(owned)") }
    ends("second finger") { $0.frame([(0.98, 0.6), (0.5, 0.5)]) }; ends("typing") { $0.send(.keyDown, key: 8) }; ends("Escape") { $0.send(.keyDown, key: 53) }; ends("the key") { $0.hold(true) }; ends("app switch") { $0.e.handle(.focus(Target(pid: 7, bundleID: nil), $0.layout)) }; ends("bad frame") { $0.frame([(0.98, 0.6)], valid: false) }; ends("frames stop") { $0.clock.advance(0.5); $0.e.tick() }; ends("turning it off") { $0.e.handle(.freeEdges([])) }; ends("pause") { $0.c.setEnabled(false) }; ends("sleep") { $0.mac.events?(.willSleep) }; ends("lock") { $0.mac.events?(.locked) }; ends("permission lost") { $0.mac.trusted = false; $0.mac.events?(.trustChanged) }; ends("filter timeout") { $0.tap.links.last!.interrupted(.timedOut) }; ends("unplugged") { $0.touch.devices = []; $0.mac.events?(.devicesChanged) }; ends("quit") { $0.c.shutDown() }; ends("wandering off the edge") { $0.frame([(0.8, 0.6)]) }
    do { let w = free(); w.slide((0.98, 0.8), (0.98, 0.6)); let a = w.send(.leftDown), b = w.send(.leftUp); check("T07 a click is never held back", a == .pass && b == .pass && !w.e.ownsAnything); let u = free(); u.slide(); check("T13 a mouse and the pointer are untouched", u.send(.leftDown, subtype: 0) == .pass && u.send(.leftUp, subtype: 0) == .pass && u.send(.moved) == .pass) }
    do { let w = free(), g = DispatchSemaphore(value: 0); w.co.stall(g); w.slide(); w.lift(); w.e.effectQueue.sync {}; g.signal(); check("T09 the end of a quick slide isn't lost", levels(w) > 0) }
    do { let w = free(), g = DispatchSemaphore(value: 0); w.co.stall(g); w.slide(); w.send(.keyDown, key: 8); w.e.effectQueue.sync {}; g.signal(); check("T14 a cancelled one is dropped", levels(w) == 0, "\(w.port.calls)") }
    do { let w = free(); w.down(0.5, 0.5); let b = w.touch.built; for i in 0..<500 { w.frame([(0.3 + Double(i % 50) * 0.005, 0.5)]) }; check("T35 ordinary pointing still builds nothing", w.touch.built == b) }
    do { let w = free(); w.hold(true); w.slide(); w.lift(); w.settle(); check("with the key everything is as before", w.port.volume > 0.6 && w.e.isKeyHeld); w.tapTop(); w.settle(); check("and buttons need it", w.port.calls.contains("media 16")) }
    do { if let l = try? LayoutFile.decode(LayoutFile.encode(.standard)) { let w = World(l); w.slide(); w.lift(); w.settle(); check("T33 an imported layout can't turn it on", w.port.calls.isEmpty) } }
}
scenario("media strip and corners") {
    func strip(_ f: (inout Rail) -> Void = { _ in }, corners: Corners? = nil, app: String = "org.videolan.vlc") -> World { var l = PadLayout.standard; l.bottom = Rail(.mediaStrip); f(&l.bottom); l.corners = corners; let w = World(l), t = Target(pid: 42, bundleID: app); w.port.frontmost = t; w.e.handle(.focus(t, w.layout)); w.hold(true); return w }
    func tap(_ w: World, _ x: Double, _ y: Double = 0.95, hold: Double = 0.05) { w.down(x, y); w.frame([(x, y)], dt: hold); w.lift(); w.settle() }
    func sent(_ w: World) -> String { w.settle(); return w.port.calls.joined(separator: ",") }
    do { let w = strip(); tap(w, 0.25); check("T10 left third", sent(w) == "media 18", sent(w)); tap(w, 0.75); check("T10 right third", sent(w) == "media 18,media 17", sent(w)) }
    do { let w = strip(); tap(w, 0.5); check("one middle tap does nothing", sent(w).isEmpty); tap(w, 0.5); check("two are play or pause", sent(w) == "media 16", sent(w)); w.clock.advance(1); tap(w, 0.5); w.clock.advance(0.6); tap(w, 0.5); check("too far apart isn't a double tap", sent(w) == "media 16") }
    do { let w = strip({ $0.singleTapPlay = true }); tap(w, 0.5); check("one is enough when chosen", sent(w) == "media 16") }
    do { let w = strip({ $0.inverted = true }); tap(w, 0.25); check("reversed", sent(w) == "media 17") }
    do { let w = strip(); tap(w, 0.25, hold: 0.4); check("a rest isn't a tap", sent(w).isEmpty); w.down(0.25, 0.95); w.frame([(0.25, 0.95)]); let a = w.send(.leftDown), b = w.send(.leftUp); w.lift(); check("a press is yours", a == .pass && b == .pass && sent(w).isEmpty) }
    do { let w = strip(); tap(w, 0.25); let a = w.send(.leftDown), b = w.send(.leftUp), c = w.send(.leftDown); w.send(.leftUp); check("a tap's own click is held back once", a == .suppress && b == .suppress && c == .pass) }
    do { let w = strip(); w.slide((0.3, 0.95), (0.7, 0.95), n: 40); w.lift(); w.settle(); check("T21 a slide skips and its lift isn't a tap", w.port.calls.count >= 3 && Set(w.port.calls) == ["key ⌥⌘→"], sent(w)); let n = w.port.calls.count; tap(w, 0.5); w.slide((0.5, 0.95), (0.7, 0.95), n: 30); w.lift(); tap(w, 0.5); w.settle(); check("T21 a slide forgets a waiting tap", w.port.calls.dropFirst(n).allSatisfy { $0 != "media 16" }, sent(w)) }
    do { let w = strip({ $0.swipeTracks = true }); w.slide((0.2, 0.95), (0.9, 0.95), n: 40); w.lift(); check("P17 one swipe, one track", sent(w) == "media 17", sent(w)); w.slide((0.9, 0.95), (0.2, 0.95), n: 40); w.lift(); check("P17 and back", sent(w) == "media 17,media 18", sent(w)); w.slide((0.5, 0.95), (0.56, 0.95)); w.lift(); check("P17 a nudge does nothing", sent(w) == "media 17,media 18") }
    do { let w = strip(app: "com.brave.Browser"); w.slide((0.3, 0.95), (0.7, 0.95), n: 40); w.lift(); check("T23 browsers stay off", sent(w).isEmpty); let f = strip(); f.port.field = true; f.slide((0.3, 0.95), (0.7, 0.95), n: 40); f.lift(); check("T24 a text field stops it", sent(f).isEmpty) }
    do { var seen: [String] = []; let w = strip(); w.co.onFeedback = { f, _ in if case .skip(let n, let s) = f { seen.append(TimeText.asked(n, step: s)) } }; w.slide((0.3, 0.95), (0.5, 0.95), n: 40); w.settle(); RunLoop.main.run(until: Date().addingTimeInterval(0.01)); check("T25 it counts steps and invents no time", !seen.isEmpty && seen.allSatisfy { $0.hasPrefix("+") && ($0.hasSuffix("step") || $0.hasSuffix("steps")) }, "\(seen)") }
    var c = Corners(); c.bottomLeft = .init("toggleMute"); c.topRight = .init("showDesktop")
    do { let w = strip(corners: c); tap(w, 0.05); check("T10 one corner tap does nothing, not even on the strip", sent(w).isEmpty); tap(w, 0.05); check("T10 two run the corner only", sent(w) == "mute", sent(w)); tap(w, 0.85); check("the strip next to an empty corner works", sent(w) == "mute,media 17", sent(w)) }
    do { let w = strip(corners: c); w.slide((0.05, 0.95), (0.5, 0.95), n: 40); w.lift(); check("T10 a slide from a corner is a slide", sent(w).hasPrefix("key") && w.port.calls.allSatisfy { $0 != "mute" }, sent(w)) }
    do { let w = strip(corners: c); tap(w, 0.95, 0.05); tap(w, 0.95, 0.05); check("the side owns the top corner too", sent(w) == "dock", sent(w)); var s = PadLayout.standard; s.right.enabled = false; s.corners = c; let k = World(s); k.hold(true); tap(k, 0.95, 0.05); tap(k, 0.95, 0.05); check("unless a button is there", !k.port.calls.contains("dock"), sent(k)); var l = PadLayout.standard; l.topEnabled = false; l.corners = c; let n = World(l); n.hold(true); tap(n, 0.95, 0.05); tap(n, 0.95, 0.05); check("and gives them up when it's off", sent(n) == "dock", sent(n)) }
    do { let w = strip(corners: c); tap(w, 0.05); w.hold(false); w.hold(true); tap(w, 0.05); check("letting go forgets the first tap", sent(w).isEmpty); w.hold(false); tap(w, 0.05); tap(w, 0.05); check("corners need the key", sent(w).isEmpty) }
}
scenario("where a slide may start") {
    var l = PadLayout.standard; l.right.startArea = 0.5; let w = World(l); w.hold(true); w.slide((0.98, 0.4), (0.98, 0.25)); w.lift(); w.settle(); check("P08 not in the upper half", w.port.calls.isEmpty); w.slide((0.98, 0.85), (0.98, 0.2)); w.lift(); w.settle(); check("P08 from the lower half all the way up", w.port.volume > 0.7)
    l.right.startArea = .nan; check("a bad value means the whole edge", (try? LayoutValidator.validate(l))?.right.startArea == nil); var old = PadLayout.standard; old.corners = Corners(); check("nothing new in a layout that uses nothing new", PadLayout.standard.corners == nil && PadLayout.standard.right.startArea == nil && old.allBindings.count == PadLayout.standard.allBindings.count)
}
scenario("the top as one slider") {
    var l = PadLayout.standard; let buttons = l.buttons; l[rail: .top] = Rail(.keyboardLight); check("it takes the row's place and keeps the buttons", l.topSlides && l.regionMap.slots.isEmpty && l.regionMap.rails[.top] == l.regionMap.topBand && l.buttons == buttons && l.topEnabled)
    let w = World(l); w.hold(true); w.slide((0.2, 0.05), (0.8, 0.05)); w.settle(); check("right raises it", w.port.volume > 0.6 && w.port.calls.allSatisfy { $0 == "level" }); let v = w.port.volume; w.lift(); w.slide((0.8, 0.05), (0.3, 0.05)); w.lift(); w.settle(); check("left lowers it", w.port.volume < v); w.tapTop(); w.settle(); check("no button runs", !w.port.calls.contains("media 16"))
    l[rail: .top].enabled = false; check("switching back brings the row back", !l.topSlides && l.regionMap.slots.count == buttons.count); let b = World(l); b.hold(true); b.tapTop(); b.settle(); check("and it works", b.port.calls == ["media 16"])
    let old = PadLayout.standard; var same = old; same[rail: .top] = old[rail: .top]; check("reading it changes no file", same == old && !same.topSlides)
    l[rail: .top].enabled = true; var c = Corners(); c.topRight = .init("toggleMute"); l.corners = c; let m = World(l); m.hold(true); for _ in 0..<2 { m.down(0.95, 0.05); m.frame([(0.95, 0.05)]); m.lift() }; m.settle(); check("the top corners are free then", m.port.calls == ["mute"], "\(m.port.calls)")
    let f = World(l); f.e.handle(.freeEdges([.top])); f.clock.advance(1); f.slide((0.3, 0.03), (0.7, 0.03)); f.settle(); check("it can work without the key", f.port.calls.contains("level")); f.lift(); let n = f.port.calls.count; f.slide((0.3, 0.5), (0.7, 0.5)); f.settle(); check("and the rest can't", f.port.calls.count == n)
    let r = try? LayoutFile.decode(LayoutFile.encode(l)); check("it survives a file", r?.topSlides == true && r?.buttons.map(\.action) == buttons.map(\.action)); check("the top slider is offered off", PadLayout.standard[rail: .top].enabled == false && PadLayout.standard.enabledRails == [.left, .right])
}
scenario("borders belong to one side") {
    // The pad's own map is the only one, so every border point has exactly one owner and a cell's middle is its own.
    for n in 1...8 { var l = PadLayout.standard; l.buttons = (0..<n).map { _ in PadButton(.init("playPause")) }; let m = l.regionMap; var bad = 0
        for i in 0..<n { if m.hit(Vec2(m.slots[i].center.x, 0.05)) != .slot(i) { bad += 1 }; if m.hit(Vec2(m.slots[i].x, 0)) != .slot(i) { bad += 1 }; if i > 0, m.slots[i].x != m.slots[i - 1].x + m.slots[i - 1].w { bad += 1 }; if n > 3, m.slots[i].w - 0.8 / Double(n) > 1e-9 || 0.8 / Double(n) - m.slots[i].w > 1e-9 { bad += 1 } }
        if m.hit(Vec2(1, 0)) != .rail(.right) || m.hit(Vec2(0, 0)) != .rail(.left) || m.nearestSlot(Vec2(0.99, 0.05)) != n - 1 || m.nearestSlot(Vec2(0.01, 0.05)) != 0 { bad += 1 }
        for k in 0...1000 { let x = Double(k) / 1000, owners = m.slots.filter { $0.contains(Vec2(x, 0.08)) }.count + m.rails.values.filter { $0.contains(Vec2(x, 0.08)) }.count; if owners != 1 { bad += 1 } }; check("\(n) buttons", bad == 0, "\(bad)")
        let w = World(l); w.hold(true); w.slide((0.12, 0.05), (0.99, 0.05), n: 60); w.slide((0.88, 0.05), (0.01, 0.05), n: 60); w.lift(); w.settle(); check("\(n) buttons, back and forth is one choice", w.port.calls.count <= 1, "\(w.port.calls.count)") }
}
scenario("the sides run from bottom to top") {
    let m = PadLayout.standard.regionMap; check("full height", m.rails[.left] == UnitRect(0, 0, 0.1, 1) && m.rails[.right]?.y == 0 && m.rails[.right]?.h == 1); check("the row lies between them", m.slots.first?.x == 0.1 && (m.slots.last?.maxX ?? 0) == 0.9)
    var one = PadLayout.standard; one.left.enabled = false; check("a side that is off gives its room back", one.regionMap.slots.first?.x == 0 && one.regionMap.rails[.right]?.h == 1)
    do { let w = World(); w.hold(true); w.slide((0.98, 0.99), (0.98, 0.01), n: 60); w.lift(); w.settle(); check("one slide from the bottom corner to the top one", w.port.volume == 1, "\(w.port.volume)"); w.slide((0.98, 0.01), (0.98, 0.99), n: 60); w.lift(); w.settle(); check("and all the way down", w.port.volume < 0.05) }
    do { let w = World(); w.e.handle(.freeEdges([.left, .right])); w.clock.advance(1); w.slide((0.98, 0.98), (0.98, 0.02), n: 60); w.lift(); w.settle(); check("without the key too", w.port.volume > 0.95, "\(w.port.volume)") }
    do { let w = World(); w.hold(true); w.down(0.5, 0.05); for i in 1...40 { w.frame([(0.5 + Double(i) * 0.0122, 0.05)]) }; w.lift(); w.settle(); check("sliding past the end of the row keeps its last button", w.port.calls == ["media 17"], "\(w.port.calls)") }
    // Where a side meets the bottom, the direction decides, with and without the key.
    for free in [false, true] { let n = free ? "without the key" : "with the key"
        func corner(_ from: (Double, Double), _ to: (Double, Double)) -> World { let w = World(videoLayout), t = Target(pid: 42, bundleID: "org.videolan.vlc"); w.port.frontmost = t; w.e.handle(.focus(t, w.layout)); if free { w.e.handle(.freeEdges([.left, .right, .bottom])); w.clock.advance(1) } else { w.hold(true) }; w.down(from.0, from.1); for i in 1...40 { w.frame([(from.0 + (to.0 - from.0) * Double(i) / 40, from.1 + (to.1 - from.1) * Double(i) / 40)], dt: free ? 0.008 : 0.02); w.settle() }; w.lift(); w.settle(); return w }
        let along = corner((0.02, 0.98), (0.7, 0.98)); check("along the bottom from its left corner, \(n)", !along.port.calls.isEmpty && Set(along.port.calls) == ["key ⌥⌘→"], "\(along.port.calls)"); let back = corner((0.98, 0.98), (0.3, 0.98)); check("and from its right corner, \(n)", !back.port.calls.isEmpty && Set(back.port.calls) == ["key ⌥⌘←"], "\(back.port.calls)")
        let up = corner((0.98, 0.98), (0.98, 0.5)); check("up from the same corner is the volume, \(n)", !up.port.calls.isEmpty && Set(up.port.calls) == ["level"] && up.port.volume > 0.7, "\(up.port.calls.prefix(2))")
    }
    do { let w = World(videoLayout); w.e.handle(.freeEdges([.right])); w.clock.advance(1); w.slide((0.98, 0.98), (0.4, 0.98), n: 40); w.settle(); check("an edge that needs the key isn't reached through a corner", w.port.calls.isEmpty && w.native) }
}
/// Remembers every tick. Nothing can be felt.
final class Ticks: TickOutput, @unchecked Sendable { private let l = NSLock(); private var t: [Tick] = [], c = 0; var all: [Tick] { l.lock(); defer { l.unlock() }; return t }; var cancels: Int { l.lock(); defer { l.unlock() }; return c }; func play(_ x: Tick, _ y: HapticLevel) { l.lock(); t.append(x); l.unlock() }; func cancel() { l.lock(); c += 1; l.unlock() } }
scenario("touch feedback") {
    func world(_ h: HapticLevel, _ l: PadLayout = .standard) -> (World, Ticks) { let w = World(l), t = Ticks(); w.co.ticks = t; w.co.setHaptics(h); return (w, t) }
    func slow(_ w: World, _ a: Double = 0.9, _ b: Double = 0.2) { w.down(0.98, a); for i in 1...70 { w.frame([(0.98, a + (b - a) * Double(i) / 70)], dt: 0.03); w.settle() } }
    do { let (w, t) = world(.off); w.hold(true); slow(w); w.lift(); w.tapTop(); w.slide((0.1, 0.05), (0.9, 0.05)); w.lift(); w.settle(); check("off means no call at all", t.all.isEmpty) }
    do { let (w, t) = world(.medium); w.hold(true); slow(w); w.lift(); w.settle(); let n = t.all.filter { $0 == .step }.count; check("a slide ticks on its marks", n >= 5 && n <= 11, "\(n)"); check("and once at the end", t.all.filter { $0 == .end }.count == 1, "\(t.all)"); let k = t.all.count; w.down(0.5, 0.5); for i in 1...10 { w.frame([(0.5 + 0.01 * Double(i), 0.5)]) }; w.lift(); w.settle(); check("nothing after the lift", t.all.count == k && t.cancels > 0) }
    do { let (w, t) = world(.light), (x, u) = world(.strong); for y in [w, x] { y.hold(true); slow(y); y.lift(); y.settle() }; check("light ticks less often", t.all.count < u.all.count, "\(t.all.count) \(u.all.count)") }
    do { let (w, t) = world(.medium); w.hold(true); w.down(0.1, 0.05); for i in 1...80 { w.frame([(0.1 + Double(i) * 0.01, 0.05)], dt: 0.02); w.settle() }; check("a new button ticks, the first is silent", t.all == [.cell, .cell], "\(t.all)"); for _ in 0..<50 { w.frame([(0.9, 0.05)]) }; w.settle(); check("resting on one doesn't", t.all.count == 2) }
    do { let (w, t) = world(.strong); w.co.update { $0.muted = true }; w.hold(true); slow(w); w.lift(); w.slide((0.1, 0.05), (0.9, 0.05)); w.lift(); w.settle(); check("Practice never ticks", t.all.isEmpty) }
    do { let (w, t) = world(.medium), g = DispatchSemaphore(value: 0); w.co.stall(g); w.hold(true); w.slide(); w.lift(); w.e.effectQueue.sync {}; g.signal(); w.settle(); check("late work after a lift is silent", t.all.isEmpty && w.port.volume > 0.55, "\(t.all)") }
    do { let (w, t) = world(.medium); w.hold(true); slow(w, 0.9, 0.6); w.settle(); let k = t.all.count; w.co.setHaptics(.off); for i in 1...20 { w.frame([(0.98, 0.6 - 0.01 * Double(i))], dt: 0.03); w.settle() }; check("turning it off stops it at once", t.all.count == k && k > 0) }
    for l in [HapticLevel.light, .medium, .strong] { var p = TickPlanner(l), last = -1.0, close = 0; p.begin(1); for i in 0...4000 { let now = Double(i) * 0.0005; if p.reached(Double(i % 400) / 400, atLimit: false, generation: 1, time: now) != nil { if last >= 0, now - last < l.spacing - 1e-9 { close += 1 }; last = now } }; check("\(l) is never closer than its spacing", close == 0) }
    var p = TickPlanner(.medium); p.begin(1); _ = p.reached(0.1, atLimit: false, generation: 1, time: 1); check("another gesture's value is ignored", p.reached(0.9, atLimit: false, generation: 2, time: 2) == nil); check("the levels go round", HapticLevel.off.next == .light && HapticLevel.strong.next == .off)
}
scenario("the time of a video") {
    check("numbers that make no sense are no time", VideoClock(1, 0) == nil && VideoClock(.nan, 5) == nil && VideoClock(-1, 5) == nil && VideoClock(9, 5)?.position == 5 && VideoClock(1, .infinity) == nil)
    for (s, t) in [(0.0, "0:00"), (56, "0:56"), (107, "1:47"), (128, "2:08"), (599, "9:59"), (600, "10:00"), (3599.9, "59:59"), (3600, "1:00:00"), (3723, "1:02:03"), (.nan, "–")] { check("H05 \(t)", TimeText.clock(s) == t, TimeText.clock(s)) }
    check("a column wide enough for the whole video", TimeText.widest(190).count == 4 && TimeText.widest(700).count == 5 && TimeText.widest(7300).count == 7); check("what was asked", TimeText.asked(-1, step: 5) == "−5 s" && TimeText.asked(3, step: 5) == "+15 s" && TimeText.asked(-1, step: nil) == "−1 step" && TimeText.asked(2, step: nil) == "+2 steps")
}
scenario("which video has the keyboard") {
    typealias S = VideoFocusRule.Step; func j(_ s: S...) -> VideoFocus { VideoFocusRule.judge(s) }
    let page = S(role: "AXWebArea", names: []), tube = S(role: "AXGroup", names: ["html5-video-player", "movie_player"])
    check("the player itself", j(tube, page) == .player(nil, step: 5)); check("its own play button", j(S(role: "AXButton", names: ["ytp-play-button", "ytp-button"]), S(role: "AXGroup", names: ["ytp-chrome-bottom"]), tube, page) == .player(nil, step: 5)); check("its position bar", j(S(role: "AXSlider", names: [VideoFocusRule.position]), tube) == .player(nil, step: 5))
    check("another known player", j(S(role: "AXGroup", names: ["video-js", "vjs-paused"]), page) == .player(nil, step: nil))
    for (n, s) in [("address bar", [S(role: "AXTextField", names: [])]), ("comment", [S(role: "AXTextArea", names: ["contenteditable-root"]), S(role: "AXGroup", names: ["comments"]), page]), ("a text field inside a player", [S(role: "AXTextField", names: []), tube]), ("combo box", [S(role: "AXComboBox", names: ["search"]), page])] { check("\(n) is text", VideoFocusRule.judge(s) == .text) }
    for (n, s) in [("the page", [page]), ("a like button", [S(role: "AXButton", names: ["yt-spec-button"]), S(role: "AXGroup", names: ["ytd-watch-metadata"]), page]), ("the volume bar", [S(role: "AXSlider", names: ["ytp-volume-panel"]), tube]), ("a player's menu", [S(role: "AXMenuItem", names: ["ytp-menuitem"]), tube]), ("a page about players", [S(role: "AXGroup", names: ["player-list", "video-players"]), page])] { check("\(n) isn't a video", VideoFocusRule.judge(s) == .elsewhere) }
    check("nothing known is unknown", j() == .unknown && j(S(role: "", names: [])) == .unknown)
}
/// Whether anything of this was ever drawn on the screen.
func drew(_ all: [Feedback]) -> Bool { var s = IndicatorState(), any = false; for f in all { _ = s.handle(f, .compact); any = any || s.visible }; return any }
scenario("a video in a browser") {
    func brave(_ time: Bool = true) -> World { let w = World(videoLayout), t = Target(pid: 42, bundleID: "com.brave.Browser"); w.co.setBrowserVideo(true); w.co.setVideoTime(time); w.port.frontmost = t; w.e.handle(.focus(t, w.layout)); w.hold(true); return w }
    func drag(_ w: World, _ a: Double, _ b: Double, n: Int = 60) { w.down(a, 0.95); for i in 1...n { w.frame([(a + (b - a) * Double(i) / Double(n), 0.95)], dt: 0.02); w.settle() } }
    func main() { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    for f in [VideoFocus.text, .elsewhere, .unknown] { var seen: [Feedback] = [], cleared = 0; let w = brave(), h = Hits(); w.co.onProblem = { h.add($0) }; w.co.onHandled = { _ in cleared += 1 }; w.co.onFeedback = { f, _ in seen.append(f) }; w.port.video = f; drag(w, 0.3, 0.7); w.lift(); w.settle(); main(); check("\(f): no key, one reason in the panel, nothing on screen", w.port.calls.isEmpty && h.all == [ActionRunner.focusVideo] && !drew(seen) && cleared == 0, "\(w.port.calls) \(h.all) \(seen) \(cleared)")
        w.port.video = .player(nil, step: 5); drag(w, 0.3, 0.7); w.lift(); w.settle(); main(); check("\(f): once the video is found the reason goes", cleared == 1 && !w.port.calls.isEmpty, "\(cleared)") }
    do { let w = brave(); drag(w, 0.3, 0.5); let n = w.port.calls.count; w.port.video = .text; for i in 1...20 { w.frame([(0.5 + Double(i) * 0.02, 0.95)], dt: 0.02); w.settle() }; check("a click into a comment ends it", n > 0 && w.port.calls.count == n) }
    do { var seen: [Feedback] = []; let w = brave(); w.port.player = VideoClock(128, 190); w.co.onFeedback = { f, _ in seen.append(f) }; w.down(0.88, 0.95); for i in 1...34 { w.frame([(0.88 - Double(i) * 0.01, 0.95)], dt: 0.02); w.settle(); main() }
        let t = seen.compactMap { f -> VideoClock? in if case .time(_, let c) = f { return c }; return nil }; check("it starts at the real time and runs back smoothly", t.first?.position == 128 && (t.last?.position ?? 999) < 70 && t.count > 20 && zip(t, t.dropFirst()).allSatisfy { $0.position >= $1.position && $0.position - $1.position < 5 }, "\(t.map { Int($0.position) })")
        w.lift(); w.settle(); main(); let end = seen.compactMap { f -> VideoClock? in if case .time(_, let c) = f { return c }; return nil }.last; check("what is shown last is where the player is", end?.position == w.port.player?.position, "\(end?.position ?? -1) \(w.port.player?.position ?? -1)") }
    do { var seen: [Feedback] = []; let w = brave(false); w.port.player = VideoClock(128, 190); w.co.onFeedback = { f, _ in seen.append(f) }; drag(w, 0.8, 0.4); main(); check("without the yes no time is read or shown", w.port.clockAsked == 0 && !seen.contains { if case .time = $0 { true } else { false } }); check("it says what it asked for", seen.contains { if case .skip(let n, 5?) = $0 { n < 0 } else { false } }) }
    do { let w = brave(); w.port.player = VideoClock(100, 190); drag(w, 0.4, 0.6); w.lift(); w.settle(); let s = ActionRunner.Slide(kind: .skipVideo, rail: .bottom, target: Target(pid: 42, bundleID: "com.brave.Browser"), config: Rail(.skipVideo)); check("no confirmation for a slide that had no time", w.co.runner.settled(s) == nil); s.span = SeekSpan(VideoClock(100, 190)!); check("the player's last word", w.co.runner.settled(s)?.position == w.port.player?.position); w.port.frontmost = Target(pid: 9, bundleID: "x"); check("not from another app", w.co.runner.settled(s) == nil) }
    if let l = try? LayoutFile.decode(LayoutFile.encode(videoLayout)) { let w = World(l); check("an imported layout gives no yes", !w.co.runner.videoTime() && !w.co.runner.browserVideo()) }
}
scenario("the whole edge is the whole video") {
    let yt = Target(pid: 42, bundleID: "com.brave.Browser")
    func watch(_ p: Double, _ d: Double, free: Bool = false, _ kind: SliderKind = .skipVideo, sensitivity: Double = 1) -> World { var l = PadLayout.standard; l.bottom = Rail(kind, sensitivity: sensitivity); let w = World(l); w.co.setBrowserVideo(true); w.co.setVideoTime(true); w.port.frontmost = yt; w.port.player = VideoClock(p, d); w.e.handle(.focus(yt, w.layout)); if free { w.e.handle(.freeEdges([.bottom])); w.clock.advance(1) } else { w.hold(true) }; return w }
    func drag(_ w: World, _ a: Double, _ b: Double, n: Int = 90) { for i in 1...n { w.frame([(a + (b - a) * Double(i) / Double(n), 0.95)], dt: 0.012); w.settle() } }
    func at(_ w: World) -> Double { w.port.player?.position ?? -1 }
    // The reported case: 8:23 long, from 0:01, all the way across.
    do { let w = watch(1, 503); w.down(0.02, 0.95); drag(w, 0.02, 0.98); w.lift(); w.settle(); check("8:23 from 0:01, all the way, is the end", at(w) >= 495 && at(w) < 503, "\(at(w))"); check("with few keys", w.port.calls.count < 60, "\(w.port.calls.count)"); w.down(0.98, 0.95); drag(w, 0.98, 0.02); w.lift(); w.settle(); check("and all the way back is the start", at(w) <= 5, "\(at(w))") }
    for d in [45.0, 190, 503, 3723, 10800] { for (from, to, want) in [(0.05, 0.5, 0.49), (0.05, 0.95, 0.99), (0.05, 0.275, 0.24)] { let w = watch(0, d); w.down(from, 0.95); drag(w, from, to); w.lift(); w.settle(); let miss = at(w) - want * d; check("\(Int(d)) s long, to \(want)", miss < max(6, d * 0.03) && miss > -max(6, d * 0.03), "\(at(w)) for \(want * d)") } }
    do { let w = watch(250, 500); w.down(0.5, 0.95); drag(w, 0.5, 0.72); w.lift(); w.settle(); check("it starts from where the video is", at(w) > 355 && at(w) < 380, "\(at(w))") }
    do { let w = watch(1, 503, free: true); w.down(0.14, 0.97); for i in 1...90 { w.frame([(0.14 + 0.84 * Double(i) / 90, 0.97)], dt: 0.004); w.settle() }; w.lift(); w.settle(); check("without the key too", at(w) >= 495, "\(at(w))") }
    do { let w = watch(100, 500), v = w; v.down(0.9, 0.95); drag(v, 0.9, 0.05); drag(v, 0.05, 0.25, n: 20); v.lift(); v.settle(); check("overshoot isn't remembered", at(v) > 95 && at(v) < 125, "\(at(v))") }
    do { let w = watch(200, 500); w.down(0.3, 0.95); drag(w, 0.3, 0.5, n: 60); let n = w.port.calls.count, p = at(w); w.frame([(0.5, 0.95), (0.6, 0.6)]); w.lift(); w.settle(); check("a second finger sends nothing more", w.port.calls.count == n && at(w) == p && n > 0) }
    do { let w = watch(200, 500); w.down(0.3, 0.95); drag(w, 0.3, 0.35, n: 6); let n = w.port.calls.count; w.hold(false); w.lift(); w.settle(); check("letting go of the key drops the rest", w.port.calls.count == n) }
    do { let w = watch(200, 500); w.down(0.3, 0.95); drag(w, 0.3, 0.5, n: 60); w.settle(); let n = w.port.calls.count; for i in 0..<200 { w.port.player = VideoClock(at(w) + 0.05, 500); w.frame([(0.5 + (i % 2 == 0 ? 0.0002 : 0), 0.95)], dt: 0.05); w.settle() }; check("a resting finger lets the video play", w.port.calls.count - n <= 6, "\(w.port.calls.count - n)") }
    do { let w = watch(200, 500), h = Hits(); w.co.onProblem = { h.add($0) }; w.down(0.3, 0.95); drag(w, 0.3, 0.45, n: 40); let n = w.port.calls.count; w.port.player = VideoClock(2, 30); drag(w, 0.45, 0.8, n: 40); w.lift(); w.settle(); RunLoop.main.run(until: Date().addingTimeInterval(0.01)); check("an advertisement gets nothing", w.port.calls.count == n && h.all.count == 1, "\(w.port.calls.count - n) \(h.all)") }
    do { let w = watch(200, 500); w.port.stale = VideoClock(140, 500); var due: [@Sendable () -> Void] = []; w.co.later = { _, f in due.append(f) }; w.down(0.3, 0.95); for i in 1...8 { w.frame([(0.3 + Double(i) * 0.005, 0.95)]) }; w.lift(); w.settle(); w.port.stale = nil; let before = at(w); due.forEach { $0() }; w.settle(); check("an old time is corrected once", before > 190 && at(w) < 175 && at(w) > 150, "\(before) \(at(w))"); let n = w.port.calls.count; w.settle(); check("and not again", w.port.calls.count == n) }
    do { let w = watch(100, 500, .mediaStrip); w.down(0.2, 0.95); drag(w, 0.2, 0.65); w.lift(); w.settle(); check("the media strip too, and its lift isn't a tap", at(w) > 330 && at(w) < 360 && !w.port.calls.contains { $0.hasPrefix("media") }, "\(at(w))") }
    do { let w = watch(0, 500, sensitivity: 0.5); w.down(0.05, 0.95); drag(w, 0.05, 0.95); w.lift(); w.settle(); check("half the sensitivity is half the video", at(w) > 235 && at(w) < 260, "\(at(w))") }
    do { let w = watch(0, 500); w.co.setVideoTime(false); w.hold(false); w.hold(true); w.down(0.05, 0.95); drag(w, 0.05, 0.95); w.lift(); w.settle(); check("without its time it still skips in steps", Set(w.port.calls) == ["key →"] && at(w) < 110, "\(at(w))") }
    do { var l = PadLayout.standard; l.bottom = Rail(.seek); let w = World(l); w.port.song = (10, 200); w.hold(true); w.down(0.05, 0.95); drag(w, 0.05, 0.95); w.lift(); w.settle(); check("a song in Music spans the edge", (w.port.song?.0 ?? 0) > 190, "\(w.port.song?.0 ?? -1)") }
    var r = RNG(s: 7), far = 0, long = 0, over = 0; for _ in 0..<4000 { let d = Double.random(in: 5...14400, using: &r); var s = SeekSpan(VideoClock(.random(in: 0...d, using: &r), d)!); s.move(.random(in: -1...1, using: &r), free: false); let k = s.plan; for x in k { s.sent(x) }; let e = s.believed - s.target; if e > 5.01 || e < -5.01 { far += 1 }; if Double(k.count) > 3 + d / 100 { long += 1 }; if s.believed > d - 0.99 && !k.isEmpty { over += 1 } }
    check("4000 random jumps land within five seconds, briefly, never past the end", far == 0 && long == 0 && over == 0, "\(far) \(long) \(over)")
}
scenario("two taps on the volume edge") {
    func tap(_ w: World, _ x: Double, _ y: Double = 0.5, dt: Double = 0.05) { w.down(x, y); w.frame([(x, y)], dt: dt); w.lift(); w.settle() }
    do { let w = World(); w.hold(true); tap(w, 0.97); check("one does nothing", w.port.calls.isEmpty); tap(w, 0.97); check("two mute", w.port.calls == ["mute"] && w.port.muted); check("its click is held back", w.send(.leftDown) == .suppress && w.send(.leftUp) == .suppress && w.send(.leftDown) == .pass); w.send(.leftUp); tap(w, 0.97); tap(w, 0.97); check("two more bring the sound back", w.port.calls == ["mute", "mute"] && !w.port.muted); tap(w, 0.97); check("a fifth waits", w.port.calls.count == 2) }
    do { let w = World(); w.hold(true); tap(w, 0.97); w.clock.advance(0.5); tap(w, 0.97); check("too slow", w.port.calls.isEmpty); w.clock.advance(1); tap(w, 0.97, 0.2); tap(w, 0.97, 0.8); check("too far apart", w.port.calls.isEmpty) }
    do { let w = World(); w.hold(true); tap(w, 0.97, dt: 0.4); tap(w, 0.97, dt: 0.4); check("resting twice isn't tapping", w.port.calls.isEmpty); w.clock.advance(1); tap(w, 0.03); tap(w, 0.03); check("the brightness edge has none", w.port.calls.isEmpty); tap(w, 0.5, 0.5); tap(w, 0.5, 0.5); check("nor the middle", !w.port.calls.contains("mute")) }
    do { let w = World(); w.hold(true); tap(w, 0.97); w.slide((0.97, 0.6), (0.97, 0.4)); w.lift(); tap(w, 0.97); w.settle(); check("a slide in between forgets the tap", !w.port.calls.contains("mute") && w.port.volume > 0.55); let v = w.port.volume; tap(w, 0.97); check("and muting moves no level", w.port.calls.last == "mute" && w.port.volume == v) }
    do { let w = World(); w.e.handle(.freeEdges([.right])); w.clock.advance(1); tap(w, 0.98); tap(w, 0.98); check("without the key taps stay yours unless chosen", w.port.calls.isEmpty && w.send(.leftDown) == .pass) }
    do { var l = PadLayout.standard; l.right.doubleTapMutes = false; let w = World(l); w.hold(true); tap(w, 0.97); tap(w, 0.97); check("it can be turned off", w.port.calls.isEmpty); let back = try? LayoutFile.decode(LayoutFile.encode(l)); check("and stays off", back?.right.doubleTapMutes == false && back?.left.doubleTapMutes == false && PadLayout.standard.right.doubleTapMutes); var s = PadLayout.standard; s.left = s.right; check("it follows the volume to another edge", s.left.doubleTapMutes) }
    do { var l = PadLayout.standard, c = Corners(); c.bottomRight = .init("showDesktop"); l.corners = c; let w = World(l); w.hold(true); tap(w, 0.97, 0.95); tap(w, 0.97, 0.95); check("a corner of its own wins", w.port.calls == ["dock"], "\(w.port.calls)"); w.hold(false); tap(w, 0.97); w.hold(true); tap(w, 0.97); check("a tap from before the key doesn't count", w.port.calls == ["dock"]) }
    do { var seen: [Feedback] = []; let w = World(); w.co.onFeedback = { f, _ in seen.append(f) }; w.hold(true); tap(w, 0.97); tap(w, 0.97); RunLoop.main.run(until: Date().addingTimeInterval(0.01)); check("it says what became of it", seen.last == .muted(true), "\(seen.suffix(1))") }
}
scenario("two taps without the key") {
    func world(_ l: PadLayout = .standard, slides: Set<RailID> = []) -> World { let w = World(l); w.e.handle(.freeTaps(true)); w.e.handle(.freeEdges(slides)); w.clock.advance(1); return w }
    func tap(_ w: World, _ x: Double = 0.98, _ y: Double = 0.5, dt: Double = 0.05) { w.down(x, y); w.frame([(x, y)], dt: dt); w.lift(); w.settle() }
    do { let w = world(); tap(w); check("one does nothing", w.port.calls.isEmpty && w.send(.leftDown) == .pass && w.send(.leftUp) == .pass); tap(w); check("two mute", w.port.calls == ["mute"]); let a = w.send(.leftDown), b = w.send(.leftUp); check("no double click underneath", a == .suppress && b == .suppress); check("and the next click is yours", w.send(.leftDown) == .pass && w.send(.leftUp) == .pass && w.native); tap(w); tap(w); check("two more bring the sound back", w.port.calls == ["mute", "mute"] && !w.port.muted) }
    do { let w = world(); tap(w); w.down(0.98, 0.5); let a = w.send(.leftDown), b = w.send(.leftUp); w.lift(); w.settle(); check("a late first click goes through and changes nothing", a == .pass && b == .pass && w.port.calls == ["mute"]); check("the second is held back", w.send(.leftDown) == .suppress && w.send(.leftUp) == .suppress) }
    do { let w = world(); tap(w); w.down(0.98, 0.5); w.send(.leftDown); w.send(.leftUp); let p = w.send(.leftDown); w.send(.leftUp); w.lift(); w.settle(); check("a real press ends it and is yours", p == .pass && w.port.calls.isEmpty) }
    do { let w = world(); tap(w); tap(w); w.down(0.5, 0.5); let p = w.send(.leftDown), u = w.send(.leftUp); w.lift(); check("a real press right after muting is never held back", p == .pass && u == .pass) }
    do { let w = world(); tap(w); tap(w); w.clock.advance(0.5); check("nor is any click later", w.send(.leftDown) == .pass && w.send(.leftUp) == .pass); tap(w); let m = w.send(.leftDown, subtype: 0); w.send(.leftUp, subtype: 0); check("a mouse is untouched", m == .pass) }
    func quiet(_ n: String, _ l: PadLayout = .standard, _ f: (World) -> Void) { let w = world(l); f(w); w.lift(); w.settle(); check("\(n) doesn't mute", w.port.calls.isEmpty && w.native && !w.e.isListening, "\(w.port.calls)") }
    quiet("tapping slowly") { tap($0); $0.clock.advance(0.4); tap($0) }; quiet("resting twice") { tap($0, dt: 0.3); tap($0, dt: 0.3) }; quiet("tapping just inside") { tap($0, 0.92); tap($0, 0.92) }; quiet("two places") { tap($0, 0.98, 0.25); tap($0, 0.98, 0.8) }; quiet("the brightness edge") { tap($0, 0.02); tap($0, 0.02) }; quiet("the top row") { tap($0, 0.85, 0.05); tap($0, 0.85, 0.05) }; quiet("the middle") { tap($0, 0.5); tap($0, 0.5) }
    quiet("two fingers") { w in for _ in 0..<2 { w.finger += 10; w.frame([(0.98, 0.5), (0.9, 0.5)]); w.lift() } }; quiet("a finger resting elsewhere") { w in w.down(0.4, 0.5); for _ in 0..<2 { w.frame([(0.4, 0.5), (0.98, 0.5)]); w.frame([(0.4, 0.5)]) } }; quiet("sliding twice") { w in for _ in 0..<2 { w.slide((0.98, 0.6), (0.98, 0.4), n: 6); w.lift() } }; quiet("moving off the edge") { w in for _ in 0..<2 { w.slide((0.98, 0.5), (0.8, 0.5), n: 4); w.lift() } }
    quiet("typing") { w in w.send(.keyDown, key: 8); tap(w); tap(w) }; quiet("typing in between") { w in tap(w); w.send(.keyDown, key: 8); tap(w) }; quiet("a tap, then the key and a tap") { w in tap(w); w.hold(true); tap(w); w.hold(false); w.clock.advance(0.5) }
    do { var l = PadLayout.standard; l.right.doubleTapMutes = false; quiet("an edge where it is off", l) { tap($0); tap($0) }; var o = PadLayout.standard; o.right.enabled = false; quiet("an edge that is off", o) { tap($0); tap($0) } }
    do { let w = World(); w.clock.advance(1); tap(w); tap(w); check("off means off", w.port.calls.isEmpty); if let l = try? LayoutFile.decode(LayoutFile.encode(.standard)) { let i = World(l); i.clock.advance(1); tap(i); tap(i); check("an imported layout can't turn it on", i.port.calls.isEmpty) } }
    do { let w = world(); tap(w); w.down(0.98, 0.5); w.e.handle(.focus(Target(pid: 7, bundleID: "other"), w.layout)); w.lift(); w.settle(); check("a first click that switches apps doesn't spoil it", w.port.calls == ["mute"]) }
    do { let w = world(slides: [.right]); w.slide(); w.lift(); w.settle(); let v = w.port.volume; check("the edge still slides where that is on", v > 0.55); w.clock.advance(1); tap(w); tap(w); check("and taps", w.port.calls.last == "mute" && w.port.volume == v); tap(w); w.slide(); w.lift(); tap(w); w.settle(); check("a slide in between forgets the tap", w.port.calls.filter { $0 == "mute" }.count == 1) }
    do { let w = world(); w.slide(); w.settle(); check("taps alone don't make it slide", w.port.calls.isEmpty && !w.e.isListening); w.lift(); w.hold(true); tap(w); tap(w); check("with the key it is as before", w.port.calls == ["mute"]) }
    for (n, f) in [("pause", { (w: World) in w.c.setEnabled(false) }), ("sleep", { w in w.mac.events?(.willSleep) }), ("permission lost", { w in w.mac.trusted = false; w.mac.events?(.trustChanged) })] { let w = world(); tap(w); f(w); tap(w); check("\(n) ends it", w.port.calls.isEmpty && w.native) }
}
scenario("sliding the bottom where there is no video") {
    for (id, text) in [("com.apple.finder", false), ("com.apple.Notes", true), ("com.apple.Music", false)] { for free in [false, true] { var seen: [Feedback] = []; let h = Hits(), w = World(videoLayout), t = Target(pid: 42, bundleID: id); w.co.onProblem = { h.add($0) }; w.co.onFeedback = { f, _ in seen.append(f) }; w.port.field = text; w.port.frontmost = t; w.e.handle(.focus(t, w.layout)); if free { w.e.handle(.freeEdges([.bottom])); w.clock.advance(1) } else { w.hold(true) }
        w.down(0.3, 0.97); for i in 1...40 { w.frame([(0.3 + Double(i) * 0.01, 0.97)]) }; w.lift(); w.settle(); RunLoop.main.run(until: Date().addingTimeInterval(0.01)); check("\(id)\(free ? " without the key" : ""): no key, no message", w.port.calls.isEmpty && h.all.isEmpty && !drew(seen), "\(w.port.calls) \(h.all) \(seen)") } }
}
scenario("mute, shortcuts and presses") {
    do { var seen: [Feedback] = []; var l = PadLayout.standard, c = Corners(); c.bottomLeft = .init("toggleMute"); l.corners = c; let w = World(l); w.co.onFeedback = { f, _ in seen.append(f) }; w.hold(true); for _ in 0..<2 { w.down(0.03, 0.97); w.frame([(0.03, 0.97)]); w.lift() }; w.settle(); RunLoop.main.run(until: Date().addingTimeInterval(0.01)); check("muting says what became of it", seen.last == .muted(true), "\(seen.suffix(2))") }
    do { var due: [@Sendable () -> Void] = [], seen: [Feedback] = []; let w = World(); w.co.later = { _, f in due.append(f) }; w.co.onFeedback = { f, _ in seen.append(f) }; w.co.press(.init("brightnessDown")); w.settle(); due.forEach { $0() }; RunLoop.main.run(until: Date().addingTimeInterval(0.01)); check("a level from a shortcut is taken away again", seen.last == .settled && due.count == 1) }
    do { let w = World(); w.co.press(.init("volumeUp")); w.settle(); check("a shortcut needs no hold", w.port.volume > 0.5); w.co.press(.init("toggleMute")); w.settle(); check("and mutes", w.port.calls.last == "mute") }
    check("suggestions exist and stay in the catalog", ["com.brave.Browser", "com.spotify.client", "com.apple.TextEdit", nil].allSatisfy { !ActionCatalog.suggested(for: $0).isEmpty } && ActionCatalog.all.allSatisfy { !ActionCatalog.effect($0).isEmpty })
    var s = IndicatorState(); _ = s.handle(.muted(true), .compact); check("the muted pill leaves by itself", s.visible && s.due(s.token)); let a = IndicatorSizes.base(.muted(true), lines: 1), b = IndicatorSizes.base(.level(symbol: "", title: "", value: 0, atLimit: false), lines: 1); check("it has the size of every other sign, and so its place", a.w == b.w && a.h == b.h)
}
scenario("idle cost") {
    let w = World(); w.down(0.5, 0.5); let b = w.touch.built; for i in 0..<1000 { w.frame([(0.3 + Double(i % 50) * 0.005, 0.5)]) }; check("moving a finger builds nothing", w.touch.built == b, "\(w.touch.built - b)"); w.lift(); check("a lift is still seen", w.touch.built == b + 1)
    w.down(0.5, 0.5); w.hold(true); let c = w.touch.built; for i in 0..<50 { w.frame([(0.3 + Double(i) * 0.004, 0.5)]) }; check("every frame counts while held", w.touch.built == c + 50); w.settle(); check("a finger from before the key does nothing", w.port.calls.isEmpty); w.lift(); w.tapTop(); w.settle(); check("the next touch works", w.port.calls == ["media 16"])
    let p = World(start: false); p.c.start(enabled: false); check("paused has no timer", p.mac.timers.isEmpty); let r = World(); check("ready polls slowly", r.mac.timers.last?.0 == 5)
}
scenario("windows that watch the pad") {
    let w = World(start: false); w.c.start(enabled: false); let a = Owner(), b = Owner(), h = Hits()
    check("practice opens it without the filter", w.c.beginTouchObservation(a) { _, _ in h.add("a") } == nil && w.touch.isOpen && w.tap.opens == 0); _ = w.c.beginTouchObservation(b) { _, _ in h.add("b") }; w.down(0.5, 0.5); w.c.endTouchObservation(b); w.c.endTouchObservation(b); w.frame([(0.5, 0.4)]); check("each ends only its own", h.all.sorted() == ["a", "a", "b"]); w.c.endTouchObservation(a); check("closed when nobody needs it", !w.touch.isOpen)
    let r = World(); _ = r.c.beginTouchObservation(a) { _, _ in }; r.c.endTouchObservation(a); check("a running session keeps the pad", r.touch.isOpen && r.c.state == .ready); let m = World(); m.co.update { $0.muted = true }; m.hold(true); m.slide(); m.lift(); m.tapTop(); m.settle(); check("practice sends nothing", m.port.calls.isEmpty)
}
final class Owner {}
final class Hits: @unchecked Sendable { private let l = NSLock(); private var v: [String] = []; func add(_ s: String) { l.lock(); v.append(s); l.unlock() }; var all: [String] { l.lock(); defer { l.unlock() }; return v } }
scenario("late callbacks and overload") {
    let w = World(); let old = w.tap.links[0]; w.c.setEnabled(false); w.c.setEnabled(true); w.hold(true); w.down(0.5, 0.05); check("an old filter can't act", w.send(.leftDown, link: old) == .pass && w.send(.keyDown, key: 53, link: old) == .pass && w.e.ownsAnything); w.lift(); w.settle(); check("the new one still works", w.port.calls == ["media 16"]); let n = w.port.calls.count; w.slide(); w.settle(); let v = w.port.calls.count; w.frame([(0.98, 0.1), (0.2, 0.2)], run: 0); check("old frames are ignored", w.e.ownsAnything && v > n); old.interrupted(.timedOut); check("an old timeout is ignored", w.c.state == .ready)
    let o = World(); let gate = DispatchSemaphore(value: 0); o.e.effectQueue.async { gate.wait() }; o.hold(true); var worst = 0; for _ in 0..<400 { o.tapTop(); worst = max(worst, o.e.pending) }; check("the queue is bounded", worst <= InputEngine.pendingLimit && o.e.counters.overloads > 0 && !o.e.ownsAnything && o.native); gate.signal(); o.settle(); check("no stale command runs", o.port.calls.isEmpty); o.hold(false); o.hold(true); o.tapTop(); o.settle(); check("a fresh hold works", o.port.calls == ["media 16"])
    let s = World(); s.port.blocking = true; s.hold(true); for _ in 0..<120 { s.tapTop(); s.e.effectQueue.sync {} }; check("slow actions end the hold", s.e.counters.lastCancel == .overload && s.native); s.port.blocking = false; for _ in 0..<200 { s.port.hold.signal() }; s.settle(); check("the rest is dropped", s.port.calls.count <= 1)
    weak var c: CaptureController?, e: InputEngine?, co: Coordinator?; do { let g = World(); c = g.c; e = g.e; co = g.co; g.hold(true); g.slide(); g.settle(); g.c.shutDown(); g.touch.runs = [] }; RunLoop.main.run(until: Date().addingTimeInterval(0.02)); check("everything is released", c == nil && e == nil && co == nil)
    let i = World(start: false); i.tap.onOpen = { $0.interrupted(.disabledByUser) }; i.c.start(enabled: true); check("interrupted while opening", i.c.state != .ready && !i.e.isEnabled && !i.touch.isOpen)
}
struct RNG: RandomNumberGenerator { var s: UInt64; mutating func next() -> UInt64 { s &+= 0x9E3779B97F4A7C15; var z = s; z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9; z = (z ^ (z >> 27)) &* 0x94D049BB133111EB; return z ^ (z >> 31) } }
scenario("random sequences") {
    var steps = 0
    for seed in 0..<250 {
        var r = RNG(s: UInt64(seed)), bad: [String] = []; let w = World(); var held = false, spoiled = false; func u() -> Double { .random(in: 0...1, using: &r) }
        if seed % 2 == 0 { w.e.handle(.freeEdges([.left, .right])) }; if seed % 3 == 0 { w.e.handle(.freeTaps(true)) }
        for _ in 0..<160 { steps += 1; let before = w.port.calls.count; var ended = false
            switch Int.random(in: 0..<18, using: &r) {
            case 0, 1, 2: held.toggle(); spoiled = false; w.hold(held); case 3: w.lift(); case 4: w.send(.keyDown, key: 8); spoiled = true; case 5: w.frame([(u(), u()), (u(), u())]); case 6: w.down(u(), u(), device: 2); case 7: w.lift(device: 2)
            case 8: if w.send(.moved) == .suppress { bad.append("moved held back") }; case 9: if w.send(.leftDown, subtype: 0) == .suppress { bad.append("mouse held back") }; w.send(.leftUp, subtype: 0); case 10: let d = w.send(.leftDown), up = w.send(.leftUp); if d == .pass && up == .suppress { bad.append("lone release held back") }
            case 11: w.clock.advance(u() * 0.6); w.e.tick(); case 12: w.mac.events?([SystemEvent.willSleep, .locked, .devicesChanged].randomElement(using: &r)!); w.mac.events?(.didWake); w.mac.events?(.unlocked); held = false; ended = true; case 13: w.c.setEnabled(false); w.c.setEnabled(true); held = false; ended = true; case 14: w.frame([(u(), u())], valid: false)
            default: if u() < 0.3 { w.slide((u(), 0.08), (u(), 0.08), n: 6); if u() < 0.6 { w.lift() }; break }; let x = u() < 0.6 ? 0.98 : u(); w.slide((x, u()), (x, u()), n: 6); if u() < 0.5 { w.lift() } }
            w.settle(); let new = w.port.calls.dropFirst(before).filter { $0 != "scroll 4" }; if !new.isEmpty && (!held || spoiled) && !ended && !new.allSatisfy({ $0 == "level" && seed % 2 == 0 || $0 == "mute" && seed % 3 == 0 }) { bad.append("sent without the key: \(new.first!)") } }
        w.c.shutDown(); w.settle(); let n = w.port.calls.count; w.slide(); w.settle(); if w.port.calls.count != n || !w.native { bad.append("active after quit") }; check("seed \(seed)", bad.isEmpty, bad.prefix(2).joined(separator: ", "))
    }
    print("   random: 250 seeds, \(steps) steps")
}
scenario("shapes, templates and files") {
    let rec = Recognizer(shapes: ShapeLibrary.starterShapes()), names = Dictionary(uniqueKeysWithValues: ShapeLibrary.starterShapes().map { ($0.name, 0) }); check("four example shapes", names.count == 4); var g = RNG(s: 99), right = 0, wrong = 0; let shapes = ShapeLibrary.starterShapes(), r2 = Recognizer(shapes: shapes)
    for s in shapes { for _ in 0..<150 { let a = Double.random(in: -0.12...0.12, using: &g), k = Double.random(in: 0.3...0.6, using: &g); let p = s.samples[0].map { q in Vec2(0.5 + k * (q.x * cos(a) - q.y * sin(a)) + .random(in: -0.006...0.006, using: &g), 0.5 + 1.68 * k * (q.x * sin(a) + q.y * cos(a)) + .random(in: -0.006...0.006, using: &g)) }; if case .match(let id, _) = r2.recognize(p, aspect: 1.68) { if id == s.id { right += 1 } else { wrong += 1 } } } }
    check("varied drawings are recognized", right >= 570 && wrong == 0, "\(right) right, \(wrong) wrong"); if case .rejected = rec.recognize([Vec2(0.5, 0.5), Vec2(0.51, 0.5)], aspect: 1.68) { check("a dot is refused", true) } else { check("a dot is refused", false) }
    check("31 and 11 templates", TemplateLibrary.apps.count == 31 && TemplateLibrary.generals.count == 11); for t in TemplateLibrary.all { check(t.name, (try? LayoutFile.decode(LayoutFile.encode(t.layout)))?.allBindings.map(\.binding) == t.layout.allBindings.map(\.binding)) }
    for bad in ["", "{", "[]", "{\"format\":\"glide-layout\",\"schemaVersion\":99}", String(repeating: "[", count: 200)] { check("refuses a damaged file", (try? LayoutFile.decode(Data(bad.utf8))) == nil) }
}

print("offline 1.6.3: \(passed) passed, \(failures.count) failed"); failures.prefix(40).forEach { print("FAIL \($0)") }
print("GATE-RESULT v1 run=\(run) passed=\(passed) failed=\(failures.count) refusals=0 end"); exit(failures.isEmpty ? 0 : 1)
