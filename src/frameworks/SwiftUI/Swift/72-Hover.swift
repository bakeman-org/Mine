// SPDX-License-Identifier: MIT
public import CoreGraphics

@frozen public struct _HoverRegionModifier: LayoutNodeModifier {
    public let callback: (Bool) -> Void
    @inlinable public init(_ callback: @escaping (Bool) -> Void) { self.callback = callback }

    static func nodeKind(_ modifier: _GraphValue<Self>, inputs: _ViewInputs) -> LayoutNode.Kind {
        .hover(inputs.path, modifier.value.value.callback)
    }
}

extension View {
    @inlinable nonisolated public func onHover(perform action: @escaping (Bool) -> Void) -> some View {
        modifier(_HoverRegionModifier(action))
    }
}

extension LayoutNode {
    func hasHoverRegions() -> Bool {
        if case .hidden = kind { return false }
        if case .hover = kind { return true }
        return children.contains { $0.hasHoverRegions() }
    }

    func hoveredRegions(at point: CGPoint, origin: CGPoint = .zero, branch: String = "",
                        into regions: inout [String: (Bool) -> Void]) {
        let position = CGPoint(x: origin.x + frame.minX, y: origin.y + frame.minY)
        let bounds = CGRect(origin: position, size: frame.size)
        guard let point = contentPoint(point, in: bounds) else { return }
        if case let .hover(path, callback) = kind, bounds.contains(point) { regions[path + branch] = callback }
        for (index, child) in children.enumerated() {
            child.hoveredRegions(at: point, origin: position, branch: branch + "/\(index)", into: &regions)
        }
    }
}
