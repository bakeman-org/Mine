// SPDX-License-Identifier: MIT
@_exported import Foundation

#if canImport(Combine)
import Combine

@available(macOS 10.15, iOS 13.0, tvOS 13.0, watchOS 6.0, *)
public protocol _KeyValueCodingAndObservingPublishing {}

@available(macOS 10.15, iOS 13.0, tvOS 13.0, watchOS 6.0, *)
extension NSObject: _KeyValueCodingAndObservingPublishing {}

@available(macOS 10.15, iOS 13.0, tvOS 13.0, watchOS 6.0, *)
extension _KeyValueCodingAndObservingPublishing where Self: NSObject {
    public func publisher<Value>(
        for keyPath: KeyPath<Self, Value>,
        options: NSKeyValueObservingOptions = [.initial, .new]
    ) -> NSObject.KeyValueObservingPublisher<Self, Value> {
        NSObject.KeyValueObservingPublisher(object: self, keyPath: keyPath, options: options)
    }
}

@available(macOS 10.15, iOS 13.0, tvOS 13.0, watchOS 6.0, *)
extension NSObject {
    public struct KeyValueObservingPublisher<Subject: NSObject, Value>: Equatable {
        public let object: Subject
        public let keyPath: KeyPath<Subject, Value>
        public let options: NSKeyValueObservingOptions

        public init(object: Subject, keyPath: KeyPath<Subject, Value>,
                    options: NSKeyValueObservingOptions) {
            self.object = object
            self.keyPath = keyPath
            self.options = options
        }

        public static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.object === rhs.object && lhs.keyPath == rhs.keyPath && lhs.options == rhs.options
        }
    }
}

@available(macOS 10.15, iOS 13.0, tvOS 13.0, watchOS 6.0, *)
extension NSObject.KeyValueObservingPublisher: Publisher {
    public typealias Output = Value
    public typealias Failure = Never

    public func receive<S: Subscriber>(subscriber: S) where S.Input == Value, S.Failure == Never {
        let subscription = KeyValueSubscription(object: object, keyPath: keyPath, options: options,
                                                 subscriber: subscriber)
        subscriber.receive(subscription: subscription)
    }

    public func didChange() -> Publishers.Map<Self, Void> {
        map { _ in () }
    }
}

private final class KeyValuePublisherObserver: NSObject {
    let callback: (NSObject) -> Void

    init(_ callback: @escaping (NSObject) -> Void) {
        self.callback = callback
        super.init()
    }

    override func observeValue(forKeyPath keyPath: String?, of object: Any?,
                               change: NSDictionary?, context: UnsafeMutableRawPointer?) {
        if let object = object as? NSObject {
            callback(object)
        }
    }
}

@available(macOS 10.15, iOS 13.0, tvOS 13.0, watchOS 6.0, *)
private final class KeyValueSubscription<Subject: NSObject, S: Subscriber>: Subscription
    where S.Failure == Never {
    private let lock = NSRecursiveLock()
    private weak var subject: Subject?
    private var observer: KeyValuePublisherObserver?
    private let path: String
    private var subscriber: S?
    private var demand: Subscribers.Demand = .none
    private var initial: S.Input?
    private var waitingForInitial: Bool

    init(object: Subject, keyPath: KeyPath<Subject, S.Input>, options: NSKeyValueObservingOptions,
         subscriber: S) {
        guard let path = keyPath._kvcKeyPathString else {
            preconditionFailure("Key path must identify an Objective-C property")
        }
        subject = object
        self.path = path
        self.subscriber = subscriber
        waitingForInitial = options.contains(.initial)
        let observer = KeyValuePublisherObserver { [weak self] object in
            guard let object = object as? Subject else { return }
            self?.publish(object[keyPath: keyPath])
        }
        self.observer = observer
        object.addObserver(observer, forKeyPath: path, options: options, context: nil)
    }

    deinit {
        cancel()
    }

    func request(_ additional: Subscribers.Demand) {
        guard additional > .none else { return }
        lock.lock()
        defer { lock.unlock() }
        guard subscriber != nil else { return }
        demand = demand + additional
        if let value = initial {
            initial = nil
            send(value)
        }
    }

    func cancel() {
        lock.lock()
        let observation = observer
        observer = nil
        subscriber = nil
        initial = nil
        lock.unlock()
        if let observation, let subject {
            subject.removeObserver(observation, forKeyPath: path, context: nil)
        }
    }

    private func publish(_ value: S.Input) {
        lock.lock()
        defer { lock.unlock() }
        if waitingForInitial {
            waitingForInitial = false
            if demand == .none {
                initial = .some(value)
                return
            }
        }
        send(value)
    }

    private func send(_ value: S.Input) {
        guard demand > .none, let subscriber else { return }
        demand = demand - .max(1)
        let additional = subscriber.receive(value)
        if self.subscriber != nil { demand = demand + additional }
    }
}
#endif
