import MacActions
import PadCore
import SwiftUI

struct LayoutsPane: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var prefs: Preferences
    @State private var renaming = false
    @State private var newName = ""
    @State private var confirmReset = false
    @State var templates = false
    var body: some View {
        Drill(open: templates, title: "Templates", back: { templates = false }) { editor } detail: { TemplatesList(done: { templates = false }) }
    }
    private var editor: some View {
        GeometryReader { g in
            let wide = g.size.width >= 640
            // The editor sits beside the pad, or right under it when there is no room beside.
            if wide { HStack(spacing: 0) { main(true); Divider(); Inspector().frame(width: 292) } }
            else { VStack(spacing: 0) { main(false).fixedSize(horizontal: false, vertical: true); Divider(); Inspector().frame(maxWidth: .infinity, maxHeight: .infinity) } }
        }
        .alert("Rename Layout", isPresented: $renaming) { TextField("Name", text: $newName); Button("Rename") { let n = newName.trimmingCharacters(in: .whitespaces); if !n.isEmpty { model.edit("Rename Layout") { $0.name = String(n.prefix(80)) } } }; Button("Cancel", role: .cancel) {} }
        .confirmationDialog("Restore “\(model.editing.name)” to its defaults?", isPresented: $confirmReset) { Button("Restore Defaults") { model.resetEditing() } } message: { Text("Its buttons, sliders and shapes are replaced. You can undo this.") }
    }
    private func main(_ wide: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if wide {
                Spacer(minLength: 0)
                EditablePad(tint: Color.accentColor).frame(maxWidth: 560).frame(maxWidth: .infinity)
                Spacer(minLength: 0)
            } else { EditablePad(tint: Color.accentColor).padFrame(260).frame(maxWidth: .infinity) }
            HStack {
                Text(model.selection == nil ? "Select a part of the pad to change it." : " ").font(.callout).foregroundStyle(.quiet); Spacer()
                Button("Try in Practice") { model.pane = .practice }
            }
        }.padding(20)
    }
    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                AppIcon(bundleID: model.editing.appBundleID, size: 22)
                Picker("Layout to edit", selection: Binding(get: { model.editingID }, set: { model.editingID = $0; model.selection = nil })) {
                    ForEach(model.library.layouts) { l in Text(l.name + (l.enabled ? "" : " (off)")).tag(l.id) }
                }.labelsHidden().frame(maxWidth: 220)
                AddLayoutMenu(templates: $templates)
                Menu {
                    Button("Rename…") { newName = model.editing.name; renaming = true }
                    Button("Duplicate") { model.duplicateEditing() }
                    if !model.isEditingDefault {
                        Menu("Use With") {
                            Button("No App") { model.assign(nil) }; Divider()
                            ForEach(Apps.running(), id: \.id) { a in Button(a.name) { model.assign(a.id) } }; Divider()
                            Button("Other App…") { if let a = Panels.app() { model.assign(a.id) } }
                        }
                        Button(model.editing.enabled ? "Turn Off" : "Turn On") { model.setLayoutEnabled(!model.editing.enabled) }
                    }
                    Divider()
                    Button("Export…") { LayoutFiles.export(model) }
                    Button("Restore Defaults…") { confirmReset = true }
                    if !model.isEditingDefault { Divider(); Button("Remove", role: .destructive) { model.remove(model.editingID) } }
                } label: { Image(systemName: "ellipsis.circle") }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("Layout options")
                Spacer(minLength: 0)
            }
            HStack(spacing: 4) {
                Text(usedWhen)
                if model.activeLayout.id == model.editingID { Text("· In use now").fontWeight(.medium) } else { Text("· In use now: \(model.activeLayout.name)") }
            }.font(.callout).foregroundStyle(.quiet).lineLimit(1)
        }
    }
    private var usedWhen: String {
        let l = model.editing
        if model.isEditingDefault { return "Used in every app without its own layout" }
        guard let b = l.appBundleID else { return "Not tied to an app. Choose it from the menu bar" }
        if !l.enabled { return "Turned off" }
        return "Used in \(Apps.name(b))\(Apps.installed(b) ? "" : ", which isn’t installed")"
    }
}

struct AddLayoutMenu: View {
    @EnvironmentObject var model: AppModel
    @Binding var templates: Bool
    var body: some View {
        Menu {
            Section("Open Apps") { ForEach(Apps.running(), id: \.id) { a in Button(a.name) { model.addLayout(forApp: a.id, name: a.name) } } }
            Divider()
            Button("Other App…") { if let a = Panels.app() { model.addLayout(forApp: a.id, name: a.name) } }
            Button("From Template…") { templates = true }
            Button("Import…") { LayoutFiles.importFile(model) }
        } label: { Image(systemName: "plus") }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("Add layout").help("Add a layout")
    }
}

/// The edited layout with drag handles on its borders.
struct EditablePad: View {
    @EnvironmentObject var model: AppModel
    var tint: Color
    @State private var draft: PadLayout?
    var body: some View {
        let l = draft ?? model.editing
        PadView(layout: l, selection: $model.selection, tint: tint)
            .contextMenu { menu }
            .overlay { GeometryReader { g in handles(l, l.regionMap, g.size) } }
    }
    private func commit(_ name: String) { if let d = draft { draft = nil; model.edit(name) { $0 = d } } }
    private func handle(_ c: CGPoint, _ s: CGSize, vertical: Bool, _ name: String, _ change: @escaping (CGPoint) -> Void) -> some View {
        Rectangle().fill(.clear).contentShape(Rectangle()).frame(width: s.width, height: s.height).position(c)
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("pad")).onChanged { change($0.location) }.onEnded { _ in commit(name) })
            .accessibilityHidden(true)      // the inspector has the same controls as steppers
    }
    private func mutate(_ f: (inout PadLayout) -> Void) { var d = draft ?? model.editing; f(&d); draft = d }
    @ViewBuilder private func handles(_ l: PadLayout, _ m: RegionMap, _ s: CGSize) -> some View {
        ZStack {
            if !m.slots.isEmpty { handle(CGPoint(x: m.topBand.center.x * s.width, y: m.slots[0].maxY * s.height), CGSize(width: m.topBand.w * s.width, height: 8), vertical: false, "Resize Top Row") { p in mutate { $0.geometry.top = p.y / s.height; $0.geometry = $0.geometry.clamped } } }
            if let r = m.rails[.left] { handle(CGPoint(x: r.maxX * s.width, y: r.center.y * s.height), CGSize(width: 8, height: r.h * s.height), vertical: true, "Resize Sides") { p in mutate { $0.geometry.side = p.x / s.width; $0.geometry = $0.geometry.clamped } } }
            if let r = m.rails[.right] { handle(CGPoint(x: r.x * s.width, y: r.center.y * s.height), CGSize(width: 8, height: r.h * s.height), vertical: true, "Resize Sides") { p in mutate { $0.geometry.side = 1 - p.x / s.width; $0.geometry = $0.geometry.clamped } } }
            if let r = m.rails[.bottom] { handle(CGPoint(x: r.center.x * s.width, y: r.y * s.height), CGSize(width: r.w * s.width, height: 8), vertical: false, "Resize Bottom") { p in mutate { $0.geometry.bottom = 1 - p.y / s.height; $0.geometry = $0.geometry.clamped } } }
            if m.slots.count == 2 || m.slots.count == 3 {
                ForEach(1..<m.slots.count, id: \.self) { i in
                    handle(CGPoint(x: m.slots[i].x * s.width, y: m.slots[i].center.y * s.height), CGSize(width: 10, height: m.slots[i].h * s.height), vertical: true, "Resize Buttons") { p in
                        mutate { d in
                            var f = RegionMap.fractions(d.buttons.map(\.weight)); let a = f[..<(i - 1)].reduce(0, +), pair = f[i - 1] + f[i], k = RegionMap.minimumSlotFraction
                            f[i - 1] = min(max(m.alongRow(p.x / s.width) - a, k), pair - k); f[i] = pair - f[i - 1]; for n in f.indices { d.buttons[n].weight = f[n] }
                        }
                    }
                }
            }
        }.coordinateSpace(name: "pad")
    }
    @ViewBuilder private var menu: some View {
        let l = model.editing
        Button("Add Button") { ButtonOps.add(model) }.disabled(l.buttons.count >= 8)
        Button("Equalize Buttons") { ButtonOps.equalize(model) }.disabled(l.buttons.count < 2 || l.buttons.count > 3)
        if case .button(let id)? = model.selection, let i = l.buttons.firstIndex(where: { $0.id == id }) {
            Divider(); Button("Move Left") { ButtonOps.move(model, i, -1) }.disabled(i == 0); Button("Move Right") { ButtonOps.move(model, i, 1) }.disabled(i == l.buttons.count - 1)
            Button("Remove “\(l.buttons[i].displayTitle)”") { ButtonOps.remove(model, i) }.disabled(l.buttons.count == 1)
        }
    }
}
@MainActor enum ButtonOps {
    static func add(_ m: AppModel) { let b = PadButton(.init("playPause")); m.edit("Add Button") { if $0.buttons.count < 8 { $0.buttons.append(b); $0.topEnabled = true } }; m.selection = .button(b.id) }
    static func remove(_ m: AppModel, _ i: Int) { guard m.editing.buttons.count > 1, m.editing.buttons.indices.contains(i) else { return }; m.edit("Remove Button") { $0.buttons.remove(at: i) }; m.selection = nil }
    static func move(_ m: AppModel, _ i: Int, _ d: Int) { guard m.editing.buttons.indices.contains(i), m.editing.buttons.indices.contains(i + d) else { return }; m.edit("Move Button") { $0.buttons.swapAt(i, i + d) } }
    static func equalize(_ m: AppModel) { m.edit("Equalize Buttons") { for i in $0.buttons.indices { $0.buttons[i].weight = 1 } } }
    static func setWidth(_ m: AppModel, _ i: Int, _ v: Double) {
        m.edit("Resize Button") { l in
            var f = RegionMap.fractions(l.buttons.map(\.weight)); guard f.count > 1, f.count <= 3, f.indices.contains(i) else { return }
            let k = RegionMap.minimumSlotFraction, w = min(max(v, k), 1 - k * Double(f.count - 1)), others = 1 - f[i]
            for n in f.indices where n != i { f[n] = others > 0 ? f[n] / others * (1 - w) : (1 - w) / Double(f.count - 1) }
            f[i] = w; for n in f.indices { l.buttons[n].weight = f[n] }
        }
    }
}

/// What can be changed about the selected part of the pad. Beside the picture in Layouts.
struct Inspector: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                switch model.selection {
                case .button(let id): if let i = model.editing.buttons.firstIndex(where: { $0.id == id }) { back("Button \(i + 1) of \(model.editing.buttons.count)"); Card { ButtonRows(index: i) } } else { PadInspector() }
                case .rail(let r): back(r.title); RailInspector(rail: r)
                case .draw: back("Drawing area"); DrawInspector()
                case nil: PadInspector()
                }
            }.padding(16).arrive(y: 6).id(model.selection)
        }.environment(\.narrow, true)
    }
    private func back(_ t: String) -> some View { HStack { Text(t).font(.system(size: 13, weight: .semibold)); Spacer(); Button("Whole Pad") { model.selection = nil }.buttonStyle(.link).font(.callout) }.padding(.horizontal, Space.inset) }
}

/// The rows for one button of the top row, inside a card.
struct ButtonRows: View {
    @EnvironmentObject var model: AppModel
    let index: Int
    private static let symbols = ["star", "heart", "bolt", "flag", "bookmark", "tag", "pin", "bell", "paperplane", "folder", "doc", "terminal", "globe", "house", "person", "camera", "mic", "music.note", "paintbrush", "hammer", "calendar", "envelope", "message", "cart"]
    var body: some View {
        if model.editing.buttons.indices.contains(index) {
            let b = model.editing.buttons[index], n = model.editing.buttons.count
            ActionField(label: "Action", binding: Binding(get: { b.action }, set: { a in model.edit("Change Action") { $0.buttons[index].action = a; $0.buttons[index].title = nil; $0.buttons[index].symbol = nil } }), note: Capabilities.problem(action: b.action))
            Line("Name") { TextField("Name", text: Binding(get: { b.title ?? "" }, set: { t in model.edit("Rename Button") { $0.buttons[index].title = t.isEmpty ? nil : String(t.prefix(40)) } }), prompt: Text(ActionCatalog.title(for: b.action))).textFieldStyle(.plain).multilineTextAlignment(.trailing).labelsHidden() }
            Line("Symbol") { Menu { Button("Default") { set(nil) }; Divider(); ForEach(Self.symbols, id: \.self) { s in Button { set(s) } label: { Label(s.replacingOccurrences(of: ".", with: " ").capitalized, systemImage: s) } } } label: { Image(systemName: b.displaySymbol) }.fixedSize().accessibilityLabel("Symbol") }
            if n > 1 && n <= 3 {
                let w = RegionMap.fractions(model.editing.buttons.map(\.weight))[index]
                Line("Width") { Text(Say.percent(w)).monospacedDigit().foregroundStyle(.quiet); Stepper("Width", value: Binding(get: { w }, set: { ButtonOps.setWidth(model, index, $0) }), in: 0.15...0.85, step: 0.05).labelsHidden(); Button("Equalize") { ButtonOps.equalize(model) } }
            }
            Line("Position") {
                Button { ButtonOps.move(model, index, -1) } label: { Image(systemName: "arrow.left") }.disabled(index == 0).accessibilityLabel("Move left").help("Move left")
                Text("\(index + 1) of \(n)").monospacedDigit().foregroundStyle(.quiet)
                Button { ButtonOps.move(model, index, 1) } label: { Image(systemName: "arrow.right") }.disabled(index == n - 1).accessibilityLabel("Move right").help("Move right")
                Button { ButtonOps.remove(model, index) } label: { Image(systemName: "trash") }.disabled(n == 1).accessibilityLabel("Remove button").help("Remove this button")
            }
        }
    }
    private func set(_ s: String?) { model.edit("Change Symbol") { $0.buttons[index].symbol = s } }
}

/// Everything about one slider, in cards.
struct RailInspector: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var prefs: Preferences
    let rail: RailID
    private func bind<T>(_ name: String, _ k: WritableKeyPath<Rail, T>) -> Binding<T> { Binding(get: { model.editing[rail: rail][keyPath: k] }, set: { v in model.edit(name) { $0[rail: rail][keyPath: k] = v } }) }
    var body: some View {
        let r = model.editing[rail: rail]
        Card(note: r.kind.map { Capabilities.problem(slider: $0) ?? $0.detail } ?? "This slider came from a newer version of Glide. The edge stays native until you choose another.") {
            if rail != .top { SwitchLine("On", isOn: bind("Change Slider", \.enabled)) }
            Line("Controls") { SliderPicker(rail: rail) }
            if r.kind == .volume {
                SwitchLine("Two taps mute", isOn: bind("Change Double Tap", \.doubleTapMutes))
                Reveal(open: r.doubleTapMutes) { SwitchLine("Also without the key", detail: "With Tap to click, the first tap still clicks", isOn: Binding(get: { prefs.tapAlone }, set: { model.setTapAlone($0) })) }
            }
            if r.kind == .mediaStrip {
                SwitchLine("A swipe changes track", isOn: bind("Change Media Strip", \.swipeTracks))
            }
            if r.kind == .customPair {
                ActionField(label: rail.isHorizontal ? "Left" : "Down", binding: Binding(get: { r.negative ?? .init("previousTab") }, set: { a in model.edit("Change Action") { $0[rail: rail].negative = a } }), repeatableOnly: true)
                ActionField(label: rail.isHorizontal ? "Right" : "Up", binding: Binding(get: { r.positive ?? .init("nextTab") }, set: { a in model.edit("Change Action") { $0[rail: rail].positive = a } }), repeatableOnly: true)
                Line("One step") { Text("\(Say.percent(r.stepDistance ?? 0.2)) of the edge").foregroundStyle(.quiet); Stepper("One step", value: Binding(get: { r.stepDistance ?? 0.2 }, set: { v in model.edit("Change Step") { $0[rail: rail].stepDistance = v } }), in: 0.05...0.5, step: 0.05).labelsHidden() }
            }
        }
        if r.kind == .skipVideo || r.kind == .mediaStrip && !r.swipeTracks { BrowserVideoCard() }
        Card("Feel", note: r.kind?.spans == true && !(r.kind == .mediaStrip && r.swipeTracks) ? "At 1×, the whole edge is the whole track or video." : nil) {
            Line("Sensitivity") {
                Slider(value: Binding(get: { log2(r.sensitivity) }, set: { v in setSensitivity(pow(2, abs(v) < 0.06 ? 0 : v)) }), in: -2...2).frame(maxWidth: 170).accessibilityLabel("Sensitivity").accessibilityValue(Say.times(r.sensitivity))
                Text(Say.times(r.sensitivity)).monospacedDigit().foregroundStyle(.quiet).frame(width: 44, alignment: .trailing)
                Button { setSensitivity(1) } label: { Image(systemName: "arrow.counterclockwise") }.buttonStyle(.borderless).disabled(r.sensitivity == 1).accessibilityLabel("Reset sensitivity").help("Back to 1×")
            }
            SwitchLine("Reverse direction", isOn: bind("Reverse Slider", \.inverted))
            SizeLine(title: rail.sizeName, size: rail.size, range: rail.range)
        }
    }
    private func setSensitivity(_ v: Double) { model.edit("Change Sensitivity") { $0[rail: rail].sensitivity = min(max((v * 20).rounded() / 20, 0.25), 4) } }
}
struct SizeLine: View {
    @EnvironmentObject var model: AppModel
    let title: String, size: WritableKeyPath<PadGeometry, Double>, range: ClosedRange<Double>
    var body: some View {
        let v = model.editing.geometry[keyPath: size], usual = PadGeometry()[keyPath: size]
        Line(title) {
            Text(Say.percent(v)).monospacedDigit().foregroundStyle(.quiet); Stepper(title, value: Binding(get: { v }, set: { n in model.edit("Resize") { $0.geometry[keyPath: size] = n } }), in: range, step: 0.01).labelsHidden()
            Button { model.edit("Resize") { $0.geometry[keyPath: size] = usual } } label: { Image(systemName: "arrow.counterclockwise") }.buttonStyle(.borderless).disabled(v == usual).accessibilityLabel("Reset \(title.lowercased())").help("Back to \(Say.percent(usual))")
        }
    }
}

/// The only place browsers are allowed, wherever it is shown.
struct BrowserVideoCard: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var prefs: Preferences
    var body: some View {
        Card("Video in Browsers", note: "Click the video once, then slide. Glide checks before every key that a video player it knows is focused, and otherwise sends nothing.") {
            SwitchLine("Allow in browsers", isOn: Binding(get: { prefs.browserVideo }, set: { model.setBrowserVideo($0) }))
            SwitchLine("Use the video’s length", detail: "YouTube. Reads only position and length", isOn: Binding(get: { prefs.videoTime }, set: { model.setVideoTime($0) })).disabled(!prefs.browserVideo).opacity(prefs.browserVideo ? 1 : 0.5)
        }
    }
}

struct PadInspector: View {
    @EnvironmentObject var model: AppModel
    private func bind(_ k: WritableKeyPath<PadLayout, Bool>) -> Binding<Bool> { Binding(get: { model.editing[keyPath: k] }, set: { v in model.edit("Change Regions") { $0[keyPath: k] = v } }) }
    var body: some View {
        Card("Parts in Use", note: "What is off works like an ordinary trackpad.") {
            if model.editing.topSlides { MoreLine("Top edge", value: "One slider") { model.pane = .edges } } else { SwitchLine("Top row", isOn: bind(\.topEnabled)) }
            SwitchLine("Left edge", isOn: bind(\.left.enabled)); SwitchLine("Right edge", isOn: bind(\.right.enabled)); SwitchLine("Bottom edge", isOn: bind(\.bottom.enabled)); SwitchLine("Drawing", isOn: bind(\.drawEnabled))
        }
        Card("Sizes") {
            SizeLine(title: "Top", size: \.top, range: PadGeometry.topRange); SizeLine(title: "Sides", size: \.side, range: PadGeometry.sideRange)
            if model.editing.bottom.enabled { SizeLine(title: "Bottom", size: \.bottom, range: PadGeometry.bottomRange) }
        }
        Card { MoreLine("All edge options") { model.pane = .edges } }
    }
}
struct CornerRow: View {
    @EnvironmentObject var model: AppModel
    let corner: CornerID
    private func set(_ a: ActionBinding?) { model.edit("Change Corner") { l in var c = l.corners ?? Corners(); c[corner] = a; l.corners = c.isEmpty ? nil : c } }
    var body: some View {
        if let a = model.editing.corners?[corner] { ActionField(label: corner.title, binding: Binding(get: { a }, set: { set($0) }), clear: { set(nil) }) }
        else { Line(corner.title) { Button("Choose…") { set(.init("toggleMute")) } } }
    }
}
struct DrawInspector: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Card(note: "A tap, click or drag that starts with a press still belongs to your Mac.") {
            SwitchLine("On", isOn: Binding(get: { model.editing.drawEnabled }, set: { v in model.edit("Change Drawing") { $0.drawEnabled = v } }))
            ForEach(model.editing.shapes) { s in Line(s.name) { Text(ActionCatalog.title(for: s.action)).foregroundStyle(.quiet).lineLimit(1); ShapeThumb(samples: s.samples, size: 24) }.opacity(s.enabled ? 1 : 0.45) }
            MoreLine("Edit shapes", value: model.editing.shapes.isEmpty ? "None yet" : nil) { model.pane = .shapes }
        }
    }
}
