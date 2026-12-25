import Foundation

public enum ModifierSide: String, Codable, CaseIterable, Sendable { case off, left, right, either }

/// Physical modifier state. Bits follow the device dependent bits of the system event flags.
public struct HeldModifiers: OptionSet, Hashable, Sendable {
    public let rawValue: UInt64
    public init(rawValue: UInt64) { self.rawValue = rawValue }
    public static let leftControl = Self(rawValue: 0x1), leftShift = Self(rawValue: 0x2), rightShift = Self(rawValue: 0x4)
    public static let leftCommand = Self(rawValue: 0x8), rightCommand = Self(rawValue: 0x10)
    public static let leftOption = Self(rawValue: 0x20), rightOption = Self(rawValue: 0x40)
    public static let rightControl = Self(rawValue: 0x2000), fn = Self(rawValue: 0x800000)
    public static let all: Self = [.leftControl, .leftShift, .rightShift, .leftCommand, .rightCommand, .leftOption, .rightOption, .rightControl, .fn]
    /// Built from the flags of a flagsChanged event. Each event carries the complete state, so
    /// releasing one of two held sides needs no counting. Sideless flags (some virtual keyboards)
    /// are treated as the left key.
    public init(eventFlags f: UInt64) {
        var h = Self(rawValue: f).intersection(.all)
        for (generic, sides, left) in [(UInt64(0x100000), [Self.leftCommand, .rightCommand] as Self, Self.leftCommand),
                                       (0x80000, [.leftOption, .rightOption], .leftOption),
                                       (0x40000, [.leftControl, .rightControl], .leftControl),
                                       (0x20000, [.leftShift, .rightShift], .leftShift)] {
            if f & generic == 0 { h.subtract(sides) } else if h.isDisjoint(with: sides) { h.insert(left) }
        }
        self = h
    }
}

public struct Trigger: Codable, Equatable, Sendable {
    public var command: ModifierSide, option: ModifierSide, control: ModifierSide, shift: ModifierSide
    public var fn: Bool
    public init(command: ModifierSide = .off, option: ModifierSide = .off, control: ModifierSide = .off, shift: ModifierSide = .off, fn: Bool = false) {
        self.command = command; self.option = option; self.control = control; self.shift = shift; self.fn = fn
    }
    public static let standard = Trigger(command: .right)
    public var isEmpty: Bool { command == .off && option == .off && control == .off && shift == .off && !fn }

    private static let pairs: [(KeyPath<Trigger, ModifierSide>, HeldModifiers, HeldModifiers)] = [
        (\.command, .leftCommand, .rightCommand), (\.option, .leftOption, .rightOption),
        (\.control, .leftControl, .rightControl), (\.shift, .leftShift, .rightShift)]

    /// Exactly the configured modifiers, nothing missing and nothing extra.
    public func matches(_ held: HeldModifiers) -> Bool {
        guard !isEmpty, held.contains(.fn) == fn else { return false }
        for (path, l, r) in Self.pairs {
            let left = held.contains(l), right = held.contains(r)
            switch self[keyPath: path] {
            case .off: if left || right { return false }
            case .left: if !left || right { return false }
            case .right: if !right || left { return false }
            case .either: if !left && !right { return false }
            }
        }
        return true
    }
    /// Exact sides from what the user is holding.
    public init(recording h: HeldModifiers) {
        func side(_ l: HeldModifiers, _ r: HeldModifiers) -> ModifierSide {
            switch (h.contains(l), h.contains(r)) { case (true, true): .either; case (true, false): .left; case (false, true): .right; default: .off }
        }
        self.init(command: side(.leftCommand, .rightCommand), option: side(.leftOption, .rightOption),
                  control: side(.leftControl, .rightControl), shift: side(.leftShift, .rightShift), fn: h.contains(.fn))
    }
    public var keycaps: [String] {
        func cap(_ s: ModifierSide, _ glyph: String, _ name: String) -> String? {
            switch s { case .off: nil; case .left: "Left \(glyph)"; case .right: "Right \(glyph)"; case .either: glyph }
        }
        return [fn ? "fn" : nil, cap(control, "⌃", "Control"), cap(option, "⌥", "Option"), cap(shift, "⇧", "Shift"), cap(command, "⌘", "Command")].compactMap { $0 }
    }
    public var spoken: String {
        func name(_ s: ModifierSide, _ n: String) -> String? {
            switch s { case .off: nil; case .left: "left \(n)"; case .right: "right \(n)"; case .either: "either \(n)" }
        }
        let parts = [fn ? "fn" : nil, name(control, "Control"), name(option, "Option"), name(shift, "Shift"), name(command, "Command")].compactMap { $0 }
        return parts.isEmpty ? "no key" : parts.joined(separator: " and ")
    }
    /// Things worth knowing before choosing this trigger. None are blocking.
    public var warning: String? {
        if isEmpty { return "Choose at least one key. Without one Glide can’t turn on." }
        let onlyShift = shift != .off && command == .off && option == .off && control == .off && !fn
        if onlyShift { return "Shift is also held while typing capitals and extending selections. Glide turns off for that hold as soon as you type." }
        let count = [command, option, control, shift].filter { $0 != .off }.count + (fn ? 1 : 0)
        if fn && count == 1 { return "The fn (Globe) key may also open emoji, dictation or input sources when tapped. That is set in Keyboard settings." }
        if command == .left || command == .either, count == 1 { return "Left Command starts most shortcuts. They keep working, but Command-clicks on the pad’s edges will act as Glide controls." }
        if control != .off && count == 1 { return "Control-click opens context menus. A click in the middle of the pad still does." }
        return nil
    }
}

/// Turns raw modifier snapshots into chord transitions.
/// Arms only when a key goes down and completes the exact set. Anything unexpected during the hold
/// disarms it until every modifier has been released.
public struct ChordTracker: Sendable {
    public private(set) var held: HeldModifiers = []
    public private(set) var isActive = false
    private var spoiled = false
    public var trigger: Trigger { didSet { if trigger != oldValue { isActive = false; spoiled = !held.isEmpty } } }
    public init(trigger: Trigger = .standard) { self.trigger = trigger }

    /// Returns the new chord state when it changed.
    public mutating func update(_ new: HeldModifiers) -> Bool? {
        let added = !new.subtracting(held).isEmpty
        held = new
        let was = isActive
        let match = trigger.matches(new)
        if isActive {
            if !match {
                isActive = false
                spoiled = added    // an extra key joined, as opposed to a release
            } else if added { isActive = false; spoiled = true }
        } else if match && added && !spoiled {
            isActive = true
        }
        if new.isEmpty { spoiled = false }
        return was == isActive ? nil : isActive
    }
    /// A key was typed or the hold became unusable.
    public mutating func spoil() { if !held.isEmpty { spoiled = true }; isActive = false }
    /// Used after sleep or lost events.
    public mutating func reset() { held = []; isActive = false; spoiled = false }
}
