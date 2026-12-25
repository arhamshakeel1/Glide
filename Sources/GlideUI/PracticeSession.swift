import GlideCore
import AppKit
import MacInput
import PadCore
import SwiftUI

@MainActor final class FingerDots: ObservableObject {
    @Published private(set) var positions: [Vec2] = []
    private var latest: [Vec2] = [], scheduled = false
    /// Latest value only, at most 30 times a second. The dots are a hint, not a measurement.
    func set(_ p: [Vec2]) {
        latest = p
        if p.isEmpty { if !positions.isEmpty { positions = [] }; return }
        guard !scheduled, p != positions else { return }
        scheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 30) { [weak self] in
            guard let self else { return }
            self.scheduled = false; if self.latest != self.positions { self.positions = self.latest }
        }
    }
}
struct FingerDotsView: View {
    @ObservedObject var dots: FingerDots
    let tint: Color
    var body: some View {
        GeometryReader { g in ForEach(Array(dots.positions.enumerated()), id: \.offset) { _, f in
            Circle().strokeBorder(tint, lineWidth: 2).background(Circle().fill(tint.opacity(0.2))).frame(width: 22, height: 22).position(x: f.x * g.size.width, y: f.y * g.size.height)
        } }.allowsHitTesting(false)
    }
}

/// Runs the real reducer and recognizer on touches or a mouse, and only ever describes the result.
@MainActor final class PracticeSession: ObservableObject {
    enum Source: String { case none = "Waiting", simulated = "Mouse on the picture", hardware = "Your trackpad" }
    struct Entry: Identifiable { let id = UUID(); let text: String, good: Bool }
    @Published private(set) var source: Source = .none
    @Published private(set) var log: [Entry] = []
    @Published private(set) var active: Region?
    /// The button that lifting would choose now.
    @Published private(set) var candidate: String?
    @Published private(set) var stroke: [Vec2] = []
    @Published private(set) var mark: FeedbackMark = .plain
    @Published private(set) var levels: [RailID: Double] = [:]
    @Published private(set) var held: HeldModifiers = []
    @Published private(set) var hardwareSeen = false
    /// Observed only by the dots, so a moving finger doesn't redraw the window around it.
    let fingers = FingerDots()
    @Published private(set) var buttonsFired = 0
    @Published private(set) var stepsMoved = 0
    @Published private(set) var shapesMatched = 0
    @Published private(set) var yielded = 0
    /// Corners reached on hardware: top left, top right, bottom left, bottom right.
    @Published private(set) var corners: Set<Int> = []
    @Published private(set) var hardwareProblem: String?
    func setFreeTaps(_ on: Bool) { feed(.freeTaps(on)) }
    func setFreeEdges(_ e: Set<RailID>) { feed(.freeEdges(e)) }
    /// A finger is down on the real trackpad without the key, so nothing can start.
    @Published private(set) var waitingForKey = false
    /// What to do next, in one line.
    func guidance(trackpad: Bool) -> String {
        if !trackpad { return "No trackpad. Drag on the picture instead." }
        if waitingForKey { return "Hold \(trigger.spoken) first, then touch the trackpad." }
        switch active {
        case .rail(let r): return r.isHorizontal ? "\(r.title). Slide left or right along it." : "\(r.title). Slide up or down along it."
        case .draw: return "Drawing. Lift when the shape is finished."
        default: return log.first?.good == false ? "Lift, then start at an edge, in the top row or in the middle." : "Nothing selected"
        }
    }
    var trigger: Trigger { didSet { tracker.trigger = trigger } }
    private var reducer: EngineReducer, resolved: ResolvedLayout, tracker: ChordTracker
    private var monitor: Any?
    private weak var capture: CaptureController?
    static let device: UInt64 = .max
    /// The finger steering the mouse is also a hardware touch. While the picture is in use it must not count twice.
    private var simulating = false, seen: Set<UInt64> = []

    init(layout: PadLayout, trigger: Trigger) {
        resolved = ResolvedLayout(layout, revision: 1); reducer = EngineReducer(layout: resolved); self.trigger = trigger; tracker = ChordTracker(trigger: trigger)
        focus()
    }
    private func focus() { feed(.focus(Target(pid: 1, bundleID: nil), resolved)) }
    func setLayout(_ l: PadLayout) {
        guard l != resolved.layout else { return }
        resolved = ResolvedLayout(l, revision: resolved.revision + 1); feed(.cancel(.focusChanged)); focus(); reset()
    }
    func reset() { log = []; active = nil; candidate = nil; stroke = []; levels = [:]; mark = .plain; buttonsFired = 0; stepsMoved = 0; shapesMatched = 0; yielded = 0; corners = [] }

    // MARK: Hardware. Reading touches needs no permission, and the held key is only seen while Glide is in front.

    func attach(_ c: CaptureController) {
        guard monitor == nil else { return }
        capture = c
        hardwareProblem = c.beginTouchObservation(self) { [weak self] f, valid in
            guard valid else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.hardware(f) } }
        }?.message
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { [weak self] e in
            MainActor.assumeIsolated {
                guard let self else { return }
                if e.type == .flagsChanged {
                    self.held = HeldModifiers(eventFlags: UInt64(e.modifierFlags.rawValue))
                    let change = self.tracker.update(self.held)
                    if let change { self.feed(.chord(change, time: Clock.now)) } else if self.held.isEmpty { self.feed(.chord(false, time: Clock.now)) }
                } else { self.tracker.spoil(); self.feed(.typing(escape: e.keyCode == 53, time: Clock.now)) }
            }
            return e
        }
    }
    func detach() { if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil; capture?.endTouchObservation(self); capture = nil; feed(.cancel(.shutdown)); fingers.set([]); held = [] }
    private func hardware(_ f: TouchFrame) {
        guard monitor != nil else { return }
        // Assigning a published value redraws even when it is unchanged, and this runs 100 times a second.
        if !f.contacts.isEmpty && !hardwareSeen { hardwareSeen = true }
        let p = f.contacts.map(\.position)
        fingers.set(p)
        for v in p { let r = v.x < 0.15, s = v.x > 0.85, t = v.y < 0.2, b = v.y > 0.8; if (r || s) && (t || b) { let c = (b ? 2 : 0) + (s ? 1 : 0); if !corners.contains(c) { corners.insert(c) } } }
        seen.insert(f.device)
        guard !simulating else { return }
        if reducer.chordHeld && source != .hardware { source = .hardware }
        let waiting = !f.contacts.isEmpty && !reducer.chordHeld && !reducer.isFree; if waiting != waitingForKey { waitingForKey = waiting }
        feed(.frame(f))
    }

    // MARK: Mouse on the pad picture. The chord is implied.

    func simulate(_ p: Vec2?) {
        if source != .simulated { source = .simulated }
        if p != nil && !simulating { simulating = true; seen.forEach { feed(.deviceRemoved($0)) } }
        if let p {
            if !reducer.chordHeld { feed(.chord(true, time: Clock.now)) }
            feed(.frame(TouchFrame(device: Self.device, time: Clock.now, aspect: PadView.aspect.native, contacts: [TouchContact(id: 1, position: Vec2(min(max(p.x, 0), 1), min(max(p.y, 0), 1)))])))
        } else {
            feed(.frame(TouchFrame(device: Self.device, time: Clock.now, aspect: 1.6, contacts: [])))
            if held.isEmpty { feed(.chord(false, time: Clock.now)) }
            simulating = false
        }
    }

    private func feed(_ i: EngineInput) {
        var out: [EngineEffect] = []
        reducer.handle(i, &out)
        for e in out { apply(e) }
    }
    /// What Practice says, for a supervised trial. Never set in the app.
    static var onEntry: ((String, Bool) -> Void)?
    private func add(_ s: String, _ good: Bool = true) { Self.onEntry?(s, good); log.insert(Entry(text: s, good: good), at: 0); if log.count > 8 { log.removeLast() }; announce(s) }
    private func announce(_ s: String) { NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: s, .priority: NSAccessibilityPriorityLevel.medium.rawValue]) }
    private func apply(_ e: EngineEffect) {
        switch e {
        case .touched(let r): active = r; stroke = []; mark = .plain; candidate = nil
        case .preview(let i, _):
            // Many times a second while a finger slides, so only a different button redraws.
            guard resolved.layout.buttons.indices.contains(i) else { return }
            let t = resolved.layout.buttons[i].displayTitle
            if active != .slot(i) { active = .slot(i) }; if candidate != t { candidate = t }
        case .button(let i, let t): buttonsFired += 1; candidate = nil; add("Would run \(ActionCatalog.title(for: t.layout.layout.buttons[i].action))")
        case .slideBegan(let r, _): if levels[r] == nil { levels[r] = 0.5 }
        case .slide(let r, let steps, _, let t):
            guard steps != 0, let k = t.layout.railSpecs[r]?.kind else { return }
            stepsMoved += 1; levels[r] = min(max((levels[r] ?? 0.5) + Double(steps) / 32, 0), 1)
            let rail = t.layout.layout[rail: r], what: String = k == .customPair ? (steps > 0 ? rail.positive : rail.negative).map(ActionCatalog.title(for:)) ?? k.title : k.title
            let text = k == .skipVideo || k == .mediaStrip ? "Would skip the focused video" : "Would change \(what)", s = k == .skipVideo || k == .mediaStrip ? "\(text) \(steps > 0 ? "forward" : "back")" : "\(text) \(steps > 0 ? "up" : "down")"
            if log.first?.text.hasPrefix(text) == true { log[0] = Entry(text: s, good: true) } else { add(s) }
        case .strokeChanged(let p): stroke = p; mark = .plain
        case .stroke(let p, let a, let t):
            stroke = p
            switch t.layout.recognizer.recognize(p, aspect: a) {
            case .match(let id, _): shapesMatched += 1; mark = .good; if let s = t.layout.layout.shapes.first(where: { $0.id == id }) { add("“\(s.name)” would run \(ActionCatalog.title(for: s.action))") }
            case .rejected(let why, _, _): mark = .bad; add(why, false)
            }
        case .cancelled(let r):
            active = nil; stroke = []; candidate = nil
            if r == .secondFinger { yielded += 1; add("Two fingers: left to macOS") }
            else if let s = Self.explain[r] { add(s, false) }
        case .contactEnded: active = nil; candidate = nil
        case .stripTap(let r, let third, _): active = .rail(r); add("Would run \(ActionCatalog.title(for: ActionBinding(["previousTrack", "playPause", "nextTrack"][min(max(third, 0), 2)])))")
        case .edgeTap(let r, _): active = .rail(r); add("Two taps would mute, or turn the sound back on")
        case .corner(let c, let t): if let a = t.layout.layout.corners?[c] { add("\(c.title) corner would run \(ActionCatalog.title(for: a))") }
        case .freeEnded: active = nil
        case .armed, .disarmed, .slideEnded, .freeBegan: break
        }
    }
    static let explain: [CancelReason: String] = [.nativePress: "A click, left to macOS", .staleFrames: "The trackpad stopped reporting, nothing runs", .typing: "You typed, so nothing runs", .escape: "Cancelled with Escape", .travelled: "Moved up or down, nothing runs", .leftButton: "Slid out of the row, nothing runs", .heldTooLong: "Rested too long, nothing runs", .released: "Key released first, nothing runs", .otherDevice: "Two trackpads at once, nothing runs", .acrossEdge: "Moved across the edge. Slide along it instead"]
}

/// A pad you can draw on with the mouse.
struct PracticePad: View {
    @ObservedObject var session: PracticeSession
    let layout: PadLayout
    var tint: Color
    var body: some View {
        PadView(layout: layout, active: session.active, stroke: session.stroke, strokeMark: session.mark, level: activeLevel, tint: tint)
            .overlay { GeometryReader { g in
                Color.clear.contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
                        .onChanged { session.simulate(Vec2($0.location.x / g.size.width, $0.location.y / g.size.height)) }
                        .onEnded { _ in session.simulate(nil) })
                FingerDotsView(dots: session.fingers, tint: tint)
            } }
            .accessibilityHint("Touch your trackpad while holding the key, or drag here with the mouse")
    }
    private var activeLevel: Double? { if case .rail(let r)? = session.active { session.levels[r] } else { nil } }
}
