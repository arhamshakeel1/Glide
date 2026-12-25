// A supervised trial of gestures in Practice, for the owner's own hands. It reads the trackpad the way Glide does and only
// describes what would have happened. It has no event filter, sends nothing, saves nothing and closes by itself.
import AppKit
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
/// Opening it is an error, not a no-op: capture is never started here.
final class RefusedTap: TapBackend { let isAlive = false; func open(_ l: TapLink) -> Bool { fatalError("the trial tried to open an event filter") }; func close() {} }

struct TrialView: View {
    @ObservedObject var model: AppModel
    @State var left: Int
    private let clock = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    var body: some View {
        VStack(spacing: 0) {
            HStack { Image(systemName: "testtube.2"); Text("Glide trial. Nothing here changes your Mac.").fontWeight(.medium); Spacer(); Text("Closes in \(left / 60):\(left % 60 < 10 ? "0" : "")\(left % 60)").monospacedDigit(); Button("Stop") { NSApp.terminate(nil) } }.padding(12).background(Color.orange.opacity(0.18))
            VStack(alignment: .leading, spacing: 4) {
                Text("1. Without any key: slide up the very right edge, then down. Rest a finger on the edge. Move the pointer normally for a bit.")
                Text("2. Hold right Command: slide across the top row and lift. Slide out of the row. Slide the bottom edge right, then left.")
                Text("3. Hold right Command: tap the bottom left corner twice. Tap the right third of the bottom edge. Scroll with two fingers.")
            }.font(.callout).frame(maxWidth: .infinity, alignment: .leading).padding(12)
            Divider()
            PracticePane()
        }.frame(width: 660, height: 640).environmentObject(model).environmentObject(model.prefs)
            .onReceive(clock) { _ in left -= 1; if left <= 0 { NSApp.terminate(nil) } }
    }
}
@MainActor final class Delegate: NSObject, NSApplicationDelegate {
    var window: NSWindow?, model: AppModel!, last = 0.0, lastTime = 0.0, timer: Timer?
    func applicationDidFinishLaunching(_ n: Notification) {
        model = AppModel(defaults: MemoryDefaults(suiteName: nil)!, folder: URL(fileURLWithPath: "/nonexistent/glide-trial"), port: LiveSystem(),
                         environment: CaptureEnvironment(isTrusted: { false }, tap: RefusedTap(), touch: Multitouch(), modifierFlags: { nil }, watch: { _ in {} }, every: { _, _ in {} }, onMain: { $0() }))
        var l = PadLayout.standard; l.bottom = Rail(.mediaStrip); var c = Corners(); c.bottomLeft = .init("toggleMute"); l.corners = c
        model.edit("Trial") { let id = $0.id; $0 = l; $0.id = id }; model.banner = nil; model.prefs.freeEdges = [.left, .right]; model.pane = .practice
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 660, height: 640), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "Glide trial"; w.isReleasedWhenClosed = false; w.contentViewController = NSHostingController(rootView: TrialView(model: model, left: 600)); w.center(); w.makeKeyAndOrderFront(nil); window = w; NSApp.activate(ignoringOtherApps: true)
        PracticeSession.onEntry = { t, good in print("SAID \(good ? "+" : "-") \(t)") }
        // Only this program's own time, never what was touched.
        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.measure() } }; measure()
        print("TRIAL OPEN trackpads \(model.devices.count)")
    }
    func measure() {
        var u = rusage(); getrusage(RUSAGE_SELF, &u); let t = Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6, now = ProcessInfo.processInfo.systemUptime
        if lastTime > 0 { print(String(format: "CPU %.1f%% over %.0f s, peak memory %.0f MB", (t - last) / (now - lastTime) * 100, now - lastTime, Double(u.ru_maxrss) / 1_048_576)) }
        last = t; lastTime = now
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ a: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ n: Notification) { measure(); model.capture.shutDown(); print("TRIAL CLOSED trackpad released \(!model.capture.provider.isRunning)") }
}
let app = NSApplication.shared, delegate = MainActor.assumeIsolated { Delegate() }
app.delegate = delegate; app.setActivationPolicy(.regular)
// A second end that doesn't depend on the window: ten and a half minutes, whatever happens.
DispatchQueue.global().asyncAfter(deadline: .now() + 630) { exit(0) }
app.run()
