import GlideCore
import AppKit
import MacActions
import MacInput
import PadCore
import SwiftUI
import UniformTypeIdentifiers

extension UTType { static let glideLayout = UTType(exportedAs: "app.glide.layout", conformingTo: .json) }

@MainActor enum Panels {
    static func open(_ types: [UTType], folders: Bool = false, message: String) -> URL? {
        let p = NSOpenPanel(); p.allowsMultipleSelection = false; p.canChooseDirectories = folders; p.canChooseFiles = !folders
        if !types.isEmpty { p.allowedContentTypes = types }
        p.message = message; if types == [.application] { p.directoryURL = URL(fileURLWithPath: "/Applications") }
        return p.runModal() == .OK ? p.url : nil
    }
    static func app() -> (id: String, name: String)? {
        guard let u = open([.application], message: "Choose an app"), let b = Bundle(url: u), let id = b.bundleIdentifier else { return nil }
        return (id, FileManager.default.displayName(atPath: u.path).replacingOccurrences(of: ".app", with: ""))
    }
}

struct AppIcon: View {
    let bundleID: String?; var size: CGFloat = 20
    var body: some View {
        Group {
            if let b = bundleID, let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: b) { Image(nsImage: NSWorkspace.shared.icon(forFile: u.path)).resizable() }
            else { Image(systemName: bundleID == nil ? "globe" : "app.dashed").resizable().scaledToFit().foregroundStyle(.quiet).padding(size * 0.12) }
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
}
@MainActor enum Apps {
    static func installed(_ id: String?) -> Bool { id.map { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil } ?? true }
    static func name(_ id: String) -> String {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? TemplateLibrary.apps.first { $0.bundleIDs.contains(id) }?.name ?? id
    }
    static func running() -> [(id: String, name: String)] {
        var seen = Set<String>()
        return NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0.processIdentifier != getpid() }
            .compactMap { a in a.bundleIdentifier.flatMap { seen.insert($0).inserted ? ($0, a.localizedName ?? $0) : nil } }.sorted { $0.1.localizedCaseInsensitiveCompare($1.1) == .orderedAscending }
    }
}

/// Captures one shortcut while focused. Escape cancels, Delete clears.
struct KeyRecorder: NSViewRepresentable {
    @Binding var key: KeyStroke?
    func makeNSView(context: Context) -> Field { let f = Field(); f.onChange = { key = $0 }; f.key = key; return f }
    func updateNSView(_ v: Field, context: Context) { v.onChange = { key = $0 }; if v.key != key { v.key = key } }
    final class Field: NSView {
        var onChange: ((KeyStroke?) -> Void)?
        var key: KeyStroke? { didSet { needsDisplay = true; setAccessibilityValue(key?.display ?? "None") } }
        private var recording = false { didSet { needsDisplay = true; noteFocusRingMaskChanged() } }
        override init(frame: NSRect) { super.init(frame: frame); setAccessibilityRole(.button); setAccessibilityLabel("Keyboard shortcut. Press to record"); setAccessibilityElement(true); focusRingType = .exterior }
        required init?(coder: NSCoder) { nil }
        override var intrinsicContentSize: NSSize { NSSize(width: 150, height: 24) }
        override var acceptsFirstResponder: Bool { true }
        override var focusRingMaskBounds: NSRect { bounds }
        override func drawFocusRingMask() { NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5).fill() }
        override func mouseDown(with e: NSEvent) { window?.makeFirstResponder(self); recording = true }
        override func accessibilityPerformPress() -> Bool { window?.makeFirstResponder(self); recording = true; return true }
        override func resignFirstResponder() -> Bool { recording = false; return true }
        override func performKeyEquivalent(with e: NSEvent) -> Bool { guard recording, window?.firstResponder === self else { return false }; keyDown(with: e); return true }
        override func keyDown(with e: NSEvent) {
            guard recording else { if e.keyCode == 49 || e.keyCode == 36 { recording = true } else { super.keyDown(with: e) }; return }
            let m = e.modifierFlags, plain = m.intersection([.command, .option, .control, .shift]).isEmpty
            if e.keyCode == 53 && plain { recording = false; return }
            if e.keyCode == 51 && plain { recording = false; key = nil; onChange?(nil); return }
            let named = KeyStroke.namedKeys.first { $0.value.code == e.keyCode }?.key
            guard let k = named ?? e.charactersIgnoringModifiers.flatMap({ _ in e.characters(byApplyingModifiers: [])?.lowercased() }), !k.isEmpty else { NSSound.beep(); return }
            let arrows = (123...126).contains(Int(e.keyCode)), fkey = named?.hasPrefix("f") == true && named != "forwarddelete"
            let s = KeyStroke(k, command: m.contains(.command), option: m.contains(.option), control: m.contains(.control), shift: m.contains(.shift), fn: m.contains(.function) && !arrows && !fkey && named == nil)
            guard s.isValid else { NSSound.beep(); return }
            recording = false; key = s; onChange?(s)
        }
        override func draw(_ r: NSRect) {
            let p = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 5, yRadius: 5)
            (recording ? NSColor.controlAccentColor.withAlphaComponent(0.12) : NSColor.controlColor).setFill(); p.fill(); NSColor.separatorColor.setStroke(); p.stroke()
            let t = recording ? "Type a shortcut…" : key?.display ?? "Record Shortcut"
            let a = NSAttributedString(string: t, attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: key == nil || recording ? NSColor.secondaryLabelColor : NSColor.labelColor])
            let s = a.size(); a.draw(at: NSPoint(x: bounds.midX - s.width / 2, y: bounds.midY - s.height / 2))
        }
    }
}

/// Records which physical modifiers are held.
struct TriggerRecorder: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var prefs: Preferences
    @State private var recording = false
    @State private var held: HeldModifiers = []
    @State private var best: HeldModifiers = []
    @State private var monitor: Any?
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Keycaps(caps: recording ? Trigger(recording: held).keycaps : prefs.trigger.keycaps)
                Spacer(minLength: 8)
                if recording { Button("Cancel", action: stop).keyboardShortcut(.cancelAction) } else {
                    Button("Record…", action: start)
                    Button("Reset") { model.setTrigger(.standard) }.disabled(prefs.trigger == .standard)
                    Button("Clear") { model.setTrigger(Trigger()) }.disabled(prefs.trigger.isEmpty)
                }
            }
            if recording { Text("Hold the keys you want, then let go. Left and right are told apart.").font(.callout).foregroundStyle(.quiet) }
            else {
                HStack(spacing: 10) {
                    side("Command", \.command); side("Option", \.option); side("Control", \.control); side("Shift", \.shift)
                    Toggle("fn", isOn: Binding(get: { prefs.trigger.fn }, set: { var t = prefs.trigger; t.fn = $0; model.setTrigger(t) })).toggleStyle(.checkbox).offset(y: 8)      // level with the menus, which have a label above
                }.controlSize(.small)
                if let w = prefs.trigger.warning { Label(w, systemImage: "info.circle").font(.callout).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true) }
            }
        }.onDisappear(perform: stop)
    }
    private func side(_ n: String, _ k: WritableKeyPath<Trigger, ModifierSide>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(n).font(.caption).foregroundStyle(.quiet)
            Picker(n, selection: Binding(get: { prefs.trigger[keyPath: k] }, set: { var t = prefs.trigger; t[keyPath: k] = $0; model.setTrigger(t) })) {
                Text("Off").tag(ModifierSide.off); Text("Left").tag(ModifierSide.left); Text("Right").tag(ModifierSide.right); Text("Either").tag(ModifierSide.either)
            }.labelsHidden().frame(width: 74, alignment: .leading)
        }
    }
    private func start() {
        recording = true; held = []; best = []
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { e in
            if e.type == .keyDown { if e.keyCode == 53 { stop() }; return nil }
            let now = HeldModifiers(eventFlags: UInt64(e.modifierFlags.rawValue)); held = now
            if now.rawValue.nonzeroBitCount > best.rawValue.nonzeroBitCount { best = now }
            if now.isEmpty && !best.isEmpty { model.setTrigger(Trigger(recording: best)); stop() }
            return e
        }
    }
    private func stop() { recording = false; if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil }
}

/// Search, categories, parameters and capability notes for any discrete action.
struct ActionPicker: View {
    @Binding var binding: ActionBinding
    var repeatableOnly = false, app: String?
    @Environment(\.dismiss) private var dismiss
    @State private var draft: ActionBinding
    @State private var query = ""
    @State private var family: ActionFamily?
    @State private var shortcuts: [String]?
    init(binding: Binding<ActionBinding>, repeatableOnly: Bool = false, app: String? = nil) { _binding = binding; self.repeatableOnly = repeatableOnly; self.app = app; _draft = State(initialValue: binding.wrappedValue) }
    private var results: [ActionSpec] { ActionCatalog.all.filter { (!repeatableOnly || $0.repeatable) && (family == nil || $0.family == family) && (query.isEmpty || L($0.title).localizedCaseInsensitiveContains(query) || $0.family.rawValue.localizedCaseInsensitiveContains(query)) } }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                TextField("Search actions", text: $query).textFieldStyle(.roundedBorder)
                Picker("Category", selection: $family) { Text("All").tag(ActionFamily?.none); Divider(); ForEach(ActionFamily.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) } }.labelsHidden().frame(width: 120)
            }.padding(12)
            Divider()
            List(selection: Binding(get: { draft.id }, set: { if let id = $0, id != draft.id { draft = ActionBinding(id) } })) {
                if query.isEmpty, family == nil { Section("Suggested") { ForEach(ActionCatalog.suggested(for: app, repeatableOnly: repeatableOnly).filter { Capabilities.problem(action: ActionBinding($0.id)) == nil }, id: \.title) { s in Label(L(s.title), systemImage: s.symbol).tag(s.id) } } }
                ForEach(ActionFamily.allCases, id: \.self) { f in
                    let items = results.filter { $0.family == f }
                    if !items.isEmpty { Section(f.rawValue) { ForEach(items) { s in Label(L(s.title), systemImage: s.symbol).tag(s.id) } } }
                }
            }.frame(height: 250).overlay { if results.isEmpty { Text("No actions match “\(query)”.").foregroundStyle(.quiet) } }
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                if let s = ActionCatalog.spec(draft.id) { Hint(ActionCatalog.effect(s)) }
                parameters
                if let p = Capabilities.problem(action: draft) { Label(p, systemImage: "exclamationmark.circle").font(.callout).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true) }
                if ActionCatalog.spec(draft.id)?.risk == .sensitive { Text(risk).font(.callout).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true) }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
            Divider()
            HStack { Label(ActionCatalog.title(for: draft), systemImage: ActionCatalog.spec(draft.id)?.symbol ?? "questionmark").lineLimit(1); Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Use Action") { binding = draft; dismiss() }.keyboardShortcut(.defaultAction).disabled(ActionCatalog.problem(with: draft) != nil)
            }.padding(12)
        }.frame(width: 420)
    }
    private var risk: String { switch draft.id {
        case "typeText": "Stored as plain text in your layouts file. Don’t use it for passwords."
        case "runShortcut": "The shortcut runs with whatever access it already has."
        case "lockScreen": "You’ll need your password or Touch ID to get back in."
        default: "Takes effect at once." } }
    @ViewBuilder private var parameters: some View {
        switch ActionCatalog.spec(draft.id)?.param ?? .none {
        case .none: EmptyView()
        case .level: HStack { Slider(value: Binding(get: { draft.params.value ?? 0.5 }, set: { draft.params.value = ($0 * 100).rounded() / 100 }), in: 0...1) { Text("Level") }; Text("\(Int(((draft.params.value ?? 0.5) * 100).rounded()))%").monospacedDigit().frame(width: 40) }.onAppear { if draft.params.value == nil { draft.params.value = 0.5 } }
        case .key: LabeledContent("Shortcut") { KeyRecorder(key: $draft.params.key).frame(width: 150, height: 24) }
        case .text: TextField("Text to type", text: Binding(get: { draft.params.text ?? "" }, set: { draft.params.text = String($0.prefix(LayoutValidator.maximumText)) }), axis: .vertical).lineLimit(1...4).textFieldStyle(.roundedBorder)
        case .app: HStack { AppIcon(bundleID: draft.params.bundleID); Text(draft.params.name ?? "No app chosen").foregroundStyle(draft.params.name == nil ? .secondary : .primary); Spacer(); Button("Choose App…") { if let a = Panels.app() { draft.params = .init(bundleID: a.id, name: a.name) } } }
        case .file, .folder: HStack { Text(draft.params.path.map { ($0 as NSString).abbreviatingWithTildeInPath } ?? "Nothing chosen").lineLimit(1).truncationMode(.middle).foregroundStyle(draft.params.path == nil ? .secondary : .primary); Spacer(); Button("Choose…") { if let u = Panels.open([], folders: draft.id == "openFolder", message: "Choose what to open") { draft.params.path = u.path } } }
        case .url: TextField("https://example.com", text: Binding(get: { draft.params.url ?? "" }, set: { draft.params.url = $0 })).textFieldStyle(.roundedBorder)
        case .shortcut:
            HStack {
                if let list = shortcuts {
                    if list.isEmpty { Text("There are no shortcuts yet. Make one in the Shortcuts app.").foregroundStyle(.quiet) }
                    else { Picker("Shortcut", selection: Binding(get: { draft.params.name ?? "" }, set: { draft.params.name = $0.isEmpty ? nil : $0 })) { Text("Choose…").tag(""); if let n = draft.params.name, !list.contains(n) { Text("\(n) (missing)").tag(n) }; ForEach(list, id: \.self) { Text($0).tag($0) } } }
                } else { ProgressView().controlSize(.small); Text("Reading your shortcuts…").foregroundStyle(.quiet) }
            }.task { shortcuts = await Task.detached { LiveSystem.shortcutNames() }.value }
        }
    }
}
struct ActionField: View {
    let label: String; @Binding var binding: ActionBinding; var repeatableOnly = false, note: String?, clear: (() -> Void)?
    @EnvironmentObject var model: AppModel
    @State private var open = false
    init(label: String, binding: Binding<ActionBinding>, repeatableOnly: Bool = false, note: String? = nil, clear: (() -> Void)? = nil) { self.label = label; _binding = binding; self.repeatableOnly = repeatableOnly; self.note = note; self.clear = clear }
    private var button: some View {
        Button { open = true } label: { Label(ActionCatalog.title(for: binding), systemImage: ActionCatalog.spec(binding.id)?.symbol ?? "questionmark.square.dashed").lineLimit(1).frame(maxWidth: 220) }
            .popover(isPresented: $open, arrowEdge: .leading) { ActionPicker(binding: $binding, repeatableOnly: repeatableOnly, app: model.editing.appBundleID) }
    }
    var body: some View { Line(label, detail: note) { button; if let clear { Button(action: clear) { Image(systemName: "xmark.circle.fill") }.buttonStyle(.borderless).accessibilityLabel("Clear \(label)").help("Clear") } } }
}
