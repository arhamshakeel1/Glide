import Foundation

/// Parameters are optional and only the ones an action declares are meaningful.
public struct ActionParams: Codable, Equatable, Hashable, Sendable {
    public var value: Double?
    public var key: KeyStroke?
    public var text: String?
    public var path: String?
    public var url: String?
    public var bundleID: String?
    public var name: String?
    public init(value: Double? = nil, key: KeyStroke? = nil, text: String? = nil, path: String? = nil,
                url: String? = nil, bundleID: String? = nil, name: String? = nil) {
        self.value = value; self.key = key; self.text = text; self.path = path
        self.url = url; self.bundleID = bundleID; self.name = name
    }
    public static let none = ActionParams()
}

/// `id` is a raw string so bindings from newer versions survive a round trip untouched.
public struct ActionBinding: Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var params: ActionParams
    public init(_ id: String, _ params: ActionParams = .none) { self.id = id; self.params = params }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        params = try c.decodeIfPresent(ActionParams.self, forKey: .params) ?? .none
    }
}

public struct KeyStroke: Codable, Equatable, Hashable, Sendable {
    /// A character produced without modifiers ("k", "=") or a named key ("left", "f5", "space").
    public var key: String
    public var command: Bool, option: Bool, control: Bool, shift: Bool, fn: Bool
    public init(_ key: String, command: Bool = false, option: Bool = false, control: Bool = false, shift: Bool = false, fn: Bool = false) {
        self.key = key; self.command = command; self.option = option; self.control = control; self.shift = shift; self.fn = fn
    }
    /// "cmd+shift+t"
    public init(parsing s: String) {
        var parts = s.split(separator: "+", omittingEmptySubsequences: false).map(String.init)
        if s.hasSuffix("++") || s == "+" { parts = parts.dropLast(2) + ["+"] }
        let k = parts.last ?? ""
        let m = Set(parts.dropLast())
        self.init(k, command: m.contains("cmd"), option: m.contains("opt"), control: m.contains("ctrl"), shift: m.contains("shift"), fn: m.contains("fn"))
    }
    public static let namedKeys: [String: (code: UInt16, glyph: String)] = [
        "return": (36, "↩"), "tab": (48, "⇥"), "space": (49, "Space"), "delete": (51, "⌫"), "escape": (53, "⎋"),
        "forwarddelete": (117, "⌦"), "left": (123, "←"), "right": (124, "→"), "down": (125, "↓"), "up": (126, "↑"),
        "home": (115, "↖"), "end": (119, "↘"), "pageup": (116, "⇞"), "pagedown": (121, "⇟"),
        "f1": (122, "F1"), "f2": (120, "F2"), "f3": (99, "F3"), "f4": (118, "F4"), "f5": (96, "F5"), "f6": (97, "F6"),
        "f7": (98, "F7"), "f8": (100, "F8"), "f9": (101, "F9"), "f10": (109, "F10"), "f11": (103, "F11"), "f12": (111, "F12"),
    ]
    public var isValid: Bool { Self.namedKeys[key] != nil || key.count == 1 }
    public var display: String {
        (control ? "⌃" : "") + (option ? "⌥" : "") + (shift ? "⇧" : "") + (command ? "⌘" : "") + (fn ? "fn " : "")
            + (Self.namedKeys[key]?.glyph ?? key.uppercased())
    }
}

public struct PadButton: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var action: ActionBinding
    public var title: String?
    public var symbol: String?
    public var weight: Double
    public init(_ action: ActionBinding, title: String? = nil, symbol: String? = nil, weight: Double = 1, id: UUID = UUID()) {
        self.id = id; self.action = action; self.title = title; self.symbol = symbol; self.weight = weight
    }
    public var displayTitle: String { title ?? ActionCatalog.title(for: action) }
    public var displaySymbol: String { symbol ?? ActionCatalog.spec(action.id)?.symbol ?? "questionmark.square.dashed" }
}

public struct Rail: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var slider: String
    public var inverted: Bool
    /// 0.25 ... 4, one is the designed travel.
    public var sensitivity: Double
    /// Custom pair only.
    public var negative: ActionBinding?
    public var positive: ActionBinding?
    public var stepDistance: Double?
    /// Side edges: how much of the edge, from the bottom, a slide may start on. Nil is all of it.
    public var startArea: Double?
    /// Media strip: "tracks" makes a swipe change track instead of skipping, "single" makes one tap enough for play or pause.
    var swipe: String?, playTap: String?
    /// Volume edges: "off" turns off muting by two taps. Nil, as in every older file, leaves it on.
    var tap: String?
    public var doubleTapMutes: Bool { get { kind == .volume && tap != "off" } set { tap = newValue ? nil : "off" } }
    public var swipeTracks: Bool { get { swipe == "tracks" } set { swipe = newValue ? "tracks" : nil } }
    public var singleTapPlay: Bool { get { playTap == "single" } set { playTap = newValue ? "single" : nil } }
    public init(_ slider: SliderKind, enabled: Bool = true, inverted: Bool = false, sensitivity: Double = 1,
                negative: ActionBinding? = nil, positive: ActionBinding? = nil, stepDistance: Double? = nil) {
        self.enabled = enabled; self.slider = slider.rawValue; self.inverted = inverted; self.sensitivity = sensitivity
        self.negative = negative; self.positive = positive; self.stepDistance = stepDistance
    }
    public var kind: SliderKind? { SliderKind(rawValue: slider) }
    public static func pair(_ n: ActionBinding, _ p: ActionBinding, step: Double = 0.2) -> Rail {
        Rail(.customPair, negative: n, positive: p, stepDistance: step)
    }
    public static let off = Rail(.volume, enabled: false)
    /// What the top edge offers before anyone has chosen.
    public static let topSlider = Rail(.keyboardLight, enabled: false)
}

public enum CornerID: String, CaseIterable, Sendable { case topLeft, topRight, bottomLeft, bottomRight
    public var title: String { switch self { case .topLeft: "Top left"; case .topRight: "Top right"; case .bottomLeft: "Bottom left"; case .bottomRight: "Bottom right" } }
    public var isTop: Bool { self == .topLeft || self == .topRight }
}
public struct Corners: Codable, Equatable, Sendable {
    public var topLeft: ActionBinding?, topRight: ActionBinding?, bottomLeft: ActionBinding?, bottomRight: ActionBinding?
    public init() {}
    public var isEmpty: Bool { topLeft == nil && topRight == nil && bottomLeft == nil && bottomRight == nil }
    public subscript(c: CornerID) -> ActionBinding? {
        get { switch c { case .topLeft: topLeft; case .topRight: topRight; case .bottomLeft: bottomLeft; case .bottomRight: bottomRight } }
        set { switch c { case .topLeft: topLeft = newValue; case .topRight: topRight = newValue; case .bottomLeft: bottomLeft = newValue; case .bottomRight: bottomRight = newValue } }
    }
}

public struct PadShape: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var enabled: Bool
    public var action: ActionBinding
    /// Normalized exemplars only. Raw traces are discarded after training.
    public var samples: [[Vec2]]
    public init(_ name: String, _ action: ActionBinding, samples: [[Vec2]], enabled: Bool = true, id: UUID = UUID()) {
        self.id = id; self.name = name; self.action = action; self.samples = samples; self.enabled = enabled
    }
}

public struct PadLayout: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var appBundleID: String?
    public var enabled: Bool
    public var geometry: PadGeometry
    public var topEnabled: Bool
    public var buttons: [PadButton]
    public var left: Rail, right: Rail, bottom: Rail
    public var drawEnabled: Bool
    public var shapes: [PadShape]
    public var templateID: String?
    /// Double taps in the corners. Nil in every file written before 1.3.
    public var corners: Corners?
    /// A slider in place of the top row. The buttons stay stored while it is on. Nil in every file written before 1.4.
    var top: Rail?
    /// The top edge is one slider now, and its buttons wait.
    public var topSlides: Bool { top?.enabled == true }

    public init(name: String, appBundleID: String? = nil, buttons: [PadButton], left: Rail, right: Rail,
                bottom: Rail = .off, shapes: [PadShape] = [], templateID: String? = nil, id: UUID = UUID()) {
        self.id = id; self.name = name; self.appBundleID = appBundleID; enabled = true; geometry = PadGeometry()
        topEnabled = true; self.buttons = buttons; self.left = left; self.right = right; self.bottom = bottom
        drawEnabled = true; self.shapes = shapes; self.templateID = templateID
    }

    public subscript(rail id: RailID) -> Rail {
        get { switch id { case .left: left; case .right: right; case .bottom: bottom; case .top: top ?? .topSlider } }
        set { switch id { case .left: left = newValue; case .right: right = newValue; case .bottom: bottom = newValue; case .top: top = top == nil && newValue == .topSlider ? nil : newValue } }
    }
    public var enabledRails: Set<RailID> { Set(RailID.allCases.filter { self[rail: $0].enabled }) }
    public var regionMap: RegionMap {
        RegionMap(geometry: geometry, topEnabled: topEnabled, weights: buttons.map(\.weight), enabledRails: enabledRails,
                  drawEnabled: drawEnabled && shapes.contains { $0.enabled && !$0.samples.isEmpty })
    }
    /// Every binding with a human readable place, used for import review and validation.
    public var allBindings: [(place: String, binding: ActionBinding)] {
        var out: [(String, ActionBinding)] = buttons.enumerated().map { ("Button \($0.offset + 1)", $0.element.action) }
        for r in RailID.allCases {
            if let n = self[rail: r].negative { out.append(("\(r.rawValue.capitalized) slider, down or left", n)) }
            if let p = self[rail: r].positive { out.append(("\(r.rawValue.capitalized) slider, up or right", p)) }
        }
        for c in CornerID.allCases { if let a = corners?[c] { out.append(("\(c.title) corner", a)) } }
        return out + shapes.map { ("Shape “\($0.name)”", $0.action) }
    }
    /// New identity for every element, used by duplicate, import and template application.
    public func reidentified(name: String? = nil) -> PadLayout {
        var c = self
        c.id = UUID(); c.name = name ?? self.name
        c.buttons = c.buttons.map { var b = $0; b.id = UUID(); return b }
        c.shapes = c.shapes.map { var s = $0; s.id = UUID(); return s }
        return c
    }
}

public struct PadLibrary: Codable, Equatable, Sendable {
    public static let currentVersion = 1
    public var schemaVersion: Int
    /// `layouts[0]` is always the default layout: undeletable, never tied to an app.
    public var layouts: [PadLayout]
    public init(layouts: [PadLayout]) { schemaVersion = Self.currentVersion; self.layouts = layouts }
    public var defaultLayout: PadLayout { layouts[0] }
    public func active(for bundleID: String?) -> PadLayout {
        guard let bundleID else { return defaultLayout }
        return layouts.dropFirst().first { $0.enabled && $0.appBundleID == bundleID } ?? defaultLayout
    }
    public func uniqueName(_ base: String) -> String {
        let names = Set(layouts.map(\.name))
        guard names.contains(base) else { return base }
        return (2...).lazy.map { "\(base) \($0)" }.first { !names.contains($0) }!
    }
    public static var factory: PadLibrary { PadLibrary(layouts: [.standard]) }
}

extension PadLayout {
    public static var standard: PadLayout {
        PadLayout(name: "Everything",
                  buttons: [PadButton(.init("previousTrack")), PadButton(.init("playPause")), PadButton(.init("nextTrack"))],
                  left: Rail(.brightness), right: Rail(.volume), shapes: ShapeLibrary.starterShapes())
    }
}
