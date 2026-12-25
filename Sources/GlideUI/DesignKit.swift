import AppKit
import GlideCore
import SwiftUI

/// Sizes every page shares, so that columns, cards and values line up from page to page.
enum Space {
    static let page: CGFloat = 20, gap: CGFloat = 16, section: CGFloat = 26, inset: CGFloat = 12, row: CGFloat = 40, radius: CGFloat = 11, header: CGFloat = 56, sidebar: CGFloat = 212
}
/// Motion explains what changed. It never delays a control, and Reduce Motion replaces it with a plain change.
enum Motion {
    static let hover = 0.14, select = 0.20, page = 0.24, arrive = 0.14
    /// For what comes in: readable almost at once, then it settles.
    static func enter(_ still: Bool) -> Animation? { still ? nil : .easeOut(duration: 0.22) }
    static func change(_ still: Bool, _ s: Double = select) -> Animation? { still ? nil : .easeInOut(duration: s) }
}
/// New content comes in by itself: what was there is gone at once, so two pages are never readable on top of each other.
struct Arrive: ViewModifier {
    var x: CGFloat = 0, y: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var here = false
    func body(content: Content) -> some View {
        content.opacity(here || still ? 1 : 0).offset(x: here || still ? 0 : x, y: here || still ? 0 : y).onAppear { if !here { withAnimation(Motion.enter(still)) { here = true } } }
    }
}
extension View { func arrive(x: CGFloat = 0, y: CGFloat = 0) -> some View { modifier(Arrive(x: x, y: y)) } }
/// Opens like a drawer. What is inside is cut off at the edge and pushes what follows, so nothing shows through anything.
struct Reveal<C: View>: View {
    let open: Bool
    @ViewBuilder var content: C
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var height: CGFloat?
    /// Set once it has closed, so switches don't turn gray on the way.
    @State private var shut = false
    var body: some View {
        content.fixedSize(horizontal: false, vertical: true)
            .background { GeometryReader { g in Color.clear.onAppear { height = g.size.height }.onChange(of: g.size.height) { _, h in height = h } } }
            .frame(height: open ? height : 0, alignment: .top).clipped().opacity(open ? 1 : 0).allowsHitTesting(open).accessibilityHidden(!open).disabled(shut && !open).animation(Motion.change(still, Motion.page), value: open)
            .onAppear { shut = !open }.onChange(of: open) { _, o in if o { shut = false } else { DispatchQueue.main.asyncAfter(deadline: .now() + Motion.page) { shut = true } } }
    }
}
/// The surfaces, from back to front. Far enough apart to be told from each other, and calm.
enum Surface {
    static func page(_ s: ColorScheme) -> Color { s == .dark ? Color(red: 0.110, green: 0.114, blue: 0.122) : Color(red: 0.965, green: 0.965, blue: 0.970) }
    static func card(_ s: ColorScheme) -> Color { s == .dark ? Color.white.opacity(0.075) : Color.white }
    static func line(_ s: ColorScheme, strong: Bool) -> Color { Color.primary.opacity(strong ? 0.5 : s == .dark ? 0.13 : 0.11) }
}
private struct NarrowKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues { /// Too little room for two cards side by side.
    var narrow: Bool { get { self[NarrowKey.self] } set { self[NarrowKey.self] = newValue } } }

/// The scrolling body of a settings page.
struct Page<C: View>: View {
    @ViewBuilder var content: C
    var body: some View {
        GeometryReader { g in
            ScrollView(showsIndicators: false) { VStack(alignment: .leading, spacing: Space.section) { content }.padding(.horizontal, Space.page).padding(.vertical, 22).frame(maxWidth: 760).frame(maxWidth: .infinity) }
                .environment(\.narrow, g.size.width < 500)
        }
    }
}
/// A soft filled group of rows under a short heading. Rows bring their own hairline, and the first one is cut off here.
struct Card<C: View>: View {
    var title: String?, note: String?
    @ViewBuilder var content: C
    @Environment(\.strongContrast) private var strong
    @Environment(\.colorScheme) private var scheme
    init(_ title: String? = nil, note: String? = nil, @ViewBuilder content: () -> C) { self.title = title; self.note = note; self.content = content() }
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Space.radius, style: .continuous)
        VStack(alignment: .leading, spacing: 10) {
            if let title { Text(title).font(.system(size: 13, weight: .semibold)).padding(.leading, Space.inset).accessibilityAddTraits(.isHeader) }
            VStack(spacing: 0) { content }.padding(.top, -1).clipShape(shape).background(shape.fill(Surface.card(scheme))).overlay(shape.strokeBorder(Color.primary.opacity(strong ? 0.6 : scheme == .dark ? 0 : 0.07)))
            if let note { Hint(note).padding(.horizontal, Space.inset) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
/// Name on the left, value or control on the right.
struct Line<T: View>: View {
    let title: String
    var detail: String?, symbol: String?, dim = false
    @ViewBuilder var trailing: T
    @Environment(\.strongContrast) private var strong
    @Environment(\.colorScheme) private var scheme
    init(_ title: String, detail: String? = nil, symbol: String? = nil, dim: Bool = false, @ViewBuilder trailing: () -> T) { self.title = title; self.detail = detail; self.symbol = symbol; self.dim = dim; self.trailing = trailing() }
    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(Surface.line(scheme, strong: strong)).frame(height: 1).padding(.horizontal, Space.inset)
            HStack(spacing: 10) {
                if let symbol { Image(systemName: symbol).font(.system(size: 13, weight: .medium)).frame(width: 28, height: 28).background(Circle().fill(Color.primary.opacity(0.10))).opacity(dim ? 0.45 : 1).accessibilityHidden(true) }
                VStack(alignment: .leading, spacing: 2) { Text(title).lineLimit(1); if let detail { Text(detail).font(.callout).foregroundStyle(.quiet).lineLimit(2) } }
                Spacer(minLength: 8); trailing
            }.padding(.horizontal, Space.inset).padding(.vertical, detail == nil ? 0 : 7).frame(minHeight: Space.row - 1)
        }
    }
}
/// A row that is one switch.
struct SwitchLine: View {
    let title: String; var detail: String?, symbol: String?
    @Binding var isOn: Bool
    init(_ title: String, detail: String? = nil, symbol: String? = nil, isOn: Binding<Bool>) { self.title = title; self.detail = detail; self.symbol = symbol; _isOn = isOn }
    var body: some View { Line(title, detail: detail, symbol: symbol, dim: symbol != nil && !isOn) { Toggle(title, isOn: $isOn).labelsHidden().toggleStyle(.switch) } }
}
/// A row that leads to more. Shows what is set now.
struct MoreLine: View {
    let title: String; var value: String?, symbol: String?
    let action: () -> Void
    @State private var over = false
    init(_ title: String, value: String? = nil, symbol: String? = nil, action: @escaping () -> Void) { self.title = title; self.value = value; self.symbol = symbol; self.action = action }
    var body: some View {
        Button(action: action) {
            Line(title, symbol: symbol) { HStack(spacing: 6) { if let value { Text(value).foregroundStyle(.quiet).lineLimit(1) }; Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.quiet).offset(x: over ? 2 : 0) } }
                .background(Color.primary.opacity(over ? 0.05 : 0)).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { v in withAnimation(.easeInOut(duration: Motion.hover)) { over = v } }.accessibilityLabel(title).accessibilityValue(value ?? "")
    }
}
/// A choice shown as its value and a small round mark, so a column of them reads like a list of values.
struct ValueMenu<C: View>: View {
    let name: String, value: String
    var symbol: String?
    @ViewBuilder var choices: C
    @Environment(\.isEnabled) private var enabled
    @State private var over = false
    init(_ name: String, value: String, symbol: String? = nil, @ViewBuilder choices: () -> C) { self.name = name; self.value = value; self.symbol = symbol; self.choices = choices() }
    var body: some View {
        Menu { choices } label: {
            HStack(spacing: 7) {
                if let symbol { Image(systemName: symbol).font(.system(size: 12, weight: .medium)) }
                Text(value).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .bold)).frame(width: 20, height: 20).background(Circle().fill(Color.primary.opacity(over ? 0.18 : 0.10)))
            }.opacity(enabled ? 1 : 0.45).contentShape(Rectangle())
        }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().onHover { over = $0 }.accessibilityLabel(name).accessibilityValue(value)
    }
}
/// Two cards of the same width with their tops aligned, or one under the other where there is no room.
struct Pair<A: View, B: View>: View {
    @ViewBuilder var first: A
    @ViewBuilder var second: B
    @Environment(\.narrow) private var narrow
    var body: some View {
        if narrow { VStack(spacing: Space.gap) { first; second } } else { HStack(alignment: .top, spacing: Space.gap) { first.frame(maxWidth: .infinity); second.frame(maxWidth: .infinity) } }
    }
}
/// Supporting text under a control.
struct Hint: View { let text: String; init(_ t: String) { text = t }; var body: some View { Text(text).font(.callout).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading) } }

/// A list with one detail in its place. The list is only hidden, so coming back finds it scrolled as it was. One of the two
/// is gone before the other comes in.
struct Drill<L: View, D: View>: View {
    let open: Bool, title: String, back: () -> Void
    @ViewBuilder var list: L
    @ViewBuilder var detail: D
    @Environment(\.accessibilityReduceMotion) private var still
    /// Moves the list back in after a detail closes. Not used the first time, when the page itself comes in.
    @State private var listHere = true
    var body: some View {
        ZStack(alignment: .top) {
            list.opacity(open || !listHere ? 0 : 1).offset(x: listHere || still ? 0 : -14).allowsHitTesting(!open).accessibilityHidden(open).disabled(open)
            if open {
                VStack(spacing: 0) {
                    HStack { Button(action: back) { Label("Back", systemImage: "chevron.left") }.keyboardShortcut("[", modifiers: .command); Spacer() }.overlay { Text(title).font(.system(size: 13, weight: .semibold)) }.padding(.horizontal, Space.page).padding(.top, 14)
                    detail
                }.arrive(x: 14).id(title).transition(.identity)
            }
        }.onChange(of: open) { _, o in if o { listHere = false } else { withAnimation(Motion.enter(still)) { listHere = true } } }
    }
}

/// One of a few pictures to choose from. The ring and the brighter name both say which one is chosen. Neither changes a size.
struct ChoiceTile<P: View>: View {
    let title: String, detail: String?, chosen: Bool, height: CGFloat, plain: Bool, action: () -> Void
    let picture: (Bool) -> P
    @Environment(\.strongContrast) private var strong
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var over = false
    /// `plain` changes at once, without any motion. `picture` is told while the pointer is over it, so it can show what it does.
    init(title: String, detail: String? = nil, chosen: Bool, height: CGFloat = 78, plain: Bool = false, action: @escaping () -> Void, @ViewBuilder picture: @escaping (Bool) -> P) { self.title = title; self.detail = detail; self.chosen = chosen; self.height = height; self.plain = plain; self.action = action; self.picture = picture }
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous), ring = RoundedRectangle(cornerRadius: 12, style: .continuous)
        Button(action: action) {
            VStack(spacing: 3) {
                picture(over).frame(maxWidth: .infinity).frame(height: height).background(shape.fill(Color.primary.opacity(0.08))).clipShape(shape).scaleEffect(over && !still && !plain ? 1.02 : 1).padding(4)
                    .overlay(ring.strokeBorder(strong ? AnyShapeStyle(Color.primary) : AnyShapeStyle(.tint), lineWidth: 2.5).opacity(chosen ? 1 : 0))
                Text(title).fontWeight(.medium).foregroundStyle(chosen ? AnyShapeStyle(.primary) : AnyShapeStyle(.quiet)).lineLimit(1).padding(.top, 3)
                if let detail { Text(detail).font(.callout).foregroundStyle(.quiet).lineLimit(1) }
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { v in withAnimation(Motion.change(still || plain, Motion.select)) { over = v } }.animation(Motion.change(still || plain), value: chosen).accessibilityLabel(title).accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// Quiet drawn background for samples. Original, and the same everywhere.
struct Scene: View {
    var body: some View {
        GeometryReader { g in
            ZStack {
                LinearGradient(colors: [Color(red: 0.36, green: 0.27, blue: 0.52), Color(red: 0.72, green: 0.42, blue: 0.46), Color(red: 0.92, green: 0.62, blue: 0.40)], startPoint: .top, endPoint: .bottom)
                hill(g.size, 0.66, 0.16).fill(Color(red: 0.44, green: 0.28, blue: 0.46)); hill(g.size, 0.80, -0.12).fill(Color(red: 0.25, green: 0.19, blue: 0.36))
            }
        }.accessibilityHidden(true)
    }
    private func hill(_ s: CGSize, _ y: CGFloat, _ bend: CGFloat) -> Path { Path { p in p.move(to: CGPoint(x: 0, y: s.height * y)); p.addCurve(to: CGPoint(x: s.width, y: s.height * (y - bend * 0.4)), control1: CGPoint(x: s.width * 0.3, y: s.height * (y - bend)), control2: CGPoint(x: s.width * 0.65, y: s.height * (y + bend))); p.addLine(to: CGPoint(x: s.width, y: s.height)); p.addLine(to: CGPoint(x: 0, y: s.height)); p.closeSubpath() } }
}
/// The system's own sidebar material, a little lighter than the page and showing what is behind the window.
struct SidebarMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView { let v = NSVisualEffectView(); v.material = .sidebar; v.blendingMode = .behindWindow; v.state = .followsWindowActiveState; return v }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}
/// Small colored symbol of a page. The name beside it carries the meaning.
struct PaneTile: View {
    let pane: Pane; var size: CGFloat = 23
    var body: some View { Image(systemName: pane.symbol).font(.system(size: size * 0.5, weight: .semibold)).foregroundStyle(Color.white).frame(width: size, height: size).background(RoundedRectangle(cornerRadius: size * 0.27, style: .continuous).fill(LinearGradient(colors: [pane.color.opacity(0.82), pane.color], startPoint: .top, endPoint: .bottom))).accessibilityHidden(true) }
}
