// SPDX-License-Identifier: MIT
public import Foundation
public import CoreGraphics
public import AppKit
#if MINE_HAS_SWIFT_UTI
public import UniformTypeIdentifiers
#endif

public enum DropOperation: Hashable, Sendable {
    case cancel, forbidden, copy, move
}

public struct DropProposal: Sendable {
    public let operation: DropOperation
    public init(operation: DropOperation) { self.operation = operation }
}

public struct DropInfo {
    public let location: CGPoint
    let providers: [NSItemProvider]

    public func itemProviders(for types: [String]) -> [NSItemProvider] {
        providers.filter { item in types.contains { _cocoaBoolValue(item.hasItemConforming(toTypeIdentifier: $0)) } }
    }
    public func hasItemsConforming(to types: [String]) -> Bool {
        providers.contains { item in types.contains { _cocoaBoolValue(item.hasItemConforming(toTypeIdentifier: $0)) } }
    }
#if MINE_HAS_SWIFT_UTI
    public func itemProviders(for types: [UTType]) -> [NSItemProvider] {
        itemProviders(for: types.map(\.identifier))
    }
    public func hasItemsConforming(to types: [UTType]) -> Bool {
        hasItemsConforming(to: types.map(\.identifier))
    }
#endif
}

@MainActor @preconcurrency public protocol DropDelegate {
    func validateDrop(info: DropInfo) -> Bool
    func performDrop(info: DropInfo) -> Bool
    func dropEntered(info: DropInfo)
    func dropUpdated(info: DropInfo) -> DropProposal?
    func dropExited(info: DropInfo)
}

extension DropDelegate {
    public func validateDrop(info: DropInfo) -> Bool { true }
    public func dropEntered(info: DropInfo) {}
    public func dropUpdated(info: DropInfo) -> DropProposal? { nil }
    public func dropExited(info: DropInfo) {}
}

struct DropTarget {
    let path: String
    let types: [String]
    let delegate: any DropDelegate
}

private struct DropView<Content: View>: PrimitiveView {
    let content: Content
    let types: [String]
    let delegate: any DropDelegate

    nonisolated static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let value = view.value.value
        let child = Content._makeView(view: view[\.content], inputs:
            .init(context: inputs.context, path: inputs.path + "/drop-content")).node
        // The wrapper preserves nested drop targets when modifiers are chained.
        let node = LayoutNode(.overlay(.center), children: [child])
        node.dropTarget = DropTarget(path: inputs.path, types: value.types, delegate: value.delegate)
        return .init(node)
    }
}

extension View {
    nonisolated public func onDrop(of supportedTypes: [String], delegate: any DropDelegate) -> some View {
        DropView(content: self, types: supportedTypes, delegate: delegate)
    }
#if MINE_HAS_SWIFT_UTI
    nonisolated public func onDrop(of supportedContentTypes: [UTType], delegate: any DropDelegate) -> some View {
        DropView(content: self, types: supportedContentTypes.map(\.identifier), delegate: delegate)
    }
#endif
}

extension LayoutNode {
    func collectDropTypes(into types: inout Set<String>) {
        if let target = dropTarget { types.formUnion(target.types) }
        for child in children { child.collectDropTypes(into: &types) }
    }

    func dropHit(_ point: CGPoint, origin: CGPoint = .zero, providers: [NSItemProvider]) -> (DropTarget, DropInfo)? {
        let rect = CGRectOffset(frame, origin.x, origin.y)
        guard enabled, let point = contentPoint(point, in: rect) else { return nil }
        for child in children.reversed() {
            if let hit = child.dropHit(point, origin: rect.origin, providers: providers) { return hit }
        }
        guard let target = dropTarget, rect.contains(point) else { return nil }
        let info = DropInfo(location: CGPoint(x: point.x - rect.minX, y: point.y - rect.minY), providers: providers)
        return info.hasItemsConforming(to: target.types) ? (target, info) : nil
    }
}

final class HostingDropSession {
    private var destination: (DropTarget, DropInfo)?
    private var operation: UInt = NSDragOperationNone

    @MainActor func event(_ phase: UInt32, point: CGPoint, providers: [NSItemProvider], node: LayoutNode?) -> UInt {
        if phase == 2 {
            leave()
            return NSDragOperationNone
        }
        guard let (target, info) = node?.dropHit(point, providers: providers) else {
            leave()
            return NSDragOperationNone
        }
        if destination?.0.path != target.path {
            leave()
            guard target.delegate.validateDrop(info: info) else { return NSDragOperationNone }
            target.delegate.dropEntered(info: info)
            operation = NSDragOperationCopy
        }
        destination = (target, info)
        if phase == 3 {
            let accepted = operation != NSDragOperationNone && target.delegate.performDrop(info: info)
            destination = nil
            return accepted ? operation : NSDragOperationNone
        }
        if let proposal = target.delegate.dropUpdated(info: info) {
            switch proposal.operation {
            case .cancel, .forbidden: operation = NSDragOperationNone
            case .copy: operation = NSDragOperationCopy
            case .move: operation = NSDragOperationMove
            }
        }
        return operation
    }

    @MainActor private func leave() {
        if let (target, info) = destination { target.delegate.dropExited(info: info) }
        destination = nil
        operation = NSDragOperationNone
    }
}

private struct DragSourceView<Content: View>: PrimitiveView {
    var content: Content
    var provider: () -> NSItemProvider
    nonisolated static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let result = Content._makeView(view: view[\.content], inputs: .init(context: inputs.context,
                                                                          path: inputs.path + "/drag-content"))
        result.node.dragSource = view.value.value.provider
        return result
    }
}
extension View {
    nonisolated public func onDrag(_ data: @escaping () -> NSItemProvider) -> some View {
        DragSourceView(content:self, provider:data)
    }
}
extension LayoutNode {
    func provider(at point: CGPoint, origin: CGPoint = .zero) -> NSItemProvider? {
        let rect = CGRectOffset(frame,origin.x,origin.y)
        guard enabled, let point = contentPoint(point,in:rect) else { return nil }
        for child in children.reversed() {
            if let provider = child.provider(at:point, origin:rect.origin) { return provider }
        }
        return rect.contains(point) ? dragSource?() : nil
    }
}
