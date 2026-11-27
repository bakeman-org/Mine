// SPDX-License-Identifier: MIT
public import Foundation
public import CoreGraphics

@propertyWrapper public struct FocusState<Value: Hashable>: DynamicProperty {
    @State private var state: Value
    private let unfocused: Value

    private init(_ initial: Value) {
        _state = State(wrappedValue: initial)
        unfocused = initial
    }
    public init() where Value == Bool { self.init(false) }
    public init<T: Hashable>() where Value == T? { self.init(nil) }
    public var wrappedValue: Value {
        get { state }
        nonmutating set { state = newValue }
    }
    public var projectedValue: Binding { Binding(value: _state.projectedValue, unfocused: unfocused) }
    public mutating func update() { _state.update() }

    @propertyWrapper public struct Binding {
        fileprivate var value: SwiftUI.Binding<Value>
        fileprivate let unfocused: Value
        public var wrappedValue: Value {
            get { value.wrappedValue }
            nonmutating set { value.wrappedValue = newValue }
        }
        public var projectedValue: Self { self }
    }
}

package struct FocusBinding {
    let isFocused: () -> Bool
    let set: (Bool) -> Void
}

package final class FocusTarget {
    let path: String
    var enabled: Bool
    var binding: FocusBinding?
    var activate: (() -> Void)?

    init(path: String, enabled: Bool = true, binding: FocusBinding? = nil, activate: (() -> Void)? = nil) {
        self.path = path; self.enabled = enabled; self.binding = binding; self.activate = activate
    }
}

private struct FocusAttachment<Content: View>: PrimitiveView {
    let binding: FocusBinding?
    let enabled: Bool
    let content: Content
    nonisolated static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let value = view.value.value
        let enabled = value.enabled && inputs.context.environment.isEnabled
        let child = Content._makeView(view: view[\.content],
            inputs: .init(context: inputs.context, path: inputs.path + "/focus-content"))
        if let target = child.node.focusTarget {
            target.enabled = target.enabled && enabled
            if let binding = value.binding { target.binding = binding }
        } else {
            child.node.focusTarget = FocusTarget(path: inputs.path, enabled: enabled && child.node.enabled, binding: value.binding)
        }
        return child
    }
}

extension View {
    public func focusable(_ isFocusable: Bool = true) -> some View {
        FocusAttachment(binding: nil, enabled: isFocusable, content: self)
    }
    public func focused(_ condition: FocusState<Bool>.Binding) -> some View {
        focused(condition, equals: true)
    }
    public func focused<Value>(_ condition: FocusState<Value>.Binding, equals value: Value) -> some View {
        let binding = FocusBinding(isFocused: { condition.wrappedValue == value }, set: { focus in
            if focus { condition.wrappedValue = value }
            else if condition.wrappedValue == value { condition.wrappedValue = condition.unfocused }
        })
        return FocusAttachment(binding: binding, enabled: true, content: self)
    }
}

extension LayoutNode {
    func focusTargets() -> [FocusTarget] {
        if case .hidden = kind { return [] }
        let childrenTargets = children.flatMap { $0.focusTargets() }
        if let focusTarget, focusTarget.enabled { return [focusTarget] + childrenTargets }
        return childrenTargets
    }

    func focusHit(_ point: CGPoint, origin: CGPoint = .zero) -> FocusTarget? {
        let position = CGPoint(x: origin.x + frame.minX, y: origin.y + frame.minY)
        let rect = CGRect(origin: position, size: frame.size)
        guard let point = contentPoint(point, in: rect) else { return nil }
        if let focusTarget, rect.contains(point) { return focusTarget.enabled ? focusTarget : nil }
        for child in children.reversed() {
            if let target = child.focusHit(point, origin: position) { return target }
        }
        return nil
    }
}
