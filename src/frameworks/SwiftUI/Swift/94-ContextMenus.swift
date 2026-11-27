// SPDX-License-Identifier: MIT
public import AppKit
public import CoreGraphics
public import Foundation

private final class ContextMenuAction: NSObject {
    let perform: () -> Void
    init(_ action: @escaping () -> Void) { perform = action }
    @objc func choose(_ sender: AnyObject?) { perform() }
}
private struct ContextMenuView<Content: View, Items: View>: PrimitiveView {
    var content: Content
    var items: Items
    nonisolated static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let child = Content._makeView(view: view[\.content], inputs:
            .init(context: inputs.context, path: inputs.path + "/menu-content")).node
        let entries = Items._makeViewList(view: view[\.items], inputs: .init(base:
            .init(context: inputs.context, path: inputs.path + "/menu-items"))).nodes
        let node = LayoutNode(.overlay(.center), children: [child])
        node.contextMenuItems = entries
        return .init(node)
    }
}
extension View {
    nonisolated public func contextMenu<Items: View>(@ViewBuilder menuItems: () -> Items) -> some View {
        ContextMenuView(content: self, items: menuItems())
    }
}
extension LayoutNode {
    func contextMenu(at point: CGPoint, origin: CGPoint = .zero) -> NSMenu? {
        let rect = CGRectOffset(frame, origin.x, origin.y)
        guard enabled, let point = contentPoint(point, in: rect) else { return nil }
        for child in children.reversed() {
            if let menu = child.contextMenu(at: point, origin: rect.origin) { return menu }
        }
        guard rect.contains(point), let entries = contextMenuItems else { return nil }
        guard let menu = NSMenu(title: "") else { return nil }
        menu.autoenablesItems = _cocoaBool(false)
        for item in entries { item.appendMenuItems(to: menu, enabled: true) }
        return menu.numberOfItems == 0 ? nil : menu
    }
    private func appendMenuItems(to menu: NSMenu, enabled parentEnabled: Bool) {
        switch kind {
        case .button(let button):
            let target = ContextMenuAction(button.action)
            guard let item = NSMenuItem(title: controlTitle, action: NSSelectorFromString("choose:"), keyEquivalent: "") else { return }
            item.target = target
            item.representedObject = target
            item.isEnabled = _cocoaBool(enabled && parentEnabled)
            menu.add(item)
        case .divider: menu.add(NSMenuItem.separator())
        case .hidden: break
        default: for child in children { child.appendMenuItems(to: menu, enabled: enabled && parentEnabled) }
        }
    }
}
