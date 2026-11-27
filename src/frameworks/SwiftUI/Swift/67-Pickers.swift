// SPDX-License-Identifier: MIT
public import AppKit
public import CoreGraphics
public import Foundation
package import OpenAttributeGraphShims

public protocol PickerStyle { static var _usesSegments: Bool { get } }
public struct MenuPickerStyle: PickerStyle {
    public init() {}
    public static var _usesSegments: Bool { false }
}
public struct SegmentedPickerStyle: PickerStyle {
    public init() {}
    public static var _usesSegments: Bool { true }
}
public struct DefaultPickerStyle: PickerStyle {
    public init() {}
    public static var _usesSegments: Bool { false }
}
extension PickerStyle where Self == MenuPickerStyle { public static var menu: Self { .init() } }
extension PickerStyle where Self == SegmentedPickerStyle { public static var segmented: Self { .init() } }
extension PickerStyle where Self == DefaultPickerStyle { public static var automatic: Self { .init() } }

package enum PickerPresentation: UInt8 { case menu, segmented, pullDown }
private enum PickerPresentationKey: EnvironmentKey { static let defaultValue = PickerPresentation.menu }
private extension EnvironmentValues {
    var pickerPresentation: PickerPresentation {
        get { self[PickerPresentationKey.self] }
        set { self[PickerPresentationKey.self] = newValue }
    }
}
extension View {
    nonisolated public func pickerStyle<S: PickerStyle>(_ style: S) -> some View {
        environment(\.pickerPresentation, S._usesSegments ? .segmented : .menu)
    }
}

@frozen public struct _TraitWritingModifier<Trait: _ViewTraitKey>: ViewModifier {
    public let value: Trait.Value
    public init(value: Trait.Value) { self.value = value }
    public func body(content: Content) -> Never { preconditionFailure("View trait is a primitive modifier") }

    nonisolated public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
        body: @escaping (_Graph, _ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        let result = body(_Graph(), inputs)
        apply(modifier.value.value.value, to: result.node)
        return result
    }
    nonisolated public static func _makeViewList(modifier: _GraphValue<Self>, inputs: _ViewListInputs,
        body: @escaping (_Graph, _ViewListInputs) -> _ViewListOutputs) -> _ViewListOutputs {
        let result = body(_Graph(), inputs)
        let value = modifier.value.value.value
        for node in result.nodes { apply(value, to: node) }
        return result
    }
    nonisolated public static func _viewListCount(inputs: _ViewListCountInputs,
                                                 body: (_ViewListCountInputs) -> Int?) -> Int? { body(inputs) }

    private static func apply(_ value: Trait.Value, to node: LayoutNode) {
        let key = ObjectIdentifier(Trait.self)
        node.viewTraits[key] = value
        if key == ObjectIdentifier(LayoutPriorityTraitKey.self), let priority = value as? Double {
            node.layoutPriority = priority
        }
    }
}

public struct TagValueTraitKey<V: Hashable>: _ViewTraitKey {
    @frozen public enum Value { case untagged, tagged(V) }
    public static var defaultValue: Value { .untagged }
}
extension View {
    nonisolated public func _trait<Trait: _ViewTraitKey>(_ key: Trait.Type, _ value: Trait.Value) -> some View {
        modifier(_TraitWritingModifier<Trait>(value: value))
    }
    nonisolated public func tag<V: Hashable>(_ tag: V) -> some View {
        _trait(TagValueTraitKey<V>.self, .tagged(tag))
    }
}

public struct Picker<Label: View, SelectionValue: Hashable, Content: View>: PrimitiveView {
    var selection: Binding<SelectionValue>
    var label: Label
    var content: Content

    public init(selection: Binding<SelectionValue>, label: Label, @ViewBuilder content: () -> Content) {
        self.selection = selection; self.label = label; self.content = content()
    }
    public init(selection: Binding<SelectionValue>, @ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) {
        self.init(selection: selection, label: label(), content: content)
    }
    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let selection = view.value.value.selection
        let environment = inputs.context.environment
        let options = Content._makeViewList(view: view[\.content], inputs: .init(base:
            .init(context: inputs.context, path: inputs.path + "/options"))).nodes
        let label = Label._makeView(view: view[\.label], inputs: .init(context: inputs.context,
                                                                      path: inputs.path + "/picker-label")).node
        var values: [SelectionValue] = [], titles: [String] = []
        for (index, option) in options.enumerated() {
            let tag = option.viewTraits[ObjectIdentifier(TagValueTraitKey<SelectionValue>.self)]
                as? TagValueTraitKey<SelectionValue>.Value
            let value: SelectionValue?
            if case let .tagged(explicit) = tag { value = explicit }
            else { value = option.collectionIdentity?.base as? SelectionValue ?? (index as? SelectionValue) }
            guard let value else { continue }
            titles.append(option.controlTitle); values.append(value)
        }
        let native = inputs.context.picker(path: inputs.path, mode: environment.pickerPresentation)
        native.configure(titles: titles, selected: values.firstIndex(of: selection.wrappedValue), enabled: environment.isEnabled) { index in
            if values.indices.contains(index) { selection.wrappedValue = values[index] }
        }
        return .init(LayoutNode(.row(.center, 8), children: [label, native.node()]))
    }
}
extension Picker where Label == Text {
    public init(_ titleKey: LocalizedStringKey, selection: Binding<SelectionValue>, @ViewBuilder content: () -> Content) {
        self.init(selection: selection, label: Text(titleKey), content: content)
    }
    public init<S: StringProtocol>(_ title: S, selection: Binding<SelectionValue>, @ViewBuilder content: () -> Content) {
        self.init(selection: selection, label: Text(title), content: content)
    }
}

public protocol MenuStyle { static var _hasBezel: Bool { get } }
public struct BorderlessButtonMenuStyle: MenuStyle {
    public init() {}
    public static var _hasBezel: Bool { false }
}
public struct ButtonMenuStyle: MenuStyle {
    public init() {}
    public static var _hasBezel: Bool { true }
}
extension MenuStyle where Self == BorderlessButtonMenuStyle { public static var borderlessButton: Self { .init() } }
extension MenuStyle where Self == ButtonMenuStyle { public static var button: Self { .init() } }
private enum MenuIndicatorKey: EnvironmentKey { static let defaultValue = Visibility.automatic }
private enum MenuBezelKey: EnvironmentKey { static let defaultValue = true }
private extension EnvironmentValues {
    var menuIndicator: Visibility {
        get { self[MenuIndicatorKey.self] }
        set { self[MenuIndicatorKey.self] = newValue }
    }
}
extension View {
    nonisolated public func menuStyle<S: MenuStyle>(_ style: S) -> some View {
        MenuStyleWriter(content: self, hasBezel: S._hasBezel)
    }
    nonisolated public func menuIndicator(_ visibility: Visibility) -> some View { environment(\.menuIndicator, visibility) }
}

private struct MenuStyleWriter<Content: View>: PrimitiveView {
    var content: Content
    var hasBezel: Bool
    nonisolated static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let environment = inputs.context.environment
        inputs.context.environment[MenuBezelKey.self] = view.value.value.hasBezel
        defer { inputs.context.environment = environment }
        return Content._makeView(view: view[\.content], inputs: inputs)
    }
}

public struct Menu<Label: View, Content: View>: PrimitiveView {
    var label: Label
    var content: Content
    public init(@ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) {
        self.label = label(); self.content = content()
    }
    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let label = Label._makeView(view: view[\.label], inputs: .init(context: inputs.context,
                                                                      path: inputs.path + "/menu-label")).node
        let list = Content._makeViewList(view: view[\.content], inputs: .init(base:
            .init(context: inputs.context, path: inputs.path + "/menu-options"))).nodes
        let items = list.flatMap { $0.menuActions }
        let native = inputs.context.picker(path: inputs.path, mode: .pullDown)
        let environment = inputs.context.environment
        native.configure(titles: [label.controlTitle] + items.map(\.0), selected: nil, enabled: environment.isEnabled) { index in
            if items.indices.contains(index - 1) { items[index - 1].1?() }
        }
        native.configureMenuStyle(bezel: environment[MenuBezelKey.self], indicator: environment.menuIndicator != .hidden)
        native.configureMenuSeparators(items.enumerated().compactMap { $0.element.1 == nil ? $0.offset + 1 : nil })
        return .init(native.node())
    }
}
extension Menu {
    public init(_ titleKey: LocalizedStringKey, @ViewBuilder content: () -> Content) where Label == Text {
        self.init(content: content) { Text(titleKey) }
    }
    public init<S: StringProtocol>(_ title: S, @ViewBuilder content: () -> Content) where Label == Text {
        self.init(content: content) { Text(title) }
    }
}

extension LayoutNode {
    var controlTitle: String { frames().filter { $0.kind == "text" }.map(\.text).joined(separator: " ") }
    var menuActions: [(String, (() -> Void)?)] {
        switch kind {
        case let .button(button): [(controlTitle, button.action)]
        case .divider: [("", nil)]
        default: children.flatMap(\.menuActions)
        }
    }
}

package final class MountedPicker: NSObject, MountedRecord {
    package let subgraph: Subgraph
    private let control: NSControl
    private var titles: [String] = []
    private var action: ((Int) -> Void)?
    private var separators: [Int] = []
    private var valid = true

    init(context: HostingContext, mode: PickerPresentation) {
        subgraph = Subgraph(graph: context.graph)
        if mode == .segmented { control = NSSegmentedControl(frame: .zero) }
        else { control = NSPopUpButton(frame: .zero, pullsDown: _cocoaBool(mode == .pullDown)) }
        super.init()
        control.target = self
        control.action = NSSelectorFromString("choose:")
    }

    func configure(titles: [String], selected: Int?, enabled: Bool, action: @escaping (Int) -> Void) {
        self.action = action
        control.isEnabled = _cocoaBool(enabled)
        if titles != self.titles {
            self.titles = titles
            separators = []
            if let popup = control as? NSPopUpButton {
                popup.removeAllItems()
                for title in titles { popup.addItem(withTitle: title) }
            } else if let segments = control as? NSSegmentedControl {
                segments.segmentCount = titles.count
                for (index, title) in titles.enumerated() { segments.setLabel(title, forSegment: index) }
            }
        }
        if let popup = control as? NSPopUpButton, let selected, popup.indexOfSelectedItem != selected {
            popup.selectItem(at: selected)
        } else if let segments = control as? NSSegmentedControl { segments.selectedSegment = selected ?? -1 }
    }

    func configureMenuStyle(bezel: Bool, indicator: Bool) {
        guard let popup = control as? NSPopUpButton else { return }
        popup.isBordered = _cocoaBool(bezel)
        if let cell = popup.cell as? NSPopUpButtonCell {
            cell.showsBorderOnlyWhileMouseInside = _cocoaBool(!bezel && indicator)
        }
    }
    func configureMenuSeparators(_ indices: [Int]) {
        guard let popup = control as? NSPopUpButton, separators != indices else { return }
        if !separators.isEmpty {
            popup.removeAllItems()
            for title in titles { popup.addItem(withTitle: title) }
        }
        if let cell = popup.cell as? NSPopUpButtonCell {
            for index in indices {
                cell.menu.removeItem(at: index)
                cell.menu.insert(NSMenuItem.separator(), at: index)
            }
        }
        separators = indices
    }

    @objc private func choose(_ sender: NSControl) {
        guard _cocoaBoolValue(sender.isEnabled) else { return }
        if let popup = sender as? NSPopUpButton { action?(popup.indexOfSelectedItem) }
        else if let segments = sender as? NSSegmentedControl { action?(segments.selectedSegment) }
    }

    func node() -> LayoutNode {
        LayoutNode(.platform(control, { [control] proposal in
            let natural = control.fittingSize
            return CGSize(width: proposal.width ?? max(38, natural.width), height: max(20, natural.height))
        }))
    }

    package func invalidate() {
        guard valid else { return }
        valid = false
        control.target = nil; control.removeFromSuperview(); subgraph.invalidate()
    }
}
