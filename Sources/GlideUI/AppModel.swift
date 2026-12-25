import GlideCore
import MacCapture
import AppKit
import MacActions
import MacInput
import PadCore
import ServiceManagement
import SwiftUI

public enum Pane: String, CaseIterable, Identifiable {
    case general, activation, edges, shapes, layouts, feedback, practice, privacy
    public var id: Self { self }
    var title: String { switch self { case .privacy: "Privacy & About"; default: rawValue.capitalized } }
    var symbol: String { switch self {
        case .general: "gearshape"; case .activation: "command"; case .edges: "rectangle.lefthalf.inset.filled"; case .shapes: "scribble.variable"; case .layouts: "square.on.square"
        case .feedback: "dot.radiowaves.left.and.right"; case .practice: "hand.draw"; case .privacy: "hand.raised" } }
}
extension Pane {
    var color: Color { switch self {        // one family that runs from blue through violet to warm, so neighbours belong together
        case .general: Color(red: 0.42, green: 0.47, blue: 0.60); case .activation: Color(red: 0.16, green: 0.50, blue: 0.94); case .edges: Color(red: 0.33, green: 0.41, blue: 0.93); case .shapes: Color(red: 0.50, green: 0.35, blue: 0.90)
        case .layouts: Color(red: 0.67, green: 0.33, blue: 0.82); case .feedback: Color(red: 0.85, green: 0.32, blue: 0.56); case .practice: Color(red: 0.89, green: 0.42, blue: 0.27); case .privacy: Color(red: 0.80, green: 0.55, blue: 0.15) } }
}

public struct ImportCandidate: Identifiable { public let id = UUID(); public var layout: PadLayout; public let source: String }
public struct Banner: Identifiable, Equatable { public let id = UUID(); public var text: String, isProblem: Bool }

/// What the sliders control, as last read. Nil means it can't be read here, which is not the same as zero.
public struct Levels: Equatable, Sendable { public var volume: Double?, muted: Bool?, display: Double?, keyboard: Double?; public init() {}
    public func value(_ k: SliderKind?) -> Double? { switch k { case .volume: volume; case .brightness: display; case .keyboardLight: keyboard; default: nil } }
}

/// Application state on the main actor. Owns the library, routes layouts to apps and exposes capture state.
@MainActor public final class AppModel: ObservableObject {
    public let prefs: Preferences
    let store: LibraryStore
    public let capture: CaptureController
    let coordinator: Coordinator
    let hud = HUDController()
    public let undo = UndoManager()

    @Published public private(set) var library: PadLibrary
    @Published public var editingID: UUID
    @Published public var pane: Pane = .general { didSet { if pane.rawValue != prefs.lastPane { prefs.lastPane = pane.rawValue } } }
    @Published public private(set) var captureState: CaptureState = .starting
    @Published public private(set) var devices: [TouchDevice] = []
    @Published public private(set) var frontApp: Target = .none
    @Published public private(set) var overrideID: UUID?
    @Published public var banner: Banner?
    @Published public var importing: ImportCandidate?
    @Published public private(set) var lastProblem: String?
    @Published public var practicing = false { didSet { let on = practicing; coordinator.update { $0.muted = on } } }
    @Published public var selection: PadSelection?
    @Published public var checkingHardware = false
    /// The layout the menu panel adjusts: the one in use when it opened, even if another app comes to the front meanwhile.
    @Published var panelLayout: UUID?
    public private(set) var loadNote: String?
    /// The edges that worked alone before that was turned off.
    var restingEdges: Set<RailID> = []
    @Published public private(set) var levels = Levels()
    private let port: SystemPort, reading = DispatchQueue(label: "glide.levels", qos: .utility)
    private var stopSound: (() -> Void)?, levelTimer: Timer?, soundQueued = false

    private var revision: UInt64 = 1
    private var resolved: [UUID: ResolvedLayout] = [:]
    private var saveWork: DispatchWorkItem?
    private var tokens: [NSObjectProtocol] = []

    public init(defaults: UserDefaults, folder: URL, port: SystemPort, environment: CaptureEnvironment) {
        prefs = Preferences(store: defaults); self.port = port
        store = LibraryStore(folder: folder)
        // Launching never writes layouts. Only an edit does.
        let (lib, result) = store.load()
        library = lib; editingID = lib.layouts[0].id
        let first = ResolvedLayout(lib.layouts[0], revision: 0)
        let engine = InputEngine(layout: first)
        capture = CaptureController(engine: engine, environment: environment)
        coordinator = Coordinator(engine: engine, runner: ActionRunner(port: port))
        switch result {
        case .recoveredFromBackup(let u): loadNote = "Your layouts file was damaged. Glide restored its last backup and kept the damaged file as \(u.lastPathComponent)."
        case .reset(let u): loadNote = "Your layouts file was damaged and there was no backup. Glide started fresh and kept the damaged file as \(u.lastPathComponent)."
        case .newerVersion(let u): loadNote = "Your layouts were saved by a newer version of Glide. They are safe in \(u.lastPathComponent)."
        case .fresh, .loaded, .migrated: break
        }
        if let loadNote { banner = Banner(text: loadNote, isProblem: true) }
        coordinator.onFeedback = { [weak self] f, l in self?.present(f, l) }
        coordinator.onProblem = { [weak self] p in self?.lastProblem = p }
        coordinator.onHandled = { [weak self] _ in if self?.lastProblem != nil { self?.lastProblem = nil } }
        capture.onStateChange = { [weak self] in self?.captureState = $0 }
        capture.onDevicesChange = { [weak self] in self?.devices = $0 }
        undo.levelsOfUndo = 60
        pane = Pane(rawValue: prefs.lastPane) ?? .general
    }

    // MARK: Lifecycle

    public func start() {
        KeyboardMap.shared.refresh(); AppHistory.shared.start()
        prefs.applyAppearance()
        capture.processor.setTrigger(prefs.trigger)
        note(NSWorkspace.shared.frontmostApplication)
        tokens.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            let a = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { self?.note(a) }
        })
        coordinator.later = { s, f in DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }
        coordinator.ticks = HapticOutput(); coordinator.setHaptics(prefs.haptics); coordinator.setVideoTime(prefs.videoTime)
        let changed: @Sendable () -> Void = { [weak self] in DispatchQueue.main.async { MainActor.assumeIsolated { self?.soundChanged() } } }
        stopSound = port.watchSound(changed); soundChanged()
        coordinator.setBrowserVideo(prefs.browserVideo); capture.engine.handle(.freeEdges(prefs.freeEdges)); capture.engine.handle(.freeTaps(prefs.tapAlone))
        capture.start(enabled: prefs.enabled)       // a saved pause is honored before anything opens
    }
    public func shutDown() {
        capture.shutDown(); hud.hide(); stopSound?(); stopSound = nil; watchLevels(false)
        saveWork?.perform(); saveWork = nil
        tokens.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }; tokens = []
    }
    public func setTapAlone(_ on: Bool) { prefs.tapAlone = on; capture.engine.handle(.freeTaps(on)) }
    public func setFreeEdges(_ e: Set<RailID>) { prefs.freeEdges = e; capture.engine.handle(.freeEdges(e)) }
    public func setBrowserVideo(_ on: Bool) { prefs.browserVideo = on; coordinator.setBrowserVideo(on) }
    /// The owner asked for another try. After a loss this is the only way back.
    public func recheck() { if case .failed = captureState { setEnabled(true) } else { capture.refresh() } }
    public func setTrigger(_ t: Trigger) { prefs.trigger = t; capture.processor.setTrigger(t) }
    public func setHaptics(_ l: HapticLevel) { prefs.haptics = l; coordinator.setHaptics(l) }
    /// One deliberate sample, on a click. Never while practicing.
    public func sampleHaptics() { if !practicing { coordinator.ticks?.play(.step, prefs.haptics) } }
    public func setVideoTime(_ on: Bool) { prefs.videoTime = on; coordinator.setVideoTime(on) }
    public func setEnabled(_ on: Bool) { prefs.enabled = on; capture.setEnabled(on); if !on { hud.hide() } }

    // MARK: Levels. Sound reports its own changes. The rest is read only while the panel is open.

    private func soundChanged() {
        guard !soundQueued else { return }; soundQueued = true
        let p = port
        reading.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            let v = p.level(.volume), m = p.isMuted
            DispatchQueue.main.async { MainActor.assumeIsolated { guard let self else { return }; self.soundQueued = false; var l = self.levels; l.volume = v; l.muted = m; if l != self.levels { self.levels = l } } }
        }
    }
    public func watchLevels(_ on: Bool) {
        levelTimer?.invalidate(); levelTimer = nil; guard on else { return }
        soundChanged(); readLevels()
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.readLevels() } }; t.tolerance = 0.3
        RunLoop.main.add(t, forMode: .common); levelTimer = t
    }
    private func readLevels() {
        let p = port
        reading.async { [weak self] in
            let d = p.level(.display), k = p.level(.keyboard)
            DispatchQueue.main.async { MainActor.assumeIsolated { guard let self else { return }; var l = self.levels; l.display = d; l.keyboard = k; if l != self.levels { self.levels = l } } }
        }
    }
    public func unmute() { coordinator.press(ActionBinding("toggleMute")) }
    /// Stopped by the owner, or by macOS until the owner says otherwise. Both offer Resume.
    public var isStopped: Bool { if case .failed = captureState { true } else { false } }
    public var isPaused: Bool { if case .failed = captureState { true } else { captureState == .paused } }

    // MARK: Routing

    private func note(_ a: NSRunningApplication?) {
        let own = a?.processIdentifier == getpid()
        // Glide's own windows keep the previous app's layout on show, but act with the default one.
        if !own, let a { frontApp = Target(pid: a.processIdentifier, bundleID: a.bundleIdentifier) }
        route(own ? Target(pid: getpid(), bundleID: nil) : frontApp)
    }
    private func route(_ t: Target? = nil) {
        let target = t ?? (NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() ? Target(pid: getpid(), bundleID: nil) : frontApp)
        let l = overrideID.flatMap(layout) ?? library.active(for: target.bundleID)
        capture.engine.handle(.focus(target, resolve(l)))
    }
    private func resolve(_ l: PadLayout) -> ResolvedLayout {
        if let r = resolved[l.id], r.layout == l { return r }
        revision += 1
        if resolved.count > library.layouts.count + 8 { let ids = Set(library.layouts.map(\.id)); resolved = resolved.filter { ids.contains($0.key) } }
        let r = ResolvedLayout(l, revision: revision); resolved[l.id] = r; return r
    }
    /// The layout the pad uses right now.
    public var activeLayout: PadLayout { overrideID.flatMap(layout) ?? library.active(for: frontApp.bundleID) }
    public func setOverride(_ id: UUID?) { overrideID = id; route() }

    // MARK: Library editing. Everything is undoable and saved shortly after.

    public func layout(_ id: UUID) -> PadLayout? { library.layouts.first { $0.id == id } }
    public var editing: PadLayout { layout(editingID) ?? library.defaultLayout }
    public var isEditingDefault: Bool { editing.id == library.layouts[0].id }

    public func commit(_ name: String, _ change: (inout PadLibrary) -> Void) {
        let before = library, beforeID = editingID
        var next = library; change(&next)
        guard next != before else { return }
        replaceLibrary(next, editing: editingID, undoTo: before, beforeID, name)
    }
    private func replaceLibrary(_ next: PadLibrary, editing id: UUID, undoTo old: PadLibrary, _ oldID: UUID, _ name: String) {
        library = next
        editingID = next.layouts.contains { $0.id == id } ? id : next.layouts[0].id
        if let o = overrideID, layout(o) == nil { overrideID = nil }
        undo.registerUndo(withTarget: self) { m in MainActor.assumeIsolated { m.replaceLibrary(old, editing: oldID, undoTo: next, id, name) } }
        undo.setActionName(name)
        objectWillChange.send(); route(); scheduleSave()
    }
    public func edit(_ name: String, _ change: (inout PadLayout) -> Void) { edit(editing.id, name, change) }
    /// Changes exactly this layout, whichever one is in use or being edited.
    public func edit(_ id: UUID, _ name: String, _ change: (inout PadLayout) -> Void) {
        commit(name) { l in if let i = l.layouts.firstIndex(where: { $0.id == id }) { change(&l.layouts[i]) } }
    }
    private func scheduleSave() {
        saveWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.saveWork = nil
            do { try self.store.save(self.library) } catch { self.banner = Banner(text: "Your changes couldn’t be saved: \(error.localizedDescription)", isProblem: true) }
        }
        saveWork = w; DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: w)
    }
    public func flush() { saveWork?.perform(); saveWork = nil }

    public enum Conflict { case replace, keepBoth }
    public func existing(for bundleID: String?) -> PadLayout? { bundleID.flatMap { b in library.layouts.dropFirst().first { $0.appBundleID == b && $0.enabled } } }
    /// Copies the layout in. With `keepBoth` a second layout for the same app starts turned off.
    public func add(_ source: PadLayout, name: String? = nil, conflict: Conflict = .keepBoth, actionName: String) {
        var l = source.reidentified(name: library.uniqueName(name ?? source.name))
        let clash = existing(for: l.appBundleID)
        if clash != nil, conflict == .keepBoth { l.enabled = false }
        commit(actionName) { lib in
            if let clash, conflict == .replace { lib.layouts.removeAll { $0.id == clash.id }; l.name = source.name }
            lib.layouts.append(l)
        }
        editingID = l.id; selection = nil
    }
    public func addLayout(forApp bundleID: String, name: String) {
        if let e = library.layouts.dropFirst().first(where: { $0.appBundleID == bundleID }) { editingID = e.id; banner = Banner(text: "“\(e.name)” is already set up for this app.", isProblem: false); return }
        var l = library.defaultLayout; l.appBundleID = bundleID; l.templateID = nil; l.enabled = true
        add(l, name: name, actionName: "Add Layout")
    }
    public func duplicateEditing() { var l = editing; l.enabled = l.appBundleID == nil; add(l, name: "\(l.name) Copy", actionName: "Duplicate Layout") }
    public func remove(_ id: UUID) {
        guard id != library.layouts[0].id, let l = layout(id) else { return }
        commit("Remove Layout") { $0.layouts.removeAll { $0.id == id } }
        banner = Banner(text: "Removed “\(l.name)”. Choose Edit › Undo to bring it back.", isProblem: false)
    }
    /// Restores the template it came from, or the standard pad.
    public func resetEditing() {
        let origin = editing.templateID.flatMap { id in TemplateLibrary.all.first { $0.id == id }?.layout } ?? .standard
        edit("Restore Defaults") { l in let keep = l; l = origin.reidentified(name: keep.name); l.id = keep.id; l.appBundleID = keep.appBundleID; l.enabled = keep.enabled; l.templateID = keep.templateID }
        selection = nil
    }
    public func assign(_ bundleID: String?) {
        if let c = existing(for: bundleID), c.id != editing.id { banner = Banner(text: "“\(c.name)” already belongs to that app. Turn it off or remove it first.", isProblem: true); return }
        edit("Assign App") { $0.appBundleID = bundleID }
    }
    public func setLayoutEnabled(_ on: Bool) {
        if on, let c = existing(for: editing.appBundleID), c.id != editing.id {
            let id = c.id, own = editing.id
            commit("Switch Layout") { l in for i in l.layouts.indices { if l.layouts[i].id == id { l.layouts[i].enabled = false }; if l.layouts[i].id == own { l.layouts[i].enabled = true } } }
            banner = Banner(text: "Turned off “\(c.name)”, which used the same app.", isProblem: false)
        } else { edit(on ? "Turn On Layout" : "Turn Off Layout") { $0.enabled = on } }
    }
    public func deleteAllLayouts() { commit("Delete All Layouts") { $0 = .factory }; editingID = library.layouts[0].id; selection = nil }

    // MARK: Files

    public func open(_ url: URL) {
        do {
            let n = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard n <= LayoutValidator.maximumBytes else { throw LayoutFileError.tooLarge }
            importing = ImportCandidate(layout: try LayoutFile.decode(Data(contentsOf: url)), source: url.lastPathComponent)
        } catch { banner = Banner(text: (error as? LayoutFileError)?.errorDescription ?? "“\(url.lastPathComponent)” couldn’t be opened.", isProblem: true) }
    }

    // MARK: Feedback

    private func present(_ f: Feedback, _ l: ResolvedLayout?) {
        hud.show(f, layout: l?.layout ?? activeLayout, prefs: prefs)
    }

    // MARK: Login item

    public var loginStatus: String {
        switch SMAppService.mainApp.status {
        case .enabled: "On"
        case .requiresApproval: "Waiting for your approval in System Settings › General › Login Items"
        case .notFound: "Unavailable. macOS opens an app at login only from the Applications folder. Move Glide there, then open it again."
        default: "Off"
        }
    }
    public var canOpenAtLogin: Bool { SMAppService.mainApp.status != .notFound }
    public var opensAtLogin: Bool { [.enabled, .requiresApproval].contains(SMAppService.mainApp.status) }
    public func setOpensAtLogin(_ on: Bool) {
        do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
        catch { banner = Banner(text: "The login setting couldn’t be changed: \(error.localizedDescription)", isProblem: true) }
        objectWillChange.send()
    }

    /// No identifiers, app names, paths, text or touch data.
    public var diagnosticsText: String {
        let e = capture.engine.counters, v = ProcessInfo.processInfo.operatingSystemVersion
        return """
        Glide \(AppInfo.version) (\(AppInfo.build))
        macOS \(v.majorVersion).\(v.minorVersion).\(v.patchVersion), \(AppInfo.architecture)
        State: \(StatusText(captureState).title)
        Last event: \(capture.lastEvent)
        Permission: \(Permission.trusted ? "granted" : "missing"), listen \(Permission.canListen ? "yes" : "no"), post \(Permission.canPost ? "yes" : "no")
        Trackpads: \(devices.isEmpty ? "none seen" : devices.map { "\($0.builtIn ? "built-in" : "external") \(Int($0.widthMM))×\(Int($0.heightMM)) mm" }.joined(separator: ", "))
        Event filter: \(capture.tap.isRunning ? "running" : "off")
        Frames: \(e.frames), pointer events \(e.pointerEvents), clicks held back \(e.suppressed), cancellations \(e.cancellations)\(e.lastCancel.map { " (last: \($0.rawValue))" } ?? ""), overloads \(e.overloads)
        Layouts: \(library.layouts.count), shapes: \(library.layouts.map(\.shapes.count).reduce(0, +))
        Trigger: \(prefs.trigger.spoken)
        Edges without the key: \(prefs.freeEdges.count), two taps without the key: \(prefs.tapAlone ? "on" : "off")
        Video keys in browsers: \(prefs.browserVideo ? "on" : "off"), video time \(prefs.videoTime ? "on" : "off")
        Touch feedback: \(prefs.haptics.rawValue)
        \(Capabilities.all().map { "\($0.title): \($0.available ? "available" : "unavailable")" }.joined(separator: "\n"))
        """
    }
}

public enum AppInfo {
    /// The one web address in Glide. Opened in the browser, never loaded here.
    static let author = URL(string: "https://github.com/arhamshakeel1")
    public static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev" }
    public static var build: String { Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0" }
    #if arch(arm64)
    static let architecture = "arm64"
    #else
    static let architecture = "x86_64"
    #endif
}

struct StatusText {
    let title: String, symbol: String, detail: String?, isProblem: Bool
    init(_ s: CaptureState) {
        switch s {
        case .starting: (title, symbol, detail, isProblem) = ("Starting", "circle.dotted", nil, false)
        case .ready: (title, symbol, detail, isProblem) = ("Ready", "checkmark.circle.fill", nil, false)
        case .paused: (title, symbol, detail, isProblem) = ("Paused", "pause.circle.fill", "Your trackpad works as usual.", false)
        case .permissionNeeded: (title, symbol, detail, isProblem) = ("Permission needed", "lock.circle.fill", "Glide can’t notice the key in other apps or send shortcuts yet.", true)
        case .noTrackpad: (title, symbol, detail, isProblem) = ("No trackpad", "rectangle.slash", "Connect a trackpad and Glide starts by itself.", true)
        case .failed(let m): (title, symbol, detail, isProblem) = ("Stopped", "exclamationmark.triangle.fill", m, true)
        }
    }
}
