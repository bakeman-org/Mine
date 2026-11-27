// SPDX-License-Identifier: MIT
public struct KeyEquivalent: Hashable, Sendable, ExpressibleByExtendedGraphemeClusterLiteral {
    public var character: Character
    public init(_ character: Character) { self.character = character }
    public init(extendedGraphemeClusterLiteral value: Character) { character = value }
    public static let `return` = Self("\r"), escape = Self("\u{1b}"), tab = Self("\t"), space = Self(" ")
    public static let delete = Self("\u{8}"), deleteForward = Self("\u{f728}"), clear = Self("\u{f739}")
    public static let upArrow = Self("\u{f700}"), downArrow = Self("\u{f701}"), leftArrow = Self("\u{f702}"), rightArrow = Self("\u{f703}")
    public static let home = Self("\u{f729}"), end = Self("\u{f72b}"), pageUp = Self("\u{f72c}"), pageDown = Self("\u{f72d}")
}

public struct KeyboardShortcut: Hashable, Sendable {
    public var key: KeyEquivalent
    public var modifiers: EventModifiers
    public struct Localization: Hashable, Sendable {
        private let mode: UInt8
        public static let automatic = Self(mode: 0), withoutMirroring = Self(mode: 1), custom = Self(mode: 2)
    }
    public var localization: Localization
    public init(_ key: KeyEquivalent, modifiers: EventModifiers = .command) {
        self.init(key, modifiers: modifiers, localization: .automatic)
    }
    public init(_ key: KeyEquivalent, modifiers: EventModifiers = .command, localization: Localization) {
        self.key = key; self.modifiers = modifiers; self.localization = localization
    }
    public static let defaultAction = Self(.return, modifiers: [])
    public static let cancelAction = Self(.escape, modifiers: [])

    fileprivate func matches(_ key: KeyEquivalent, flags: UInt, direction: LayoutDirection) -> Bool {
        let mask: EventModifiers = [.shift, .command, .option, .control]
        guard (Int(flags) & mask.rawValue) == (modifiers.rawValue & mask.rawValue) else { return false }
        let target: KeyEquivalent
        if localization == .automatic && direction == .rightToLeft && self.key == .leftArrow { target = .rightArrow }
        else if localization == .automatic && direction == .rightToLeft && self.key == .rightArrow { target = .leftArrow }
        else { target = self.key }
        return String(target.character).lowercased() == String(key.character).lowercased()
    }
    public func hash(into hasher: inout Hasher) {
        hasher.combine(key); hasher.combine(modifiers.rawValue); hasher.combine(localization)
    }
}

private enum ShortcutEnvironmentKey: EnvironmentKey { static let defaultValue: KeyboardShortcut? = nil }
extension EnvironmentValues {
    public internal(set) var keyboardShortcut: KeyboardShortcut? {
        get { self[ShortcutEnvironmentKey.self] }
        set { self[ShortcutEnvironmentKey.self] = newValue }
    }
}
extension View {
    nonisolated public func keyboardShortcut(_ key: KeyEquivalent, modifiers: EventModifiers = .command) -> some View {
        environment(\.keyboardShortcut, KeyboardShortcut(key, modifiers: modifiers))
    }
    nonisolated public func keyboardShortcut(_ shortcut: KeyboardShortcut) -> some View {
        environment(\.keyboardShortcut, shortcut)
    }
    nonisolated public func keyboardShortcut(_ shortcut: KeyboardShortcut?) -> some View {
        environment(\.keyboardShortcut, shortcut)
    }
    nonisolated public func keyboardShortcut(_ key: KeyEquivalent, modifiers: EventModifiers = .command,
                                             localization: KeyboardShortcut.Localization) -> some View {
        environment(\.keyboardShortcut, KeyboardShortcut(key, modifiers: modifiers, localization: localization))
    }
}

extension LayoutNode {
    func activateShortcut(_ key: KeyEquivalent, flags: UInt) -> Bool {
        guard enabled else { return false }
        if case .hidden = kind { return false }
        if let shortcut = keyboardShortcut, shortcut.key.matches(key, flags: flags, direction: shortcut.direction),
           case let .button(button) = kind {
            button.action()
            return true
        }
        return children.contains { $0.activateShortcut(key, flags: flags) }
    }
}
