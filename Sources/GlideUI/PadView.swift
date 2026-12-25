import GlideCore
import MacActions
import PadCore
import SwiftUI

public enum PadSelection: Hashable { case button(UUID), rail(RailID), draw }

extension View {
    /// Fixed size. In windows that fit their content an aspect ratio alone collapses to nothing.
    func padFrame(_ w: CGFloat) -> some View { frame(width: w, height: w / PadView.aspect) }
}

extension UnitRect { func rect(in s: CGSize) -> CGRect { CGRect(x: x * s.width, y: y * s.height, width: w * s.width, height: h * s.height) } }

/// Draws a layout from the same RegionMap the engine hit tests with.
struct PadView: View {
    static let aspect: CGFloat = 1.6
    let layout: PadLayout
    var selection: Binding<PadSelection?>?
    var active: Region?
    var stroke: [Vec2] = []
    var strokeMark: FeedbackMark = .plain
    var level: Double?
    var labels = true
    var hint = true
    var tint: Color = .accentColor
    @State private var hovered: PadSelection?
    @FocusState private var focused: PadSelection?
    @Environment(\.colorSchemeContrast) private var systemContrast
    @Environment(\.strongContrast) private var strong
    private var contrast: ColorSchemeContrast { strong ? .increased : systemContrast }
    @Environment(\.accessibilityDifferentiateWithoutColor) private var noColor

    var body: some View {
        GeometryReader { g in
            let s = g.size, map = layout.regionMap, r = min(s.width, s.height) * 0.07
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: r, style: .continuous).fill(Color(nsColor: .controlBackgroundColor))
                drawArea(map, s)
                ForEach(Array(layout.buttons.enumerated()), id: \.element.id) { i, b in
                    if map.slots.indices.contains(i) { slot(i, b, map.slots[i], s) }
                }
                ForEach(RailID.allCases, id: \.self) { id in rail(id, map, s) }
                separators(map, s)
                if stroke.count > 1 { inkPath(s).stroke(strokeMark == .bad ? Color.secondary : tint, style: StrokeStyle(lineWidth: max(2.5, s.width * 0.012), lineCap: .round, lineJoin: .round)).allowsHitTesting(false) }
            }
            .clipShape(RoundedRectangle(cornerRadius: r, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: r, style: .continuous).strokeBorder(Color.primary.opacity(contrast == .increased ? 0.8 : 0.32), lineWidth: 1))
        }
        .aspectRatio(Self.aspect, contentMode: .fit)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Trackpad, \(layout.name) layout")
    }

    private func inkPath(_ s: CGSize) -> Path { Path { p in for (i, v) in stroke.enumerated() { let q = CGPoint(x: v.x * s.width, y: v.y * s.height); if i == 0 { p.move(to: q) } else { p.addLine(to: q) } } } }

    @ViewBuilder private func separators(_ m: RegionMap, _ s: CGSize) -> some View {
        let c = Color.primary.opacity(contrast == .increased ? 0.6 : 0.22)
        Path { p in
            if !m.slots.isEmpty { p.move(to: CGPoint(x: m.topBand.x * s.width, y: m.slots[0].maxY * s.height)); p.addLine(to: CGPoint(x: m.topBand.maxX * s.width, y: m.slots[0].maxY * s.height)) }
            for x in m.slots.dropFirst() { p.move(to: CGPoint(x: x.x * s.width, y: 0)); p.addLine(to: CGPoint(x: x.x * s.width, y: x.maxY * s.height)) }
            for (id, r) in m.rails { let q = r.rect(in: s)
                switch id {
                case .left: p.move(to: CGPoint(x: q.maxX, y: q.minY)); p.addLine(to: CGPoint(x: q.maxX, y: q.maxY))
                case .right: p.move(to: CGPoint(x: q.minX, y: q.minY)); p.addLine(to: CGPoint(x: q.minX, y: q.maxY))
                case .top: p.move(to: CGPoint(x: q.minX, y: q.maxY)); p.addLine(to: CGPoint(x: q.maxX, y: q.maxY))
                case .bottom: p.move(to: CGPoint(x: q.minX, y: q.minY)); p.addLine(to: CGPoint(x: q.maxX, y: q.minY))
                } }
        }.stroke(c, lineWidth: 1).allowsHitTesting(false)
    }

    private func fill(_ sel: PadSelection, _ on: Bool) -> Color {
        if on { return tint.opacity(0.28) }
        if selection?.wrappedValue == sel { return tint.opacity(0.16) }
        if selection != nil, hovered == sel { return Color.primary.opacity(0.06) }
        return .clear
    }
    @ViewBuilder private func region<C: View>(_ sel: PadSelection, _ q: CGRect, on: Bool, label: String, value: String, help: String, @ViewBuilder _ content: () -> C) -> some View {
        let shape = Rectangle()
        let core = ZStack { shape.fill(fill(sel, on)); content() }
            .overlay { if selection?.wrappedValue == sel || focused == sel { shape.strokeBorder(tint, lineWidth: 2) } else if on && noColor { shape.strokeBorder(Color.primary, lineWidth: 2) } }
            .frame(width: q.width, height: q.height)
        if let selection {
            Button { selection.wrappedValue = sel } label: { core.contentShape(Rectangle()) }
                .buttonStyle(.plain).focused($focused, equals: sel).focusEffectDisabled()
                .onHover { hovered = $0 ? sel : (hovered == sel ? nil : hovered) }
                .help(help).accessibilityLabel(label).accessibilityValue(value)
                .accessibilityAddTraits(selection.wrappedValue == sel ? .isSelected : [])
                .offset(x: q.minX, y: q.minY)
        } else {
            core.accessibilityElement(children: .ignore).accessibilityLabel(label).accessibilityValue(value).offset(x: q.minX, y: q.minY)
        }
    }
    private func slot(_ i: Int, _ b: PadButton, _ u: UnitRect, _ s: CGSize) -> some View {
        let q = u.rect(in: s), size = min(q.height * 0.42, q.width * 0.45, 22)
        return region(.button(b.id), q, on: active == .slot(i), label: "Button \(i + 1), \(b.displayTitle)", value: "\(Int((u.w * 100).rounded())) percent of the width", help: b.displayTitle) {
            VStack(spacing: 2) {
                Image(systemName: b.displaySymbol).font(.system(size: size, weight: .medium)).foregroundStyle(active == .slot(i) ? AnyShapeStyle(tint) : AnyShapeStyle(.primary))
                if labels && q.height > 44 { Text(b.displayTitle).font(.system(size: 10)).lineLimit(1).truncationMode(.tail).foregroundStyle(.quiet).padding(.horizontal, 3) }
            }
        }
    }
    @ViewBuilder private func rail(_ id: RailID, _ m: RegionMap, _ s: CGSize) -> some View {
        if let u = m.rails[id] {
            let r = layout[rail: id], q = u.rect(in: s), k = r.kind, on = active == .rail(id), size = min(min(q.width, q.height) * 0.5, 18)
            region(.rail(id), q, on: on, label: "\(id.rawValue.capitalized) slider, \(k?.title ?? "unsupported")", value: r.inverted ? "Inverted" : "", help: k?.title ?? "Unsupported slider") {
                ZStack {
                    if on, let level {
                        if id.isHorizontal { HStack(spacing: 0) { Rectangle().fill(tint.opacity(0.45)).frame(width: q.width * level); Spacer(minLength: 0) } }
                        else { VStack(spacing: 0) { Spacer(minLength: 0); Rectangle().fill(tint.opacity(0.45)).frame(height: q.height * level) } }
                    }
                    if id.isHorizontal, k == .skipVideo {
                        // Which way is which, at the ends the finger moves toward.
                        HStack { Image(systemName: r.inverted ? "forward.fill" : "backward.fill"); Spacer(); Image(systemName: r.inverted ? "backward.fill" : "forward.fill") }.font(.system(size: size, weight: .medium)).padding(.horizontal, 12)
                    }
                    else if id.isHorizontal, k == .mediaStrip {
                        HStack { ForEach(r.inverted ? ["forward.fill", "playpause.fill", "backward.fill"] : ["backward.fill", "playpause.fill", "forward.fill"], id: \.self) { Image(systemName: $0).frame(maxWidth: .infinity) } }.font(.system(size: size, weight: .medium))
                    }
                    else if id.isHorizontal { HStack { Image(systemName: "chevron.compact.left"); Spacer(); Image(systemName: k?.symbol ?? "questionmark").font(.system(size: size, weight: .medium)); Spacer(); Image(systemName: "chevron.compact.right") }.padding(.horizontal, 8) }
                    else { VStack { Image(systemName: "chevron.compact.up"); Spacer(); Image(systemName: k?.symbol ?? "questionmark").font(.system(size: size, weight: .medium)); Spacer(); Image(systemName: "chevron.compact.down") }.padding(.vertical, 6) }
                }.foregroundStyle(on ? AnyShapeStyle(tint) : AnyShapeStyle(.quiet)).font(.system(size: 9))
            }
        }
    }
    @ViewBuilder private func drawArea(_ m: RegionMap, _ s: CGSize) -> some View {
        let q = m.middle.rect(in: s), shapes = layout.shapes.filter(\.enabled), live = m.draw != nil
        region(.draw, q, on: active == .draw && stroke.isEmpty, label: "Drawing area", value: live ? "\(shapes.count) shapes" : "Off", help: "Drawing area") {
            if hint && stroke.isEmpty {
                if live, let f = shapes.first?.samples.first {
                    StrokeGlyph(points: f).stroke(Color.secondary.opacity(0.35), style: StrokeStyle(lineWidth: max(1.5, s.width * 0.008), lineCap: .round, lineJoin: .round, dash: [1, max(4, s.width * 0.016)]))
                        .frame(width: q.height * 0.42, height: q.height * 0.42)
                } else if labels { Text(layout.drawEnabled ? "No shapes" : "Drawing off").font(.caption).foregroundStyle(.tertiary) }
            }
        }
    }
}

/// A normalized exemplar fitted into its frame.
struct StrokeGlyph: Shape {
    let points: [Vec2]
    func path(in r: CGRect) -> Path {
        Path { p in
            guard points.count > 1 else { return }
            let x0 = points.map(\.x).min()!, x1 = points.map(\.x).max()!, y0 = points.map(\.y).min()!, y1 = points.map(\.y).max()!
            let k = min(r.width, r.height) / max(x1 - x0, y1 - y0, 1e-6)
            for (i, v) in points.enumerated() {
                let q = CGPoint(x: r.midX + (v.x - (x0 + x1) / 2) * k, y: r.midY + (v.y - (y0 + y1) / 2) * k)
                if i == 0 { p.move(to: q) } else { p.addLine(to: q) }
            }
        }
    }
}

struct ShapeThumb: View {
    let samples: [[Vec2]]; var size: CGFloat = 30
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.05))
            if let s = samples.first {
                StrokeGlyph(points: s).stroke(Color.primary, style: StrokeStyle(lineWidth: size / 15, lineCap: .round, lineJoin: .round)).padding(size * 0.24)
                // The start dot shows direction, which matters for swipes.
                GeometryReader { g in if let p = start(s, in: g.size) { Circle().fill(Color.accentColor).frame(width: size / 6, height: size / 6).position(p) } }
            }
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
    private func start(_ s: [Vec2], in z: CGSize) -> CGPoint? {
        var first: CGPoint?
        StrokeGlyph(points: s).path(in: CGRect(origin: .zero, size: z).insetBy(dx: size * 0.24, dy: size * 0.24)).forEach { if case .move(let p) = $0 { first = p } }
        return first
    }
}

struct Keycaps: View {
    let caps: [String]
    var body: some View {
        HStack(spacing: 4) {
            ForEach(caps, id: \.self) { c in
                Text(c).font(.system(size: 11, weight: .medium)).padding(.horizontal, 6).padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.07)))
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.primary.opacity(0.2)))
            }
            if caps.isEmpty { Text("Not set").foregroundStyle(.quiet) }
        }.fixedSize().accessibilityElement(children: .combine)
    }
}
