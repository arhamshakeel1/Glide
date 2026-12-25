import Foundation

public struct TouchContact: Equatable, Sendable {
    public var id: Int32, position: Vec2
    public init(id: Int32, position: Vec2) { self.id = id; self.position = position }
}
/// Only fingers that physically touch the surface. Hovering and lifting records are filtered out before this point.
public struct TouchFrame: Sendable {
    public var device: UInt64, time: Double, aspect: Double, contacts: [TouchContact]
    public init(device: UInt64, time: Double, aspect: Double, contacts: [TouchContact]) {
        self.device = device; self.time = time; self.aspect = aspect; self.contacts = contacts
    }
}
public struct Target: Equatable, Hashable, Sendable {
    public var pid: Int32, bundleID: String?
    public init(pid: Int32, bundleID: String?) { self.pid = pid; self.bundleID = bundleID }
    public static let none = Target(pid: 0, bundleID: nil)
}

/// Immutable snapshot the engine latches when a contact begins.
public final class ResolvedLayout: Sendable {
    public let revision: UInt64
    public let layout: PadLayout
    public let map: RegionMap
    public struct RailSpec: Sendable { public let kind: SliderKind, sign: Double, stepTravel: Double, minimumInterval: Double }
    public let railSpecs: [RailID: RailSpec]
    public let recognizer: Recognizer
    public init(_ layout: PadLayout, revision: UInt64) {
        self.layout = layout; self.revision = revision
        var specs: [RailID: RailSpec] = [:]
        for id in layout.enabledRails {
            let r = layout[rail: id]
            guard let kind = r.kind else { continue }
            let s = r.sensitivity.isFinite ? min(max(r.sensitivity, 0.25), 4) : 1
            let base = kind == .customPair ? min(max(r.stepDistance ?? kind.stepTravel, 0.05), 1) : kind.stepTravel
            specs[id] = RailSpec(kind: kind, sign: r.inverted ? -1 : 1, stepTravel: base / s, minimumInterval: kind.minimumInterval)
        }
        railSpecs = specs
        // An unknown slider from a newer version stays in the file but its rail is native.
        var known = layout
        for id in RailID.allCases where known[rail: id].kind == nil { known[rail: id].enabled = false }
        map = known.regionMap
        recognizer = Recognizer(shapes: layout.shapes.filter(\.enabled))
    }
}

/// Proof that a piece of deferred work still belongs to the hold that produced it.
public struct Ticket: Sendable {
    /// The slide was started without the key, so it doesn't depend on the key either.
    public let free: Bool
    public let generation: UInt64, commit: UInt64, target: Target, device: UInt64, time: Double
    public let layout: ResolvedLayout
}

public enum CancelReason: String, Sendable {
    case released, secondFinger, otherDevice, travelled, leftButton, heldTooLong, typing, escape, focusChanged
    case paused, sleep, lock, permissionLost, deviceRemoved, acrossEdge, settingChanged, invalidFrame, tapDisabled, staleFrames, shutdown, ambiguousSource, nativePress, overload
}

public enum PointerKind: Sendable { case moved, leftDown, leftUp, leftDragged, otherDown, otherUp }
public enum PointerSource: Sendable { case trackpad, external, synthetic, unknown }

public enum EngineInput: Sendable {
    case chord(Bool, time: Double)
    case typing(escape: Bool, time: Double)
    case frame(TouchFrame)
    case pointer(PointerKind, PointerSource, time: Double)
    case focus(Target, ResolvedLayout)
    case deviceRemoved(UInt64)
    case cancel(CancelReason)
    /// Edges that also work without the key. Empty unless the owner turned it on.
    case freeEdges(Set<RailID>)
    /// Two taps on a volume edge also mute without the key.
    case freeTaps(Bool)
    case setEnabled(Bool)
    case tick(time: Double)
}

public enum EngineEffect: Sendable {
    case armed(ResolvedLayout)
    case disarmed
    case touched(Region)
    /// Which button of the top row would be chosen now, and where the finger is. Display only: it carries no ticket.
    case preview(Int, x: Double)
    case button(Int, Ticket)
    case slideBegan(RailID, Ticket)
    case slide(RailID, steps: Int, delta: Double, Ticket)
    case slideEnded(RailID, Ticket)
    case strokeChanged([Vec2])
    case stroke([Vec2], aspect: Double, Ticket)
    case cancelled(CancelReason)
    case contactEnded
    /// A tap on the media strip: the left, middle or right third.
    case stripTap(RailID, Int, Ticket)
    case corner(CornerID, Ticket)
    /// Two taps on an edge that controls the volume.
    case edgeTap(RailID, Ticket)
    /// One finger landed on an edge that works without the key, and that touch is over again.
    case freeBegan, freeEnded
}

public enum PointerDecision: Sendable { case pass, suppress }

public struct EngineTuning: Sendable {
    public var tapMaximumDuration = 0.6
    /// Distances are in pad widths. A MacBook Air pad is about 143 mm wide, so 0.03 is roughly 4 mm.
    public var slotTravel = 0.035
    /// Sliding along the top row. A neighbour is entered only this far inside it, as a share of the narrower of the two.
    public var rowMargin = 0.06
    /// A slide may take as long as it likes while the finger moves. Resting this long gives it up. Smaller movements than
    /// `rowTravel` are noise and don't count.
    public var rowRest = 1.5, rowTravel = 0.008
    public var slideThreshold = 0.010
    public var crossingTravel = 0.012
    public var drawThreshold = 0.030
    public var frameTimeout = 0.35
    public var clickGrace = 0.35
    public var freshContactGrace = 0.05
    public var maximumStrokePoints = 1500
    /// Taps on the media strip and in corners: this quick, this still, and this soon after each other.
    public var quickTap = 0.28, quickTravel = 0.025, doubleTap = 0.40, sameSpot = 0.18
    public var cornerWidth = 0.12, cornerHeight = 0.20
    /// Without the key, everything is stricter: start at the very edge, move clearly along it, soon, and not while typing.
    public var freeSide = 0.06, freeBottom = 0.09, freeTravel = 0.035, freeDecide = 0.5, freeTap = 0.22, freeStill = 0.015, freeDouble = 0.35, freeAfterTyping = 0.7, freeDrift = 0.12
    public init() {}
}

/// The one deterministic state machine. No clocks, no I/O, no locks: callers serialize and supply time.
///
/// Invariants, checked by the fuzz suite:
///  - pointer movement is never suppressed. Only clicks of a touch Glide is using are, and the click pair
///    belonging to a button that already fired;
///  - a swallowed button-down always has its button-up swallowed too, and nothing else;
///  - every contact commits at most one button or one stroke;
///  - after release, a second finger, or any cancellation, no new effect is produced for that contact.
public struct EngineReducer: Sendable {
    public enum Phase: Equatable, Sendable {
        case idle, armed
        case candidate(Region)          // finger down on a rail or the drawing area, not yet moved
        case buttonPending(Int)         // finger down on a button, still a tap
        case tracking(Int)              // sliding along the top row, this button would be chosen
        case sliding(RailID)
        case drawing
        case passthrough                // native until every finger lifts
        case suspended                  // native until the chord is released and pressed again
        case disabled
    }
    public private(set) var phase: Phase = .idle
    public private(set) var generation: UInt64 = 1
    public private(set) var chordHeld = false
    public private(set) var enabled = true
    public private(set) var layout: ResolvedLayout
    public private(set) var target: Target = .none
    public var tuning = EngineTuning()

    private var touching: [UInt64: Int] = [:]
    private var owner: UInt64 = 0
    private var session: ResolvedLayout
    private var sessionTarget: Target = .none
    private var contactID: Int32 = 0
    private var start = Vec2(0, 0), last = Vec2(0, 0)
    private var startTime = 0.0, lastFrame = 0.0
    private var aspect = 1.6
    private var slideResidual = 0.0, lastStep = -1.0
    private var free = false, freeEdges: Set<RailID> = [], lastTyping = -10.0
    /// The first tap of a double tap, waiting for its second.
    private var tapped: (what: Int, time: Double)?, tapPlace = Vec2(0, 0)
    /// Without the key: whether taps count, and whether the first tap's own click has already come by.
    private var freeTaps = false, clicked = false
    private var corner: CornerID?
    private var rowAnchor = 0.0, rowMoved = 0.0, rowShown = -1.0
    private var stroke: [Vec2] = []
    private var commitCounter: UInt64 = 0
    private var ownsButtonDown = false
    private var nativeButtonDown = false
    private var swallowClickUntil = -1.0

    public init(layout: ResolvedLayout) { self.layout = layout; session = layout }

    /// True while one finger is being used by Glide.
    public var ownsContact: Bool {
        switch phase { case .candidate, .buttonPending, .tracking, .sliding, .drawing: true; default: false }
    }
    public var ownsSyntheticButton: Bool { ownsButtonDown }
    public var fingersDown: Int { touching.values.reduce(0, +) }

    public func isCurrent(_ t: Ticket) -> Bool { enabled && t.generation == generation && (chordHeld || t.free) }
    /// A touch is being followed without the key.
    public var isFree: Bool { free }

    private func ticket(_ time: Double) -> Ticket {
        Ticket(free: free, generation: generation, commit: commitCounter, target: sessionTarget, device: owner, time: time, layout: session)
    }

    private mutating func abandon(_ reason: CancelReason, to next: Phase, _ out: inout [EngineEffect]) {
        let had = ownsContact
        if case .sliding(let r) = phase { out.append(.slideEnded(r, ticket(lastFrame))) }
        phase = free ? .idle : next
        stroke.removeAll(keepingCapacity: true)
        slideResidual = 0; tapped = nil; corner = nil
        generation &+= 1
        if had { out.append(.cancelled(reason)) }
        if free { free = false; out.append(.freeEnded) }
    }
    /// The state to be in when nothing is owned, given what is physically happening.
    private var restingPhase: Phase {
        if !enabled { return .disabled }
        if !chordHeld { return .idle }
        return fingersDown > 0 ? .passthrough : .armed
    }

    @discardableResult
    public mutating func handle(_ input: EngineInput, _ out: inout [EngineEffect]) -> PointerDecision {
        switch input {
        case .chord(let down, let time): chord(down, time, &out)
        case .typing(let escape, let time):
            lastTyping = time; tapped = nil
            if free { abandon(escape ? .escape : .typing, to: .idle, &out) }
            if chordHeld && phase != .suspended && enabled {
                abandon(escape ? .escape : .typing, to: .suspended, &out); out.append(.disarmed)
            }
        case .frame(let f): frame(f, &out)
        case .pointer(let k, let s, let t): return pointer(k, s, t, &out)
        case .focus(let t, let l): focus(t, l, &out)
        case .deviceRemoved(let d):
            let owned = ownsContact && owner == d
            touching[d] = nil
            if owned { abandon(.deviceRemoved, to: restingPhase, &out) }
            else if phase == .passthrough { phase = restingPhase }
        case .cancel(let r): hardCancel(r, &out)
        case .freeEdges(let e):
            guard e != freeEdges else { break }
            if free { abandon(.settingChanged, to: .idle, &out) }
            freeEdges = e
        case .freeTaps(let on):
            guard on != freeTaps else { break }
            if free { abandon(.settingChanged, to: .idle, &out) }
            freeTaps = on; tapped = nil
        case .setEnabled(let on):
            guard on != enabled else { break }
            if on { enabled = true; phase = .idle; chordHeld = false; touching.removeAll(); generation &+= 1 }
            else { hardCancel(.paused, &out); enabled = false; phase = .disabled }
        case .tick(let t): expire(t, &out)
        }
        return .pass
    }

    /// Everything goes back to native. The chord must be pressed again.
    private mutating func hardCancel(_ r: CancelReason, _ out: inout [EngineEffect]) {
        let wasArmed = chordHeld && phase != .suspended && phase != .disabled
        abandon(r, to: enabled ? .idle : .disabled, &out)
        chordHeld = false
        // Finger counts are kept: a finger that is still resting must lift before it can act again.
        // A stale count heals itself on that trackpad's next lift.
        if r == .deviceRemoved || r == .shutdown { touching.removeAll() }
        // Fail open: an owned click is given up. A lone button-up is harmless, a missing one is not.
        ownsButtonDown = false; nativeButtonDown = false; swallowClickUntil = -1
        if wasArmed { out.append(.disarmed) }
    }

    private mutating func chord(_ down: Bool, _ time: Double, _ out: inout [EngineEffect]) {
        guard enabled, down != chordHeld else { return }
        if free { abandon(.released, to: .idle, &out) }
        tapped = nil
        if down {
            chordHeld = true
            generation &+= 1
            // A drag in progress belongs to the app underneath.
            if nativeButtonDown { phase = .suspended; return }
            phase = fingersDown > 0 ? .passthrough : .armed
            out.append(.armed(layout))
        } else {
            let wasArmed = phase != .suspended
            abandon(.released, to: .idle, &out)
            chordHeld = false
            if wasArmed { out.append(.disarmed) }
        }
    }

    private mutating func focus(_ t: Target, _ l: ResolvedLayout, _ out: inout [EngineEffect]) {
        // An edited or switched layout ends a gesture just like another app does.
        let changed = t != target || l.revision != layout.revision
        target = t; layout = l
        // The first of two taps may have clicked another app to the front. Nothing has been sent, and muting is for the whole Mac.
        if changed, free, case .candidate(.rail(let r)) = phase, tapsAlone(l, r), l.map.hit(start) == .rail(r) { session = l; sessionTarget = t }
        else if changed && free { abandon(.focusChanged, to: .idle, &out) }
        guard changed, chordHeld, enabled else { return }
        if case .sliding(let r) = phase, session.railSpecs[r]?.kind.followsFocus == true { sessionTarget = t; return }
        if phase != .suspended {
            if ownsContact { abandon(.focusChanged, to: .passthrough, &out) } else { generation &+= 1 }
            out.append(.armed(l))
        }
    }

    private mutating func expire(_ now: Double, _ out: inout [EngineEffect]) {
        if ownsContact && now - lastFrame > tuning.frameTimeout {
            abandon(.staleFrames, to: .passthrough, &out)
        }
        if rested(now) { abandon(.heldTooLong, to: .passthrough, &out) }
        if swallowClickUntil >= 0 && now > swallowClickUntil { swallowClickUntil = -1 }
    }

    // MARK: Touch

    private mutating func frame(_ f: TouchFrame, _ out: inout [EngineEffect]) {
        let count = f.contacts.count
        guard f.time.isFinite, f.aspect.isFinite, f.aspect > 0.2, f.aspect < 5, f.contacts.allSatisfy({ $0.position.isFinite }) else {
            if ownsContact && f.device == owner { abandon(.invalidFrame, to: .passthrough, &out) }
            return
        }
        let before = touching[f.device] ?? 0
        if ownsContact && f.device == owner && f.time < lastFrame { return }   // late frame
        touching[f.device] = count == 0 ? nil : count
        guard enabled else { return }
        if !chordHeld { freeFrame(f, before, &out); return }

        switch phase {
        case .idle, .disabled, .suspended: return
        case .passthrough:
            if fingersDown == 0 { phase = .armed; out.append(.contactEnded) }
        case .armed:
            guard count > 0 else { return }
            guard count == 1, fingersDown == 1, before == 0 else { phase = .passthrough; return }
            begin(f, &out)
        case .candidate, .buttonPending, .tracking, .sliding, .drawing:
            if f.device != owner {
                if count > 0 { abandon(.otherDevice, to: .passthrough, &out) }
                return
            }
            if count == 0 { lift(f.time, &out); return }
            if count > 1 { abandon(.secondFinger, to: .passthrough, &out); return }
            let c = f.contacts[0]
            // A different finger without a lift in between is not the same gesture.
            if c.id != contactID { abandon(.secondFinger, to: .passthrough, &out); return }
            lastFrame = f.time
            move(to: c.position, f.time, &out)
        }
    }

    private mutating func begin(_ f: TouchFrame, _ out: inout [EngineEffect]) {
        let c = f.contacts[0]
        // A press that arrived before its contact frame has already gone to the app.
        if nativeButtonDown { phase = .passthrough; return }
        if swallowClickUntil >= 0 { swallowClickUntil = min(swallowClickUntil, f.time + tuning.freshContactGrace) }
        session = layout; sessionTarget = target; owner = f.device; contactID = c.id; aspect = f.aspect
        start = c.position; last = c.position; startTime = f.time; lastFrame = f.time
        slideResidual = 0; lastStep = -1
        let region = session.map.hit(c.position)
        corner = cornerHit(c.position, region)
        switch region {
        case .native:
            // Only a corner can make something of a native spot, and only a tap.
            guard corner != nil else { phase = .passthrough; return }
            phase = .candidate(.native); return
        case .slot(let i): phase = .buttonPending(i)
        case .rail(let r):
            guard session.railSpecs[r] != nil, startsInArea(r, c.position) || corner != nil else { phase = .passthrough; return }
            phase = .candidate(region)
        case .draw:
            phase = .candidate(region)
            stroke.removeAll(keepingCapacity: true); stroke.append(c.position)
        }
        out.append(.touched(region))
        if case .slot(let i) = region { rowShown = c.position.x; out.append(.preview(i, x: rowShown)) }
    }

    private func distance(_ a: Vec2, _ b: Vec2) -> Double { Vec2(a.x - b.x, (a.y - b.y) / aspect).length }

    private mutating func move(to p: Vec2, _ time: Double, _ out: inout [EngineEffect]) {
        defer { last = p }
        switch phase {
        case .buttonPending(let i): alongRow(i, p, time, tracking: false, &out)
        case .tracking(let i): alongRow(i, p, time, tracking: true, &out)
        case .candidate(.draw):
            appendStroke(p)
            if distance(p, start) > tuning.drawThreshold { phase = .drawing; out.append(.strokeChanged(stroke)) }
        case .drawing:
            if appendStroke(p) { out.append(.strokeChanged(stroke)) }
        case .candidate(.native):
            if distance(p, start) > tuning.quickTravel { abandon(.travelled, to: .passthrough, &out) }
        case .candidate(.rail(let r)):
            guard let spec = session.railSpecs[r] else { return }
            let along = travel(r, from: start, to: p)
            // Pushing the pointer inward from an edge isn't a slide. The first clear movement decides.
            let d = Vec2(p.x - start.x, (p.y - start.y) / aspect), lengthwise = r.isHorizontal ? abs(d.x) : abs(d.y), across = r.isHorizontal ? abs(d.y) : abs(d.x)
            if across > tuning.crossingTravel && across > lengthwise * 1.3 {
                // In a corner the direction decides which of the two edges is meant.
                if let h = session.map.neighbor(of: r, at: start), session.railSpecs[h] != nil { phase = .candidate(.rail(h)); move(to: p, time, &out); return }
                abandon(.acrossEdge, to: .passthrough, &out); return
            }
            guard abs(along) >= tuning.slideThreshold else { return }
            guard startsInArea(r, start) else { abandon(.leftButton, to: .passthrough, &out); return }
            tapped = nil
            phase = .sliding(r)
            out.append(.slideBegan(r, ticket(time)))
            // The threshold itself is not counted, so a slide starts without a jump.
            slideResidual = (along - (along < 0 ? -1 : 1) * tuning.slideThreshold) * spec.sign
            emitSteps(r, spec, delta: slideResidual, time, &out)
        case .sliding(let r):
            guard let spec = session.railSpecs[r] else { return }
            let d = travel(r, from: last, to: p) * spec.sign
            slideResidual += d
            emitSteps(r, spec, delta: d, time, &out)
        default: break
        }
    }

    private func rested(_ now: Double) -> Bool { if case .tracking = phase { now - rowMoved > tuning.rowRest } else { false } }

    /// One finger in the top row. Small movements stay a tap. A clear sideways movement, started before the tap's time is
    /// up, becomes a slide that can go on for longer. Leaving the row ends it, and coming back doesn't restart it.
    private mutating func alongRow(_ i: Int, _ p: Vec2, _ time: Double, tracking: Bool, _ out: inout [EngineEffect]) {
        guard let under = session.map.nearestSlot(p) else { abandon(.leftButton, to: .passthrough, &out); return }
        if rested(time) { abandon(.heldTooLong, to: .passthrough, &out); return }
        let j = entered(under, from: i, at: p.x)
        if tracking {
            if abs(p.x - rowAnchor) > tuning.rowTravel { rowAnchor = p.x; rowMoved = time }
        } else {
            let far = distance(p, start) > tuning.slotTravel, sideways = abs(p.x - start.x) > abs(p.y - start.y) / aspect
            if far && !sideways { abandon(.travelled, to: .passthrough, &out); return }
            if far || j != i {
                guard time - startTime <= tuning.tapMaximumDuration else { abandon(.heldTooLong, to: .passthrough, &out); return }
                rowAnchor = p.x; rowMoved = time; phase = .tracking(j)
            }
        }
        if tracking && j != i { phase = .tracking(j) }
        if j != i || abs(p.x - rowShown) > 0.002 { rowShown = p.x; out.append(.preview(j, x: p.x)) }
    }
    /// The slot to show. Next to a border the finger has to be clearly inside the neighbour. A jump goes straight there.
    private func entered(_ under: Int, from i: Int, at x: Double) -> Int {
        let s = session.map.slots
        guard under == i + 1 || under == i - 1, s.indices.contains(i), s.indices.contains(under) else { return under }
        return abs(x - s[max(under, i)].x) >= tuning.rowMargin * min(s[i].w, s[under].w) ? under : i
    }

    // MARK: Taps on the media strip and in corners. Only while the key is held.

    private func cornerHit(_ p: Vec2, _ region: Region) -> CornerID? {
        guard let c = session.layout.corners, !c.isEmpty else { return nil }
        if case .slot = region { return nil }       // the top row owns its corners
        let left = p.x < tuning.cornerWidth, right = p.x > 1 - tuning.cornerWidth, top = p.y < tuning.cornerHeight, bottom = p.y > 1 - tuning.cornerHeight
        let id: CornerID
        if left && top { id = .topLeft } else if right && top { id = .topRight } else if left && bottom { id = .bottomLeft } else if right && bottom { id = .bottomRight } else { return nil }
        return c[id] == nil ? nil : id
    }
    private func startsInArea(_ r: RailID, _ p: Vec2, _ l: ResolvedLayout? = nil) -> Bool { r.isHorizontal || p.y >= 1 - ((l ?? session).layout[rail: r].startArea ?? 1) }

    /// A finger that came and went without becoming a slide. A corner wins over the strip below it, so one tap has one meaning.
    private mutating func quickTap(_ region: Region, _ time: Double, _ out: inout [EngineEffect]) {
        guard time - startTime <= tuning.quickTap, distance(last, start) <= tuning.quickTravel else { tapped = nil; return }
        var what = -1, needsTwo = true, third = 0, edge = false
        if let c = corner { what = c.isTop ? (c == .topLeft ? 10 : 11) : (c == .bottomLeft ? 12 : 13) }
        else if case .rail(let r) = region, session.railSpecs[r]?.kind == .mediaStrip {
            let x = r.isHorizontal ? start.x : 1 - start.y
            third = x < 1.0 / 3 ? 0 : x > 2.0 / 3 ? 2 : 1
            if session.railSpecs[r]?.sign == -1 { third = 2 - third }
            what = 20 + third; needsTwo = third == 1 && !session.layout[rail: r].singleTapPlay
        }
        // Always two taps, at about the same place, so a brush against the edge while holding the key does nothing.
        else if case .rail(let r) = region, session.layout[rail: r].doubleTapMutes, tapped == nil || distance(start, tapPlace) <= tuning.sameSpot { what = 30; edge = true }
        guard what >= 0 else { tapped = nil; return }
        swallowClickUntil = time + tuning.clickGrace        // tap to click would otherwise also click underneath
        if needsTwo, !(tapped?.what == what && time - (tapped?.time ?? 0) <= tuning.doubleTap) { tapped = (what, time); tapPlace = start; return }
        tapped = nil; commitCounter &+= 1
        if let c = corner { out.append(.corner(c, ticket(time))) } else if case .rail(let r) = region, edge { out.append(.edgeTap(r, ticket(time))) } else if case .rail(let r) = region { out.append(.stripTap(r, third, ticket(time))) }
    }

    // MARK: Without the key. Only level and media sliders, only on edges the owner chose, never a tap or a button.

    private mutating func freeFrame(_ f: TouchFrame, _ before: Int, _ out: inout [EngineEffect]) {
        guard free else {
            // One new finger, alone, at the very edge, and not in the middle of typing or a click. Anything else stays native
            // until every finger has lifted, because `before` is only zero for the first contact.
            guard phase == .idle, freeTaps || !freeEdges.isEmpty, before == 0, fingersDown == 1, f.contacts.count == 1, !nativeButtonDown, f.time - lastTyping > tuning.freeAfterTyping else { return }
            let c = f.contacts[0], p = c.position
            guard case .rail(let r) = layout.map.hit(p) else { return }
            // Near enough to its very edge, and something the owner lets work alone. In a corner either edge will do for now.
            let mine = nearEdge(r, p) && (slidesAlone(layout, r) && startsInArea(r, p, layout) || tapsAlone(layout, r))
            guard mine || alongAlone(layout, r, p) != nil else { return }
            session = layout
            sessionTarget = target; owner = f.device; contactID = c.id; aspect = f.aspect; corner = nil
            start = p; last = p; startTime = f.time; lastFrame = f.time; slideResidual = 0; lastStep = -1
            generation &+= 1; free = true; phase = .candidate(.rail(r)); out.append(.freeBegan)
            return
        }
        guard f.device == owner else { if !f.contacts.isEmpty { abandon(.otherDevice, to: .idle, &out) }; return }
        if f.contacts.isEmpty {
            if case .sliding(let r) = phase { tapped = nil; out.append(.slideEnded(r, ticket(f.time))) }
            else if case .candidate(.rail(let r)) = phase { freeTap(r, f.time, &out) }
            phase = .idle; free = false; out.append(.freeEnded); return      // the generation stays, so the last steps still count
        }
        guard f.contacts.count == 1, f.contacts[0].id == contactID else { abandon(.secondFinger, to: .idle, &out); return }
        let p = f.contacts[0].position; lastFrame = f.time
        guard case .rail(let r)? = freeRegion else { return }
        let d = Vec2(p.x - start.x, (p.y - start.y) / aspect), along = r.isHorizontal ? abs(d.x) : abs(d.y), across = r.isHorizontal ? abs(d.y) : abs(d.x)
        if case .candidate = phase {
            last = p
            // An edge that only takes taps has nothing to wait for once the finger moves.
            if across > tuning.crossingTravel && across > along {
                // In a corner the direction decides which of the two edges is meant.
                if let h = alongAlone(session, r, start) { phase = .candidate(.rail(h)); freeFrame(f, before, &out); return }
                abandon(.acrossEdge, to: .idle, &out); return
            }
            if !slidesAlone(session, r) || !startsInArea(r, start, session) || !nearEdge(r, start), along > tuning.freeStill { abandon(.travelled, to: .idle, &out); return }
            if across > tuning.crossingTravel && across > along * 0.5 { abandon(.acrossEdge, to: .idle, &out); return }
            if f.time - startTime > tuning.freeDecide { abandon(.heldTooLong, to: .idle, &out); return }
            guard along >= tuning.freeTravel, session.railSpecs[r] != nil else { return }
            phase = .sliding(r); last = p; out.append(.slideBegan(r, ticket(f.time)))
            // What it took to be sure isn't counted, so the slide starts without a jump.
            return
        }
        if across > tuning.freeDrift { abandon(.acrossEdge, to: .idle, &out); return }
        move(to: p, f.time, &out)
    }
    private func nearEdge(_ r: RailID, _ p: Vec2) -> Bool {
        switch r {
        case .left: p.x <= tuning.freeSide
        case .right: 1 - p.x <= tuning.freeSide
        case .bottom: 1 - p.y <= tuning.freeBottom && awayFromCorner(p)
        case .top: p.y <= tuning.freeBottom && awayFromCorner(p)
        }
    }
    /// Where no side edge is in use, its corner stays ordinary trackpad, as palms rest there.
    private func awayFromCorner(_ p: Vec2) -> Bool { min(p.x, 1 - p.x) > tuning.cornerWidth || layout.railSpecs[p.x < 0.5 ? .left : .right] != nil }
    /// The edge that shares this corner, if it may work alone.
    private func alongAlone(_ l: ResolvedLayout, _ r: RailID, _ p: Vec2) -> RailID? { l.map.neighbor(of: r, at: p).flatMap { slidesAlone(l, $0) && nearEdge($0, p) ? $0 : nil } }
    private func slidesAlone(_ l: ResolvedLayout, _ r: RailID) -> Bool { freeEdges.contains(r) && l.railSpecs[r]?.kind.worksWithoutKey == true }
    private func tapsAlone(_ l: ResolvedLayout, _ r: RailID) -> Bool { freeTaps && l.railSpecs[r] != nil && l.layout[rail: r].doubleTapMutes }
    /// Stricter than with the key: shorter, stiller, sooner, and at the same place.
    private mutating func freeTap(_ r: RailID, _ time: Double, _ out: inout [EngineEffect]) {
        guard tapsAlone(session, r), time - startTime <= tuning.freeTap, distance(last, start) <= tuning.freeStill else { tapped = nil; return }
        guard let t = tapped, t.what == 31, startTime - t.time <= tuning.freeDouble, distance(start, tapPlace) <= tuning.sameSpot else { tapped = (31, time); tapPlace = start; clicked = false; return }
        // Tap to click would now make this a double click on whatever is under the pointer.
        tapped = nil; commitCounter &+= 1; swallowClickUntil = time + tuning.clickGrace; out.append(.edgeTap(r, ticket(time)))
    }
    private var freeRegion: Region? { switch phase { case .candidate(let r): r; case .sliding(let r): .rail(r); default: nil } }

    /// Up and right are positive. Normalized to the pad so one full rail is about one unit.
    private func travel(_ r: RailID, from a: Vec2, to b: Vec2) -> Double { r.isHorizontal ? b.x - a.x : a.y - b.y }

    private mutating func emitSteps(_ r: RailID, _ spec: ResolvedLayout.RailSpec, delta: Double, _ time: Double, _ out: inout [EngineEffect]) {
        var steps = Int((slideResidual / spec.stepTravel).rounded(.towardZero))
        if steps != 0 {
            if spec.minimumInterval > 0 {
                if lastStep >= 0 && time - lastStep < spec.minimumInterval {
                    // Too soon. Keep at most one step of travel so nothing piles up.
                    slideResidual = min(max(slideResidual, -spec.stepTravel), spec.stepTravel)
                    steps = 0
                } else {
                    steps = steps.signum(); slideResidual = 0
                }
            } else { slideResidual -= Double(steps) * spec.stepTravel }
        }
        if steps != 0 { lastStep = time }
        if steps != 0 || (spec.kind.isContinuous && delta != 0) {
            out.append(.slide(r, steps: steps, delta: delta / spec.stepTravel, ticket(time)))
        }
    }

    @discardableResult
    private mutating func appendStroke(_ p: Vec2) -> Bool {
        guard let l = stroke.last, distance(l, p) > 0.002, stroke.count < tuning.maximumStrokePoints else { return false }
        stroke.append(p); return true
    }

    private mutating func lift(_ time: Double, _ out: inout [EngineEffect]) {
        defer { corner = nil }
        switch phase {
        case .candidate(let region): phase = .armed; quickTap(region, time, &out)
        case .buttonPending(let i):
            if time - startTime <= tuning.tapMaximumDuration {
                commitCounter &+= 1
                swallowClickUntil = time + tuning.clickGrace   // tap to click sends its pair after the lift
                phase = .armed
                out.append(.button(i, ticket(time)))
            } else { abandon(.heldTooLong, to: .armed, &out) }
        case .tracking(let i):
            if rested(time) { abandon(.heldTooLong, to: .armed, &out); break }
            commitCounter &+= 1
            swallowClickUntil = time + tuning.clickGrace
            phase = .armed
            out.append(.button(i, ticket(time)))
        case .sliding(let r):
            phase = .armed
            out.append(.slideEnded(r, ticket(time)))
        case .drawing:
            commitCounter &+= 1
            phase = .armed
            out.append(.stroke(stroke, aspect: aspect, ticket(time)))
            stroke.removeAll(keepingCapacity: true)
        default: phase = .armed
        }
        out.append(.contactEnded)
    }

    // MARK: Pointer

    private mutating func pointer(_ kind: PointerKind, _ source: PointerSource, _ time: Double, _ out: inout [EngineEffect]) -> PointerDecision {
        guard enabled else { return .pass }
        expire(time, &out)
        // Without the key no click is ever held back. A press ends the slide and belongs to the app.
        // Only the click of a first tap may still arrive while the finger is down for the second. It goes to the app as well.
        if free, source == .trackpad, kind == .leftDown, tapped != nil, !clicked, case .candidate = phase { clicked = true; nativeButtonDown = true; return .pass }
        else if free, source != .external, kind == .leftDown || kind == .otherDown { abandon(.nativePress, to: .idle, &out) }
        guard source == .trackpad else {
            if source == .external {
                if kind == .leftDown { nativeButtonDown = true } else if kind == .leftUp { nativeButtonDown = false }
            }
            if source == .unknown && ownsContact { abandon(.ambiguousSource, to: .passthrough, &out) }
            return .pass
        }
        switch kind {
        case .moved: return .pass
        case .leftDragged: return ownsButtonDown ? .suppress : .pass
        case .leftDown:
            ownsButtonDown = false
            if swallowClickUntil >= 0 && !ownsContact && (chordHeld || fingersDown == 0) { swallowClickUntil = -1; ownsButtonDown = true; return .suppress }
            switch phase {
            case .buttonPending(let i), .tracking(let i):
                commitCounter &+= 1
                swallowClickUntil = -1
                ownsButtonDown = true
                out.append(.button(i, ticket(time)))
                phase = .passthrough            // this contact is spent
                return .suppress
            case .sliding, .drawing:
                ownsButtonDown = true
                return .suppress
            case .candidate: abandon(.nativePress, to: .passthrough, &out)
            default: break
            }
            nativeButtonDown = true
            return .pass
        case .leftUp:
            if ownsButtonDown { ownsButtonDown = false; return .suppress }
            nativeButtonDown = false
            return .pass
        case .otherDown:
            if ownsContact { abandon(.nativePress, to: .passthrough, &out) }
            return .pass
        case .otherUp: return .pass
        }
    }
}
