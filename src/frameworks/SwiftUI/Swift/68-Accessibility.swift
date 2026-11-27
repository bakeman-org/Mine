// SPDX-License-Identifier: MIT
public import AppKit
public import CoreGraphics
public import Foundation
import MineSwiftUIHosting

public struct AccessibilityTraits: OptionSet, Sendable {
    public let rawValue: UInt64
    public init(rawValue: UInt64) { self.rawValue = rawValue }
    public static var isButton: Self { .init(rawValue: 1 << 0) }
    public static var isHeader: Self { .init(rawValue: 1 << 1) }
    public static var isSelected: Self { .init(rawValue: 1 << 2) }
    public static var isLink: Self { .init(rawValue: 1 << 3) }
    public static var isSearchField: Self { .init(rawValue: 1 << 4) }
    public static var isImage: Self { .init(rawValue: 1 << 5) }
    public static var playsSound: Self { .init(rawValue: 1 << 6) }
    public static var isKeyboardKey: Self { .init(rawValue: 1 << 7) }
    public static var isStaticText: Self { .init(rawValue: 1 << 8) }
    public static var isSummaryElement: Self { .init(rawValue: 1 << 9) }
    public static var updatesFrequently: Self { .init(rawValue: 1 << 10) }
    public static var startsMediaSession: Self { .init(rawValue: 1 << 11) }
    public static var allowsDirectInteraction: Self { .init(rawValue: 1 << 12) }
    public static var causesPageTurn: Self { .init(rawValue: 1 << 13) }
    public static var isModal: Self { .init(rawValue: 1 << 14) }
    public static var isToggle: Self { .init(rawValue: 1 << 28) }
}

public struct AccessibilityActionKind: Equatable, Sendable {
    private var action: String
    private init(_ action: String) { self.action = action }
    public init(named name: Text) { self.init(name.plainString) }
    public static var `default`: Self { .init("AXPress") }
    public static var escape: Self { .init("AXCancel") }
    public static var delete: Self { .init("AXDelete") }
    public static var showMenu: Self { .init("AXShowMenu") }
    fileprivate var name: String { action }
}

public enum AccessibilityAdjustmentDirection: Equatable, Sendable { case increment, decrement }
public struct AccessibilityChildBehavior: Hashable, Sendable {
    fileprivate let mode: UInt8
    public static var ignore: Self { .init(mode: 0) }
    public static var contain: Self { .init(mode: 1) }
    public static var combine: Self { .init(mode: 2) }
}

package struct AccessibilityLayout: Equatable {
    var revision: Int
    var proposal: ProposedViewSize
    var focused: String?
}

package struct AccessibilityPresentation {
    var label: String?, value: String?, hint: String?, identifier: String?
    var hidden: Bool?, responds: Bool?
    var focus: FocusBinding?
    var children: AccessibilityChildBehavior?
    var activation: UnitPoint?
    var added: AccessibilityTraits = [], removed: AccessibilityTraits = []
    var actions: [String: () -> Void] = [:]

    var hasProperties: Bool {
        label != nil || value != nil || hint != nil || identifier != nil || responds != nil || children != nil ||
        activation != nil || focus != nil || !added.isEmpty || !removed.isEmpty || !actions.isEmpty
    }

    mutating func merge(_ other: Self) {
        label = other.label ?? label; value = other.value ?? value; hint = other.hint ?? hint
        identifier = other.identifier ?? identifier; hidden = other.hidden ?? hidden
        responds = other.responds ?? responds; children = other.children ?? children
        activation = other.activation ?? activation
        focus = other.focus ?? focus
        added = added.subtracting(other.removed).union(other.added)
        removed = removed.subtracting(other.added).union(other.removed)
        actions.merge(other.actions) { _, newest in newest }
    }
}

public struct AccessibilityAttachmentModifier: ViewModifier {
    var presentation = AccessibilityPresentation()
    public func body(content: Content) -> Never { preconditionFailure("Accessibility is a primitive modifier") }
    nonisolated public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
        body: @escaping (_Graph, _ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        let output = body(_Graph(), inputs)
        output.node.accessibility.merge(modifier.value.value.presentation)
        return output
    }
    nonisolated public static func _makeViewList(modifier: _GraphValue<Self>, inputs: _ViewListInputs,
        body: @escaping (_Graph, _ViewListInputs) -> _ViewListOutputs) -> _ViewListOutputs {
        let output = body(_Graph(), inputs)
        let presentation = modifier.value.value.presentation
        for node in output.nodes { node.accessibility.merge(presentation) }
        return output
    }
    nonisolated public static func _viewListCount(inputs: _ViewListCountInputs,
                                                 body: (_ViewListCountInputs) -> Int?) -> Int? { body(inputs) }
}

private func label(_ value: Text) -> AccessibilityPresentation { .init(label: value.plainString) }
private func value(_ text: Text) -> AccessibilityPresentation { .init(value: text.plainString) }

extension Text {
    public func accessibilityLabel(_ label: Text) -> Text {
        var result = self
        result.modifiers.append(.accessibilityLabel(label.plainString))
        return result
    }
}
private func adjustable(_ handler: @escaping (AccessibilityAdjustmentDirection) -> Void) -> AccessibilityPresentation {
    .init(actions: ["AXIncrement": { handler(.increment) }, "AXDecrement": { handler(.decrement) }])
}

extension View {
    private nonisolated func attachAccessibility(_ presentation: AccessibilityPresentation) -> ModifiedContent<Self, AccessibilityAttachmentModifier> {
        modifier(AccessibilityAttachmentModifier(presentation: presentation))
    }
    nonisolated public func accessibilityLabel(_ text: Text) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { attachAccessibility(label(text)) }
    nonisolated public func accessibilityLabel(_ title: LocalizedStringKey) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { accessibilityLabel(Text(title)) }
    nonisolated public func accessibilityLabel<S: StringProtocol>(_ title: S) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { accessibilityLabel(Text(title)) }
    nonisolated public func accessibilityValue(_ text: Text) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { attachAccessibility(value(text)) }
    nonisolated public func accessibility(value text: Text) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { accessibilityValue(text) }
    nonisolated public func accessibilityValue<S: StringProtocol>(_ text: S) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { accessibilityValue(Text(text)) }
    nonisolated public func accessibilityHint<S: StringProtocol>(_ hint: S) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { attachAccessibility(.init(hint: String(hint))) }
    nonisolated public func accessibilityIdentifier(_ identifier: String) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { attachAccessibility(.init(identifier: identifier)) }
    nonisolated public func accessibilityHidden(_ hidden: Bool) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { attachAccessibility(.init(hidden: hidden)) }
    nonisolated public func accessibilityRespondsToUserInteraction(_ enabled: Bool) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { attachAccessibility(.init(responds: enabled)) }
    nonisolated public func accessibilityAddTraits(_ traits: AccessibilityTraits) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { attachAccessibility(.init(added: traits)) }
    nonisolated public func accessibilityRemoveTraits(_ traits: AccessibilityTraits) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { attachAccessibility(.init(removed: traits)) }
    nonisolated public func accessibilityActivationPoint(_ point: UnitPoint) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { attachAccessibility(.init(activation: point)) }
    nonisolated public func accessibilityElement(children: AccessibilityChildBehavior = .ignore) -> some View { attachAccessibility(.init(children: children)) }
    nonisolated public func accessibilityAction(_ actionKind: AccessibilityActionKind = .default,
                                                   _ handler: @escaping () -> Void) -> ModifiedContent<Self, AccessibilityAttachmentModifier> {
        attachAccessibility(.init(actions: [actionKind.name: handler]))
    }
    nonisolated public func accessibilityAction(named name: Text, _ handler: @escaping () -> Void) -> ModifiedContent<Self, AccessibilityAttachmentModifier> {
        accessibilityAction(.init(named: name), handler)
    }
    nonisolated public func accessibilityAdjustableAction(_ handler: @escaping (AccessibilityAdjustmentDirection) -> Void)
        -> ModifiedContent<Self, AccessibilityAttachmentModifier> { attachAccessibility(adjustable(handler)) }
}

extension ModifiedContent where Modifier == AccessibilityAttachmentModifier {
    private func updateAccessibility(_ presentation: AccessibilityPresentation) -> Self {
        var result = self; result.modifier.presentation.merge(presentation); return result
    }
    public func accessibilityLabel(_ text: Text) -> Self { updateAccessibility(label(text)) }
    public func accessibilityLabel(_ title: LocalizedStringKey) -> Self { accessibilityLabel(Text(title)) }
    public func accessibilityLabel<S: StringProtocol>(_ title: S) -> Self { accessibilityLabel(Text(title)) }
    public func accessibilityValue(_ text: Text) -> Self { updateAccessibility(value(text)) }
    public func accessibility(value text: Text) -> Self { accessibilityValue(text) }
    public func accessibilityValue<S: StringProtocol>(_ text: S) -> Self { accessibilityValue(Text(text)) }
    public func accessibilityHint<S: StringProtocol>(_ hint: S) -> Self { updateAccessibility(.init(hint: String(hint))) }
    public func accessibilityIdentifier(_ identifier: String) -> Self { updateAccessibility(.init(identifier: identifier)) }
    public func accessibilityHidden(_ hidden: Bool) -> Self { updateAccessibility(.init(hidden: hidden)) }
    public func accessibilityRespondsToUserInteraction(_ enabled: Bool) -> Self { updateAccessibility(.init(responds: enabled)) }
    public func accessibilityAddTraits(_ traits: AccessibilityTraits) -> Self { updateAccessibility(.init(added: traits)) }
    public func accessibilityRemoveTraits(_ traits: AccessibilityTraits) -> Self { updateAccessibility(.init(removed: traits)) }
    public func accessibilityAction(_ kind: AccessibilityActionKind = .default, _ handler: @escaping () -> Void) -> Self {
        updateAccessibility(.init(actions: [kind.name: handler]))
    }
    public func accessibilityAction(named name: Text, _ handler: @escaping () -> Void) -> Self { accessibilityAction(.init(named: name), handler) }
    public func accessibilityAction(named name: LocalizedStringKey, _ handler: @escaping () -> Void) -> Self {
        accessibilityAction(named: Text(name), handler)
    }
    public func accessibilityAdjustableAction(_ handler: @escaping (AccessibilityAdjustmentDirection) -> Void) -> Self {
        updateAccessibility(adjustable(handler))
    }
}

private final class AccessibilityActions {
    let handlers: [String: () -> Void]
    init(_ handlers: [String: () -> Void]) { self.handlers = handlers }
}

private func withAccessibilityStrings<T>(_ strings: [String?], _ body: ([UnsafePointer<CChar>?]) -> T) -> T {
    let units = strings.map { $0.map { Array($0.utf8CString) } }
    var bytes: [CChar] = [], offsets: [Int?] = []
    for unit in units {
        offsets.append(unit == nil ? nil : bytes.count)
        if let unit { bytes.append(contentsOf: unit) }
    }
    return bytes.withUnsafeBufferPointer { buffer in
        body(offsets.map { offset in offset.flatMap { buffer.baseAddress?.advanced(by: $0) } })
    }
}

private struct AccessibilityNode {
    var role: String
    var rect: CGRect
    var presentation: AccessibilityPresentation
    var focused: Bool
    var children: [AccessibilityNode] = []

    func make(surface: UnsafeMutableRawPointer) -> NSAccessibilityElement? {
        var handlers = presentation.actions
        if let focus = presentation.focus {
            handlers["MineFocusGained"] = { focus.set(true) }
            handlers["MineFocusLost"] = { focus.set(false) }
        }
        let actions = AccessibilityActions(handlers)
        let context = Unmanaged.passRetained(actions).toOpaque()
        let strings = [Optional(role), presentation.label, presentation.value, presentation.hint, presentation.identifier]
        let options: UInt32 = (presentation.added.contains(.isSelected) ? 1 : 0) | (focused ? 2 : 0)
        let element = withAccessibilityStrings(strings) { pointers in
            mine_hosting_accessibility_element(surface, rect, pointers[0], pointers[1], pointers[2],
                pointers[3], pointers[4], options, context, { context, name in
                    guard let name, let context,
                          let handler = Unmanaged<AccessibilityActions>.fromOpaque(context).takeUnretainedValue()
                            .handlers[String(cString: name)] else { return 0 }
                    handler(); return 1
                }, { if let context = $0 { Unmanaged<AccessibilityActions>.fromOpaque(context).release() } })
        }
        guard let element else {
            Unmanaged<AccessibilityActions>.fromOpaque(context).release()
            return nil
        }
        withAccessibilityStrings(presentation.actions.keys.sorted().map(Optional.some)) { names in
            names.withUnsafeBufferPointer { mine_hosting_accessibility_names(element,$0.baseAddress,$0.count) }
        }
        setAccessibilityChildren(children, surface: surface, parent: element)
        return Unmanaged<NSAccessibilityElement>.fromOpaque(element).takeRetainedValue()
    }
}

private func setAccessibilityChildren(_ children: [AccessibilityNode], surface: UnsafeMutableRawPointer,
                                      parent: UnsafeMutableRawPointer) {
    let elements = children.compactMap { $0.make(surface: surface) }
    let pointers: [UnsafeRawPointer?] = elements.map { UnsafeRawPointer(Unmanaged.passUnretained($0).toOpaque()) }
    withExtendedLifetime(elements) {
        pointers.withUnsafeBufferPointer { mine_hosting_accessibility_children(parent,$0.baseAddress,$0.count) }
    }
}

extension LayoutNode {
    func installAccessibility(on surface: UnsafeMutableRawPointer, focused: String?) {
        setAccessibilityChildren(accessibleNodes(origin: .zero, focused: focused), surface: surface, parent: surface)
    }

    private func accessibleNodes(origin: CGPoint, focused: String?) -> [AccessibilityNode] {
        if accessibility.hidden == true { return [] }
        if case .hidden = kind { return [] }
        let p = CGPoint(x: origin.x + frame.minX, y: origin.y + frame.minY)
        let rect = CGRect(origin: p, size: frame.size)
        if let representation = accessibilityRepresentation {
            return representation.accessibleNodes(origin: p, focused: focused)
        }
        var nested = children.flatMap { $0.accessibleNodes(origin: p, focused: focused) }
        var role: String?, details = AccessibilityPresentation()
        switch kind {
        case let .button(button):
            role = "AXButton"; details.label = nested.compactMap(\.presentation.label).joined(separator: " ")
            details.actions["AXPress"] = button.action; nested = []
        case let .text(text): role = "AXStaticText"; details.label = text.string
        case let .toggle(get,set):
            role = "AXCheckBox"; details.value = get() ? "1" : "0"
            details.label = nested.compactMap(\.presentation.label).joined(separator: " ")
            details.actions["AXPress"] = { set(!get()) }; nested = []
        case let .slider(slider):
            let step = slider.step ?? (slider.range.upperBound-slider.range.lowerBound)/20
            role = "AXSlider"; details.value = String(slider.value.wrappedValue)
            details.label = nested.compactMap(\.presentation.label).joined(separator: " ")
            details.actions["AXIncrement"] = { slider.set(slider.value.wrappedValue+step) }
            details.actions["AXDecrement"] = { slider.set(slider.value.wrappedValue-step) }; nested = []
        case .image: role = "AXImage"
        case .platform, .textField: return []
        default: break
        }
        details.merge(accessibility)
        if details.responds == false || !enabled { details.actions.removeAll() }
        if details.added.contains(.isButton) { role = "AXButton" }
        if details.added.contains(.isImage) { role = "AXImage" }
        if details.added.contains(.isLink) { role = "AXLink" }
        if details.added.contains(.isSearchField) { role = "AXTextField" }
        if details.added.contains(.isKeyboardKey) { role = "AXButton" }
        if details.added.contains(.isToggle) { role = "AXCheckBox" }
        if details.removed.contains(.isButton), role == "AXButton" { role = nil }
        if details.children == .ignore { nested = [] }
        if details.children == .combine {
            if details.label == nil { details.label = nested.compactMap(\.presentation.label).joined(separator: ", ") }
            for child in nested { details.actions.merge(child.presentation.actions) { existing, _ in existing } }
            nested = []
        }
        if role == nil && !details.hasProperties { return nested }
        return [AccessibilityNode(role: role ?? "AXGroup", rect: rect, presentation: details,
                                  focused: details.focus?.isFocused() ?? (focused != nil && focusTarget?.path == focused), children: nested)]
    }
}

private struct AccessibilityRepresentationModifier<Representation: View>: LayoutNodeModifier {
    let representation: Representation

    static func nodeKind(_ modifier: _GraphValue<Self>, inputs: _ViewInputs) -> LayoutNode.Kind {
        let node = Representation._makeView(view: modifier[\.representation], inputs: .init(
            context: inputs.context, path: inputs.path + "/accessibility-representation")).node
        return .accessibilityRepresentation(node)
    }
}

extension View {
    nonisolated public func accessibilityRepresentation<Representation: View>(
        @ViewBuilder representation: () -> Representation) -> some View {
        modifier(AccessibilityRepresentationModifier(representation: representation()))
    }
}
