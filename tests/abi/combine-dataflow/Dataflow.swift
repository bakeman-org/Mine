// SPDX-License-Identifier: MIT -- public-contract stream, ownership and thread oracles.
import Combine
import CombineProbe

var checks = 0
func check(_ value: @autoclosure () -> Bool, _ label: String) {
    checks += 1
    if !value() { print("FAIL",checks,label);probe_fail() }
}
enum Failure: Error { case sample }
final class Recorder<Input, E: Error>: Subscriber {
    typealias Failure = E
    var subscription: Subscription?
    var values: [Input] = []
    var finishes = 0
    var failures = 0
    var initial: Subscribers.Demand?
    init(_ initial: Subscribers.Demand? = nil) { self.initial = initial }
    func receive(subscription: Subscription) {
        self.subscription = subscription
        if let initial = initial { subscription.request(initial) }
    }
    func receive(_ input: Input) -> Subscribers.Demand { values.append(input);return .none }
    func receive(completion: Subscribers.Completion<E>) {
        switch completion { case .finished: finishes += 1;case .failure: failures += 1 }
    }
}
final class ControlSubscription: Subscription {
    var requests: [Subscribers.Demand] = []
    var cancellations = 0
    weak var owner: Control?
    func request(_ demand: Subscribers.Demand) { requests.append(demand) }
    func cancel() { cancellations += 1;owner?.downstream = nil }
}
final class Control: Publisher {
    typealias Output = Int
    typealias Failure = Never
    var downstream: AnySubscriber<Int,Never>?
    var latest: ControlSubscription?
    func receive<S: Subscriber>(subscriber: S) where S.Input == Int, S.Failure == Never {
        let subscription = ControlSubscription();subscription.owner=self
        latest=subscription;downstream=AnySubscriber(subscriber)
        subscriber.receive(subscription: subscription)
    }
    func emit(_ value: Int) -> Subscribers.Demand { downstream?.receive(value) ?? .none }
}

probe_phase(1);print("case demand and finite subject")
check(Subscribers.Demand.none == .max(0),"zero demand")
check(Subscribers.Demand.unlimited > .max(Int.max),"unlimited ordering")
check(Subscribers.Demand.max(2) + .max(3) == .max(5),"demand sum")
check(Subscribers.Demand.max(Int.max) + .max(1) == .unlimited,"saturating sum")
check(Subscribers.Demand.max(2) - .max(5) == .none,"saturating difference")
check(Subscribers.Demand.unlimited - .max(4) == .unlimited,"unlimited subtraction")
do {
    let subject=CurrentValueSubject<Int,Never>(10), subscriber=Recorder<Int,Never>()
    subject.subscribe(subscriber)
    check(subscriber.values.isEmpty,"no initial delivery without demand")
    subscriber.subscription?.request(.max(1))
    check(subscriber.values == [10],"initial value after demand")
    subject.send(20);subject.send(30)
    check(subscriber.values == [10] && subject.value == 30,"no output beyond finite demand")
    subscriber.subscription?.request(.max(1))
    check(subscriber.values == [10,30],"retain latest value while demand exhausted")
    subscriber.subscription?.cancel();subject.send(40)
    check(subscriber.values == [10,30],"cancel stops delivery")
}
do {
    let subscriber=Recorder<Int,Never>()
    Just(7).subscribe(subscriber)
    check(subscriber.values.isEmpty && subscriber.finishes==0,"Just obeys demand")
    subscriber.subscription?.request(.max(1))
    check(subscriber.values == [7] && subscriber.finishes==1,"Just emits and finishes once")
}
do {
    let subject=PassthroughSubject<Int,Failure>(),subscriber=Recorder<Int,Failure>(.unlimited)
    subject.subscribe(subscriber);subject.send(1);subject.send(completion:.failure(.sample));subject.send(2)
    check(subscriber.values == [1] && subscriber.failures==1 && subscriber.finishes==0,"terminal failure and no later values")
}

probe_phase(2);print("case transformations and demand forwarding")
do {
    let subject=CurrentValueSubject<Int,Never>(1);var values:[String]=[]
    let dropped=subject.dropFirst(1)
    let doubled=dropped.map{(value:Int) -> Int in value*2}
    let filtered=doubled.compactMap{(value:Int) -> String? in value % 4 == 0 ? String(value):nil}
    let erased:AnyPublisher<String,Never>=filtered.eraseToAnyPublisher()
    let token=erased.sink{values.append($0)}
    subject.send(2);subject.send(3);subject.send(4)
    check(values == ["4","8"],"drop/map/compactMap/type erasure")
    token.cancel();subject.send(6)
    check(values == ["4","8"],"operator cancellation")
}
struct Item { let number:Int }
do {
    let subject=CurrentValueSubject<Item,Never>(Item(number:3));var values:[Int]=[]
    let token=subject.map(\.number).sink{values.append($0)}
    subject.send(Item(number:8));check(values == [3,8],"map key path")
    token.cancel()
}
do {
    let source=Control(), subscriber=Recorder<Int,Never>(.max(1))
    source.dropFirst(2).subscribe(subscriber)
    check(source.latest?.requests == [.max(3)],"dropFirst requests prefix plus downstream demand")
    _=source.emit(1);_=source.emit(2);_=source.emit(3)
    check(subscriber.values == [3],"dropFirst forwards after prefix")
    subscriber.subscription?.cancel();subscriber.subscription?.cancel()
    check(source.latest?.cancellations==1,"idempotent operator cancel")
}
do {
    let source=Control(),subscriber=Recorder<Int,Never>(.max(1))
    source.compactMap{$0 % 2 == 0 ? $0:nil}.subscribe(subscriber)
    check(source.latest?.requests == [.max(1)],"compactMap forwards initial demand")
    check(source.emit(1) == .max(1),"filtered value compensates upstream demand")
    check(source.emit(2) == .none && subscriber.values == [2],"kept value consumes demand")
    subscriber.subscription?.cancel()
}

probe_phase(3);print("case combineLatest and flatMap")
do {
    let left=CurrentValueSubject<Int,Never>(1),right=CurrentValueSubject<String,Never>("a")
    var pairs:[String]=[],finished=0
    let token=left.combineLatest(right).sink(receiveCompletion:{_ in finished += 1},receiveValue:{pairs.append("\($0.0):\($0.1)")})
    left.send(2);right.send("b")
    check(pairs == ["1:a","2:a","2:b"],"combineLatest real latest pairs")
    left.send(completion:.finished);check(finished==0,"combineLatest waits for both completions")
    right.send(completion:.finished);check(finished==1,"combineLatest completes once")
    token.cancel()
}
do {
    let left=Control(),right=Control(),subscriber=Recorder<(Int,Int),Never>()
    left.combineLatest(right).subscribe(subscriber)
    check(left.latest?.requests.isEmpty==true && right.latest?.requests.isEmpty==true,"combineLatest no implicit downstream demand")
    subscriber.subscription?.request(.max(2));subscriber.subscription?.request(.max(1))
    check(left.latest?.requests == [.max(2),.max(1)] && right.latest?.requests == [.max(2),.max(1)],"combineLatest propagates demand to both inputs")
    subscriber.subscription?.cancel()
    check(left.latest?.cancellations==1 && right.latest?.cancellations==1,"combineLatest cancels both inputs")
}
do {
    let outer=PassthroughSubject<Int,Never>()
    let first=PassthroughSubject<Int,Never>(),second=PassthroughSubject<Int,Never>()
    var mapped:[Int]=[],values:[Int]=[],finished=0
    let token=outer.flatMap(maxPublishers:.max(1)){ value -> PassthroughSubject<Int,Never> in
        mapped.append(value);return value==1 ? first:second
    }.sink(receiveCompletion:{_ in finished += 1},receiveValue:{values.append($0)})
    outer.send(1);first.send(10);outer.send(2)
    check(mapped == [1] && values == [10],"flatMap enforces max active publishers")
    first.send(completion:.finished);outer.send(3);second.send(30)
    check(mapped == [1,3] && values == [10,30],"flatMap replenishes outer demand after child completion")
    outer.send(completion:.finished);check(finished==0,"flatMap waits for active child")
    second.send(completion:.finished);check(finished==1,"flatMap finishes after child")
    token.cancel()
}

probe_phase(4);print("case Published/ObservableObject/assign and lifetime")
final class Model: ObservableObject {
    @Published var value=0
    @Published var flag=false
}
do {
    let model=Model();var oldValues:[Int]=[],values:[Int]=[],propertyDuringSend:[Int]=[]
    check(model.objectWillChange === model.objectWillChange,"stable objectWillChange publisher")
    let will=model.objectWillChange.sink{oldValues.append(model.value)}
    let value=model.$value.sink{values.append($0);propertyDuringSend.append(model.value)}
    model.value=1;model.value += 1
    check(values == [0,1,2],"Published projection and modifying accessor")
    check(oldValues == [0,1],"objectWillChange precedes mutation")
    check(propertyDuringSend == [0,0,1],"Published sends before storage updates")
    model.flag=true;check(oldValues == [0,1,2],"different Published fields share willChange")
    will.cancel();value.cancel()
}
do {
    var wrapper=Published<Int>(initialValue:7);var values:[Int]=[]
    let token=wrapper.projectedValue.sink{values.append($0)}
    check(values == [7],"Published initialValue initializer")
    token.cancel()
}
do {
    let source=Control();weak var weakModel:Model?
    do {
        let model=Model();weakModel=model
        source.assign(to:&model.$value)
        check(source.latest?.requests == [.unlimited],"assign to Published requests unlimited")
        _=source.emit(42);check(model.value==42,"assign writes actual property")
    }
    check(weakModel==nil && source.latest?.cancellations==1,"Published lifetime cancels upstream without retaining model")
}
do {
    var calls=0;var set=Set<AnyCancellable>();weak var witness:AnyCancellable?
    do { let value=AnyCancellable{calls += 1};witness=value;value.store(in:&set);value.store(in:&set) }
    check(set.count==1 && witness != nil,"AnyCancellable Hashable store retains once")
    set.removeAll();check(witness==nil && calls==1,"cancellable deinit cancels once")
    let value=AnyCancellable{calls += 1};value.cancel();value.cancel()
    check(calls==2,"explicit cancellation is idempotent")
}

probe_phase(5);print("case reentrancy and thread serialization")
do {
    let subject=CurrentValueSubject<Int,Never>(0);var values:[Int]=[]
    let token=subject.sink{value in values.append(value);if value<3{subject.send(value+1)}}
    check(values == [0,1,2,3],"synchronous recursive send")
    token.cancel()
}
do {
    let subject=PassthroughSubject<Int,Never>();var values:[Int]=[];var token:AnyCancellable?
    token=subject.sink{value in values.append(value);token?.cancel();subject.send(2)}
    subject.send(1)
    check(values == [1],"cancel and send inside callback")
    token=nil
}
var shared:CurrentValueSubject<Int,Never>?
@_cdecl("mine_combine_probe_worker")
func sendWorker(_ index:UInt32) {
    for value in 0..<150 { shared!.send(Int(index)*1000+value) }
}
do {
    probe_reset();let subject=CurrentValueSubject<Int,Never>(-1);shared=subject;var finished=0
    let token=subject.sink(receiveCompletion:{_ in finished += 1},receiveValue:{_ in probe_enter();probe_leave()})
    check(probe_threads(sendWorker)==0,"four real pthread senders joined")
    check(probe_count()==601,"unlimited demand delivers all concurrent values")
    check(probe_overlap()==0,"downstream callbacks serialize across threads")
    subject.send(completion:.finished);subject.send(999)
    check(finished==1 && probe_count()==601,"terminal completion after concurrent senders")
    token.cancel();shared=nil
}
print("real OpenCombine dataflow checks",checks)
