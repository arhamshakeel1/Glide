import GlideCore
import MacCapture
import MacActions
import MacInput
import PadCore
import SwiftUI

// MARK: Shapes

struct ShapesPane: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var prefs: Preferences
    @State private var studio: StudioTarget?
    var body: some View {
        let l = model.editing.shapes
        Page {
            HStack { Hint("Draw one in the middle of the pad while holding \(prefs.trigger.spoken)."); Button("Teach a Shape…") { studio = StudioTarget(shape: nil) }.keyboardShortcut("t", modifiers: [.command, .option]) }
            if l.isEmpty {
                VStack(spacing: 8) { Image(systemName: "scribble.variable").font(.largeTitle).foregroundStyle(.tertiary); Text("No shapes in this layout").font(.headline); Text("Teach one by drawing it three times. The middle of the pad stays native until you do.").foregroundStyle(.quiet).multilineTextAlignment(.center)
                    Button("Add Examples") { model.edit("Add Example Shapes") { $0.shapes = ShapeLibrary.starterShapes() } } }.frame(maxWidth: .infinity).padding(.top, 60)
            } else {
                VStack(spacing: Space.gap) { ForEach(Array(stride(from: 0, to: l.count, by: 2)), id: \.self) { i in Pair { card(l[i]) } second: { if i + 1 < l.count { card(l[i + 1]) } else { Color.clear.frame(height: 1) } } } }
            }
        }.sheet(item: $studio) { ShapeStudio(target: $0).environmentObject(model).environmentObject(prefs) }
    }
    /// A picture of the stroke, what it is called and what it does.
    private func card(_ s: PadShape) -> some View {
        Card {
            HStack(spacing: 12) {
                ShapeThumb(samples: s.samples, size: 54)
                VStack(alignment: .leading, spacing: 3) { Text(s.name).fontWeight(.semibold).lineLimit(1); Text(conflict(s) ?? ActionCatalog.title(for: s.action)).font(.callout).foregroundStyle(.quiet).lineLimit(2) }
                Spacer(minLength: 4)
                Toggle("\(s.name) on", isOn: Binding(get: { s.enabled }, set: { v in change(v ? "Turn On Shape" : "Turn Off Shape", s) { $0.enabled = v } })).labelsHidden().toggleStyle(.switch)
            }.padding(Space.inset).opacity(s.enabled ? 1 : 0.6)
            Line("") { Button("Edit…") { studio = StudioTarget(shape: s) }; Menu { items(s) } label: { Image(systemName: "ellipsis.circle") }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("Options for \(s.name)") }
        }.contextMenu { items(s) }
    }
    private func change(_ n: String, _ s: PadShape, _ f: @escaping (inout PadShape) -> Void) { model.edit(n) { l in if let i = l.shapes.firstIndex(where: { $0.id == s.id }) { f(&l.shapes[i]) } } }
    @ViewBuilder private func items(_ s: PadShape) -> some View {
        Button("Edit…") { studio = StudioTarget(shape: s) }
        Button("Duplicate") { model.edit("Duplicate Shape") { l in var c = s; c.id = UUID(); c.name = String("\(s.name) Copy".prefix(80)); c.enabled = false; l.shapes.append(c) } }
        Menu("Copy to Layout") { ForEach(model.library.layouts.filter { $0.id != model.editingID }) { l in Button(l.name) { var c = s; c.id = UUID(); model.commit("Copy Shape") { lib in if let i = lib.layouts.firstIndex(where: { $0.id == l.id }) { lib.layouts[i].shapes.append(c) } } } } }
        Divider(); Button("Delete", role: .destructive) { model.edit("Delete Shape") { $0.shapes.removeAll { $0.id == s.id } } }
    }
    private func conflict(_ s: PadShape) -> String? {
        guard s.enabled else { return nil }
        return Recognizer(shapes: model.editing.shapes.filter { $0.enabled && $0.id != s.id }).conflict(for: s.samples.compactMap(StrokeForm.init(exemplar:))).map { "Too similar to “\($0.name)”. Neither may be recognized." }
    }
}
struct StudioTarget: Identifiable { let id = UUID(); let shape: PadShape? }

/// Three samples, a conflict check and a safe test. Nothing drawn here runs an action.
struct ShapeStudio: View {
    let target: StudioTarget
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var prefs: Preferences
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var action: ActionBinding
    @State private var trainer: ShapeTrainer
    @State private var live: [Vec2] = []
    @State private var drawing = false
    @State private var message: String?
    @State private var testing = false
    @State private var tested: (text: String, good: Bool)?
    @StateObject private var touch = TouchInk()
    @State private var useTouch = false
    init(target: StudioTarget) {
        self.target = target; _name = State(initialValue: target.shape?.name ?? ""); _action = State(initialValue: target.shape?.action ?? .init("missionControl")); _trainer = State(initialValue: ShapeTrainer(existing: target.shape?.samples ?? []))
    }
    private var others: Recognizer { Recognizer(shapes: model.editing.shapes.filter { $0.enabled && $0.id != target.shape?.id }) }
    private var conflict: (name: String, score: Double)? { others.conflict(for: trainer.forms) }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(target.shape == nil ? "Teach a Shape" : "Edit Shape").font(.headline)
            HStack(alignment: .top, spacing: 16) {
                VStack(spacing: 8) {
                    canvas
                    Text(prompt).font(.callout).foregroundStyle(.quiet).frame(height: 32, alignment: .top).multilineTextAlignment(.center).frame(width: 360)
                }
                Form {
                    TextField("Name", text: $name, prompt: Text("Circle"))
                    ActionField(label: "Action", binding: $action)
                    LabeledContent("Samples") {
                        HStack(spacing: 6) { ForEach(0..<max(3, trainer.forms.count), id: \.self) { i in ZStack { if i < trainer.forms.count { ShapeThumb(samples: [trainer.forms[i].points], size: 30) } else { RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [3])).frame(width: 30, height: 30); Text("\(i + 1)").foregroundStyle(.quiet) } }.accessibilityElement().accessibilityLabel("Sample \(i + 1), \(i < trainer.forms.count ? "done" : "empty")") } }
                    }
                    HStack { Button("Retry Last") { trainer.removeLast(); message = nil; tested = nil }.disabled(trainer.forms.isEmpty); Button("Clear") { trainer.clear(); message = nil; testing = false; tested = nil }.disabled(trainer.forms.isEmpty) }
                    Toggle("Test instead of adding samples", isOn: $testing).disabled(!trainer.isComplete)
                    Toggle("Draw with the trackpad directly", isOn: $useTouch).help("Slide one finger on the trackpad. The pointer also moves, which is harmless here.")
                    if let c = conflict { Label("Looks like “\(c.name)”. Glide may recognize neither. Change the shape, or turn “\(c.name)” off.", systemImage: "exclamationmark.triangle").font(.callout).fixedSize(horizontal: false, vertical: true) }
                }.formStyle(.columns).frame(width: 290)
            }
            HStack { Text("Nothing you draw here runs an action. Only the finished outline is saved, on this Mac.").font(.caption).foregroundStyle(.quiet); Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save", action: save).keyboardShortcut(.defaultAction).disabled(!trainer.isComplete || name.trimmingCharacters(in: .whitespaces).isEmpty) }
        }.padding(20)
        .onAppear { model.practicing = true }.onDisappear { model.practicing = false; touch.stop() }
        .onChange(of: useTouch) { _, on in on ? touch.start(model.capture) { finish($0, aspect: $1) } : touch.stop() }
    }
    private var prompt: String {
        if let tested { return tested.text }
        if let message { return message }
        if testing { return "Draw it to test. Nothing will run." }
        return trainer.isComplete ? "Ready to save. Draw again to add another example." : "Draw the shape in one stroke. Sample \(trainer.forms.count + 1) of 3."
    }
    private var canvas: some View {
        let points = useTouch && !touch.points.isEmpty ? touch.points : live
        return GeometryReader { g in
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)); RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.22))
                if points.count > 1 { Path { p in for (i, v) in points.enumerated() { let q = CGPoint(x: v.x * g.size.width, y: v.y * g.size.height); if i == 0 { p.move(to: q) } else { p.addLine(to: q) } } }.stroke(tested?.good == false || message != nil ? Color.secondary : Color.accentColor, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round)) }
                else if let f = trainer.forms.first { StrokeGlyph(points: f.points).stroke(Color.secondary.opacity(0.3), style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [1, 7])).frame(width: 110, height: 110) }
            }.contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 0).onChanged { v in
                guard !useTouch else { return }
                if !drawing { drawing = true; live = []; message = nil; tested = nil }
                live.append(Vec2(min(max(v.location.x / g.size.width, 0), 1), min(max(v.location.y / g.size.height, 0), 1)))
            }  .onEnded { _ in drawing = false; guard !useTouch else { return }; finish(live, aspect: 1.6) })
        }.frame(width: 360, height: 225).accessibilityElement().accessibilityLabel("Drawing pad").accessibilityHint("Drag to draw a shape")
    }
    private func finish(_ p: [Vec2], aspect: Double) {
        message = nil; tested = nil
        if testing {
            let me = PadShape(name.isEmpty ? "This shape" : name, action, samples: trainer.samples), r = Recognizer(shapes: model.editing.shapes.filter { $0.enabled && $0.id != target.shape?.id } + [me])
            switch r.recognize(p, aspect: aspect) {
            case .match(let id, let s): tested = id == me.id ? ("Recognized, \(Int(s * 100))% match. It would run \(ActionCatalog.title(for: action)).", true) : ("That matched another shape in this layout.", false)
            case .rejected(let why, _, _): tested = (why, false)
            }
        } else { message = trainer.add(p, aspect: aspect); if message == nil { live = [] } }
    }
    private func save() {
        let n = String(name.trimmingCharacters(in: .whitespaces).prefix(80)), samples = trainer.samples, a = action
        if let s = target.shape { model.edit("Edit Shape") { l in if let i = l.shapes.firstIndex(where: { $0.id == s.id }) { l.shapes[i].name = n; l.shapes[i].action = a; l.shapes[i].samples = samples } } }
        else { model.edit("Teach Shape") { $0.shapes.append(PadShape(n, a, samples: samples)); $0.drawEnabled = true } }
        dismiss()
    }
}
/// Single finger strokes straight from the trackpad. Raw points are dropped as soon as a sample is taken.
@MainActor final class TouchInk: ObservableObject {
    @Published var points: [Vec2] = []
    private weak var capture: CaptureController?; private var spoiled = false
    func start(_ c: CaptureController, _ done: @escaping (([Vec2], Double) -> Void)) {
        capture = c
        _ = c.beginTouchObservation(self) { [weak self] f, ok in DispatchQueue.main.async { MainActor.assumeIsolated {
            guard let self, self.capture != nil else { return }
            if !ok || f.contacts.count > 1 { self.spoiled = true; self.points = []; return }
            if let p = f.contacts.first?.position { if !self.spoiled { self.points.append(p) } }
            else { let p = self.points; self.points = []; if !self.spoiled, p.count > 4, (StrokeForm.extent(p)) > 0.07 { done(p, f.aspect) }; self.spoiled = false }
        } } }
    }
    func stop() { capture?.endTouchObservation(self); capture = nil; points = [] }
}

// MARK: Templates

struct TemplatesList: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var prefs: Preferences
    var done: () -> Void = {}
    @State private var query = ""
    @State private var filter = 0
    @State private var selected: String? = "safari"
    @State private var clash: PadTemplate?
    private var list: [PadTemplate] { TemplateLibrary.all.filter { (filter == 0 || (filter == 1) == $0.isApp) && (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || $0.summary.localizedCaseInsensitiveContains(query)) } }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack { TextField("Search templates", text: $query).textFieldStyle(.roundedBorder).frame(maxWidth: 220); Picker("Show", selection: $filter) { Text("All").tag(0); Text("Apps").tag(1); Text("General").tag(2) }.pickerStyle(.segmented).labelsHidden().fixedSize(); Spacer(); Text("\(list.count) templates").foregroundStyle(.quiet).font(.callout) }
            HStack(spacing: 16) {
                List(list, selection: $selected) { t in
                    HStack(spacing: 8) { if t.isApp { AppIcon(bundleID: t.bundleIDs.first) } else { Image(systemName: "square.grid.2x2").frame(width: 20).foregroundStyle(.quiet) }
                        VStack(alignment: .leading, spacing: 0) { Text(t.name).lineLimit(1); if t.isApp && !t.bundleIDs.contains(where: { Apps.installed($0) }) { Text("Not installed").font(.caption).foregroundStyle(.quiet).lineLimit(1) } }; Spacer(minLength: 0) }.padding(.vertical, 2).listRowSeparator(.hidden).tag(t.id)
                }.listStyle(.inset).scrollContentBackground(.hidden).frame(minWidth: 160, maxWidth: 210).background(RoundedRectangle(cornerRadius: Space.radius, style: .continuous).fill(Color.primary.opacity(0.055))).clipShape(RoundedRectangle(cornerRadius: Space.radius, style: .continuous)).overlay { if list.isEmpty { Text("No templates match.").foregroundStyle(.quiet) } }
                if let t = TemplateLibrary.all.first(where: { $0.id == selected }) { detail(t) } else { Text("Select a template").foregroundStyle(.quiet).frame(maxWidth: .infinity, maxHeight: .infinity) }
            }
        }.padding(20)
        .confirmationDialog("You already have a layout for \(clash?.name ?? "this app").", isPresented: Binding(get: { clash != nil }, set: { if !$0 { clash = nil } }), presenting: clash) { t in
            Button("Replace Mine") { apply(t, .replace) }; Button("Keep Both") { apply(t, .keepBoth) }; Button("Cancel", role: .cancel) {}
        } message: { _ in Text("Replacing can be undone. If you keep both, the new one starts turned off.") }
    }
    private func resolved(_ t: PadTemplate) -> PadLayout { var l = t.layout; if t.isApp { l.appBundleID = t.bundleIDs.first(where: { Apps.installed($0) }) ?? t.bundleIDs.first }; return l }
    private func apply(_ t: PadTemplate, _ c: AppModel.Conflict) { model.add(resolved(t), conflict: c, actionName: "Add Template"); model.pane = .layouts; done() }
    private func detail(_ t: PadTemplate) -> some View {
        ScrollView { VStack(alignment: .leading, spacing: 10) {
            HStack { VStack(alignment: .leading, spacing: 2) { Text(t.name).font(.headline); Text(t.summary).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true) }; Spacer(minLength: 8); Button("Add Layout") { if model.existing(for: resolved(t).appBundleID) != nil { clash = t } else { apply(t, .keepBoth) } }.fixedSize().buttonStyle(.borderedProminent) }
            PadView(layout: t.layout, tint: Color.accentColor).frame(maxWidth: 380)
            VStack(alignment: .leading, spacing: 4) {
                ForEach(t.layout.buttons) { b in line(b.displaySymbol, b.displayTitle, b.action.params.key?.display ?? ActionCatalog.title(for: b.action)) }
                ForEach(RailID.allCases, id: \.self) { r in if t.layout[rail: r].enabled, let k = t.layout[rail: r].kind { line(k.symbol, "\(r.rawValue.capitalized) edge", k == .customPair ? [t.layout[rail: r].negative, t.layout[rail: r].positive].compactMap { $0.map(ActionCatalog.title(for:)) }.joined(separator: " / ") : k.title) } }
                ForEach(t.layout.shapes) { s in line("scribble", s.name, ActionCatalog.title(for: s.action)) }
            }
            if let n = t.note { Text(n).font(.callout).fixedSize(horizontal: false, vertical: true) }
            Text(t.evidence.rawValue + ".").font(.caption).foregroundStyle(.quiet)
        }.frame(maxWidth: .infinity, alignment: .leading) }
    }
    private func line(_ s: String, _ a: String, _ b: String) -> some View { HStack(spacing: 8) { Image(systemName: s).frame(width: 18).foregroundStyle(.quiet); Text(a).lineLimit(1); Spacer(); if a != b { Text(b).foregroundStyle(.quiet).lineLimit(1) } }.font(.callout) }
}

// MARK: Practice

struct PracticePane: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var prefs: Preferences
    @StateObject private var session = PracticeSession(layout: .standard, trigger: .standard)
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack { Hint("Hold \(prefs.trigger.spoken) and use your trackpad, or drag on the picture. Nothing here affects your Mac."); Button("Check Trackpad…") { model.checkingHardware = true } }
            PracticePad(session: session, layout: model.editing, tint: Color.accentColor).frame(maxWidth: 460, minHeight: 170).frame(maxWidth: .infinity)
            HStack(spacing: 6) { if !session.held.isEmpty { Keycaps(caps: Trigger(recording: session.held).keycaps) }; Image(systemName: session.candidate == nil ? "circle.dotted" : "hand.draw"); Text(session.candidate.map { "\($0). Lift to choose." } ?? session.guidance(trackpad: model.captureState != .noTrackpad)).fontWeight(.medium) }.foregroundStyle(session.candidate == nil ? AnyShapeStyle(.quiet) : AnyShapeStyle(.primary)).lineLimit(1).frame(maxWidth: .infinity)
            VStack(alignment: .leading, spacing: 5) {
                if session.log.isEmpty { Text("What would have happened appears here.").foregroundStyle(.quiet) }
                ForEach(session.log.prefix(5)) { e in Label(e.text, systemImage: e.good ? "checkmark.circle" : "minus.circle").foregroundStyle(e.good ? .primary : .secondary) }
            }.frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
            if let p = session.hardwareProblem { Text(p).font(.callout).foregroundStyle(.quiet) }
        }.padding(20)
        .onAppear { model.practicing = true; session.trigger = prefs.trigger; session.setFreeEdges(prefs.freeEdges); session.setFreeTaps(prefs.tapAlone); session.setLayout(model.editing); session.attach(model.capture) }
        .onDisappear { session.detach(); model.practicing = false }
        .onChange(of: model.editing) { _, v in session.setLayout(v) }.onChange(of: prefs.trigger) { _, v in session.trigger = v }
    }
}

// MARK: Shared by several pages

/// One switch per edge. An edge that is off, or that switches things, says why it can't.
struct FreeEdges: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var prefs: Preferences
    var body: some View {
        ForEach(RailID.allCases, id: \.self) { r in
            let x = model.activeLayout[rail: r], ok = x.enabled && x.kind?.worksWithoutKey == true
            if ok || prefs.freeEdges.contains(r) || r != .top {
                SwitchLine(r.title, detail: ok ? x.kind?.title ?? "" : !x.enabled ? "Off in “\(model.activeLayout.name)”" : "\(x.kind?.title ?? "This slider") always needs the key", symbol: x.kind?.symbol ?? "questionmark", isOn: Binding(get: { (prefs.freeEdges.isEmpty ? model.restingEdges : prefs.freeEdges).contains(r) }, set: { on in var e = prefs.freeEdges; if on { e.insert(r) } else { e.remove(r) }; model.setFreeEdges(e) }))
            }
        }
    }
}
extension AppModel {
    /// Shows the real indicator for a moment, where it will be.
    func previewIndicator() { hud.sample(.level(symbol: SliderKind.volume.symbol, title: "Volume", value: levels.volume ?? 0.5, atLimit: false), layout: activeLayout, prefs: prefs) }
}

// MARK: Privacy

struct PermissionGuide: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let w = Permission.wording()
        VStack(alignment: .leading, spacing: 8) {
            if model.captureState == .ready || Permission.trusted && model.captureState == .paused { Label("macOS allows Glide to work.", systemImage: "checkmark.circle") }
            else {
                Text("Glide needs \(w.pane) to notice the held key in other apps, to keep a tap on the pad’s buttons from also clicking, and to send shortcuts. macOS describes this access as full control of your Mac. Glide uses it while \(model.prefs.trigger.spoken) is held or you slide an edge you chose to use without it. It never reads what you type.").fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 4) { ForEach(Array(w.steps.enumerated()), id: \.offset) { i, s in Text("\(i + 1). \(s)").fixedSize(horizontal: false, vertical: true) } }.foregroundStyle(.quiet)
                HStack { Button("Open System Settings") { Permission.request(); Permission.openSettings() }; Button(model.isStopped ? "Resume" : "Recheck") { model.recheck() }; Button("Show Glide in Finder") { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) } }
                if model.capture.lastEvent.contains("Remove Glide") { Text(model.capture.lastEvent).font(.callout) }
                Text("Always quit Glide before you change its permission. Changing it while Glide runs can freeze input. If Glide was replaced, macOS may treat it as a new app: quit it, remove it from the list, add it again, then open it.").font(.callout).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
struct PrivacyPane: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var prefs: Preferences
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var report: String?
    @State private var confirm: Int?
    @State var details = false
    var body: some View {
        Page {
            VStack(spacing: 6) {
                Image(nsImage: GlideIcon.app).resizable().frame(width: 76, height: 76).accessibilityHidden(true)
                Text("Glide").font(.system(size: 19, weight: .semibold)); Text("Version \(AppInfo.version) (\(AppInfo.build))").foregroundStyle(.quiet).textSelection(.enabled)
                HStack(spacing: 4) {
                    Text("An independent app made by").foregroundStyle(.quiet)
                    // Opens the owner's page in the usual browser, only on a click. Glide itself connects to nothing.
                    Button { if let u = AppInfo.author { NSWorkspace.shared.open(u) } } label: { HStack(spacing: 3) { Text("Arham Shakeel").fontWeight(.semibold); Image(systemName: "arrow.up.right").font(.system(size: 9, weight: .bold)) }.foregroundStyle(Color.accentColor).contentShape(Rectangle()) }
                        .buttonStyle(.plain).help("Opens github.com/arhamshakeel1 in your browser").accessibilityLabel("Arham Shakeel on GitHub").accessibilityAddTraits(.isLink)
                }.padding(.top, 4)
            }.frame(maxWidth: .infinity)
            Card("Permission") { PermissionGuide().frame(maxWidth: .infinity, alignment: .leading).padding(Space.inset) }
            Card("Health") {
                StatusLine()
                if let p = model.lastProblem { Line("Last problem", detail: p) { EmptyView() } }
                Button { details.toggle() } label: { Line("Details") { Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.quiet).rotationEffect(.degrees(details ? 90 : 0)).animation(Motion.change(still, Motion.page), value: details) }.contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityValue(details ? "Shown" : "Hidden")
                Reveal(open: details) {
                    VStack(spacing: 0) {
                        ForEach(Capabilities.all()) { c in Line(c.title, detail: c.available ? nil : c.detail) { if c.available { Text("Available").foregroundStyle(.quiet) } else { Image(systemName: "minus.circle").foregroundStyle(.quiet) } } }
                        Line("Last event") { Text(model.capture.lastEvent).foregroundStyle(.quiet).lineLimit(1) }
                        Line("Trackpad") { Button("Check Trackpad…") { model.checkingHardware = true }; Button("Copy Report…") { report = model.diagnosticsText } }
                    }
                }
            }
            Card("What Glide Keeps", note: "Touches are read as they happen and never stored. Shapes are saved as simple outlines. Glide has no network features.") {
                Line("Your layouts") { Button("Show in Finder") { model.flush(); NSWorkspace.shared.activateFileViewerSelecting([FileManager.default.fileExists(atPath: model.store.file.path) ? model.store.file : model.store.folder]) } }
                Line("Start over") { Button("Reset Preferences…") { confirm = 1 }; Button("Delete All Layouts…") { confirm = 2 } }
                MoreLine("Help") { NotificationCenter.default.post(name: .glideShowHelp, object: nil) }
            }
            VStack(alignment: .leading, spacing: 8) { Text("Acknowledgments").font(.system(size: 13, weight: .semibold)); Hint("Shape matching builds on the $1 Unistroke Recognizer by Wobbrock, Wilson and Li (UIST 2007) and Protractor by Yang Li (CHI 2010), reimplemented here. Knowledge of the trackpad data format came from the open source projects OpenMultitouchSupport (MIT) and Subsurface (Apache 2.0). No third party code is included.") }.padding(.horizontal, Space.inset)
        }
        .sheet(isPresented: Binding(get: { report != nil }, set: { if !$0 { report = nil } })) {
            VStack(alignment: .leading, spacing: 12) { Text("This is everything that will be copied").font(.headline); ScrollView { Text(report ?? "").font(.system(size: 11, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }.frame(width: 460, height: 260)
                HStack { Spacer(); Button("Cancel") { report = nil }.keyboardShortcut(.cancelAction); Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(report ?? "", forType: .string); report = nil }.keyboardShortcut(.defaultAction) } }.padding(20)
        }
        .confirmationDialog(confirm == 1 ? "Reset Glide’s preferences?" : "Delete all layouts and shapes?", isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }), presenting: confirm) { c in
            if c == 1 { Button("Reset Preferences") { prefs.reset(); model.setBrowserVideo(prefs.browserVideo); model.setVideoTime(prefs.videoTime); model.setHaptics(prefs.haptics); model.setFreeEdges(prefs.freeEdges); model.setTapAlone(prefs.tapAlone); model.setTrigger(prefs.trigger); if !model.isStopped { model.setEnabled(true) } } } else { Button("Delete All Layouts", role: .destructive) { model.deleteAllLayouts() } }
        } message: { c in Text(c == 1 ? "Your layouts and shapes stay." : "The standard layout comes back. You can undo this until you quit.") }
    }
}

