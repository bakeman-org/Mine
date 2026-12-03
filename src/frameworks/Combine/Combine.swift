// SPDX-License-Identifier: MIT
// General Combine subset. Values are delivered on the subscriber's queue:
// the caller thread unless receive(on:) names another dispatch queue.
// This is not an Apple ABI claim and does not replace the optional OpenCombine build.

@_silgen_name("mine_combine_lock_create")
func mine_combine_lock_create() -> UnsafeMutableRawPointer?
@_silgen_name("mine_combine_lock")
func mine_combine_lock(_ lock: UnsafeMutableRawPointer?)
@_silgen_name("mine_combine_unlock")
func mine_combine_unlock(_ lock: UnsafeMutableRawPointer?)
@_silgen_name("mine_combine_lock_destroy")
func mine_combine_lock_destroy(_ lock: UnsafeMutableRawPointer?)
@_silgen_name("mine_combine_deliver")
func mine_combine_deliver(_ queue: UnsafeMutableRawPointer?, _ context: UnsafeMutableRawPointer?,
                          _ work: @convention(c) (UnsafeMutableRawPointer?) -> Void,
                          _ release: @convention(c) (UnsafeMutableRawPointer?) -> Void)
@_silgen_name("mine_combine_note_object_will_change")
func mine_combine_note_object_will_change(_ object: UnsafeMutableRawPointer?)
@_silgen_name("mine_combine_main_queue")
func mine_combine_main_queue() -> UnsafeMutableRawPointer?
@_silgen_name("mine_combine_global_queue")
func mine_combine_global_queue() -> UnsafeMutableRawPointer?
@_silgen_name("mine_combine_queue_create")
func mine_combine_queue_create(_ label: UnsafePointer<CChar>?) -> UnsafeMutableRawPointer?
@_silgen_name("mine_combine_queue_release")
func mine_combine_queue_release(_ queue: UnsafeMutableRawPointer?)
@_silgen_name("objc_getAssociatedObject")
func mine_objc_getAssociatedObject(_ object: AnyObject, _ key: UnsafeRawPointer) -> AnyObject?
@_silgen_name("objc_setAssociatedObject")
func mine_objc_setAssociatedObject(_ object: AnyObject, _ key: UnsafeRawPointer, _ value: AnyObject?, _ policy: UInt)

final class CombineLock {
    let raw: UnsafeMutableRawPointer
    init() {
        guard let created = mine_combine_lock_create() else { fatalError("Combine lock failed") }
        raw = created
    }
    func sync<T>(_ body: () -> T) -> T {
        mine_combine_lock(raw)
        defer { mine_combine_unlock(raw) }
        return body()
    }
    deinit { mine_combine_lock_destroy(raw) }
}

public final class CombineQueue {
    let raw: UnsafeMutableRawPointer?
    private let owned: Bool
    init(raw: UnsafeMutableRawPointer?, owned: Bool) { self.raw = raw; self.owned = owned }
    public static let caller = CombineQueue(raw: nil, owned: false)
    public static let main = CombineQueue(raw: mine_combine_main_queue(), owned: false)
    public static let global = CombineQueue(raw: mine_combine_global_queue(), owned: false)
    public init(label: String) { raw = label.withCString { mine_combine_queue_create($0) }; owned = true }
    func schedule(_ work: @escaping () -> Void) {
        let box = Unmanaged.passRetained(WorkBox(work))
        mine_combine_deliver(raw, box.toOpaque(), { pointer in
            Unmanaged<WorkBox>.fromOpaque(pointer!).takeUnretainedValue().work()
        }, { pointer in
            Unmanaged<WorkBox>.fromOpaque(pointer!).release()
        })
    }
    deinit { if owned { mine_combine_queue_release(raw) } }
}

private final class WorkBox {
    let work: () -> Void
    init(_ work: @escaping () -> Void) { self.work = work }
}

public protocol Cancellable {
    func cancel()
}

public final class AnyCancellable: Cancellable, Hashable {
    private var cancelBody: (() -> Void)?
    private let lock = CombineLock()
    public init(_ cancel: @escaping () -> Void) { cancelBody = cancel }
    public init<C: Cancellable>(_ cancellable: C) { cancelBody = { cancellable.cancel() } }
    public func cancel() {
        let body = lock.sync { () -> (() -> Void)? in
            let current = cancelBody
            cancelBody = nil
            return current
        }
        body?()
    }
    public func store(in set: inout Set<AnyCancellable>) { set.insert(self) }
    public static func == (lhs: AnyCancellable, rhs: AnyCancellable) -> Bool { lhs === rhs }
    public func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
    deinit { cancel() }
}

extension AnyCancellable {
    public convenience init<C: Cancellable>(_ cancellable: C?) {
        if let cancellable { self.init(cancellable) } else { self.init {} }
    }
}

public protocol Subscription: Cancellable {
    func request(_ demand: Subscribers.Demand)
}

public protocol Subscriber: AnyObject {
    associatedtype Input
    associatedtype Failure: Error
    func receive(subscription: Subscription)
    func receive(_ input: Input) -> Subscribers.Demand
    func receive(completion: Subscribers.Completion<Failure>)
}

public protocol Publisher {
    associatedtype Output
    associatedtype Failure: Error
    func receive<S: Subscriber>(subscriber: S) where S.Input == Output, S.Failure == Failure
}

public protocol ConnectablePublisher: Publisher {
    func connect() -> any Cancellable
}

public struct CombineIdentifier: Hashable {
    private final class Token {}
    private let token = Token()
    public init() {}
    public static func == (lhs: CombineIdentifier, rhs: CombineIdentifier) -> Bool { lhs.token === rhs.token }
    public func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(token)) }
}

public protocol Subject: AnyObject, Publisher {
    func send(_ value: Output)
    func send(completion: Subscribers.Completion<Failure>)
}

public enum Subscribers {
    public struct Demand: Equatable, Comparable, ExpressibleByIntegerLiteral, AdditiveArithmetic {
        public var rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue < 0 ? 0 : rawValue }
        public init(integerLiteral value: Int) { self.init(rawValue: value) }
        public static let none = Demand(rawValue: 0)
        public static let unlimited = Demand(rawValue: .max)
        public static func max(_ value: Int) -> Demand { Demand(rawValue: value) }
        public static func + (lhs: Demand, rhs: Demand) -> Demand {
            if lhs.rawValue == .max || rhs.rawValue == .max { return .unlimited }
            let (sum, overflow) = lhs.rawValue.addingReportingOverflow(rhs.rawValue)
            return Demand(rawValue: overflow ? .max : sum)
        }
        public static func - (lhs: Demand, rhs: Demand) -> Demand {
            if lhs.rawValue == .max { return .unlimited }
            return Demand(rawValue: lhs.rawValue - rhs.rawValue)
        }
        public static func < (lhs: Demand, rhs: Demand) -> Bool { lhs.rawValue < rhs.rawValue }
        public static var zero: Demand { .none }
    }
    public enum Completion<Failure: Error> {
        case finished
        case failure(Failure)
    }
}

final class LiveSubscription<Downstream: Subscriber>: Subscription {
    let downstream: Downstream
    let queue: CombineQueue
    let lock = CombineLock()
    var demand = Subscribers.Demand.none
    var requested = false
    var cancelled = false
    var completed = false
    var onRequest: ((Subscribers.Demand) -> Void)?
    init(_ downstream: Downstream, queue: CombineQueue) { self.downstream = downstream; self.queue = queue }
    func request(_ next: Subscribers.Demand) {
        let callback = lock.sync { () -> ((Subscribers.Demand) -> Void)? in
            if cancelled || completed { return nil }
            requested = true
            demand = demand + next
            return onRequest
        }
        callback?(next)
    }
    func cancel() { lock.sync { cancelled = true; onRequest = nil } }
    func offer(_ value: Downstream.Input) {
        let shouldSend = lock.sync { () -> Bool in
            if cancelled || completed || demand == .none { return false }
            if demand != .unlimited { demand = demand - .max(1) }
            return true
        }
        guard shouldSend else { return }
        queue.schedule {
            let more = self.downstream.receive(value)
            if more > .none { self.request(more) }
        }
    }
    func complete(_ completion: Subscribers.Completion<Downstream.Failure>) {
        let shouldSend = lock.sync { () -> Bool in
            if cancelled || completed { return false }
            completed = true
            return true
        }
        guard shouldSend else { return }
        queue.schedule { self.downstream.receive(completion: completion) }
    }
}

public extension Publisher {
    func sink(receiveCompletion: @escaping (Subscribers.Completion<Failure>) -> Void,
              receiveValue: @escaping (Output) -> Void) -> AnyCancellable {
        let subscriber = ClosureSubscriber(completion: receiveCompletion, value: receiveValue)
        receive(subscriber: subscriber)
        return AnyCancellable(subscriber)
    }
    func map<T>(_ transform: @escaping (Output) -> T) -> Publishers.Map<Self, T> {
        Publishers.Map(upstream: self, transform: transform)
    }
    func compactMap<T>(_ transform: @escaping (Output) -> T?) -> Publishers.CompactMap<Self, T> {
        Publishers.CompactMap(upstream: self, transform: transform)
    }
    func dropFirst(_ count: Int = 1) -> Publishers.Drop<Self> {
        Publishers.Drop(upstream: self, count: count)
    }
    func combineLatest<Other: Publisher>(_ other: Other) -> Publishers.CombineLatest<Self, Other> where Failure == Other.Failure {
        Publishers.CombineLatest(self, other)
    }
    func flatMap<New: Publisher>(maxPublishers: Subscribers.Demand = .unlimited,
                                 _ transform: @escaping (Output) -> New) -> Publishers.FlatMap<Self, New>
        where Failure == New.Failure {
        Publishers.FlatMap(upstream: self, maxPublishers: maxPublishers, transform: transform)
    }
    func eraseToAnyPublisher() -> AnyPublisher<Output, Failure> { AnyPublisher(self) }
    func receive(on queue: CombineQueue) -> Publishers.ReceiveOn<Self> { Publishers.ReceiveOn(upstream: self, queue: queue) }
}

public extension Publisher where Failure == Never {
    func sink(receiveValue: @escaping (Output) -> Void) -> AnyCancellable {
        sink(receiveCompletion: { _ in }, receiveValue: receiveValue)
    }
    func assign(to published: inout Published<Output>.Publisher) -> AnyCancellable {
        let subject = published.subject
        return sink { subject.send($0) }
    }
}

private final class ClosureSubscriber<Input, Failure: Error>: Subscriber, Cancellable {
    let completion: (Subscribers.Completion<Failure>) -> Void
    let value: (Input) -> Void
    var subscription: Subscription?
    init(completion: @escaping (Subscribers.Completion<Failure>) -> Void, value: @escaping (Input) -> Void) {
        self.completion = completion
        self.value = value
    }
    func receive(subscription: Subscription) {
        self.subscription = subscription
        subscription.request(.unlimited)
    }
    func receive(_ input: Input) -> Subscribers.Demand { value(input); return .none }
    func receive(completion: Subscribers.Completion<Failure>) { self.completion(completion) }
    func cancel() { subscription?.cancel(); subscription = nil }
}

public struct Just<Output>: Publisher {
    public typealias Failure = Never
    public let output: Output
    public init(_ output: Output) { self.output = output }
    public func receive<S: Subscriber>(subscriber: S) where S.Input == Output, S.Failure == Never {
        let subscription = LiveSubscription(subscriber, queue: .caller)
        subscription.onRequest = { [output] demand in
            if demand > .none {
                subscription.offer(output)
                subscription.complete(.finished)
            }
        }
        subscriber.receive(subscription: subscription)
    }
}

public final class PassthroughSubject<Output, Failure: Error>: Subject {
    private let lock = CombineLock()
    private var subscriptions: [LiveSubscription<AnySubscriber<Output, Failure>>] = []
    private var completion: Subscribers.Completion<Failure>?
    public init() {}
    public func receive<S: Subscriber>(subscriber: S) where S.Input == Output, S.Failure == Failure {
        let box = AnySubscriber(subscriber)
        let subscription = LiveSubscription(box, queue: .caller)
        let done = lock.sync { () -> Subscribers.Completion<Failure>? in
            if completion == nil { subscriptions.append(subscription) }
            return completion
        }
        subscriber.receive(subscription: subscription)
        if let done { subscription.complete(done) }
    }
    public func send(_ value: Output) {
        let targets = lock.sync { completion == nil ? subscriptions : [] }
        for target in targets { target.offer(value) }
    }
    public func send(completion next: Subscribers.Completion<Failure>) {
        let targets = lock.sync { () -> [LiveSubscription<AnySubscriber<Output, Failure>>] in
            if completion != nil { return [] }
            completion = next
            return subscriptions
        }
        for target in targets { target.complete(next) }
    }
}

public final class CurrentValueSubject<Output, Failure: Error>: Subject {
    private let lock = CombineLock()
    private var current: Output
    private var subscriptions: [LiveSubscription<AnySubscriber<Output, Failure>>] = []
    private var completion: Subscribers.Completion<Failure>?
    public var value: Output {
        get { lock.sync { current } }
        set { send(newValue) }
    }
    public init(_ value: Output) { current = value }
    public func receive<S: Subscriber>(subscriber: S) where S.Input == Output, S.Failure == Failure {
        let box = AnySubscriber(subscriber)
        let subscription = LiveSubscription(box, queue: .caller)
        let snapshot = lock.sync { () -> (Output, Subscribers.Completion<Failure>?) in
            if completion == nil { subscriptions.append(subscription) }
            return (current, completion)
        }
        subscription.onRequest = { demand in
            if demand > .none { subscription.offer(snapshot.0) }
        }
        subscriber.receive(subscription: subscription)
        if let done = snapshot.1 { subscription.complete(done) }
    }
    public func send(_ value: Output) {
        let targets = lock.sync { () -> [LiveSubscription<AnySubscriber<Output, Failure>>] in
            current = value
            return completion == nil ? subscriptions : []
        }
        for target in targets { target.offer(value) }
    }
    public func send(completion next: Subscribers.Completion<Failure>) {
        let targets = lock.sync { () -> [LiveSubscription<AnySubscriber<Output, Failure>>] in
            if completion != nil { return [] }
            completion = next
            return subscriptions
        }
        for target in targets { target.complete(next) }
    }
}

public final class AnySubscriber<Input, Failure: Error>: Subscriber {
    private let subscriptionBody: (Subscription) -> Void
    private let valueBody: (Input) -> Subscribers.Demand
    private let completionBody: (Subscribers.Completion<Failure>) -> Void
    public init<S: Subscriber>(_ subscriber: S) where S.Input == Input, S.Failure == Failure {
        subscriptionBody = { subscriber.receive(subscription: $0) }
        valueBody = { subscriber.receive($0) }
        completionBody = { subscriber.receive(completion: $0) }
    }
    public func receive(subscription: Subscription) { subscriptionBody(subscription) }
    public func receive(_ input: Input) -> Subscribers.Demand { valueBody(input) }
    public func receive(completion: Subscribers.Completion<Failure>) { completionBody(completion) }
}

public struct AnyPublisher<Output, Failure: Error>: Publisher {
    private let body: (AnySubscriber<Output, Failure>) -> Void
    public init<P: Publisher>(_ publisher: P) where P.Output == Output, P.Failure == Failure {
        body = { publisher.receive(subscriber: $0) }
    }
    public func receive<S: Subscriber>(subscriber: S) where S.Input == Output, S.Failure == Failure {
        body(AnySubscriber(subscriber))
    }
}

public enum Publishers {
    public struct Map<Upstream: Publisher, Output>: Publisher {
        public typealias Failure = Upstream.Failure
        public let upstream: Upstream
        public let transform: (Upstream.Output) -> Output
        public func receive<S: Subscriber>(subscriber: S) where S.Input == Output, S.Failure == Failure {
            upstream.receive(subscriber: MapSubscriber(downstream: subscriber, transform: transform))
        }
    }
    public struct CompactMap<Upstream: Publisher, Output>: Publisher {
        public typealias Failure = Upstream.Failure
        public let upstream: Upstream
        public let transform: (Upstream.Output) -> Output?
        public func receive<S: Subscriber>(subscriber: S) where S.Input == Output, S.Failure == Failure {
            upstream.receive(subscriber: CompactSubscriber(downstream: subscriber, transform: transform))
        }
    }
    public struct Drop<Upstream: Publisher>: Publisher {
        public typealias Output = Upstream.Output
        public typealias Failure = Upstream.Failure
        public let upstream: Upstream
        public let count: Int
        public func receive<S: Subscriber>(subscriber: S) where S.Input == Output, S.Failure == Failure {
            upstream.receive(subscriber: DropSubscriber(downstream: subscriber, remaining: count))
        }
    }
    public struct CombineLatest<A: Publisher, B: Publisher>: Publisher where A.Failure == B.Failure {
        public typealias Output = (A.Output, B.Output)
        public typealias Failure = A.Failure
        public let a: A
        public let b: B
        public init(_ a: A, _ b: B) { self.a = a; self.b = b }
        public func receive<S: Subscriber>(subscriber: S) where S.Input == Output, S.Failure == Failure {
            let gate = LatestGate(downstream: subscriber)
            a.receive(subscriber: gate.left)
            b.receive(subscriber: gate.right)
        }
    }
    public struct FlatMap<Upstream: Publisher, New: Publisher>: Publisher where Upstream.Failure == New.Failure {
        public typealias Output = New.Output
        public typealias Failure = Upstream.Failure
        public let upstream: Upstream
        public let maxPublishers: Subscribers.Demand
        public let transform: (Upstream.Output) -> New
        public func receive<S: Subscriber>(subscriber: S) where S.Input == Output, S.Failure == Failure {
            upstream.receive(subscriber: FlatSubscriber(downstream: subscriber, maxPublishers: maxPublishers, transform: transform))
        }
    }
    public struct ReceiveOn<Upstream: Publisher>: Publisher {
        public typealias Output = Upstream.Output
        public typealias Failure = Upstream.Failure
        public let upstream: Upstream
        public let queue: CombineQueue
        public func receive<S: Subscriber>(subscriber: S) where S.Input == Output, S.Failure == Failure {
            let bridge = ReceiveSubscriber(downstream: subscriber, queue: queue)
            upstream.receive(subscriber: bridge)
        }
    }
}

private final class MapSubscriber<Downstream: Subscriber, Input>: Subscriber {
    typealias Failure = Downstream.Failure
    let downstream: Downstream
    let transform: (Input) -> Downstream.Input
    init(downstream: Downstream, transform: @escaping (Input) -> Downstream.Input) {
        self.downstream = downstream; self.transform = transform
    }
    func receive(subscription: Subscription) { downstream.receive(subscription: subscription) }
    func receive(_ input: Input) -> Subscribers.Demand { downstream.receive(transform(input)) }
    func receive(completion: Subscribers.Completion<Failure>) { downstream.receive(completion: completion) }
}

private final class CompactSubscriber<Downstream: Subscriber, Input>: Subscriber {
    typealias Failure = Downstream.Failure
    let downstream: Downstream
    let transform: (Input) -> Downstream.Input?
    init(downstream: Downstream, transform: @escaping (Input) -> Downstream.Input?) {
        self.downstream = downstream; self.transform = transform
    }
    func receive(subscription: Subscription) { downstream.receive(subscription: subscription) }
    func receive(_ input: Input) -> Subscribers.Demand {
        guard let value = transform(input) else { return .max(1) }
        return downstream.receive(value)
    }
    func receive(completion: Subscribers.Completion<Failure>) { downstream.receive(completion: completion) }
}

private final class DropSubscriber<Downstream: Subscriber>: Subscriber {
    typealias Input = Downstream.Input
    typealias Failure = Downstream.Failure
    let downstream: Downstream
    var remaining: Int
    init(downstream: Downstream, remaining: Int) { self.downstream = downstream; self.remaining = remaining }
    func receive(subscription: Subscription) { downstream.receive(subscription: subscription) }
    func receive(_ input: Input) -> Subscribers.Demand {
        if remaining > 0 { remaining -= 1; return .max(1) }
        return downstream.receive(input)
    }
    func receive(completion: Subscribers.Completion<Failure>) { downstream.receive(completion: completion) }
}

private final class LatestGate<Downstream: Subscriber, Left, Right>: Subscriber where Downstream.Input == (Left, Right) {
    typealias Input = Never
    typealias Failure = Downstream.Failure
    let downstream: Downstream
    let left: Side<Left>
    let right: Side<Right>
    let lock = CombineLock()
    var leftValue: Left?
    var rightValue: Right?
    var subscription: Subscription?
    init(downstream: Downstream) {
        self.downstream = downstream
        left = Side()
        right = Side()
        left.gate = { [weak self] value in self?.receiveLeft(value) }
        right.gate = { [weak self] value in self?.receiveRight(value) }
    }
    func receive(subscription: Subscription) { self.subscription = subscription; subscription.request(.unlimited) }
    func receive(_ input: Never) -> Subscribers.Demand { .none }
    func receive(completion: Subscribers.Completion<Failure>) { downstream.receive(completion: completion) }
    func receiveLeft(_ value: Left) { lock.sync { leftValue = value; emit() } }
    func receiveRight(_ value: Right) { lock.sync { rightValue = value; emit() } }
    func emit() {
        guard let leftValue, let rightValue else { return }
        _ = downstream.receive((leftValue, rightValue))
    }
    final class Side<Value>: Subscriber {
        typealias Input = Value
        typealias Failure = Downstream.Failure
        var gate: ((Value) -> Void)?
        var forwardCompletion: ((Subscribers.Completion<Failure>) -> Void)?
        func receive(subscription: Subscription) { subscription.request(.unlimited) }
        func receive(_ input: Value) -> Subscribers.Demand { gate?(input); return .none }
        func receive(completion: Subscribers.Completion<Failure>) { forwardCompletion?(completion) }
    }
}

private final class FlatSubscriber<Downstream: Subscriber, UpstreamOutput, New: Publisher>: Subscriber
    where Downstream.Input == New.Output, Downstream.Failure == New.Failure {
    typealias Input = UpstreamOutput
    typealias Failure = New.Failure
    let downstream: Downstream
    let maxPublishers: Subscribers.Demand
    let transform: (UpstreamOutput) -> New
    let lock = CombineLock()
    var active = 0
    init(downstream: Downstream, maxPublishers: Subscribers.Demand, transform: @escaping (UpstreamOutput) -> New) {
        self.downstream = downstream
        self.maxPublishers = maxPublishers
        self.transform = transform
    }
    func receive(subscription: Subscription) { downstream.receive(subscription: subscription) }
    func receive(_ input: UpstreamOutput) -> Subscribers.Demand {
        let allowed = lock.sync { () -> Bool in
            if maxPublishers != .unlimited && Subscribers.Demand(rawValue: active) >= maxPublishers { return false }
            active += 1
            return true
        }
        guard allowed else { return .none }
        transform(input).receive(subscriber: Inner(owner: self))
        return .none
    }
    func receive(completion: Subscribers.Completion<Failure>) { downstream.receive(completion: completion) }
    final class Inner: Subscriber {
        typealias Input = New.Output
        typealias Failure = New.Failure
        weak var owner: FlatSubscriber?
        init(owner: FlatSubscriber) { self.owner = owner }
        func receive(subscription: Subscription) { subscription.request(.unlimited) }
        func receive(_ input: New.Output) -> Subscribers.Demand { owner?.downstream.receive(input) ?? .none }
        func receive(completion: Subscribers.Completion<Failure>) {
            owner?.lock.sync { owner?.active -= 1 }
            if case .failure = completion { owner?.downstream.receive(completion: completion) }
        }
    }
}

private final class ReceiveSubscriber<Downstream: Subscriber>: Subscriber {
    typealias Input = Downstream.Input
    typealias Failure = Downstream.Failure
    let downstream: Downstream
    let queue: CombineQueue
    init(downstream: Downstream, queue: CombineQueue) { self.downstream = downstream; self.queue = queue }
    func receive(subscription: Subscription) {
        queue.schedule { self.downstream.receive(subscription: subscription) }
    }
    func receive(_ input: Input) -> Subscribers.Demand {
        queue.schedule { _ = self.downstream.receive(input) }
        return .unlimited
    }
    func receive(completion: Subscribers.Completion<Failure>) {
        queue.schedule { self.downstream.receive(completion: completion) }
    }
}

public final class ObservableObjectPublisher: Publisher {
    public typealias Output = Void
    public typealias Failure = Never
    weak var owner: AnyObject?
    private let subject = PassthroughSubject<Void, Never>()
    public init() {}
    public func receive<S: Subscriber>(subscriber: S) where S.Input == Void, S.Failure == Never {
        subject.receive(subscriber: subscriber)
    }
    public func send() {
        if let owner { mine_combine_note_object_will_change(Unmanaged.passUnretained(owner).toOpaque()) }
        subject.send(())
    }
}

private let objectWillChangeKey = UnsafeRawPointer(bitPattern: 0xC0_8B_1E_01)!

public protocol ObservableObject: AnyObject {
    associatedtype ObjectWillChangePublisher: Publisher = ObservableObjectPublisher where ObjectWillChangePublisher.Failure == Never
    var objectWillChange: ObjectWillChangePublisher { get }
}

extension ObservableObject where ObjectWillChangePublisher == ObservableObjectPublisher {
    public var objectWillChange: ObservableObjectPublisher {
        if let existing = mine_objc_getAssociatedObject(self, objectWillChangeKey) as? ObservableObjectPublisher {
            return existing
        }
        let created = ObservableObjectPublisher()
        created.owner = self
        mine_objc_setAssociatedObject(self, objectWillChangeKey, created, 1)
        return created
    }
}

@propertyWrapper
public struct Published<Value> {
    var storage: Value
    let subject: CurrentValueSubject<Value, Never>
    public init(wrappedValue: Value) { storage = wrappedValue; subject = CurrentValueSubject(wrappedValue) }
    public init(initialValue: Value) { self.init(wrappedValue: initialValue) }
    public var wrappedValue: Value {
        get { storage }
        set { storage = newValue; subject.send(newValue) }
    }
    public var projectedValue: Publisher { Publisher(subject: subject) }
    public struct Publisher: Combine.Publisher {
        public typealias Output = Value
        public typealias Failure = Never
        let subject: CurrentValueSubject<Value, Never>
        public func receive<S: Subscriber>(subscriber: S) where S.Input == Value, S.Failure == Never {
            subject.receive(subscriber: subscriber)
        }
    }
    public static subscript<EnclosingSelf: ObservableObject>(
        _enclosingInstance object: EnclosingSelf,
        wrapped wrappedKeyPath: ReferenceWritableKeyPath<EnclosingSelf, Value>,
        storage storageKeyPath: ReferenceWritableKeyPath<EnclosingSelf, Published<Value>>
    ) -> Value {
        get { object[keyPath: storageKeyPath].storage }
        set {
            if let publisher = object.objectWillChange as? ObservableObjectPublisher {
                publisher.send()
            } else {
                mine_combine_note_object_will_change(Unmanaged.passUnretained(object).toOpaque())
            }
            object[keyPath: storageKeyPath].storage = newValue
            object[keyPath: storageKeyPath].subject.send(newValue)
        }
    }
}
