import GlideCore
import AppKit
import Combine
import MacActions
import MacInput
import PadCore
import SwiftUI
import UniformTypeIdentifiers

struct RootView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var prefs: Preferences
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.colorScheme) private var scheme
    @State private var sidebar = true
    var body: some View {
        HStack(spacing: 0) {
            if sidebar { Sidebar(pane: $model.pane).frame(width: Space.sidebar).transition(still ? .identity : .move(edge: .leading)); Rectangle().fill(Surface.line(scheme, strong: false)).frame(width: 1) }
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    PaneTile(pane: model.pane, size: 25); Text(model.pane.title).font(.system(size: 17, weight: .semibold)).lineLimit(1).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 12)
                    if [.edges, .shapes, .practice].contains(model.pane) { LayoutChooser() }
                }.padding(.leading, sidebar ? Space.page + 2 : 92).padding(.trailing, Space.page).frame(height: Space.header)
                Rectangle().fill(Surface.line(scheme, strong: false)).frame(height: 1)
                if model.captureState == .permissionNeeded && model.pane != .privacy {
                    bar("Glide is waiting for permission. You can edit and practice meanwhile.", "lock.circle") { Button("Set Up…") { model.pane = .privacy } }
                }
                if let b = model.banner { bar(b.text, b.isProblem ? "exclamationmark.triangle" : "info.circle") { Button { model.banner = nil } label: { Image(systemName: "xmark") }.buttonStyle(.borderless).accessibilityLabel("Dismiss message") } }
                // The shell stays still. The old page is gone at once and the new one comes in, so they never show through each other.
                pane.arrive(y: 10).id(model.pane).transition(.identity).frame(maxWidth: .infinity, maxHeight: .infinity)
            }.frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top).background(Surface.page(scheme)).animation(Motion.change(still), value: model.banner)
        }
        .ignoresSafeArea(.container, edges: .top)
        .frame(minWidth: 700, minHeight: 520)
        .environmentObject(model).environmentObject(prefs)
        .sheet(item: $model.importing) { ImportReview(candidate: $0).environmentObject(model).environmentObject(prefs) }
        .sheet(isPresented: $model.checkingHardware) { HardwareCheckView().environmentObject(model).environmentObject(prefs) }
        .onReceive(NotificationCenter.default.publisher(for: .glideToggleSidebar)) { _ in withAnimation(Motion.change(still, Motion.page)) { sidebar.toggle() } }
    }
    private func bar<B: View>(_ t: String, _ s: String, @ViewBuilder _ b: () -> B) -> some View {
        VStack(spacing: 0) { HStack { Image(systemName: s); Text(t).lineLimit(2); Spacer(minLength: 8); b() }.font(.callout).padding(.horizontal, 20).padding(.vertical, 8).background(Color.primary.opacity(0.05)); Divider() }.transition(.opacity)
    }
    @ViewBuilder private var pane: some View {
        switch model.pane {
        case .general: GeneralPane(); case .activation: ActivationPane(); case .edges: EdgesPane(); case .shapes: ShapesPane()
        case .layouts: LayoutsPane(); case .feedback: FeedbackPane(); case .practice: PracticePane(); case .privacy: PrivacyPane()
        }
    }
}
/// Quiet navigation. One highlight glides to the chosen page. The arrow keys work as in any list.
struct Sidebar: View {
    @Binding var pane: Pane
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @FocusState private var focused: Bool
    @State private var over: Pane?
    static let groups: [(String?, [Pane])] = [(nil, [.general]), ("Trackpad", [.activation, .edges, .shapes, .layouts]), ("Glide", [.feedback, .practice, .privacy])]
    private static let row: CGFloat = 36, caption: CGFloat = 30
    private static let order = groups.flatMap(\.1)
    /// Every row has the same height, so the highlight's place follows from the page alone.
    private static func y(_ p: Pane) -> CGFloat { var y: CGFloat = 0; for (t, ps) in groups { if t != nil { y += caption }; for q in ps { if q == p { return y }; y += row } }; return y }
    var body: some View {
        ScrollView {
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.15)).overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(focused ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.primary.opacity(0.08)), lineWidth: focused ? 2 : 1)).frame(height: Self.row).offset(y: Self.y(pane)).animation(Motion.change(still), value: pane)
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Self.groups, id: \.1) { t, ps in
                        if let t { Text(t).font(.system(size: 11, weight: .semibold)).foregroundStyle(.quiet).padding(.leading, 8).padding(.bottom, 5).frame(height: Self.caption, alignment: .bottomLeading).accessibilityAddTraits(.isHeader) }
                        ForEach(ps) { p in
                            Button { pane = p } label: { HStack(spacing: 9) { PaneTile(pane: p); Text(p.title).font(.system(size: 13, weight: .medium)).lineLimit(1); Spacer(minLength: 0) }.padding(.horizontal, 6).frame(height: Self.row).background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(over == p && pane != p ? 0.05 : 0))).contentShape(Rectangle()) }
                                .buttonStyle(.plain).onHover { v in over = v ? p : (over == p ? nil : over) }.accessibilityAddTraits(pane == p ? .isSelected : [])
                        }
                    }
                }
            }.padding(.horizontal, 12).padding(.bottom, 14)
        }.padding(.top, 44).frame(maxHeight: .infinity)
            .background { if opaque { Color(nsColor: .underPageBackgroundColor) } else { SidebarMaterial() } }
            .focusable().focused($focused).focusEffectDisabled().onMoveCommand { d in
                guard let i = Self.order.firstIndex(of: pane) else { return }; let j = d == .down ? i + 1 : d == .up ? i - 1 : i; if Self.order.indices.contains(j) { pane = Self.order[j] }
            }.accessibilityElement(children: .contain).accessibilityLabel("Pages")
    }
}

extension Notification.Name { static let glideToggleSidebar = Notification.Name("glide.sidebar"), glideOpenSettings = Notification.Name("glide.settings") }

// MARK: Import and export

@MainActor enum LayoutFiles {
    static func export(_ m: AppModel) {
        let l = m.editing, warn = LayoutFile.sensitiveItems(in: l)
        if !warn.isEmpty {
            let a = NSAlert(); a.messageText = "This layout includes personal details"; a.informativeText = "Anyone you share the file with can read them:\n\n" + warn.prefix(6).joined(separator: "\n"); a.addButton(withTitle: "Export Anyway"); a.addButton(withTitle: "Cancel")
            guard a.runModal() == .alertFirstButtonReturn else { return }
        }
        let p = NSSavePanel(); p.allowedContentTypes = [.glideLayout]; p.nameFieldStringValue = l.name.replacingOccurrences(of: "/", with: "-") + ".glidelayout"
        guard p.runModal() == .OK, let u = p.url else { return }
        do { try LayoutFile.encode(l).write(to: u, options: .atomic); m.banner = Banner(text: "Exported “\(l.name)”.", isProblem: false) } catch { m.banner = Banner(text: "The layout couldn’t be exported: \(error.localizedDescription)", isProblem: true) }
    }
    static func importFile(_ m: AppModel) { if let u = Panels.open([.glideLayout, .json], message: "Choose a Glide layout") { m.open(u) } }
}
struct ImportReview: View {
    @State var candidate: ImportCandidate
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var prefs: Preferences
    @Environment(\.dismiss) private var dismiss
    @State private var reviewed = false
    @State private var replace = false
    var body: some View {
        let l = candidate.layout, warn = LayoutFile.sensitiveItems(in: l), missing = l.allBindings.filter { ["openFile", "openFolder", "openApp"].contains($0.binding.id) && Capabilities.problem(action: $0.binding) != nil }, clash = model.existing(for: l.appBundleID)
        VStack(alignment: .leading, spacing: 12) {
            Text("Add “\(l.name)”?").font(.headline)
            Text(l.appBundleID.map { "For \(Apps.name($0))\(Apps.installed($0) ? "" : ", which isn’t installed here")" } ?? "Not tied to an app").foregroundStyle(.quiet)
            PadView(layout: l, tint: Color.accentColor).padFrame(360)
            Text("\(l.buttons.count) buttons, \(l.enabledRails.count) sliders, \(l.shapes.count) shapes, from \(candidate.source)").font(.callout).foregroundStyle(.quiet)
            if !warn.isEmpty { VStack(alignment: .leading, spacing: 4) { Text("Check these before adding").fontWeight(.medium); ForEach(warn, id: \.self) { Text($0).font(.callout).fixedSize(horizontal: false, vertical: true) }; Toggle("I’ve checked them", isOn: $reviewed) } }
            if !missing.isEmpty { Text("\(missing.count) \(missing.count == 1 ? "item isn’t" : "items aren’t") on this Mac. Choose \(missing.count == 1 ? "it" : "them") again in the layout after adding.").font(.callout) }
            if let clash { Picker("“\(clash.name)” already uses this app", selection: $replace) { Text("Keep both, new one off").tag(false); Text("Replace it").tag(true) }.pickerStyle(.radioGroup) }
            HStack { Spacer(); Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction); Button("Add Layout") { model.add(l, conflict: replace ? .replace : .keepBoth, actionName: "Import Layout"); model.pane = .layouts; dismiss() }.keyboardShortcut(.defaultAction).disabled(!warn.isEmpty && !reviewed) }
        }.padding(20).frame(width: 400)
    }
}

// MARK: Hardware check

/// The short, self ending test of the pointer filter. Actions are muted for its whole length.
struct HardwareCheckView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var prefs: Preferences
    @Environment(\.dismiss) private var dismiss
    @StateObject private var session = PracticeSession(layout: .standard, trigger: .standard)
    @State private var left = 120
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack { Text("Check Your Trackpad").font(.headline); Spacer(); Text("Closes in \(left) s").foregroundStyle(.quiet).monospacedDigit() }
            Text("Everything here is a rehearsal. No control does anything to your Mac.").foregroundStyle(.quiet)
            PracticePad(session: session, layout: .standard, tint: Color.accentColor).allowsHitTesting(false).padFrame(340).frame(maxWidth: .infinity)
            VStack(alignment: .leading, spacing: 7) {
                row("Touch all four corners of the trackpad", "\(session.corners.count) of 4", session.corners.count == 4)
                row("Hold \(prefs.trigger.spoken)", session.held.isEmpty ? "Not held" : Trigger(recording: session.held).keycaps.joined(separator: " "), !session.held.isEmpty && prefs.trigger.matches(session.held))
                row("While holding, slide up the right edge", "\(session.stepsMoved) steps", session.stepsMoved > 0)
                row("While holding, tap the top row, or slide and lift", "\(session.buttonsFired) (expect one per tap)", session.buttonsFired > 0)
                row("While holding, scroll with two fingers", session.yielded > 0 ? "Left to macOS" : "Waiting", session.yielded > 0)
                row("While holding, draw a circle", "\(session.shapesMatched) recognized", session.shapesMatched > 0)
            }
            HStack { Button("Start Over") { session.reset(); left = 120 }; Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }
        }.padding(20).frame(width: 470)
        .onAppear { model.practicing = true; session.trigger = prefs.trigger; session.attach(model.capture) }
        .onDisappear { session.detach(); model.practicing = model.pane == .practice }
        .onReceive(timer) { _ in left -= 1; if left <= 0 { dismiss() } }
    }
    private func row(_ t: String, _ v: String, _ ok: Bool) -> some View { HStack { Image(systemName: ok ? "checkmark.circle.fill" : "circle").foregroundStyle(ok ? AnyShapeStyle(.tint) : AnyShapeStyle(.quiet)); Text(t); Spacer(); Text(v).foregroundStyle(.quiet) }.accessibilityElement(children: .combine).accessibilityValue(ok ? "Done" : "Not done") }
}

// MARK: Onboarding

struct OnboardingView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var prefs: Preferences
    @State var step = 0
    var close: () -> Void
    @StateObject private var session = PracticeSession(layout: .standard, trigger: .standard)
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var demo = 0
    private let ticker = Timer.publish(every: 1.8, on: .main, in: .common).autoconnect()
    private static let titles = ["Your trackpad has more edges than you use", "What Glide needs", "Hold the key", "Try it"]
    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 14) { Text(Self.titles[step]).font(.title2.weight(.semibold)); content }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(28)
            Divider()
            HStack {
                Button("Skip") { finish() }.opacity(step == 3 ? 0 : 1).disabled(step == 3)
                Spacer()
                Button("Back") { step -= 1 }.disabled(step == 0)
                Button(step == 3 ? "Finish" : step == 1 && model.captureState == .permissionNeeded ? "Continue in Practice" : "Continue") { if step == 3 { finish() } else { step += 1 } }.keyboardShortcut(.defaultAction)
            }.overlay { Text("\(step + 1) of 4").foregroundStyle(.quiet).accessibilityLabel("Step \(step + 1) of 4") }.padding(16)
        }.frame(width: 580, height: 560).environmentObject(model).environmentObject(prefs)
        .onAppear { model.practicing = true; session.trigger = prefs.trigger; session.attach(model.capture) }
        .onDisappear { session.detach(); model.practicing = false }
        .onChange(of: prefs.trigger) { _, v in session.trigger = v }
    }
    private func finish() { prefs.onboarded = true; close() }
    @ViewBuilder private var content: some View {
        switch step {
        case 0:
            Text("Hold \(prefs.trigger.spoken) and the edges become sliders, the top becomes buttons, and the middle reads shapes you draw. Let go and it’s an ordinary trackpad again.").fixedSize(horizontal: false, vertical: true)
            demoPad.padFrame(420).frame(maxWidth: .infinity)
            Text(["Slide an edge", "Tap the top row", "Draw in the middle"][demo % 3]).font(.callout).foregroundStyle(.quiet).frame(maxWidth: .infinity)
        case 1:
            ScrollView { VStack(alignment: .leading, spacing: 14) { PermissionGuide(); Text("Glide stores no touches, has no account and never goes online. You can practice before deciding.").foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true) } }
        case 2:
            Text("Hold \(prefs.trigger.spoken) now, then rest a finger on the trackpad.")
            VStack(alignment: .leading, spacing: 10) {
                check(prefs.trigger.matches(session.held), "Key", session.held.isEmpty ? "Waiting for \(prefs.trigger.spoken)" : Trigger(recording: session.held).keycaps.joined(separator: " "))
                check(session.hardwareSeen, "Trackpad", session.hardwareProblem ?? (session.hardwareSeen ? model.devices.map(\.name).joined(separator: " and ") : "Waiting for a touch"))
            }
            Text("Would you rather use another key?").padding(.top, 8); TriggerRecorder()
        default:
            Text("Hold \(prefs.trigger.spoken) and use the trackpad, or drag on the picture. In the top row you can also slide and lift to choose. Nothing here affects your Mac.").fixedSize(horizontal: false, vertical: true)
            PracticePad(session: session, layout: .standard, tint: Color.accentColor).padFrame(380).frame(maxWidth: .infinity)
            HStack(spacing: 18) { check(session.stepsMoved > 0, "Slide the right edge", nil); check(session.buttonsFired > 0, "Tap the top middle", nil); check(session.shapesMatched > 0, "Draw a circle", nil) }.frame(maxWidth: .infinity)
            HStack { Text(session.log.first?.text ?? "Input: \(session.source.rawValue)").font(.callout).foregroundStyle(.quiet).lineLimit(1); Spacer(); Button("Retry") { session.reset() } }
        }
    }
    private func check(_ ok: Bool, _ t: String, _ d: String?) -> some View { HStack { Image(systemName: ok ? "checkmark.circle.fill" : "circle").foregroundStyle(ok ? AnyShapeStyle(.tint) : AnyShapeStyle(.quiet)); Text(t); if let d { Text(d).foregroundStyle(.quiet) } }.accessibilityElement(children: .combine).accessibilityValue(ok ? "Done" : "Not done") }
    private var demoPad: some View {
        PadView(layout: .standard, active: [Region.rail(.right), .slot(1), .draw][demo % 3], stroke: demo % 3 == 2 ? ShapeLibrary.circle(rx: 0.11, ry: 0.2) .map { Vec2($0.x, $0.y + 0.08) } : [], level: 0.62, labels: false, tint: Color.accentColor)
            .animation(still ? nil : .easeInOut(duration: 0.16), value: demo).onReceive(ticker) { _ in demo += 1 }.accessibilityLabel("Demonstration of an edge slide, a button tap and a drawn circle")
    }
}
