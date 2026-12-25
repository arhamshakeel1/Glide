import GlideCore
import AppKit
import PadCore
import SwiftUI

@MainActor final class HUDState: ObservableObject {
    @Published var feedback: Feedback = .none
    @Published var layout: PadLayout = .standard { didSet { if layout.buttons != oldValue.buttons { measure() } } }
    @Published var strong = false
    /// Fading out. Set only by the panel, just before it goes.
    @Published var leaving = false
    /// Just shown, and still growing to its full size. What it says is right from the first frame.
    @Published var arriving = false
    /// Caption lines for the whole layout, from its longest name, so the strip never changes height.
    @Published private(set) var lines = 1
    init() { measure() }
    private func measure() {
        // The caption is medium weight, a little wider than what is measured here.
        let f = NSFont.systemFont(ofSize: 13), n = IndicatorSizes.lines(widest: layout.buttons.map { Double(($0.displayTitle as NSString).size(withAttributes: [.font: f]).width) * 1.06 }.max() ?? 0)
        if n != lines { lines = n }
    }
    var base: CGSize { let b = IndicatorSizes.base(feedback, lines: lines); return CGSize(width: b.w, height: b.h) }
    /// The size of the content, the hosting view and the panel. Computed here and nowhere else.
    var size: CGSize { let b = IndicatorSizes.base(feedback, lines: lines); return CGSize(width: b.w, height: b.h) }
}

/// The top row: icons that never move, a plate that follows the finger behind them, the name underneath.
struct RowStripView: View {
    let layout: PadLayout, selected: Int?, x: Double?, done: Bool, lines: Int, tint: Color, strong: Bool
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        // The row is drawn by itself, so the finger's place on the pad is turned into its place along the row.
        let m = RegionMap(geometry: layout.geometry, topEnabled: true, weights: layout.buttons.map(\.weight), enabledRails: layout.enabledRails.subtracting([.top]), drawEnabled: false), s = RowStrip(slots: m.rowCells), x = x.map(m.alongRow)
        let i = selected.flatMap { s.cells.indices.contains($0) && layout.buttons.indices.contains($0) ? $0 : nil }, v = CGFloat(s.viewport), o = CGFloat(s.offset(selected: i, x: x))
        VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                if let i { plate(s.cells[i]) }
                ForEach(Array(zip(layout.buttons.indices, layout.buttons)), id: \.1.id) { n, b in
                    Image(systemName: b.displaySymbol).font(.system(size: 17, weight: .medium)).foregroundStyle(n == i ? AnyShapeStyle(.primary) : AnyShapeStyle(.quiet))
                        .frame(width: CGFloat(s.cells[n].w), height: CGFloat(RowStrip.track)).offset(x: CGFloat(s.cells[n].x))
                }
            }
            .frame(width: CGFloat(s.content), height: CGFloat(RowStrip.track), alignment: .topLeading).offset(x: -o)
            .frame(width: v, height: CGFloat(RowStrip.track), alignment: .topLeading).clipped()
            Text(i.map { layout.buttons[$0].displayTitle } ?? " ").font(.system(size: 13, weight: .medium)).foregroundStyle(.primary).lineLimit(lines).truncationMode(.tail).multilineTextAlignment(.center)
                .frame(width: v, height: CGFloat(RowStrip.captionLine) * CGFloat(lines)).padding(.top, 4)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(strong ? 0.45 : 0.14))
                if let x, i != nil { Capsule().fill(strong ? Color.primary : tint).frame(width: CGFloat(RowStrip.tick)).offset(x: CGFloat(s.tickX(x))) }
            }.frame(width: v, height: CGFloat(RowStrip.rail)).padding(.top, 5)
            Spacer(minLength: 0)
        }.padding(.top, CGFloat(RowStrip.inset))
    }
    /// An outline as well as a fill, so the choice shows without color. Choosing changes only the fill.
    private func plate(_ c: UnitRect) -> some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        return shape.fill(tint.opacity(done ? 0.5 : 0.22)).overlay(shape.strokeBorder(strong ? Color.primary : tint.opacity(0.75), lineWidth: strong ? 2 : 1))
            .frame(width: CGFloat(c.w) - 4, height: CGFloat(RowStrip.track)).offset(x: CGFloat(c.x) + 2)
            .animation(still ? nil : .easeInOut(duration: 0.09), value: c)
    }
}

extension IndicatorTone {
    /// Bright on dark glass, deeper on light, so the bar stands out on both.
    func color(_ s: ColorScheme, else tint: Color) -> Color {
        switch self {
        case .warm: s == .dark ? Color(red: 1, green: 0.70, blue: 0.27) : Color(red: 0.86, green: 0.45, blue: 0.02)
        case .cool: s == .dark ? Color(red: 0.36, green: 0.86, blue: 0.96) : Color(red: 0.02, green: 0.52, blue: 0.68)
        case .plain: tint
        }
    }
}

/// The capsule every slider shares: icon, bar, number, each in its own fixed place.
struct LevelCapsule: View {
    let symbol: String, fraction: Double?, text: String?, widest: String, note: String?, color: Color, strong: Bool
    private typealias C = IndicatorSizes.Capsule
    var body: some View {
        let column = text == nil ? 0 : C.column(widest), track = CGFloat(C.track(column))
        HStack(spacing: CGFloat(C.gap)) {
            Image(systemName: symbol).font(.system(size: 17, weight: .medium)).foregroundStyle(strong ? Color.primary : color).frame(width: CGFloat(C.icon), height: CGFloat(C.icon))
            if let note { Text(note).font(.system(size: 13, weight: .medium)).lineLimit(1).frame(width: track, alignment: .leading) }
            else {
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(strong ? 0.4 : 0.16))
                    // Never narrower than it is high, so a small level is still a round dot. Zero is empty.
                    if let fraction, LevelReadout.fill(fraction) > 0 { Capsule().fill(strong ? Color.primary : color).frame(width: max(CGFloat(C.bar), track * CGFloat(LevelReadout.fill(fraction)))) }
                }.frame(width: track, height: CGFloat(C.bar))
            }
            if let text { Text(text).font(.system(size: 15, weight: .semibold).monospacedDigit()).lineLimit(1).fixedSize().frame(width: CGFloat(column), alignment: .trailing) }
        }.padding(.leading, CGFloat(C.iconInset)).padding(.trailing, CGFloat(C.trailing)).frame(width: CGFloat(C.width), height: CGFloat(C.height), alignment: .leading)
    }
}

struct HUDView: View {
    @ObservedObject var state: HUDState
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var systemContrast
    private var contrast: ColorSchemeContrast { state.strong ? .increased : systemContrast }

    var body: some View { ZStack { faded }.accessibilityHidden(true) }
    private var faded: some View {
        content.frame(width: state.base.width, height: state.base.height)
            .opacity(state.leaving ? 0 : 1).animation(state.leaving ? .easeInOut(duration: HUDController.fadeTime) : nil, value: state.leaving)
            .scaleEffect(state.arriving ? 0.94 : 1).animation(state.arriving ? nil : .easeInOut(duration: Motion.arrive), value: state.arriving)
    }
    static func glyph(_ sym: String, _ up: Bool) -> String {
        switch SliderKind.allCases.first(where: { $0.symbol == sym }) {
        case .switchTabs, .switchApps, .switchDesktops, .seek: up ? "chevron.right" : "chevron.left"
        case .undoRedo: up ? "arrow.uturn.forward" : "arrow.uturn.backward"
        case .scroll: up ? "chevron.up" : "chevron.down"
        default: up ? "plus" : "minus"
        }
    }
    private var chrome: some ShapeStyle { opaque || contrast == .increased ? AnyShapeStyle(Color(nsColor: .windowBackgroundColor)) : AnyShapeStyle(.regularMaterial) }
    private func capsule<C: View>(_ w: CGFloat, _ h: CGFloat, @ViewBuilder _ c: () -> C) -> some View {
        c().frame(width: w, height: h).background(RoundedRectangle(cornerRadius: h / 2, style: .circular).fill(chrome)).overlay(RoundedRectangle(cornerRadius: h / 2, style: .circular).strokeBorder(Color.primary.opacity(contrast == .increased ? 0.7 : 0.16)))
    }
    private func color(_ symbol: String) -> Color { IndicatorTone(symbol: symbol).color(scheme, else: .accentColor) }
    private func level(_ symbol: String, _ fraction: Double?, _ text: String?, _ widest: String = "100%", note: String? = nil, tone: String? = nil) -> some View {
        capsule(CGFloat(IndicatorSizes.Capsule.width), CGFloat(IndicatorSizes.Capsule.height)) { LevelCapsule(symbol: symbol, fraction: fraction, text: text, widest: widest, note: note, color: color(tone ?? symbol), strong: contrast == .increased) }
    }
    private func box<C: View>(_ w: CGFloat, _ h: CGFloat, @ViewBuilder _ c: () -> C) -> some View {
        c().padding(.horizontal, 14).frame(width: w, height: h)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(chrome))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(contrast == .increased ? 0.7 : 0.14)))
    }
    @ViewBuilder private var content: some View {
        if case .notice(let s) = state.feedback {
            box(300, 56) { HStack(spacing: 10) { Image(systemName: "exclamationmark.circle").font(.title3); Text(s).font(.system(size: 12)).lineLimit(3).minimumScaleFactor(0.85); Spacer(minLength: 0) } }
        } else { compact }
    }
    private func row(_ symbol: String, _ text: String, _ end: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 17, weight: .medium)).foregroundStyle(color(symbol)).frame(width: 24)
            Text(text).font(.system(size: 13, weight: .medium)).lineLimit(1); Spacer(minLength: 4)
            Image(systemName: end).font(.system(size: 12, weight: .bold)).foregroundStyle(color(symbol)).frame(width: 18)
        }.padding(.leading, 16).padding(.trailing, 16)
    }
    @ViewBuilder private var compact: some View {
        switch state.feedback {
        case .none, .armed, .settled, .notice: Color.clear
        case .muted(let m):
            // Only the symbol, in the middle, in the color of text. The slash says it all.
            capsule(CGFloat(IndicatorSizes.Capsule.width), CGFloat(IndicatorSizes.Capsule.height)) {
                Image(systemName: m ? "speaker.slash.fill" : "speaker.wave.2.fill").font(.system(size: 20, weight: .medium)).foregroundStyle(Color.primary)
            }
        case .did(let sym, let t): capsule(CGFloat(IndicatorSizes.Capsule.width), CGFloat(IndicatorSizes.Capsule.height)) { row(sym, t, "checkmark") }
        case .level(let sym, _, let v, _): level(sym, v.isFinite ? v : nil, LevelReadout.text(v))
        case .time(let sym, let c): level("play.fill", c.position / c.duration, TimeText.clock(c.position), TimeText.widest(c.duration), tone: sym)
        case .skip(let n, let s): level(n < 0 ? "arrow.uturn.backward" : "arrow.uturn.forward", nil, TimeText.asked(n, step: s), TimeText.asked(-10, step: s), note: n == 0 ? "Back at the start" : "Skip requested", tone: SliderKind.skipVideo.symbol)
        case .direction(let sym, let t, let up, let d): capsule(CGFloat(IndicatorSizes.Capsule.width), CGFloat(IndicatorSizes.Capsule.height)) { row(sym, d ?? t, Self.glyph(sym, up)) }
        case .buttons(let i, let x, let done):
            let b = state.base
            RowStripView(layout: state.layout, selected: i, x: x, done: done, lines: state.lines, tint: Color.accentColor, strong: contrast == .increased).frame(width: b.width, height: b.height)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(chrome))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.primary.opacity(contrast == .increased ? 0.7 : 0.14)))
        case .stroke(let p, let label, let mark):
            box(200, 150) {
                VStack(spacing: 6) {
                    GeometryReader { g in
                        Path { path in for (n, v) in p.enumerated() { let q = CGPoint(x: v.x * g.size.width, y: v.y * g.size.height); if n == 0 { path.move(to: q) } else { path.addLine(to: q) } } }
                            .stroke(mark == .bad ? Color.secondary : Color.accentColor, style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
                    }
                    HStack(spacing: 4) {
                        if mark != .plain { Image(systemName: mark == .good ? "checkmark.circle.fill" : "xmark.circle") }
                        Text(label ?? " ").lineLimit(2).multilineTextAlignment(.center)
                    }.font(.system(size: 11, weight: .medium)).frame(minHeight: 14)
                }.padding(.vertical, 10)
            }
        }
    }
}

/// One reused panel that never takes focus or clicks. When to show and hide is decided by `IndicatorState`.
@MainActor final class HUDController {
    let state = HUDState()
    private var panel: NSPanel?, rules = IndicatorState(), fade = 0
    static let fadeTime = 0.1
    var isVisible: Bool { rules.visible }

    func show(_ f: Feedback, layout: PadLayout, prefs: Preferences) {
        let was = state.size, visible = rules.visible, d = rules.handle(f, prefs.indicator ? .compact : .hidden), token = rules.token
        switch d.step {
        case .hide: if visible { dismiss() }
        case .keep: break
        case .show:
            // Each assignment to a published value redraws, even when nothing changed.
            func set<T: Equatable>(_ k: ReferenceWritableKeyPath<HUDState, T>, _ v: T) { if state[keyPath: k] != v { state[keyPath: k] = v } }
            set(\.strong, NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast); set(\.layout, layout); set(\.feedback, f)
            let size = state.size, p = panel ?? makePanel()
            if !visible || was != size { p.setFrame(frame(size, prefs.place.place), display: false) }
            if state.leaving { state.leaving = false; fade += 1; p.hasShadow = true }
            if !visible {
                let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion; if !still { state.arriving = true }
                p.orderFrontRegardless(); if !still { DispatchQueue.main.async { [weak self] in self?.state.arriving = false } }
            }
        }
        if let after = d.after { DispatchQueue.main.asyncAfter(deadline: .now() + after) { [weak self] in if let self, self.rules.due(token) { self.dismiss() } } }
    }
    /// A sample on screen for the settings window. Real use that starts meanwhile is left alone.
    func sample(_ f: Feedback, layout: PadLayout, prefs: Preferences) {
        show(f, layout: layout, prefs: prefs); let token = rules.token
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in if let self, self.rules.due(token) { self.dismiss() } }
    }
    func hide() { if rules.handle(.none, .hidden).step == .hide { dismiss(fading: false) } }
    /// A short fade, or none with Reduce Motion. Anything shown meanwhile takes the panel back at once.
    private func dismiss(fading: Bool = true) {
        guard let p = panel, p.isVisible else { return }
        fade += 1; let mine = fade
        func end() { p.orderOut(nil); p.hasShadow = true; if state.leaving { state.leaving = false }; if state.feedback != .none { state.feedback = .none } }      // drops any stroke points
        guard fading, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { end(); return }
        p.hasShadow = false; state.leaving = true
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.fadeTime) { [weak self] in if let self, self.fade == mine { end() } }
    }
    private func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.level = .statusBar; p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true; p.ignoresMouseEvents = true
        p.hidesOnDeactivate = false; p.isReleasedWhenClosed = false; p.animationBehavior = .none
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.setAccessibilityElement(false)
        p.contentView = NSHostingView(rootView: HUDView(state: state)); panel = p; return p
    }
    private func frame(_ size: CGSize, _ place: IndicatorSizes.Place) -> CGRect {
        let mouse = NSEvent.mouseLocation, screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens.first
        guard let screen else { return CGRect(origin: .zero, size: size) }
        let v = screen.visibleFrame, o = IndicatorSizes.place(size.width, size.height, at: place, mouse: Vec2(mouse.x, mouse.y), visible: UnitRect(v.minX, v.minY, v.width, v.height), pixels: screen.backingScaleFactor)
        return CGRect(x: o.x, y: o.y, width: size.width, height: size.height)
    }
}
