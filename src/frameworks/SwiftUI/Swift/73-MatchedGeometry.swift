// SPDX-License-Identifier: MIT
public import CoreGraphics
public import Foundation

@frozen @propertyWrapper public struct Namespace: DynamicProperty, Sendable {
    @usableFromInline var id: Int
    @inlinable public init() { id = 0 }
    @frozen public struct ID: Hashable, Sendable { @usableFromInline var id: Int }
    public var wrappedValue: ID { ID(id: id == 0 ? UniqueID().value : id) }

    public static func _makeProperty<V>(in buffer: inout _DynamicPropertyBuffer, container: _GraphValue<V>,
                                        fieldOffset: Int, inputs: inout _GraphInputs) {
        let existing: HostingLocation<Int>? = inputs.context.existingState(path: inputs.path, offset: fieldOffset)
        let identity = existing?.cached ?? inputs.context.state(UniqueID().value, path: inputs.path, offset: fieldOffset).cached
        buffer.updates.append { $0.advanced(by: fieldOffset).assumingMemoryBound(to: Self.self).pointee.id = identity }
    }
}

@frozen public struct MatchedGeometryProperties: OptionSet, Sendable {
    public let rawValue: UInt32
    @inlinable public init(rawValue: UInt32) { self.rawValue = rawValue }
    public static let position = Self(rawValue: 1)
    public static let size = Self(rawValue: 2)
    public static let frame: Self = [.position, .size]
}

package struct MatchedGeometryKey: Hashable {
    let id: AnyHashable
    let namespace: Namespace.ID
}

package struct MatchedGeometryInfo {
    let key: MatchedGeometryKey
    let properties: MatchedGeometryProperties
    let anchor: UnitPoint
    let source: Bool
}

@frozen public struct _MatchedGeometryEffect<ID: Hashable>: LayoutNodeModifier {
    public var id: ID
    public var namespace: Namespace.ID
    public var args: (properties: MatchedGeometryProperties, anchor: UnitPoint, isSource: Bool)

    @inlinable public init(id: ID, namespace: Namespace.ID, properties: MatchedGeometryProperties,
                           anchor: UnitPoint, isSource: Bool) {
        self.id = id
        self.namespace = namespace
        args = (properties, anchor, isSource)
    }

    static func nodeKind(_ modifier: _GraphValue<Self>, inputs: _ViewInputs) -> LayoutNode.Kind {
        let value = modifier.value.value
        inputs.context.hasMatchedGeometry = true
        return .matchedGeometry(.init(key: .init(id: AnyHashable(value.id), namespace: value.namespace),
                                      properties: value.args.properties, anchor: value.args.anchor, source: value.args.isSource))
    }
}

extension View {
    @inlinable nonisolated public func matchedGeometryEffect<ID: Hashable>(id: ID, in namespace: Namespace.ID,
        properties: MatchedGeometryProperties = .frame, anchor: UnitPoint = .center, isSource: Bool = true) -> some View {
        modifier(_MatchedGeometryEffect(id: id, namespace: namespace, properties: properties, anchor: anchor, isSource: isSource))
    }
}

extension LayoutNode {
    func resolveMatchedGeometry() {
        var sources: [MatchedGeometryKey: CGRect] = [:]
        var destinations: [(LayoutNode, CGRect, MatchedGeometryInfo)] = []
        func collect(_ node: LayoutNode, origin: CGPoint) {
            let rect = CGRectOffset(node.frame, origin.x, origin.y)
            if case let .matchedGeometry(info) = node.kind {
                node.matchedTransform = nil
                if info.source { sources[info.key] = sources[info.key] ?? rect }
                else { destinations.append((node, rect, info)) }
            }
            for child in node.children { collect(child, origin: rect.origin) }
        }
        collect(self, origin: .zero)
        for (node, original, info) in destinations {
            guard let source = sources[info.key], original.width > 0, original.height > 0 else { continue }
            let position = info.properties.contains(.position), size = info.properties.contains(.size)
            let x = node.direction == .leftToRight ? info.anchor.x : 1 - info.anchor.x
            let y = info.anchor.y
            let ax = original.minX + x * original.width, ay = original.minY + y * original.height
            let px = position ? source.minX + x * source.width : ax
            let py = position ? source.minY + y * source.height : ay
            let sx = size ? source.width / original.width : 1, sy = size ? source.height / original.height : 1
            node.matchedTransform = CGAffineTransform(a: sx, b: 0, c: 0, d: sy, tx: px - sx * ax, ty: py - sy * ay)
        }
    }
}
