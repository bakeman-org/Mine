// SPDX-License-Identifier: MIT
public import CoreGraphics
public import Foundation

public protocol Gesture {
    associatedtype Value
    associatedtype Body: Gesture
    var body: Body { get }
    static func _makeGesture(gesture: _GraphValue<Self>, inputs: _GestureInputs) -> _GestureOutputs<Value>
}

public struct _GestureInputs {
    package var context: HostingContext
    package var path: String
    package var rect: CGRect
    package var namedSpaces: [AnyHashable: CGRect]
}

public struct _GestureOutputs<Value> {
    fileprivate var make: () -> GestureRecognizer<Value>
}

extension Gesture where Body.Value == Value {
    public static func _makeGesture(gesture: _GraphValue<Self>, inputs: _GestureInputs) -> _GestureOutputs<Value> {
        let body = gesture.value.value.body
        return Body._makeGesture(gesture: inputs.context.source(body, path: inputs.path + "/body"), inputs: inputs)
    }
}

extension Never: Gesture {
    public typealias Value = Never
}

public struct GestureMask: OptionSet, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
    public static var none: Self { Self(rawValue: 0) }
    public static var gesture: Self { Self(rawValue: 1) }
    public static var subviews: Self { Self(rawValue: 2) }
    public static var all: Self { [.gesture, .subviews] }
}

public struct EventModifiers: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static var capsLock: Self { Self(rawValue: 1 << 16) }
    public static var shift: Self { Self(rawValue: 1 << 17) }
    public static var control: Self { Self(rawValue: 1 << 18) }
    public static var option: Self { Self(rawValue: 1 << 19) }
    public static var command: Self { Self(rawValue: 1 << 20) }
    public static var numericPad: Self { Self(rawValue: 1 << 21) }
}

public enum CoordinateSpace: Hashable {
    case global, local, named(AnyHashable)
}
public protocol CoordinateSpaceProtocol {
    var coordinateSpace: CoordinateSpace { get }
}
extension CoordinateSpace: CoordinateSpaceProtocol {
    public var coordinateSpace: CoordinateSpace { self }
}
public struct LocalCoordinateSpace: CoordinateSpaceProtocol {
    public var coordinateSpace: CoordinateSpace { .local }
}
public struct GlobalCoordinateSpace: CoordinateSpaceProtocol {
    public var coordinateSpace: CoordinateSpace { .global }
}
public struct NamedCoordinateSpace: CoordinateSpaceProtocol {
    package var name: AnyHashable
    public var coordinateSpace: CoordinateSpace { .named(name) }
}
extension CoordinateSpaceProtocol where Self == LocalCoordinateSpace {
    public static var local: Self { Self() }
}
extension CoordinateSpaceProtocol where Self == GlobalCoordinateSpace {
    public static var global: Self { Self() }
}
extension CoordinateSpaceProtocol where Self == NamedCoordinateSpace {
    public static func named(_ name: some Hashable) -> Self { Self(name: AnyHashable(name)) }
}

package struct GestureEvent {
    enum Phase { case down, up, moved, timer, cancelled }
    var phase: Phase
    let point: CGPoint
    let time: Double
    let modifiers: EventModifiers
    let clickCount: Int
}

private enum GestureStep<Value> {
    case waiting
    case changed(Value)
    case ended(Value)
    case failed

    var isRecognized: Bool {
        switch self { case .changed, .ended: true; default: false }
    }
    var isTerminal: Bool {
        switch self { case .ended, .failed: true; default: false }
    }
}

private final class GestureRecognizer<Value> {
    let handle: (GestureEvent) -> GestureStep<Value>
    let reset: () -> Void

    init(handle: @escaping (GestureEvent) -> GestureStep<Value>, reset: @escaping () -> Void = {}) {
        self.handle = handle
        self.reset = reset
    }
}

public struct TapGesture: Gesture {
    public typealias Value = Void
    public var count: Int
    public init(count: Int = 1) { self.count = max(1, count) }
    public var body: Never { preconditionFailure("TapGesture recognizes mouse events directly") }

    public static func _makeGesture(gesture: _GraphValue<Self>, inputs: _GestureInputs) -> _GestureOutputs<Void> {
        let count = gesture.value.value.count
        return .init(make: {
            var start = CGPoint.zero
            return GestureRecognizer { event in
                switch event.phase {
                case .down: start = event.point; return .waiting
                case .up:
                    return distance(from: start, to: event.point) <= 10 && event.clickCount == count ?
                        .ended(()) : .failed
                case .moved:
                    return distance(from: start, to: event.point) > 10 ? .failed : .waiting
                case .timer: return .waiting
                case .cancelled: return .failed
                }
            }
        })
    }
}

private func distance(from a: CGPoint, to b: CGPoint) -> CGFloat {
    let x = b.x - a.x, y = b.y - a.y
    return (x * x + y * y).squareRoot()
}

public struct DragGesture: Gesture {
    public struct Value: Equatable {
        public var time: Date
        public var location, startLocation, predictedEndLocation: CGPoint
        public var translation: CGSize {
            CGSize(width: location.x - startLocation.x, height: location.y - startLocation.y)
        }
        public var predictedEndTranslation: CGSize {
            CGSize(width: predictedEndLocation.x - startLocation.x, height: predictedEndLocation.y - startLocation.y)
        }
        public init(translation: CGSize = .zero, predictedEndTranslation: CGSize = .zero) {
            time = Date()
            startLocation = .zero
            location = CGPoint(x: translation.width, y: translation.height)
            predictedEndLocation = CGPoint(x: predictedEndTranslation.width, y: predictedEndTranslation.height)
        }
        package init(time: Date, location: CGPoint, start: CGPoint, predicted: CGPoint) {
            self.time = time; self.location = location; startLocation = start; predictedEndLocation = predicted
        }
    }
    public var minimumDistance: CGFloat
    public var coordinateSpace: CoordinateSpace
    public init(minimumDistance: CGFloat = 10, coordinateSpace: CoordinateSpace = .local) {
        self.minimumDistance = max(0,minimumDistance)
        self.coordinateSpace = coordinateSpace
    }
    public init(minimumDistance: CGFloat = 10, coordinateSpace: some CoordinateSpaceProtocol) {
        self.init(minimumDistance: minimumDistance, coordinateSpace: coordinateSpace.coordinateSpace)
    }
    public var body: Never { preconditionFailure("DragGesture recognizes mouse events directly") }

    public static func _makeGesture(gesture: _GraphValue<Self>, inputs: _GestureInputs) -> _GestureOutputs<Value> {
        let drag = gesture.value.value
        let origin: CGPoint = switch drag.coordinateSpace {
        case .global: .zero
        case .local: inputs.rect.origin
        case let .named(name): inputs.namedSpaces[name]?.origin ?? .zero
        }
        return .init(make: {
            var start = CGPoint.zero, previous = CGPoint.zero
            var previousTime = 0.0
            var active = false
            func relative(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x-origin.x,y:p.y-origin.y) }
            return GestureRecognizer { event in
                switch event.phase {
                case .down:
                    start = event.point; previous = event.point; previousTime = event.time
                    return .waiting
                case .cancelled: return .failed
                case .timer: return .waiting
                case .moved, .up:
                    if !active && distance(from: start,to:event.point) < drag.minimumDistance {
                        return event.phase == .up ? .failed : .waiting
                    }
                    active = true
                    let interval = event.time - previousTime
                    let factor = interval > 0.001 && interval < 0.15 ? min(12,0.12/interval) : 0
                    let prediction = CGPoint(x: event.point.x + (event.point.x - previous.x) * factor,
                                             y: event.point.y + (event.point.y - previous.y) * factor)
                    previous = event.point; previousTime = event.time
                    let value = Value(time: Date(timeIntervalSinceReferenceDate: event.time),
                        location: relative(event.point), start: relative(start), predicted: relative(prediction))
                    return event.phase == .up ? .ended(value) : .changed(value)
                }
            }
        })
    }
}

public struct LongPressGesture: Gesture {
    public typealias Value = Bool
    public var minimumDuration: Double
    public var maximumDistance: CGFloat
    public init(minimumDuration: Double = 0.5, maximumDistance: CGFloat = 10) {
        self.minimumDuration = max(0, minimumDuration)
        self.maximumDistance = max(0, maximumDistance)
    }
    public var body: Never { preconditionFailure("LongPressGesture recognizes mouse events directly") }
    public static func _makeGesture(gesture: _GraphValue<Self>, inputs: _GestureInputs) -> _GestureOutputs<Bool> {
        let press = gesture.value.value
        return .init(make: {
            var point = CGPoint.zero, start = 0.0
            return GestureRecognizer { event in
                if event.phase == .down {
                    point = event.point; start = event.time
                }
                if event.phase == .cancelled || distance(from: point, to: event.point) > press.maximumDistance {
                    return .failed
                }
                if event.time - start >= press.minimumDuration { return .ended(true) }
                return event.phase == .up ? .failed : .waiting
            }
        })
    }
}

public struct _EndedGesture<Base: Gesture>: Gesture {
    public typealias Value = Base.Value
    package let base: Base
    package let action: (Value) -> Void
    public var body: Never { preconditionFailure("End handlers are applied to the underlying gesture") }
    public static func _makeGesture(gesture: _GraphValue<Self>, inputs: _GestureInputs) -> _GestureOutputs<Value> {
        let action = gesture.value.value.action
        let output = Base._makeGesture(gesture: gesture[\.base], inputs: inputs)
        return .init(make: {
            let recognizer = output.make()
            return GestureRecognizer(handle: { event in
                let result = recognizer.handle(event)
                if case let .ended(value) = result { action(value) }
                return result
            }, reset: recognizer.reset)
        })
    }
}

public struct _ChangedGesture<Base: Gesture>: Gesture where Base.Value: Equatable {
    public typealias Value = Base.Value
    package let base: Base
    package let action: (Value) -> Void
    public var body: Never { preconditionFailure("Change handlers are applied to the underlying gesture") }
    public static func _makeGesture(gesture: _GraphValue<Self>, inputs: _GestureInputs) -> _GestureOutputs<Value> {
        let action = gesture.value.value.action
        let output = Base._makeGesture(gesture: gesture[\.base], inputs: inputs)
        return .init(make: {
            let recognizer = output.make()
            var previous: Value?
            return GestureRecognizer(handle: { event in
                let result = recognizer.handle(event)
                if case let .changed(value) = result, value != previous {
                    previous = value; action(value)
                }
                return result
            }, reset: recognizer.reset)
        })
    }
}

public struct _ModifiersGesture<Base: Gesture>: Gesture {
    public typealias Value = Base.Value
    package let base: Base
    package let modifiers: EventModifiers
    public var body: Never { preconditionFailure("Modifiers filter the underlying gesture") }
    public static func _makeGesture(gesture: _GraphValue<Self>, inputs: _GestureInputs) -> _GestureOutputs<Value> {
        let modifiers = gesture.value.value.modifiers
        let output = Base._makeGesture(gesture: gesture[\.base], inputs: inputs)
        return .init(make: {
            let recognizer = output.make()
            return GestureRecognizer(handle: { event in
                event.modifiers.contains(modifiers) ? recognizer.handle(event) : .failed
            }, reset: recognizer.reset)
        })
    }
}

extension Gesture {
    public func onEnded(_ action: @escaping (Value) -> Void) -> _EndedGesture<Self> {
        _EndedGesture(base: self, action: action)
    }
    public func modifiers(_ modifiers: EventModifiers) -> _ModifiersGesture<Self> {
        _ModifiersGesture(base: self, modifiers: modifiers)
    }
}
extension Gesture where Value: Equatable {
    public func onChanged(_ action: @escaping (Value) -> Void) -> _ChangedGesture<Self> {
        _ChangedGesture(base: self, action: action)
    }
}

public struct ExclusiveGesture<First: Gesture, Second: Gesture>: Gesture {
    public enum Value {
        case first(First.Value)
        case second(Second.Value)
    }
    public let first: First
    public let second: Second
    public var body: Never { preconditionFailure("ExclusiveGesture runs two child recognizers") }
    public static func _makeGesture(gesture: _GraphValue<Self>, inputs: _GestureInputs) -> _GestureOutputs<Value> {
        let one = First._makeGesture(gesture: gesture[\.first], inputs: inputs)
        let two = Second._makeGesture(gesture: gesture[\.second], inputs: inputs)
        return .init(make: {
            let first = one.make(), second = two.make()
            var winner: Int?
            var initial: GestureEvent?
            return GestureRecognizer(handle: { event in
                if event.phase == .down { initial = event }
                if winner != 2 {
                    switch first.handle(event) {
                    case let .changed(value): winner = 1; return .changed(.first(value))
                    case let .ended(value): return .ended(.first(value))
                    case .waiting: return .waiting
                    case .failed:
                        if winner == 1 { return .failed }
                        winner = 2
                        if let initial, event.phase != .down { _ = second.handle(initial) }
                    }
                }
                switch second.handle(event) {
                case let .changed(value): return .changed(.second(value))
                case let .ended(value): return .ended(.second(value))
                case .failed: return .failed
                case .waiting: return .waiting
                }
            }, reset: { first.reset(); second.reset() })
        })
    }
}
public struct SequenceGesture<First: Gesture, Second: Gesture>: Gesture {
    public enum Value {
        case first(First.Value)
        case second(First.Value, Second.Value?)
    }
    public let first: First
    public let second: Second
    public var body: Never { preconditionFailure("SequenceGesture runs two child recognizers") }
    public static func _makeGesture(gesture: _GraphValue<Self>, inputs: _GestureInputs) -> _GestureOutputs<Value> {
        let one = First._makeGesture(gesture: gesture[\.first], inputs: inputs)
        let two = Second._makeGesture(gesture: gesture[\.second], inputs: inputs)
        return .init(make: {
            let first = one.make(), second = two.make()
            var firstValue: First.Value?
            return GestureRecognizer(handle: { event in
                if let value = firstValue {
                    switch second.handle(event) {
                    case let .changed(next): return .changed(.second(value, next))
                    case let .ended(next): return .ended(.second(value, next))
                    case .failed: return .ended(.second(value, nil))
                    case .waiting: return .waiting
                    }
                }
                switch first.handle(event) {
                case let .changed(value): return .changed(.first(value))
                case let .ended(value):
                    firstValue = value
                    var start = event
                    start.phase = .down
                    _ = second.handle(start)
                    return .changed(.second(value, nil))
                case .failed: return .failed
                case .waiting: return .waiting
                }
            }, reset: { first.reset(); second.reset() })
        })
    }
}
extension Gesture {
    public func exclusively<Other: Gesture>(before other: Other) -> ExclusiveGesture<Self, Other> {
        ExclusiveGesture(first: self, second: other)
    }
    public func sequenced<Other: Gesture>(before other: Other) -> SequenceGesture<Self, Other> {
        SequenceGesture(first: self, second: other)
    }
}

@propertyWrapper
public struct GestureState<Value>: DynamicProperty {
    @State fileprivate var storage: Value
    package let initial: Value
    public init(wrappedValue: Value) {
        initial = wrappedValue; _storage = State(wrappedValue: wrappedValue)
    }
    public var wrappedValue: Value { storage }
    public var projectedValue: GestureState<Value> { self }
    public mutating func update() { _storage.update() }
}

public struct GestureStateGesture<Base: Gesture, StateValue>: Gesture {
    public typealias Value = Base.Value
    package let base: Base
    package var state: GestureState<StateValue>
    package let action: (Value, inout StateValue, inout Transaction) -> Void
    public var body: Never { preconditionFailure("Gesture state follows the underlying gesture") }
    public static func _makeGesture(gesture: _GraphValue<Self>, inputs: _GestureInputs) -> _GestureOutputs<Value> {
        let value = gesture.value.value
        let output = Base._makeGesture(gesture: gesture[\.base], inputs: inputs)
        return .init(make: {
            let recognizer = output.make()
            return GestureRecognizer(handle: { event in
                let result = recognizer.handle(event)
                if case let .changed(input) = result {
                    var current = value.state.storage
                    var transaction = Transaction()
                    value.action(input, &current, &transaction)
                    withTransaction(transaction) { value.state.storage = current }
                }
                return result
            }, reset: { recognizer.reset(); value.state.storage = value.state.initial })
        })
    }
}
extension Gesture {
    public func updating<StateValue>(_ state: GestureState<StateValue>,
        body: @escaping (Value, inout StateValue, inout Transaction) -> Void) -> GestureStateGesture<Self, StateValue> {
        GestureStateGesture(base: self, state: state, action: body)
    }
}

package struct MountedGesture {
    enum Priority { case ordinary, high, simultaneous }
    let priority: Priority
    let mask: GestureMask
    let build: (CGRect, [AnyHashable: CGRect]) -> ActiveGesture
}

package final class ActiveGesture {
    private let handle: (GestureEvent) -> (Bool, Bool)
    private let reset: () -> Void
    private var terminal = false
    let priority: MountedGesture.Priority

    fileprivate init<Value>(_ recognizer: GestureRecognizer<Value>, priority: MountedGesture.Priority) {
        self.priority = priority
        handle = { event in
            let result = recognizer.handle(event)
            return (result.isRecognized,result.isTerminal)
        }
        reset = recognizer.reset
    }
    func receive(_ event: GestureEvent) -> Bool {
        if terminal { return false }
        let result = handle(event)
        if result.1 { terminal = true; reset() }
        return result.0
    }
    func cancel() {
        if terminal { return }
        terminal = true
        reset()
    }
}

private struct GestureAttachment<Content: View, Input: Gesture>: PrimitiveView {
    let content: Content
    let gesture: Input
    let mask: GestureMask
    let priority: MountedGesture.Priority
    nonisolated static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let value = view.value.value
        let output = Content._makeView(view: view[\.content], inputs: .init(context: inputs.context,
                                      path: inputs.path + "/gesture-content"))
        let context = inputs.context
        let path = inputs.path + "/gesture"
        let gesture = value.gesture
        let priority = value.priority
        let mounted = MountedGesture(priority: priority, mask: value.mask) { [weak context] rect, spaces in
            guard let context else {
                return ActiveGesture(GestureRecognizer<Never> { _ in .failed }, priority: priority)
            }
            let graphValue = context.source(gesture, path: path)
            let input = _GestureInputs(context: context, path: path, rect: rect, namedSpaces: spaces)
            return ActiveGesture(Input._makeGesture(gesture: graphValue, inputs: input).make(), priority: priority)
        }
        return .init(LayoutNode(.gesture(mounted), children: [output.node]))
    }
}

extension View {
    public func gesture<T: Gesture>(_ gesture: T, including mask: GestureMask = .all) -> some View {
        GestureAttachment(content: self, gesture: gesture, mask: mask, priority: .ordinary)
    }
    public func highPriorityGesture<T: Gesture>(_ gesture: T, including mask: GestureMask = .all) -> some View {
        GestureAttachment(content: self, gesture: gesture, mask: mask, priority: .high)
    }
    public func simultaneousGesture<T: Gesture>(_ gesture: T, including mask: GestureMask = .all) -> some View {
        GestureAttachment(content: self, gesture: gesture, mask: mask, priority: .simultaneous)
    }
    public func onTapGesture(count: Int = 1, perform action: @escaping () -> Void) -> some View {
        gesture(TapGesture(count: count).onEnded { _ in action() })
    }
}

@frozen public struct _CoordinateSpaceModifier<Name: Hashable>: LayoutNodeModifier, Equatable {
    public var name: Name
    public init(name: Name) { self.name = name }
    static func nodeKind(_ modifier: _GraphValue<Self>, inputs: _ViewInputs) -> LayoutNode.Kind {
        .coordinateSpace(AnyHashable(modifier.value.value.name))
    }
}

extension View {
    public func coordinateSpace<T: Hashable>(name: T) -> some View {
        modifier(_CoordinateSpaceModifier(name: name))
    }
    public func coordinateSpace(_ space: NamedCoordinateSpace) -> some View {
        modifier(_CoordinateSpaceModifier(name: space.name))
    }
}

private struct PressActionGesture: Gesture {
    typealias Value = Bool
    var press: LongPressGesture
    var pressing: ((Bool) -> Void)?
    var perform: () -> Void
    var body: Never { preconditionFailure("A press action uses the event recognizer") }
    static func _makeGesture(gesture: _GraphValue<Self>, inputs: _GestureInputs) -> _GestureOutputs<Bool> {
        let callbacks = gesture.value.value
        let base = LongPressGesture._makeGesture(gesture: gesture[\.press], inputs: inputs)
        return .init(make: {
            let underlying = base.make()
            var down = false
            func release() {
                if down { down = false; callbacks.pressing?(false) }
            }
            return GestureRecognizer(handle: { event in
                if event.phase == .down { down = true; callbacks.pressing?(true) }
                let step = underlying.handle(event)
                if step.isTerminal { release() }
                if case .ended(true) = step { callbacks.perform() }
                return step
            }, reset: { release(); underlying.reset() })
        })
    }
}
extension View {
    nonisolated public func onLongPressGesture(minimumDuration: Double = 0.5, maximumDistance: CGFloat = 10,
        pressing: ((Bool) -> Void)? = nil, perform: @escaping () -> Void) -> some View {
        gesture(PressActionGesture(press: LongPressGesture(minimumDuration: minimumDuration, maximumDistance: maximumDistance),
                                   pressing: pressing, perform: perform))
    }
}
