// SPDX-License-Identifier: MIT
public import AppKit
public import CoreGraphics
public import Foundation

public struct ToolbarItemPlacement: Hashable, Sendable {
    private var value: UInt8
    private init(_ value: UInt8) { self.value = value }
    public static var automatic: Self { .init(0) }
    public static var navigation: Self { .init(1) }
    public static var principal: Self { .init(2) }
    public static var primaryAction: Self { .init(3) }
    public static var cancellationAction: Self { .init(4) }
    public static var confirmationAction: Self { .init(5) }
    public static var destructiveAction: Self { .init(6) }
    public static var status: Self { .init(7) }

    fileprivate var order: UInt8 {
        switch self {
        case .navigation, .cancellationAction: 0
        case .principal, .status: 1
        case .confirmationAction: 3
        default: 2
        }
    }
}

@MainActor @preconcurrency public protocol ToolbarContent {
    associatedtype Body: ToolbarContent
    @ToolbarContentBuilder var body: Body { get }
    nonisolated static func _makeToolbar(_ value: _GraphValue<Self>, inputs: _ViewInputs)
        -> [_ToolbarItemOutput]
}

public struct _ToolbarItemOutput {
    let key: String
    let placement: ToolbarItemPlacement
    let makeView: (HostingContext) -> LayoutNode
}

extension ToolbarContent {
    nonisolated public static func _makeToolbar(_ value: _GraphValue<Self>, inputs: _ViewInputs)
        -> [_ToolbarItemOutput] {
        let content = MainActor.assumeIsolated { value.value.value.body }
        return Body._makeToolbar(inputs.context.source(content, path: inputs.path + "/toolbar-body"), inputs: inputs)
    }
}

extension Never: ToolbarContent {
    nonisolated public static func _makeToolbar(_ value: _GraphValue<Self>, inputs: _ViewInputs)
        -> [_ToolbarItemOutput] { preconditionFailure("Never cannot produce toolbar items") }
}

extension EmptyView: ToolbarContent {
    nonisolated public static func _makeToolbar(_ value: _GraphValue<Self>, inputs: _ViewInputs)
        -> [_ToolbarItemOutput] { [] }
}

extension Optional: ToolbarContent where Wrapped: ToolbarContent {
    public var body: Never { preconditionFailure("Optional toolbar content is primitive") }
    nonisolated public static func _makeToolbar(_ value: _GraphValue<Self>, inputs: _ViewInputs)
        -> [_ToolbarItemOutput] {
        guard let wrapped = value.value.value else { return [] }
        return Wrapped._makeToolbar(inputs.context.source(wrapped, path: inputs.path + "/optional-toolbar"), inputs: inputs)
    }
}

public struct ToolbarItem<ID, Content: View> {
    private let identifier: ID
    private let placement: ToolbarItemPlacement
    private let content: Content

    private init(identifier: ID, placement: ToolbarItemPlacement, content: Content) {
        self.identifier = identifier
        self.placement = placement
        self.content = content
    }
}

extension ToolbarItem: ToolbarContent {
    public var body: Never { preconditionFailure("Toolbar item is primitive content") }
    nonisolated public static func _makeToolbar(_ value: _GraphValue<Self>, inputs: _ViewInputs)
        -> [_ToolbarItemOutput] {
        let item = value.value.value
        let key = item.identifier as? String ?? inputs.path
        let environment = inputs.context.environment
        let path = inputs.path + "/toolbar-content"
        return [_ToolbarItemOutput(key: key, placement: item.placement, makeView: { context in
            let previous = context.environment
            context.environment = environment
            defer { context.environment = previous }
            return Content._makeView(view: context.source(item.content, path: path),
                                     inputs: .init(context: context, path: path)).node
        })]
    }
}

extension ToolbarItem where ID == Void {
    nonisolated public init(placement: ToolbarItemPlacement = .automatic, @ViewBuilder content: () -> Content) {
        self.init(identifier: (), placement: placement, content: content())
    }
}
extension ToolbarItem where ID == String {
    nonisolated public init(id: String, placement: ToolbarItemPlacement = .automatic, @ViewBuilder content: () -> Content) {
        self.init(identifier: id, placement: placement, content: content())
    }
}

public struct ToolbarItemGroup<Content: View>: ToolbarContent {
    private var placement: ToolbarItemPlacement
    private var content: Content
    nonisolated public init(placement: ToolbarItemPlacement = .automatic, @ViewBuilder content: () -> Content) {
        self.placement = placement; self.content = content()
    }
    public var body: Never { preconditionFailure("Toolbar group is primitive content") }
    nonisolated public static func _makeToolbar(_ value: _GraphValue<Self>, inputs: _ViewInputs)
        -> [_ToolbarItemOutput] {
        let group = value.value.value
        let item = ToolbarItem(placement: group.placement) { group.content }
        return ToolbarItem._makeToolbar(inputs.context.source(item, path: inputs.path), inputs: inputs)
    }
}

public struct _JoinedToolbarContent<First: ToolbarContent, Second: ToolbarContent>: ToolbarContent {
    var first: First
    var second: Second
    public var body: Never { preconditionFailure("Toolbar group is primitive content") }
    nonisolated public static func _makeToolbar(_ value: _GraphValue<Self>, inputs: _ViewInputs)
        -> [_ToolbarItemOutput] {
        First._makeToolbar(value[\.first], inputs: .init(context: inputs.context, path: inputs.path + "/0")) +
        Second._makeToolbar(value[\.second], inputs: .init(context: inputs.context, path: inputs.path + "/1"))
    }
}

@resultBuilder public struct ToolbarContentBuilder {
    public static func buildBlock() -> EmptyView { EmptyView() }
    public static func buildBlock<Content: ToolbarContent>(_ content: Content) -> some ToolbarContent { content }
    public static func buildIf<Content: ToolbarContent>(_ content: Content?) -> Content? { content }
    public static func buildPartialBlock<Content: ToolbarContent>(first: Content) -> Content { first }
    public static func buildPartialBlock<First: ToolbarContent, Second: ToolbarContent>(accumulated: First,
        next: Second) -> _JoinedToolbarContent<First, Second> { .init(first: accumulated, second: next) }
}

private struct ToolbarWriter<Content: View, Items: ToolbarContent>: PrimitiveView {
    var content: Content
    var items: Items
    nonisolated static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let output = Content._makeView(view: view[\.content], inputs: .init(context: inputs.context,
                                                                           path: inputs.path + "/content"))
        inputs.context.toolbarItems += Items._makeToolbar(view[\.items], inputs: .init(context: inputs.context,
                                                                                    path: inputs.path + "/toolbar"))
        return output
    }
}

extension View {
    nonisolated public func toolbar<Items: ToolbarContent>(@ToolbarContentBuilder content: () -> Items) -> some View {
        ToolbarWriter(content: self, items: content())
    }
}

private struct ToolbarMountedView: PrimitiveView {
    let make: (HostingContext) -> LayoutNode
    nonisolated static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        .init(view.value.value.make(inputs.context))
    }
}

package final class HostingToolbar: NSObject, NSToolbarDelegate {
    private var items: [_ToolbarItemOutput] = []
    private var hosts: [String: MineViewHost<ToolbarMountedView>] = [:]
    private var ownToolbar: NSToolbar?
    private weak var attachedWindow: NSWindow?
    private var lastRevision: Int?

    func update(_ supplied: [_ToolbarItemOutput], window: NSWindow?, revision: Int) {
        if window !== attachedWindow {
            if attachedWindow?.toolbar === ownToolbar { attachedWindow?.toolbar = nil }
            ownToolbar = nil
            attachedWindow = window
            lastRevision = nil
        }
        guard let window, revision != lastRevision else { return }
        lastRevision = revision
        if supplied.isEmpty {
            if window.toolbar === ownToolbar { window.toolbar = nil }
            ownToolbar = nil; hosts.removeAll(); items.removeAll()
            return
        }
        if let existing = window.toolbar, existing !== ownToolbar { return }
        let ordered = supplied.enumerated().sorted { lhs, rhs in
            let a = lhs.element.placement.order, b = rhs.element.placement.order
            return a == b ? lhs.offset < rhs.offset : a < b
        }.map(\.element)
        var seen = Set<String>()
        let unique = ordered.filter { seen.insert($0.key).inserted }
        let keysChanged = unique.map(\.key) != items.map(\.key)
        items = unique
        hosts = hosts.filter { seen.contains($0.key) }
        for item in items {
            let mounted = ToolbarMountedView(make: item.makeView)
            if let host = hosts[item.key] { host.rootView = mounted }
            else { hosts[item.key] = MineViewHost(rootView: mounted) }
        }
        if ownToolbar == nil || keysChanged {
            let toolbar = NSToolbar(identifier: "org.mine.swiftui.toolbar")!
            toolbar.delegate = self
            ownToolbar = toolbar
            window.toolbar = toolbar
        }
    }

    @objc package func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [String] { items.map(\.key) }
    @objc package func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [String] { items.map(\.key) }
    package func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: String,
                 willBeInsertedIntoToolbar inserted: Int8) -> NSToolbarItem? {
        guard let host = hosts[identifier] else { return nil }
        let size = host.layout()
        let item = NSToolbarItem(itemIdentifier: identifier)!
        item.view = host.nsView
        item.view.frame = CGRect(origin: .zero, size: size)
        item.minSize = size
        item.maxSize = size
        return item
    }
}
