import AppKit
import GlideCore
import PadCore
import SwiftUI

public enum IndicatorPlace: String, CaseIterable, Identifiable { case top, center, bottom; public var id: Self { self }
    var title: String { rawValue.capitalized }
    var place: IndicatorSizes.Place { switch self { case .top: .top; case .center: .center; case .bottom: .bottom } } }
public enum Theme: String, CaseIterable, Identifiable { case system, light, dark; public var id: Self { self }; var title: String { rawValue.capitalized } }

/// Simple preferences in UserDefaults. Layouts live in their own file. Settings of older versions that are no longer
/// offered stay stored and are ignored.
@MainActor public final class Preferences: ObservableObject {
    let store: UserDefaults
    @Published public var enabled: Bool { didSet { store.set(enabled, forKey: "enabled") } }
    @Published public var trigger: Trigger { didSet { store.set(try? JSONEncoder().encode(trigger), forKey: "trigger") } }
    @Published public var indicator: Bool { didSet { store.set(indicator ? "compact" : "hidden", forKey: "indicatorStyle") } }
    @Published public var place: IndicatorPlace { didSet { store.set(place.rawValue, forKey: "indicatorPlace") } }
    @Published public var theme: Theme { didSet { store.set(theme.rawValue, forKey: "theme"); applyAppearance() } }
    /// Off until the owner turns it on here. A layout, imported or not, can never turn it on.
    @Published public var browserVideo: Bool { didSet { store.set(browserVideo, forKey: "browserVideoKeys") } }
    /// Edges that also work without the key. Kept here, never in a layout, so an import can't change it.
    @Published public var freeEdges: Set<RailID> { didSet { store.set(RailID.allCases.filter(freeEdges.contains).map(\.rawValue), forKey: "freeEdges") } }
    @Published public var haptics: HapticLevel { didSet { store.set(haptics.rawValue, forKey: "haptics") } }
    /// Reading the focused video's own time. Its own yes, separate from sending it keys.
    @Published public var videoTime: Bool { didSet { store.set(videoTime, forKey: "videoTime") } }
    /// Two taps on a volume edge mute without the key as well. A layout can't change it.
    @Published public var tapAlone: Bool { didSet { store.set(tapAlone, forKey: "tapAlone") } }
    @Published public var lastPane: String { didSet { store.set(lastPane, forKey: "lastPane") } }
    @Published public var showStatusItem: Bool { didSet { store.set(showStatusItem, forKey: "statusItem") } }
    @Published public var onboarded: Bool { didSet { store.set(onboarded, forKey: "onboarded") } }
    static let keys = ["enabled", "trigger", "indicatorStyle", "indicatorPlace", "indicatorSize", "theme", "contrast", "tint", "statusItem", "browserVideoKeys", "freeEdges", "haptics", "fineKey", "alwaysFine", "showPercent", "videoTime", "keyCommandsOn", "keyCommands", "backdrop", "tapAlone"]
    /// The owner's choice for 1.6: edges work by themselves, the buttons on top need the key, and slides can be felt.
    static let usualEdges: Set<RailID> = [.left, .right, .bottom], usualTicks = HapticLevel.medium

    public init(store: UserDefaults) {
        self.store = store
        func bool(_ k: String, _ d: Bool) -> Bool { store.object(forKey: k) as? Bool ?? d }
        func raw<T: RawRepresentable>(_ k: String, _ d: T) -> T where T.RawValue == String { store.string(forKey: k).flatMap(T.init(rawValue:)) ?? d }
        enabled = bool("enabled", true)
        trigger = store.data(forKey: "trigger").flatMap { try? JSONDecoder().decode(Trigger.self, from: $0) } ?? .standard
        indicator = store.string(forKey: "indicatorStyle") != "hidden"; place = raw("indicatorPlace", .bottom); theme = raw("theme", .system)
        showStatusItem = bool("statusItem", true); browserVideo = bool("browserVideoKeys", false); videoTime = bool("videoTime", false); onboarded = bool("onboarded", false)
        haptics = raw("haptics", Self.usualTicks); tapAlone = bool("tapAlone", true)
        freeEdges = store.stringArray(forKey: "freeEdges").map { Set($0.compactMap(RailID.init(rawValue:))) } ?? Self.usualEdges; lastPane = store.string(forKey: "lastPane") ?? ""
    }
    /// Layouts and the finished introduction are untouched.
    public func reset() {
        Self.keys.forEach(store.removeObject)
        enabled = true; trigger = .standard; indicator = true; place = .bottom; theme = .system; showStatusItem = true; browserVideo = false; videoTime = false
        haptics = Self.usualTicks; tapAlone = true; freeEdges = Self.usualEdges
    }
    /// Only Glide's windows change.
    public func applyAppearance() { NSApp.appearance = switch theme { case .system: nil; case .light: NSAppearance(named: .aqua); case .dark: NSAppearance(named: .darkAqua) } }
}

extension EnvironmentValues { /// The Mac's own Increase Contrast setting.
    var strongContrast: Bool { colorSchemeContrast == .increased } }

/// Supporting text. Clearly quieter than the main text, and still at least 6 to 1 against every surface it sits on.
struct Quiet: ShapeStyle { func resolve(in e: EnvironmentValues) -> some ShapeStyle { Color.primary.opacity(e.strongContrast ? 0.95 : e.colorScheme == .dark ? 0.74 : 0.70) } }
extension ShapeStyle where Self == Quiet { static var quiet: Quiet { Quiet() } }
