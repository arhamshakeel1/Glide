import GlideCore
import MacActions
import PadCore
import SwiftUI

/// What the menu bar shows: whether Glide listens, what the pad does now, and one thing to adjust when you ask for it.
/// Everything else is one click away in Settings.
struct StatusSurface: View {
    @ObservedObject var model: AppModel
    @ObservedObject var prefs: Preferences
    var open: (Pane) -> Void, dismiss: () -> Void
    @Environment(\.accessibilityReduceMotion) private var still
    @State var part: PanelPart = .rail(.right)
    @Environment(\.colorScheme) private var scheme
    @State private var shown = false
    private var layout: PadLayout { model.panelLayout.flatMap(model.layout) ?? model.activeLayout }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            headline
            // The pad as glass over the same evening the app uses everywhere.
            PanelPad(layout: layout, part: $part, levels: model.levels, caps: prefs.trigger.keycaps, unmute: model.unmute).environment(\.colorScheme, .dark).padding(12).background(Scene())
                .saturation(model.captureState == .ready ? 1 : 0.25).opacity(model.captureState == .ready ? 1 : 0.8).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            // The same height for every part, so nothing below ever moves. Only what is inside changes.
            Card { PanelAdjust(layout: layout, part: part) { model.editingID = layout.id; model.selection = nil; open(.edges) }.arrive(y: 4).id(part) }
            footer
        }.padding(16).frame(width: 316).background(Surface.page(scheme).padding(-60))       // reaches into the arrow of the panel
        .opacity(shown || still ? 1 : 0).scaleEffect(shown || still ? 1 : 0.98)
        .animation(Motion.change(still), value: model.captureState).animation(Motion.change(still), value: model.levels)
        .environmentObject(model).environmentObject(prefs).onExitCommand(perform: dismiss)
        .onAppear { model.panelLayout = model.activeLayout.id; if layout.topSlides, part == .top { part = .rail(.top) }; model.watchLevels(true); withAnimation(Motion.change(still, Motion.arrive)) { shown = true } }
        .onDisappear { model.watchLevels(false) }
    }

    /// Who this is, whether it listens and how to start, and the one button that changes that.
    private var headline: some View {
        let s = StatusText(model.captureState), ready = model.captureState == .ready
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 11) {
                Image(nsImage: GlideIcon.app).resizable().frame(width: 40, height: 40).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 7) {
                        Text("Glide").font(.system(size: 17, weight: .semibold))
                        HStack(spacing: 4) { Circle().fill(ready ? Color.green : model.captureState == .paused ? Color.orange : Color.red).frame(width: 7, height: 7); Text(ready ? "On" : model.captureState == .permissionNeeded ? "Needs setup" : s.title).font(.system(size: 11, weight: .semibold)).lineLimit(1) }.padding(.horizontal, 7).padding(.vertical, 3).background(Capsule().fill(Color.primary.opacity(0.10)))
                    }
                    if ready { HStack(spacing: 4) { Text(prefs.freeEdges.isEmpty ? "Hold" : "Slide, or hold"); Text(prefs.trigger.keycaps.joined(separator: " ")).fontWeight(.semibold).foregroundStyle(.primary) }.foregroundStyle(.quiet).font(.callout).lineLimit(1).accessibilityElement(children: .combine) }
                    else if model.captureState == .paused { Text("Your trackpad works as usual").font(.callout).foregroundStyle(.quiet).lineLimit(1) }
                }
                Spacer(minLength: 4)
                Button { model.setEnabled(model.isPaused) } label: { Image(systemName: model.isPaused ? "play.fill" : "pause.fill").font(.system(size: 13, weight: .semibold)) }
                    .buttonStyle(HoverStyle(round: true, strong: model.isPaused)).accessibilityLabel(model.isPaused ? "Resume" : "Pause").help(model.isPaused ? "Resume" : "Pause")
            }
            if s.isProblem, let d = s.detail { note(d, "exclamationmark.triangle") } else if let p = model.lastProblem { note(p, "exclamationmark.circle") }
        }
    }
    private func note(_ t: String, _ symbol: String) -> some View {
        Button { open(.privacy) } label: { HStack(alignment: .top, spacing: 6) { Image(systemName: symbol); Text(t).multilineTextAlignment(.leading).lineLimit(5).fixedSize(horizontal: false, vertical: true) }.font(.callout).foregroundStyle(.quiet).contentShape(Rectangle()) }.buttonStyle(.plain)
    }
    private func choose(_ id: UUID?) { model.setOverride(id); model.panelLayout = model.activeLayout.id }
    private var footer: some View {
        HStack(spacing: 8) {
            Button { open(model.pane) } label: { Label("Settings", systemImage: "gearshape") }.buttonStyle(HoverStyle(wide: true))
            Menu {
                Menu("Haptic Feedback") { ForEach(HapticLevel.allCases, id: \.self) { l in Toggle(l.title, isOn: Binding(get: { prefs.haptics == l }, set: { _ in model.setHaptics(l) })) } }
                Menu("Layout") { Toggle("Automatic", isOn: Binding(get: { model.overrideID == nil }, set: { _ in choose(nil) })); Divider(); ForEach(model.library.layouts) { l in Toggle(l.name, isOn: Binding(get: { model.overrideID == l.id }, set: { choose($0 ? l.id : nil) })) } }
                Button("Edit This Layout…") { model.editingID = layout.id; model.selection = nil; open(.layouts) }
                Divider()
                Button("Help") { dismiss(); NotificationCenter.default.post(name: .glideShowHelp, object: nil) }
                Divider()
                Button("Quit Glide") { NSApp.terminate(nil) }
            } label: { Image(systemName: "ellipsis").frame(width: 16) }.menuStyle(.button).buttonStyle(HoverStyle()).menuIndicator(.hidden).fixedSize().accessibilityLabel("More")
        }
    }
}

/// Buttons of the panel. They light up and lift a little under the pointer, and give way when pressed.
struct HoverStyle: ButtonStyle {
    var round = false, wide = false, strong = false
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, style: self) }
    private struct Face: View {
        let configuration: Configuration, style: HoverStyle
        @State private var over = false
        @Environment(\.accessibilityReduceMotion) private var still
        var body: some View {
            let shape = RoundedRectangle(cornerRadius: style.round ? 18 : 9, style: style.round ? .circular : .continuous), fill = style.strong ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.primary.opacity(configuration.isPressed ? 0.28 : over ? 0.21 : 0.12))
            configuration.label.fontWeight(.medium).foregroundStyle(style.strong ? AnyShapeStyle(Color.white) : AnyShapeStyle(.primary)).padding(.horizontal, style.round ? 0 : 11)
                .frame(minWidth: style.round ? 36 : nil, maxWidth: style.wide ? .infinity : nil, minHeight: style.round ? 36 : 34).background(shape.fill(fill)).contentShape(shape)
                .scaleEffect(still ? 1 : configuration.isPressed ? 0.97 : over ? (style.round ? 1.08 : 1.02) : 1).onHover { v in withAnimation(Motion.change(still, Motion.hover)) { over = v } }.animation(Motion.change(still, 0.08), value: configuration.isPressed)
        }
    }
}

/// A part of the pad the panel can adjust.
enum PanelPart: Hashable { case top, rail(RailID); }
extension RailID {
    var title: String { "\(rawValue.capitalized) edge" }
    var size: WritableKeyPath<PadGeometry, Double> { switch self { case .left, .right: \.side; case .bottom: \.bottom; case .top: \.top } }
    var range: ClosedRange<Double> { switch self { case .left, .right: PadGeometry.sideRange; case .bottom: PadGeometry.bottomRange; case .top: PadGeometry.topRange } }
    var sizeName: String { self == .left || self == .right ? "Width, both sides" : "Height" }
}

/// The pad as it is now: the sides run from bottom to top, the rest lies between them.
struct PanelPad: View {
    let layout: PadLayout
    @Binding var part: PanelPart
    let levels: Levels, caps: [String], unmute: () -> Void
    @Environment(\.strongContrast) private var strong
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        HStack(spacing: 5) {
            rail(.left).frame(width: 42)
            VStack(spacing: 5) {
                if layout.topSlides { rail(.top).frame(height: 32) }
                else { tile(.top, on: layout.topEnabled, level: nil, tone: .accentColor, along: false, label: layout.topEnabled ? "Top row, with \(caps.joined(separator: " ")): \(layout.buttons.map(\.displayTitle).joined(separator: ", "))" : "Top row, off", value: "") { topRow }.frame(height: 32) }
                middle
                rail(.bottom).frame(height: 32)
            }
            rail(.right).frame(width: 42)
        }.frame(height: 172).accessibilityElement(children: .contain).accessibilityLabel("Trackpad. Choose a part to adjust it")
    }
    /// The same shares of the width the pad itself uses.
    private var topRow: some View {
        GeometryReader { g in
            let f = RegionMap.fractions(layout.buttons.map(\.weight))
            HStack(spacing: 0) { ForEach(Array(zip(layout.buttons.indices, layout.buttons)), id: \.1.id) { i, b in Image(systemName: b.displaySymbol).font(.system(size: 12, weight: .medium)).frame(width: g.size.width * CGFloat(f[i]), height: g.size.height) } }
        }.opacity(layout.topEnabled ? 0.85 : 0.4)
    }
    private var middle: some View { HStack(spacing: 0) { big(.left); Spacer(minLength: 0); big(.right) }.padding(.horizontal, 8).frame(maxWidth: .infinity, maxHeight: .infinity).background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.black.opacity(0.38))) }
    @ViewBuilder private func big(_ r: RailID) -> some View {
        let x = layout[rail: r]
        if x.enabled, let k = x.kind, k.isGraded {
            let muted = k == .volume && levels.muted == true, v = levels.value(k)
            VStack(spacing: 4) {
                Image(systemName: muted ? "speaker.slash.fill" : k.symbol).font(.system(size: 13, weight: .medium)).foregroundStyle(muted ? AnyShapeStyle(Color.white) : AnyShapeStyle(color(k))).frame(height: 16)
                Text(muted ? "Muted" : v.map(LevelReadout.text) ?? "–").font(.system(size: 15, weight: .semibold).monospacedDigit()).contentTransition(.numericText()).lineLimit(1).fixedSize()
            }.frame(width: 62, height: 48).background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(muted ? 0.16 : 0))).contentShape(Rectangle()).onTapGesture { if muted { unmute() } }
                .accessibilityElement(children: .combine).accessibilityLabel(k.title).accessibilityHint(muted ? "Turns the sound back on" : "").accessibilityAddTraits(muted ? .isButton : []).help(muted ? "Click for sound" : k.title)
        } else { Image(systemName: x.enabled ? x.kind?.symbol ?? "questionmark" : "circle.dotted").font(.system(size: 17, weight: .medium)).foregroundStyle(.quiet).frame(width: 62) }
    }
    private func color(_ k: SliderKind) -> Color { IndicatorTone(symbol: k.symbol).color(scheme, else: .accentColor) }
    private func rail(_ r: RailID) -> some View {
        let x = layout[rail: r], k = x.enabled ? x.kind : nil, name = !x.enabled ? "Off" : x.kind?.title ?? "Unsupported", v = k == .volume && levels.muted == true ? 0 : levels.value(k)
        return tile(.rail(r), on: k != nil, level: v, tone: k.map(color) ?? .accentColor, along: r.isHorizontal, label: "\(r.title), \(name)", value: v.map(LevelReadout.text) ?? "") {
            if r.isHorizontal {
                HStack(spacing: 6) {
                    if k?.spans == true { Image(systemName: x.inverted ? "forward.fill" : "backward.fill"); Spacer(minLength: 0); Image(systemName: k == .mediaStrip ? "playpause.fill" : "play.fill"); Spacer(minLength: 0); Image(systemName: x.inverted ? "backward.fill" : "forward.fill") }
                    else { Image(systemName: k?.symbol ?? "circle.dotted"); Text(name).lineLimit(1) }
                }.font(.system(size: 11, weight: .medium)).padding(.horizontal, 14)
            } else if v == nil { Image(systemName: k?.symbol ?? "circle.dotted").font(.system(size: 14, weight: .medium)) }
        }
    }
    private func tile<L: View>(_ p: PanelPart, on: Bool, level: Double?, tone: Color, along: Bool, label: String, value: String, @ViewBuilder _ content: @escaping () -> L) -> some View {
        PanelTile(chosen: part == p, on: on, strong: strong, level: level, tone: tone, along: along, action: { part = p }, label: content).accessibilityLabel(label).accessibilityValue(value).accessibilityAddTraits(part == p ? .isSelected : []).help(label)
    }
}
private struct PanelTile<L: View>: View {
    let chosen: Bool, on: Bool, strong: Bool, level: Double?, tone: Color, along: Bool, action: () -> Void
    @ViewBuilder let label: L
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var over = false
    @FocusState private var focused: Bool
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        Button(action: action) {
            ZStack {
                shape.fill(Color.black.opacity(over ? 0.34 : 0.50)); shape.strokeBorder(Color.white.opacity(over ? 0.45 : 0.20), lineWidth: 1)
                GeometryReader { g in if let level { let v = CGFloat(LevelReadout.fill(level)); Rectangle().fill(LinearGradient(colors: [tone, tone.opacity(over || strong ? 0.95 : 0.78)], startPoint: .top, endPoint: .bottom)).frame(width: along ? g.size.width * v : g.size.width, height: along ? g.size.height : g.size.height * v).offset(y: along ? 0 : g.size.height * (1 - v)) } }.clipShape(shape)
                label.foregroundStyle(on ? AnyShapeStyle(.primary) : AnyShapeStyle(.quiet))
                shape.strokeBorder(strong ? Color.primary : Color.accentColor, lineWidth: 2.5).opacity(chosen || focused ? 1 : 0)
                if !on || strong { shape.strokeBorder(Color.primary.opacity(strong ? 0.6 : 0.2), style: StrokeStyle(lineWidth: 1, dash: on ? [] : [3])) }
            }.contentShape(Rectangle()).scaleEffect(over && !still ? 1.03 : 1)
        }.buttonStyle(.plain).focusable().focused($focused).focusEffectDisabled().onHover { v in withAnimation(Motion.change(still, Motion.hover)) { over = v } }.animation(Motion.change(still), value: chosen)
    }
}

/// Sensitivity and width of the chosen part, and the way to the rest. Three rows, whatever is chosen.
struct PanelAdjust: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var prefs: Preferences
    let layout: PadLayout, part: PanelPart, more: () -> Void
    var body: some View {
        VStack(spacing: 0) {
            switch part {
            case .top:
                MoreLine("Top row", value: "\(layout.buttons.count) \(layout.buttons.count == 1 ? "button" : "buttons")", symbol: "rectangle.topthird.inset.filled", action: more)
                Line("Needs") { Text("Holding \(prefs.trigger.keycaps.joined(separator: " "))").foregroundStyle(.quiet) }
                slider("Height", layout.geometry.top, PadGeometry.topRange, Say.percent, layout.topEnabled) { v in model.edit(layout.id, "Resize") { $0.geometry.top = v } }
            case .rail(let r):
                let x = layout[rail: r]
                MoreLine(r.title, value: x.enabled ? x.kind?.title ?? "Unsupported" : "Off", symbol: x.kind?.symbol ?? "questionmark", action: more)
                slider("Sensitivity", log2(x.sensitivity), -2...2, { Say.times(pow(2, $0)) }, x.enabled, mark: 0) { v in model.edit(layout.id, "Change Sensitivity") { $0[rail: r].sensitivity = (pow(2, v) * 20).rounded() / 20 } }
                slider(r.isHorizontal ? "Edge height" : "Edge width", layout.geometry[keyPath: r.size], r.range, Say.percent, x.enabled) { v in model.edit(layout.id, "Resize") { $0.geometry[keyPath: r.size] = v } }
            }
        }
    }
    private func slider(_ n: String, _ v: Double, _ range: ClosedRange<Double>, _ text: @escaping (Double) -> String, _ on: Bool, mark: Double? = nil, _ commit: @escaping (Double) -> Void) -> some View { RowLine { ValueSlider(name: n, value: v, range: range, text: text, enabled: on, mark: mark, commit: commit) } }
}
/// A row of a card that is one control from edge to edge.
struct RowLine<C: View>: View {
    @ViewBuilder var content: C
    @Environment(\.strongContrast) private var strong
    @Environment(\.colorScheme) private var scheme
    var body: some View { VStack(spacing: 0) { Rectangle().fill(Surface.line(scheme, strong: strong)).frame(height: 1); content.frame(minHeight: Space.row - 1) }.padding(.horizontal, Space.inset) }
}
enum Say {
    static func percent(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }
    static func times(_ v: Double) -> String { let n = Int((v * 20).rounded()) * 5, part = n % 100; return part == 0 ? "\(n / 100)×" : "\(n / 100).\(part < 10 ? "0" : "")\(part)×" }
}

/// A slider with its value beside it. A drag is one undo step, and what it shows is always what is saved.
struct ValueSlider: View {
    let name: String, value: Double, range: ClosedRange<Double>, text: (Double) -> String
    var enabled = true, mark: Double?
    let commit: (Double) -> Void
    @State private var draft: Double?
    @State private var dragging = false
    var body: some View {
        HStack(spacing: 8) {
            Text(name).lineLimit(1).frame(width: 76, alignment: .leading)
            Slider(value: Binding(get: { draft ?? value }, set: { v in
                // Settle on the middle mark when close to it.
                let n = mark.map { abs(v - $0) < 0.06 ? $0 : v } ?? v
                if dragging { draft = n } else { commit(n) }
            }), in: range, onEditingChanged: { on in dragging = on; if !on, let d = draft { commit(d); draft = nil } }) { Text(name) }.labelsHidden().controlSize(.small).accessibilityValue("\(text(draft ?? value))")
            Text(text(draft ?? value)).monospacedDigit().foregroundStyle(.quiet).lineLimit(1).frame(width: 40, alignment: .trailing)
        }.font(.callout).disabled(!enabled)
    }
}
