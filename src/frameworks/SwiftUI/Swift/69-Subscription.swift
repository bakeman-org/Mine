// SPDX-License-Identifier: MIT
public import Combine
import MineSwiftUIHosting
package import OpenAttributeGraphShims

@frozen public struct SubscriptionView<PublisherType, Content>: PrimitiveView
where PublisherType: Publisher, Content: View, PublisherType.Failure == Never {
    public var content: Content
    public var publisher: PublisherType
    public var action: (PublisherType.Output) -> Void

    public init(content: Content, publisher: PublisherType, action: @escaping (PublisherType.Output) -> Void) {
        self.content = content; self.publisher = publisher; self.action = action
    }

    private nonisolated static func observe(_ view: _GraphValue<Self>, inputs: _ViewInputs) {
        let value = view.value.value
        let context = inputs.context
        let key = inputs.path + "/publisher:" + String(reflecting: PublisherType.self)
        context.active.insert(key)
        let subscription: MountedSubscription<PublisherType>
        if let existing = context.records[key] as? MountedSubscription<PublisherType> { subscription = existing }
        else {
            subscription = MountedSubscription(graph: context.graph)
            context.records[key] = subscription
        }
        subscription.update(value.publisher, action: value.action)
    }

    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        observe(view, inputs: inputs)
        return Content._makeView(view: view[\.content], inputs: inputs)
    }
    nonisolated public static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs {
        observe(view, inputs: inputs.base)
        return Content._makeViewList(view: view[\.content], inputs: inputs)
    }
    nonisolated public static func _viewListCount(inputs: _ViewListCountInputs) -> Int? {
        Content._viewListCount(inputs: inputs)
    }
}

extension View {
    nonisolated public func onReceive<P: Publisher>(_ publisher: P, perform action: @escaping (P.Output) -> Void)
        -> some View where P.Failure == Never {
        SubscriptionView(content: self, publisher: publisher, action: action)
    }
}

private final class SubscriptionDelivery<Output> {
    var action: (Output) -> Void
    init(_ action: @escaping (Output) -> Void) { self.action = action }
}

private final class MountedSubscription<Source: Publisher>: MountedRecord where Source.Failure == Never {
    let subgraph: Subgraph
    private var source: Source?
    private var subscription: AnyCancellable?
    private var delivery: SubscriptionDelivery<Source.Output>?

    init(graph: Graph) { subgraph = Subgraph(graph: graph) }

    private func samePublisher(_ old: Source, _ new: Source) -> Bool {
        if Source.self is AnyObject.Type { return old as AnyObject === new as AnyObject }
        if let equatable = old as? any Equatable {
            func equals<T: Equatable>(_ value: T) -> Bool { (new as? T) == value }
            return equals(equatable)
        }
        // Non-Equatable publisher wrappers usually hold a reference plus value
        // configuration. Compare their value representation without invoking them.
        return withUnsafeBytes(of: old) { oldBytes in
            withUnsafeBytes(of: new) { $0.elementsEqual(oldBytes) }
        }
    }

    func update(_ source: Source, action: @escaping (Source.Output) -> Void) {
        if let previous = self.source, samePublisher(previous, source), let delivery {
            delivery.action = action
            return
        }
        subscription?.cancel()
        self.source = source
        let destination = SubscriptionDelivery(action)
        delivery = destination
        subscription = source.sink { [weak destination] value in
            let work = HostingScheduledWork { destination?.action(value) }
            mine_hosting_enqueue(Unmanaged.passRetained(work).toOpaque(), { context in
                Unmanaged<HostingScheduledWork>.fromOpaque(context!).takeUnretainedValue().work()
            }, { context in Unmanaged<HostingScheduledWork>.fromOpaque(context!).release() })
        }
    }

    func invalidate() {
        delivery = nil
        subscription?.cancel(); subscription = nil; source = nil
        subgraph.invalidate()
    }
}
