// SPDX-License-Identifier: MIT
public import CoreGraphics
public import Foundation

public enum TransitionPhase: Hashable, Sendable {
    case willAppear, identity, didDisappear

    public var isIdentity: Bool { self == .identity }
    public var value: Double {
        switch self {
        case .willAppear: -1
        case .identity: 0
        case .didDisappear: 1
        }
    }
}

public struct TransitionProperties: Sendable {
    public var hasMotion: Bool
    public init(hasMotion: Bool = true) { self.hasMotion = hasMotion }
}

public struct _Transition_ContentTransition {
    fileprivate var hasEffect = false
}

public protocol Transition {
    associatedtype Body: View
    typealias Content = PlaceholderContentView<Self>
    @MainActor @ViewBuilder func body(content: Content, phase: TransitionPhase) -> Body
    static var properties: TransitionProperties { get }
    func _makeContentTransition(transition: inout _Transition_ContentTransition)
}

extension Transition {
    public static var properties: TransitionProperties { TransitionProperties() }
    public func _makeContentTransition(transition: inout _Transition_ContentTransition) {
        transition.hasEffect = false
    }
}

public struct PlaceholderContentView<Source>: PrimitiveView {
    fileprivate let node: LayoutNode
    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        .init(view.value.value.node)
    }
}

public struct IdentityTransition: Transition {
    public init() {}
    public static var properties: TransitionProperties { .init(hasMotion: false) }
    public func body(content: Content, phase: TransitionPhase) -> Content { content }
}

private struct OpacityTransition: Transition {
    func body(content: Content, phase: TransitionPhase) -> some View {
        content.opacity(phase.isIdentity ? 1 : 0)
    }
}

private struct EdgeTranslation: LayoutNodeModifier, Animatable {
    let edge: Edge
    var animatableData: CGFloat
    static func nodeKind(_ modifier: _GraphValue<Self>, inputs: _ViewInputs) -> LayoutNode.Kind {
        let effect = inputs.context.animatedSource(modifier, path: inputs.path).value.value
        return .transform { rect, direction in
            let amount = effect.animatableData
            switch effect.edge {
            case .leading: return CGAffineTransformMakeTranslation((direction == .leftToRight ? -rect.width : rect.width) * amount, 0)
            case .trailing: return CGAffineTransformMakeTranslation((direction == .leftToRight ? rect.width : -rect.width) * amount, 0)
            case .top: return CGAffineTransformMakeTranslation(0, -rect.height * amount)
            case .bottom: return CGAffineTransformMakeTranslation(0, rect.height * amount)
            }
        }
    }
}

public struct MoveTransition: Transition {
    public var edge: Edge
    public init(edge: Edge) { self.edge = edge }
    public func body(content: Content, phase: TransitionPhase) -> some View {
        content.modifier(EdgeTranslation(edge: edge, animatableData: phase.isIdentity ? 0 : 1))
    }
}

private struct TransitionEffect {
    // The outer optional distinguishes an explicit .animation(nil) from the inherited transaction.
    var animation: Animation??
    var render: (LayoutNode, TransitionPhase, _ViewInputs) -> LayoutNode
}

private final class TransitionPair {
    let insertion: TransitionEffect
    let removal: TransitionEffect
    init(_ insertion: TransitionEffect, _ removal: TransitionEffect) {
        self.insertion = insertion
        self.removal = removal
    }
}

public struct AnyTransition {
    fileprivate var effects: TransitionPair

    public init<T: Transition>(_ transition: T) {
        let effect = TransitionEffect { input, phase, inputs in
            let value = MainActor.assumeIsolated {
                transition.body(content: .init(node: input), phase: phase)
            }
            let view = inputs.context.source(value, path: inputs.path)
            return T.Body._makeView(view: view, inputs: inputs).node
        }
        effects = TransitionPair(effect, effect)
    }

    private init(_ insertion: TransitionEffect, _ removal: TransitionEffect) {
        effects = TransitionPair(insertion, removal)
    }

    public static var identity: Self { .init(IdentityTransition()) }
    public static var opacity: Self { .init(OpacityTransition()) }
    public static func move(edge: Edge) -> Self { .init(MoveTransition(edge: edge)) }
    public static func asymmetric(insertion: Self, removal: Self) -> Self {
        Self(insertion.effects.insertion, removal.effects.removal)
    }

    public func animation(_ animation: Animation?) -> Self {
        var insert = effects.insertion, remove = effects.removal
        insert.animation = .some(animation)
        remove.animation = .some(animation)
        return Self(insert, remove)
    }
}

public struct TransitionTraitKey: _ViewTraitKey {
    public static var defaultValue: AnyTransition { .opacity }
}

extension View {
    nonisolated public func transition(_ transition: AnyTransition) -> some View {
        _trait(TransitionTraitKey.self, transition)
    }
}

private struct MountedTransition {
    let transition: AnyTransition
    let node: LayoutNode
    let index: Int
    let key: String
    var started: Double?
    var animation: Animation?
}

private final class TransitionGroup: MountedLocation {
    var mounted: [MountedTransition] = []
    var leaving: [MountedTransition] = []
    var branch = ""
    func detach() {
        mounted.removeAll()
        leaving.removeAll()
    }
}

extension HostingContext {
    func transitionNodes(_ nodes: [LayoutNode], branch: String, at path: String) -> [LayoutNode] {
        let key = path + "#transition"
        let trait = ObjectIdentifier(TransitionTraitKey.self)
        let animationAtChange = animation
        guard locations[key] != nil || nodes.contains(where: { $0.viewTraits[trait] != nil }) else {
            return nodes
        }
        active.insert(path)
        let group = (locations[key] as? TransitionGroup) ?? TransitionGroup()
        locations[key] = group
        let now = NSProcessInfo().systemUptime
        let changed = group.branch != branch

        if changed {
            for var previous in group.mounted {
                let effect = previous.transition.effects.removal
                guard let animation = effect.animation ?? animationAtChange, animation.duration > 0 else { continue }
                previous.started = now
                previous.animation = animation
                group.leaving.append(previous)
            }
            group.branch = branch
        }

        func render(_ entry: MountedTransition, effect: TransitionEffect, phases: [TransitionPhase]) -> LayoutNode {
            let saved = self.animation
            defer { self.animation = saved }
            self.animation = entry.animation
            let inputs = _ViewInputs(context: self, path: entry.key)
            var result = entry.node
            for phase in phases { result = effect.render(entry.node, phase, inputs) }
            return result
        }
        var visible = nodes
        var mounted: [MountedTransition] = []
        for (index, node) in nodes.enumerated() {
            guard let transition = node.viewTraits[trait] as? AnyTransition else { continue }
            let itemKey = path + "/transition/" + branch + "/" + String(index)
            let old = changed ? nil : group.mounted.first { $0.index == index }
            var entry = MountedTransition(transition: transition, node: node, index: index, key: itemKey,
                                          started: old?.started, animation: old?.animation)
            let effect = transition.effects.insertion
            if changed, let animation = effect.animation ?? animationAtChange, animation.duration > 0 {
                entry.started = now
                entry.animation = animation
                group.leaving.removeAll { $0.key == itemKey }
            }
            let starts = entry.started == now && changed
            visible[index] = render(entry, effect: effect, phases: starts ? [.willAppear, .identity] : [.identity])
            mounted.append(entry)
        }
        group.mounted = mounted

        group.leaving.removeAll { now >= ($0.started ?? now) + ($0.animation?.duration ?? 0) }
        for entry in group.leaving {
            let start = entry.started == now && changed
            let result = render(entry, effect: entry.transition.effects.removal,
                                phases: start ? [.identity, .didDisappear] : [.didDisappear])
            let outgoing = LayoutNode(.hitTesting(false), children: [result])
            // Keep the outgoing node alive through the last frame, even for an identity removal.
            isAnimating = true
            if visible.indices.contains(entry.index) {
                visible[entry.index] = LayoutNode(.overlay(.center), children: [outgoing, visible[entry.index]])
            } else {
                visible.append(outgoing)
            }
        }
        return visible
    }
}
