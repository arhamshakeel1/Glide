import GlideCore
import MacActions
import MacCapture
import MacInput
import PadCore
import SwiftUI

/// Which layout a page changes. It sits in the title row, so it is always in the same place.
struct LayoutChooser: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        HStack(spacing: 6) {
            Text(model.activeLayout.id == model.editingID ? "In use" : "Not in use now").font(.callout).foregroundStyle(.quiet).lineLimit(1)
            ValueMenu("Layout to change", value: model.editing.name) { Picker("Layout to change", selection: Binding(get: { model.editingID }, set: { model.editingID = $0; model.selection = nil })) { ForEach(model.library.layouts) { l in Text(l.name + (l.enabled ? "" : " (off)")).tag(l.id) } }.pickerStyle(.inline).labelsHidden() }
        }.help(when)
    }
    private var when: String {
        let l = model.editing
        if model.isEditingDefault { return "This layout is the fallback for every app without its own." }
        return l.appBundleID.map { "This layout is only for \(Apps.name($0))." } ?? "This layout isn’t tied to an app."
    }
}

// MARK: General

struct GeneralPane: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var prefs: Preferences
    var body: some View {
        Page {
            VStack(alignment: .leading, spacing: 10) { Text("Menu Bar").font(.system(size: 13, weight: .semibold)).padding(.leading, Space.inset); MenuBarSample() }
            Pair {
                Card {
                    SwitchLine("Use Glide", isOn: Binding(get: { prefs.enabled }, set: { model.setEnabled($0) }))
                    SwitchLine("Show in menu bar", isOn: $prefs.showStatusItem)
                    Line("Open at login") { Toggle("Open at login", isOn: Binding(get: { model.opensAtLogin }, set: { model.setOpensAtLogin($0) })).labelsHidden().toggleStyle(.switch).disabled(!model.canOpenAtLogin) }
                }
            } second: {
                Card {
                    StatusLine()
                    Line("Trackpad") { Text(model.devices.isEmpty ? "Not in use" : model.devices.map(\.name).joined(separator: ", ")).foregroundStyle(.quiet).lineLimit(1) }
                    MoreLine("Introduction") { NotificationCenter.default.post(name: .glideShowOnboarding, object: nil) }
                }
            }
            Card { Line("Appearance") { Picker("Appearance", selection: $prefs.theme) { ForEach(Theme.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented).labelsHidden().fixedSize() } }
            if !prefs.showStatusItem { Hint("Open Glide again from the Finder to get back to this window.").padding(.horizontal, Space.inset) }
            if !model.canOpenAtLogin || model.opensAtLogin && model.loginStatus != "On" { Hint(model.loginStatus).padding(.horizontal, Space.inset) }
        }
    }
}
/// State in one line, with the one thing that helps.
struct StatusLine: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let s = StatusText(model.captureState)
        Line("Status") {
            switch model.captureState {
            case .permissionNeeded: Button("Set Up…") { model.pane = .privacy }
            case .failed, .paused: Text(s.title).foregroundStyle(.quiet); Button("Resume") { model.setEnabled(true) }
            case .noTrackpad: Text(s.title).foregroundStyle(.quiet); Button("Check Again") { model.capture.handle(.devicesChanged) }
            default: HStack(spacing: 5) { Image(systemName: s.symbol).foregroundStyle(Color.green); Text(s.title).foregroundStyle(.quiet) }
            }
        }.help(s.detail ?? "")
    }
}
/// The menu bar with Glide's real symbol in its real state.
struct MenuBarSample: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var prefs: Preferences
    var body: some View {
        let s = StatusText(model.captureState)
        ZStack {
            Scene()
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Image(systemName: "apple.logo"); Text("Finder").fontWeight(.semibold); Spacer()
                    if prefs.showStatusItem { Image(nsImage: GlideIcon.status(model.captureState, muted: model.levels.muted == true)).opacity(model.captureState == .paused ? 0.5 : 1).transition(.opacity) }
                    Image(systemName: "wifi"); Image(systemName: "battery.75percent")
                }.font(.system(size: 12)).foregroundStyle(Color.white).padding(.horizontal, 14).frame(height: 28).background(Color.black.opacity(0.32))
                Spacer(minLength: 0)
            }
        }.frame(height: 98).clipShape(RoundedRectangle(cornerRadius: Space.radius, style: .continuous)).animation(.easeInOut(duration: Motion.select), value: prefs.showStatusItem).accessibilityElement(children: .ignore)
            .accessibilityLabel(prefs.showStatusItem ? "Glide’s symbol in the menu bar: \(s.title)\(model.levels.muted == true ? ", sound muted" : "")" : "Glide isn’t shown in the menu bar")
    }
}

// MARK: Activation

struct ActivationPane: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var prefs: Preferences
    @State var custom = false
    private var alone: Bool { !prefs.freeEdges.isEmpty }
    private var other: Bool { custom || !Trigger.usual.contains(prefs.trigger) }
    var body: some View {
        Page {
            VStack(alignment: .leading, spacing: 0) {
                Card("Glide Listens When You") {
                    HStack(spacing: Space.gap) {
                        ChoiceTile(title: "Slide an edge", detail: "Hold the key for the rest", chosen: alone, height: 100, plain: true, action: { model.setAlone(true) }) { _ in KeyPicture(caps: prefs.trigger.keycaps, alone: true) }
                        ChoiceTile(title: "Hold the key", detail: "Nothing happens without it", chosen: !alone, height: 100, plain: true, action: { model.setAlone(false) }) { _ in KeyPicture(caps: prefs.trigger.keycaps, alone: false) }
                    }.padding(Space.inset)
                    Line("Key") {
                        ValueMenu("Key", value: other ? prefs.trigger.isEmpty ? "Not set" : "Another combination" : prefs.trigger.keycaps.joined(separator: " ")) { Picker("Key", selection: Binding(get: { custom ? -1 : Trigger.usual.firstIndex(of: prefs.trigger) ?? -1 }, set: { i in custom = i < 0; if i >= 0 { model.setTrigger(Trigger.usual[i]) } })) {
                            ForEach(Trigger.usual.indices, id: \.self) { i in Text(Trigger.usual[i].keycaps.joined(separator: " ")).tag(i) }
                            Divider(); Text("Another combination…").tag(-1)
                        }.pickerStyle(.inline).labelsHidden() }
                    }
                    if other { TriggerRecorder().padding(Space.inset) }
                }
                if alone { Card("Edges That Work Alone") { FreeEdges() }.padding(.top, Space.section) }
            }
            if let w = prefs.trigger.warning { Hint(w).padding(.horizontal, Space.inset) }
        }
    }
}
extension Trigger {
    /// One key that is easy to hold with the other hand. Anything else is behind “Another combination”.
    static let usual = [Trigger(command: .left), Trigger(command: .right), Trigger(command: .either), Trigger(option: .left), Trigger(option: .right), Trigger(fn: true)]
}
extension AppModel {
    /// Turning it off remembers which edges were on. Which edges do something at all is never changed here.
    func setAlone(_ on: Bool) {
        guard on == prefs.freeEdges.isEmpty else { return }
        if on { setFreeEdges(restingEdges.isEmpty ? Preferences.usualEdges : restingEdges) }
        else { restingEdges = prefs.freeEdges; setFreeEdges([]) }
    }
}
/// A small pad: a key and a finger on an edge.
private struct KeyPicture: View {
    let caps: [String], alone: Bool
    var body: some View {
        HStack(spacing: 14) {
            Text(caps.last?.components(separatedBy: " ").last ?? "?").font(.system(size: 15, weight: .semibold)).foregroundStyle(alone ? Color.white.opacity(0.75) : Color.black.opacity(0.85)).frame(width: 34, height: 34)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(alone ? Color.black.opacity(0.30) : Color.white.opacity(0.92))).overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(alone ? 0.6 : 1), style: StrokeStyle(lineWidth: 1.2, dash: alone ? [3] : [])))
            ZStack(alignment: .trailing) {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.black.opacity(0.55)); RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.85), lineWidth: 1.3)
                Capsule().fill(Color.white.opacity(0.45)).frame(width: 7).padding(.vertical, 7).padding(.trailing, 5)
                Circle().fill(Color.white).frame(width: 13, height: 13).padding(.trailing, 2).offset(y: alone ? -8 : 12)
            }.frame(width: 78, height: 50)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Scene())
    }
}
// MARK: Edges and corners

struct EdgesPane: View {
    enum More: Hashable { case edge(RailID), corners, video }
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var prefs: Preferences
    @State var detail: More?
    private var title: String { switch detail { case .edge(let r): r.title; case .corners: "Corners"; case .video: "Video in Browsers"; case nil: "" } }
    var body: some View {
        Drill(open: detail != nil, title: title, back: { detail = nil }) { list } detail: {
            Page {
                switch detail {
                case .edge(.top): TopRowRows()
                case .edge(let r): RailInspector(rail: r)
                case .corners: Card(note: "Tap a corner twice while holding the key.") { ForEach(CornerID.allCases, id: \.self) { c in CornerRow(corner: c) } }
                case .video: BrowserVideoCard()
                case nil: EmptyView()
                }
            }
        }
    }
    private var list: some View {
        Page {
            PadView(layout: model.editing, selection: Binding(get: { nil }, set: { s in if case .rail(let r)? = s { detail = .edge(r) } else if case .button? = s { detail = .edge(.top) } else if s == .draw { model.pane = .shapes } }), labels: false, tint: Color.accentColor)
                .padFrame(250).padding(.vertical, 18).frame(maxWidth: .infinity).background(Scene().opacity(0.85)).clipShape(RoundedRectangle(cornerRadius: Space.radius, style: .continuous))
            VStack(spacing: Space.gap) {
                Pair { EdgeCard(rail: .left) { detail = .edge(.left) } } second: { EdgeCard(rail: .right) { detail = .edge(.right) } }
                Pair { EdgeCard(rail: .bottom) { detail = .edge(.bottom) } } second: { TopCard { detail = .edge(.top) } }
                Card {
                    MoreLine("Corners", value: cornersNow) { detail = .corners }
                    MoreLine("Video in browsers", value: prefs.browserVideo ? "On" : "Off") { detail = .video }
                    Line("Left and right") { Button("Swap") { model.edit("Swap Sliders") { l in let a = l.left; l.left = l.right; l.right = a } } }
                }
            }
        }
    }
    private var cornersNow: String { let n = CornerID.allCases.filter { model.editing.corners?[$0] != nil }.count; return n == 0 ? "None" : "\(n) set" }
}
/// One edge: on or off, what it does, how it feels. The same three rows for every edge, so neighbours line up.
struct EdgeCard: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var prefs: Preferences
    let rail: RailID, more: () -> Void
    var body: some View {
        let r = model.editing[rail: rail], whole = r.kind == .seek || (r.kind == .skipVideo || r.kind == .mediaStrip && !r.swipeTracks) && prefs.browserVideo && prefs.videoTime
        Card {
            SwitchLine(rail.title, symbol: r.kind?.symbol ?? "questionmark", isOn: Binding(get: { r.enabled }, set: { v in model.edit("Change Slider") { $0[rail: rail].enabled = v } }))
            Line("Controls") { SliderPicker(rail: rail) }.opacity(r.enabled ? 1 : 0.5)
            MoreLine("Options", value: r.enabled ? (whole ? "Whole video" : r.doubleTapMutes ? "Two taps mute" : Say.times(r.sensitivity)) : nil, action: more)
        }
    }
}
/// The top: its buttons, one slider, or nothing. Buttons always need the key.
struct TopCard: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var prefs: Preferences
    let more: () -> Void
    var body: some View {
        let l = model.editing, on = l.topSlides || l.topEnabled
        Card {
            SwitchLine("Top edge", symbol: l.topSlides ? l[rail: .top].kind?.symbol ?? "questionmark" : "rectangle.topthird.inset.filled", isOn: Binding(get: { on }, set: { v in model.edit("Change Top Edge") { l in l.topEnabled = v; if !v { l[rail: .top].enabled = false } } }))
            Line("Shows") { Text(l.topSlides ? l[rail: .top].kind?.title ?? "Unsupported" : "\(l.buttons.count) \(l.buttons.count == 1 ? "button" : "buttons") with \(prefs.trigger.keycaps.joined(separator: " "))").foregroundStyle(.quiet).lineLimit(1) }.opacity(on ? 1 : 0.5)
            MoreLine("Options", value: nil, action: more)
        }
    }
}
struct SliderPicker: View {
    @EnvironmentObject var model: AppModel
    let rail: RailID
    var body: some View {
        let r = model.editing[rail: rail]
        ValueMenu("What the \(rail.title.lowercased()) controls", value: r.kind?.title ?? "Unsupported") { Picker("What the \(rail.title.lowercased()) controls", selection: Binding(get: { r.slider }, set: { s in model.edit("Change Slider") { $0[rail: rail].slider = s; if s == SliderKind.customPair.rawValue { if $0[rail: rail].negative == nil { $0[rail: rail].negative = .init("previousTab") }; if $0[rail: rail].positive == nil { $0[rail: rail].positive = .init("nextTab") }; if $0[rail: rail].stepDistance == nil { $0[rail: rail].stepDistance = 0.2 } } } })) {
            if r.kind == nil { Text("Unsupported (\(r.slider))").tag(r.slider) }
            ForEach(SliderKind.allCases, id: \.self) { Label($0.title, systemImage: $0.symbol).tag($0.rawValue) }
        }.pickerStyle(.inline).labelsHidden() }
    }
}

// MARK: Top row

struct TopRowRows: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var prefs: Preferences
    /// The button being changed. The first one until another is chosen.
    @State var chosen: UUID?
    private enum Mode { case buttons, slider, off }
    private var mode: Mode { model.editing.topSlides ? .slider : model.editing.topEnabled ? .buttons : .off }
    /// Switching never throws anything away: the buttons and the slider both stay stored.
    private func set(_ m: Mode) { model.edit("Change Top Edge") { l in l[rail: .top].enabled = m == .slider; if m != .slider { l.topEnabled = m == .buttons } } }
    var body: some View {
        let b = model.editing.buttons, i = b.firstIndex { $0.id == chosen } ?? 0
        Group {
            Card {
                HStack(spacing: Space.gap) {
                    ChoiceTile(title: "Buttons", chosen: mode == .buttons, action: { set(.buttons) }) { over in HStack(spacing: 5) { ForEach(0..<4, id: \.self) { n in RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(over && n == 1 ? 0.95 : 0.55)).frame(height: 20) } }.padding(.horizontal, 14).frame(maxHeight: .infinity).background(Scene()) }
                    ChoiceTile(title: "One slider", chosen: mode == .slider, action: { set(.slider) }) { over in ZStack(alignment: .leading) { Capsule().fill(Color.white.opacity(0.35)); Capsule().fill(Color.white).frame(width: over ? 86 : 46) }.frame(height: 8).padding(.horizontal, 16).frame(maxHeight: .infinity).background(Scene()) }
                    ChoiceTile(title: "Off", chosen: mode == .off, action: { set(.off) }) { _ in Image(systemName: "circle.dotted").font(.system(size: 20)).foregroundStyle(Color.white.opacity(0.8)).frame(maxWidth: .infinity, maxHeight: .infinity).background(Scene().opacity(0.6)) }
                }.padding(Space.inset)
            }
            switch mode {
            case .slider: RailInspector(rail: .top).arrive(y: 8); Hint("Your \(b.count) buttons are kept. They come back when you choose Buttons.").padding(.horizontal, Space.inset).padding(.top, -14)
            case .buttons:
                Card("Buttons", note: "Hold \(prefs.trigger.spoken), slide along the row and lift to choose. Slide out of it to cancel.") {
                    HStack(spacing: 8) {
                        ForEach(Array(zip(b.indices, b)), id: \.1.id) { n, x in SlotTile(symbol: x.displaySymbol, title: x.displayTitle, chosen: n == i) { chosen = x.id } }
                        if b.count < 8 { Button { ButtonOps.add(model); chosen = model.editing.buttons.last?.id } label: { Image(systemName: "plus").frame(width: 34, height: 58).background(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.primary.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [3]))).contentShape(Rectangle()) }.buttonStyle(.plain).foregroundStyle(.quiet).accessibilityLabel("Add button").help("Add a button") }
                    }.padding(Space.inset)
                    if b.indices.contains(i) { ButtonRows(index: i) }
                }.arrive(y: 8)
                Card { SizeLine(title: "Height", size: \.top, range: PadGeometry.topRange) }
            case .off: Hint("The top edge works like an ordinary trackpad. Your buttons are kept.").padding(.horizontal, Space.inset)
            }
        }
    }
}
struct SlotTile: View {
    let symbol: String, title: String, chosen: Bool, action: () -> Void
    @State private var over = false
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        Button(action: action) {
            VStack(spacing: 5) { Image(systemName: symbol).font(.system(size: 16, weight: .medium)).frame(height: 20); Text(title).font(.system(size: 10)).lineLimit(1).foregroundStyle(.quiet) }.padding(.horizontal, 4).frame(maxWidth: .infinity).frame(height: 58)
                .background(shape.fill(chosen ? AnyShapeStyle(.tint.opacity(0.18)) : AnyShapeStyle(Color.primary.opacity(over ? 0.10 : 0.05)))).overlay(shape.strokeBorder(.tint, lineWidth: 2).opacity(chosen ? 1 : 0)).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { over = $0 }.help(title).accessibilityLabel(title).accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

// MARK: Feedback

struct FeedbackPane: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var prefs: Preferences
    var body: some View {
        Page {
            Card("Indicator") {
                SwitchLine("Show while sliding", isOn: $prefs.indicator)
                Reveal(open: prefs.indicator) { HStack(spacing: Space.gap) { ForEach(IndicatorPlace.allCases) { p in ChoiceTile(title: p.title, chosen: prefs.place == p, height: 84, action: { prefs.place = p; model.previewIndicator() }) { _ in PlacePicture(place: p) } } }.padding(Space.inset) }
            }
            Card("Haptic Feedback", note: prefs.haptics.effect) {
                HStack(spacing: 10) {
                    Picker("Haptic Feedback", selection: Binding(get: { prefs.haptics }, set: { model.setHaptics($0); model.sampleHaptics() })) { ForEach(HapticLevel.allCases, id: \.self) { Text($0.title).tag($0) } }.pickerStyle(.segmented).labelsHidden()
                    Button("Feel It") { model.sampleHaptics() }.disabled(prefs.haptics == .off).help("Keep a finger on the trackpad.")
                }.padding(Space.inset)
            }
        }
    }
}
private struct PlacePicture: View {
    let place: IndicatorPlace
    var body: some View {
        ZStack {
            Scene()
            VStack(spacing: 2) {
                if place == .bottom { Spacer(minLength: 0) }
                ZStack(alignment: .leading) { Capsule().fill(Color.white.opacity(0.3)); Capsule().fill(Color.white).frame(width: 18) }.frame(width: 30, height: 4).padding(.horizontal, 7).padding(.vertical, 5).background(Capsule().fill(Color.black.opacity(0.6)))
                if place == .top { Spacer(minLength: 0) }
            }.padding(.vertical, 7)
        }
    }
}

