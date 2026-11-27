// SPDX-License-Identifier: MIT -- own executable platform graph/layout backend.
@_spi(Reflection) import Swift
public import Foundation
public import CoreGraphics
public import AppKit
import Combine
import MineSwiftUIHosting
package import OpenAttributeGraphShims

public struct _ViewInputs { package var context: HostingContext; package var path: String }
public struct _ViewOutputs { package var node: LayoutNode; package init(_ node: LayoutNode) { self.node=node } }
public struct _ViewListInputs { package var base: _ViewInputs }
public struct _ViewListOutputs { package var nodes: [LayoutNode] }
public struct _ViewListCountInputs { public init() {} }
public struct _GraphInputs { package var context: HostingContext; package var path: String }
public struct _DynamicPropertyBuffer {
    package var updates: [(UnsafeMutableRawPointer) -> Void] = []
    public init() {}
}

// The protocol requirements are the pinned upstream's public DynamicProperty contract.
public protocol DynamicProperty {
    static func _makeProperty<V>(in buffer: inout _DynamicPropertyBuffer, container: _GraphValue<V>, fieldOffset: Int, inputs: inout _GraphInputs)
    static var _propertyBehaviors: UInt32 { get }
    mutating func update()
}
extension DynamicProperty {
    public static var _propertyBehaviors: UInt32 { 0 }
    public mutating func update() {}
    public static func _makeProperty<V>(in buffer: inout _DynamicPropertyBuffer, container: _GraphValue<V>, fieldOffset: Int, inputs: inout _GraphInputs) {
        _forEachField(of:Self.self,options:.ignoreUnknown){_,offset,type,_ in
            if let property=type as? any DynamicProperty.Type {property._makeProperty(in:&buffer,container:container,fieldOffset:fieldOffset+offset,inputs:&inputs)}
            return true
        }
        buffer.updates.append { pointer in
            pointer.advanced(by:fieldOffset).assumingMemoryBound(to:Self.self).pointee.update()
        }
    }
}

package protocol PrimitiveView: View {}
extension PrimitiveView { public var body: Never { preconditionFailure("Primitive \(Self.self) has no body") }; nonisolated public static func _viewListCount(inputs: _ViewListCountInputs) -> Int? { 1 } }
extension Never: View {
    public var body: Never { preconditionFailure("Never cannot be instantiated") }
    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs { preconditionFailure("Never cannot produce a view") }
    nonisolated public static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs { preconditionFailure("Never cannot produce a list") }
    nonisolated public static func _viewListCount(inputs: _ViewListCountInputs) -> Int? { 0 }
}
extension View {
    public static func _printChanges() {
        if let active = BodyUpdate.context {
            print("\(Self.self): body evaluation \(active.bodyEvaluations)")
        } else { print("\(Self.self): no active view update") }
    }

    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let animated = inputs.context.animatableView(view, path: inputs.path)
        let body: Attribute<Body> = inputs.context.body(animated, path:inputs.path)
        return Body._makeView(view:_GraphValue(body), inputs:.init(context:inputs.context,path:inputs.path+"/body"))
    }
    nonisolated public static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs {
        .init(nodes:[Self._makeView(view:view,inputs:inputs.base).node])
    }
    nonisolated public static func _viewListCount(inputs: _ViewListCountInputs) -> Int? { Body._viewListCount(inputs:inputs) }
}

package protocol MountedRecord: AnyObject { var subgraph: Subgraph {get}; func invalidate() }
package final class SourceRecord<V>: MountedRecord {
    package let subgraph: Subgraph
    let attribute: Attribute<V>
    init(value: V, graph: Graph) { subgraph=Subgraph(graph:graph);attribute=subgraph.apply{Attribute(value:value)} }
    package func invalidate(){subgraph.invalidate()}
}
private final class AnimationRecord<Value: Animatable>: MountedRecord {
    let subgraph: Subgraph
    let attribute: Attribute<Value>
    private var initial, target: Value.AnimatableData
    private var started: Double = 0, duration: Double = 0

    init(_ value: Value, graph: Graph) {
        initial = value.animatableData
        target = initial
        subgraph = Subgraph(graph: graph)
        attribute = subgraph.apply { Attribute(value: value) }
    }

    func invalidate() { subgraph.invalidate() }

    private func sample(at time: Double) -> Value.AnimatableData {
        guard duration > 0, time < started + duration else { return target }
        var delta = target - initial
        delta.scale(by: max(0, (time - started) / duration))
        return initial + delta
    }

    func update(_ newValue: Value, animation: Animation?, at time: Double) -> Bool {
        var value = newValue
        if newValue.animatableData != target {
            initial = sample(at: time)
            target = newValue.animatableData
            started = time
            duration = max(0, animation?.duration ?? 0)
        }
        value.animatableData = sample(at: time)
        attribute.value = value
        return duration > 0 && time < started + duration
    }
}
package final class BodyRecord<V: View>: MountedRecord {
    package let subgraph: Subgraph
    let body: Attribute<V.Body>
    private let environment: PropertyList.Tracker
    private var environmentValues: PropertyList

    init(input: Attribute<V>, context: HostingContext, path: String){
        subgraph=Subgraph(graph:context.graph)
        environment = PropertyList.Tracker()
        environmentValues = context.environment.plist
        let tracker = environment
        body = subgraph.apply { Attribute(HostingBodyRule(input: input, context: context, path: path, environment: tracker)) }
    }
    func updateEnvironment(_ values: PropertyList) {
        guard !environmentValues.isIdentical(to: values) else { return }
        environmentValues = values
        if environment.hasDifferentUsedValues(values) { body.invalidateValue() }
    }
    package func invalidate(){subgraph.invalidate()}
}
package struct HostingBodyRule<V: View>: Rule {
    var input: Attribute<V>
    weak var context: HostingContext?
    var path: String
    let environment: PropertyList.Tracker
    package var value: V.Body {
        guard let context else { preconditionFailure("View graph was released") }
        var value=input.value
        context.bodyEvaluations += 1
        environment.reset()
        context.mount(&value, container: _GraphValue(input), path: path,
                      environment: EnvironmentValues(context.environment.plist, tracker: environment))
        context.evaluating += 1
        defer {context.evaluating -= 1}
        return MainActor.assumeIsolated { value.body }
    }
}
package protocol MountedLocation: AnyObject { func detach() }
private final class DefaultsObservation {
    weak var context: HostingContext?
    let store: NSUserDefaults
    let version: ObservationVersion
    var object: UnsafeMutableRawPointer { Unmanaged.passUnretained(store).toOpaque() }

    init(_ context: HostingContext, store: NSUserDefaults, version: ObservationVersion) {
        self.context = context
        self.store = store
        self.version = version
    }

    func didChange() {
        guard let context else { return }
        context.root.apply { version.attribute.value &+= 1 }
        context.notify?()
    }
}
private final class ObservationVersion {
    let attribute: Attribute<UInt64>
    init() { attribute = Attribute(value: 0) }
}

private final class ObjectObservation {
    weak var object: AnyObject?
    let version: ObservationVersion
    var subscription: AnyCancellable?
    init(object: AnyObject, version: ObservationVersion) {
        self.object = object
        self.version = version
    }
}
enum BodyUpdate {
    static var environment: EnvironmentValues?
    static var context: HostingContext?
}
package final class HostingContext {
    let graph=Graph()
    lazy var root=Subgraph(graph:graph)
    var records: [String: any MountedRecord] = [:]
    var locations: [String: any MountedLocation] = [:]
    var active = Set<String>()
    private var observations = [ObjectIdentifier: ObjectObservation]()
    private var defaultsWatches = [ObjectIdentifier: DefaultsObservation]()
    var notify: (() -> Void)?
    var animation: Animation?
    var isAnimating = false
    var hasMatchedGeometry = false
    var hasPreferenceObservers = false
    private var frameScheduled = false
    var environment = EnvironmentValues()
    var toolbarItems: [_ToolbarItemOutput] = []
    var pendingViewActions: [() -> Void] = []
    var pressedButtonPath: String?
    weak var scrollReader: ScrollReaderState?
    weak var scrollViewport: MountedScrollView?
    var pinnedSection: LazySectionPlacement?
    var proposal = ProposedViewSize.unspecified
    var bodyEvaluations=0, evaluating=0
    func begin() {
        active.removeAll(keepingCapacity: true)
        toolbarItems.removeAll(keepingCapacity: true)
        isAnimating = false
        hasMatchedGeometry = false
        hasPreferenceObservers = false
    }
    func end(){
        for key in Array(records.keys) where !active.contains(key) { records.removeValue(forKey:key)?.invalidate() }
        for key in Array(locations.keys) where !active.contains(String(key.prefix{ $0 != "#" })) {
            guard let location = locations.removeValue(forKey: key) else { continue }
            if let appearance = location as? AppearanceRecord { pendingViewActions.append(appearance.detach) }
            else { location.detach() }
        }
        for (key, observation) in observations where observation.object == nil {
            observations.removeValue(forKey: key)
        }
        animation = nil
        if isAnimating && !frameScheduled && notify != nil {
            frameScheduled = true
            _ = NSTimer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: _cocoaBool(false)) { [weak self] _ in
                self?.frameScheduled = false
                if self?.isAnimating == true { self?.notify?() }
            }
        }
    }
    func source<V>(_ value: V,path: String) -> _GraphValue<V> {
        let key=path+"/source:"+String(reflecting:V.self);active.insert(key)
        let record: SourceRecord<V>
        if let old=records[key] as? SourceRecord<V>{record=old;record.attribute.value=value}
        else {record=SourceRecord(value:value,graph:graph);records[key]=record}
        return _GraphValue(record.attribute)
    }
    func animatedSource<V: Animatable>(_ value: _GraphValue<V>, path: String) -> _GraphValue<V> {
        let key = path + "/animation:" + String(reflecting: V.self)
        active.insert(key)
        let current = value.value.value
        let record: AnimationRecord<V>
        if let previous = records[key] as? AnimationRecord<V> {
            record = previous
        } else {
            record = AnimationRecord(current, graph: graph)
            records[key] = record
        }
        let time = NSProcessInfo().systemUptime
        if record.update(current, animation: animation, at: time) { isAnimating = true }
        return _GraphValue(record.attribute)
    }
    private func makeAnimatedView<V: Animatable>(_ type: V.Type, value: _GraphValue<V>, path: String) -> _GraphValue<V> {
        var current = value
        V._makeAnimatable(value: &current, inputs: _GraphInputs(context: self, path: path))
        return current
    }
    func animatableView<V>(_ value: _GraphValue<V>, path: String) -> _GraphValue<V> {
        guard let type = V.self as? any Animatable.Type else { return value }
        // The successful metatype cast fixes the opened generic type to V.
        func make<A: Animatable>(_ concrete: A.Type) -> _GraphValue<V> {
            makeAnimatedView(concrete, value: value.unsafeCast(to: concrete), path: path).unsafeCast(to: V.self)
        }
        return make(type)
    }
    func body<V: View>(_ value: _GraphValue<V>,path: String) -> Attribute<V.Body> {
        let key=path+"/body:"+String(reflecting:V.self);active.insert(key)
        if let record = records[key] as? BodyRecord<V> {
            record.updateEnvironment(environment.plist)
            return record.body
        }
        let record=BodyRecord(input:value.value,context:self,path:key);records[key]=record
        return record.body
    }
    func mount<V>(_ value: inout V,container:_GraphValue<V>,path: String, environment tracked: EnvironmentValues? = nil){
        active.insert(path)
        var buffer=_DynamicPropertyBuffer()
        var inputs=_GraphInputs(context:self,path:path)
        _forEachField(of:V.self,options:.ignoreUnknown){_,offset,type,_ in
            if let property=type as? any DynamicProperty.Type {property._makeProperty(in:&buffer,container:container,fieldOffset:offset,inputs:&inputs)}
            return true
        }
        let savedEnvironment=BodyUpdate.environment, savedContext=BodyUpdate.context
        BodyUpdate.environment=tracked ?? environment
        BodyUpdate.context=self
        defer { BodyUpdate.environment=savedEnvironment; BodyUpdate.context=savedContext }
        withUnsafeMutablePointer(to:&value){p in for update in buffer.updates {update(UnsafeMutableRawPointer(p))}}
    }
    func existingState<V>(path: String, offset: Int) -> HostingLocation<V>? {
        locations[path+"#\(offset):"+String(reflecting:V.self)] as? HostingLocation<V>
    }
    func layoutCache<L: Layout>(_ path: String) -> LayoutCache<L> {
        active.insert(path)
        let key = path + "#layout-cache"
        if let cached = locations[key] as? LayoutCache<L> { return cached }
        let cache = LayoutCache<L>()
        locations[key] = cache
        return cache
    }
    func timeline(path: String) -> MountedTimeline {
        active.insert(path)
        let key = path + "#timeline"
        if let timeline = locations[key] as? MountedTimeline { return timeline }
        let timeline = MountedTimeline(context: self)
        locations[key] = timeline
        return timeline
    }
    func geometry(path: String) -> GeometryLocation {
        active.insert(path)
        let key = path + "#geometry"
        if let location = locations[key] as? GeometryLocation { return location }
        let location = GeometryLocation(context: self)
        locations[key] = location
        return location
    }
    func textField(path: String) -> MountedTextField {
        let key = path + "/native-text-field"
        active.insert(key)
        if let field = records[key] as? MountedTextField { return field }
        let field = MountedTextField(context: self)
        records[key] = field
        return field
    }
    func picker(path: String, mode: PickerPresentation) -> MountedPicker {
        let key = path + "/native-picker:" + String(mode.rawValue)
        active.insert(key)
        if let picker = records[key] as? MountedPicker { return picker }
        let picker = MountedPicker(context: self, mode: mode)
        records[key] = picker
        return picker
    }
    func watch<Object: ObservableObject>(_ object: Object) {
        let key = ObjectIdentifier(object)
        let observation: ObjectObservation
        if let existing = observations[key], existing.object === object {
            observation = existing
        } else {
            observation = ObjectObservation(object: object, version: root.apply { ObservationVersion() })
            observations[key] = observation
            observation.subscription = object.objectWillChange.sink { [weak self, weak observation] _ in
                let work = { [weak self, weak observation] in
                    guard let self, let observation else { return }
                    let attribute = observation.version.attribute
                    self.root.apply { attribute.value &+= 1 }
                    self.notify?()
                }
                if mine_hosting_is_main_thread() != 0 {
                    work()
                } else {
                    mine_hosting_enqueue(Unmanaged.passRetained(HostingScheduledWork(work)).toOpaque(), { context in
                        Unmanaged<HostingScheduledWork>.fromOpaque(context!).takeUnretainedValue().work()
                    }, { context in
                        Unmanaged<HostingScheduledWork>.fromOpaque(context!).release()
                    })
                }
            }
        }
        _ = observation.version.attribute.value
    }
    func unwatchAll() {
        observations.removeAll()
        for box in defaultsWatches.values {
            mine_hosting_unwatch_defaults(box.object, Unmanaged.passUnretained(box).toOpaque())
        }
        defaultsWatches.removeAll()
    }
    func watchDefaults(_ store: NSUserDefaults) {
        let key = ObjectIdentifier(store)
        let observation: DefaultsObservation
        if let existing = defaultsWatches[key] {
            observation = existing
        } else {
            observation = DefaultsObservation(self, store: store, version: root.apply { ObservationVersion() })
            defaultsWatches[key] = observation
            mine_hosting_watch_defaults(observation.object, Unmanaged.passRetained(observation).toOpaque(), { ctx in
                Unmanaged<DefaultsObservation>.fromOpaque(ctx!).takeUnretainedValue().didChange()
            }, { ctx in
                Unmanaged<DefaultsObservation>.fromOpaque(ctx!).release()
            })
        }
        _ = observation.version.attribute.value
    }
    func state<V>(_ initial: V,path: String,offset: Int) -> HostingLocation<V> {
        let key=path+"#\(offset):"+String(reflecting:V.self)
        if let old=locations[key] as? HostingLocation<V>{return old}
        guard let owner=records[path] else {preconditionFailure("State has no mounted view owner")}
        let location=owner.subgraph.apply{HostingLocation(initial,context:self)};locations[key]=location;return location
    }
    deinit {unwatchAll();for value in locations.values {value.detach()};for value in records.values{value.invalidate()};root.invalidate()}
}

// Same generic nominal location hierarchy and State/Binding field ordering as
// pinned public OpenSwiftUI declarations. Full Apple private layout is unproved.
open class AnyLocationBase { package init(){} }
open class AnyLocation<Value>: AnyLocationBase {
    open var wasRead: Bool {get{preconditionFailure("Abstract location")}set{preconditionFailure("Abstract location")}}
    open func get() -> Value {preconditionFailure("Abstract location")}
    open func set(_ value: Value, transaction: Transaction){preconditionFailure("Abstract location")}
}
package final class HostingLocation<V>: AnyLocation<V>, MountedLocation {
    let attribute: Attribute<V>
    var cached: V
    weak var context: HostingContext?
    var active=true
    private var readFlag=false
    override package var wasRead: Bool {get{readFlag}set{readFlag=newValue}}
    init(_ value: V,context: HostingContext){attribute=Attribute(value:value);cached=value;self.context=context;super.init()}
    override package func get()->V {readFlag=true;return active ? attribute.value : cached}
    override package func set(_ value: V,transaction: Transaction){
        precondition(mine_hosting_is_main_thread() != 0,"State writes must occur on the main thread")
        guard active,let context else{return}
        precondition(context.evaluating==0,"State cannot change while body is evaluating")
        cached=value
        if attribute.setValue(value){
            context.animation=transaction.current.animation
            context.notify?()
        }
    }
    package func detach(){active=false;context=nil}
}
package final class ClosureLocation<V>: AnyLocation<V> {
    let read:()->V,write:(V,Transaction)->Void
    private var readFlag=false
    override package var wasRead: Bool {get{readFlag}set{readFlag=newValue}}
    init(get:@escaping()->V,set:@escaping(V,Transaction)->Void){read=get;write=set;super.init()}
    override package func get()->V{readFlag=true;return read()}
    override package func set(_ value:V,transaction:Transaction){write(value,transaction)}
}
@frozen @propertyWrapper public struct State<Value>: DynamicProperty {
    @usableFromInline var _value: Value
    @usableFromInline var _location: AnyLocation<Value>?
    public init(wrappedValue value: Value){_value=value;_location=nil}
    public init(initialValue value: Value){_value=value;_location=nil}
    public var wrappedValue: Value {get{_location?.get() ?? _value} nonmutating set{_location?.set(newValue,transaction:Transaction())}}
    public var projectedValue: Binding<Value>{guard let location=_location else{return .constant(_value)};return Binding(value:wrappedValue,location:location)}
    public static func _makeProperty<V>(in buffer:inout _DynamicPropertyBuffer,container:_GraphValue<V>,fieldOffset:Int,inputs:inout _GraphInputs){
        let context=inputs.context,path=inputs.path
        buffer.updates.append{p in
            let field=p.advanced(by:fieldOffset).assumingMemoryBound(to:Self.self)
            let location=context.state(field.pointee._value,path:path,offset:fieldOffset)
            field.pointee._location=location;field.pointee._value=location.get()
        }
    }
}
extension State where Value:ExpressibleByNilLiteral {public init(){self.init(wrappedValue:nil)}}
@propertyWrapper @dynamicMemberLookup public struct Binding<Value>: DynamicProperty {
    public var transaction:Transaction
    package var location:AnyLocation<Value>
    package var _value:Value
    package init(value:Value,location:AnyLocation<Value>){transaction=Transaction();self.location=location;_value=value}
    public init(get:@escaping()->Value,set:@escaping(Value)->Void){self.init(value:get(),location:ClosureLocation(get:get,set:{v,_ in set(v)}))}
    public init(get:@escaping()->Value,set:@escaping(Value,Transaction)->Void){self.init(value:get(),location:ClosureLocation(get:get,set:set))}
    public static func constant(_ value:Value)->Self{Self(value:value,location:ClosureLocation(get:{value},set:{_,_ in}))}
    public var wrappedValue:Value{get{location.get()}nonmutating set{location.set(newValue,transaction:transaction)}}
    public var projectedValue:Self{self}
    public subscript<Subject>(dynamicMember keyPath:WritableKeyPath<Value,Subject>)->Binding<Subject>{
        Binding<Subject>(get:{wrappedValue[keyPath:keyPath]},set:{value,tx in var base=wrappedValue;base[keyPath:keyPath]=value;location.set(base,transaction:tx)})
    }
}

extension Binding {
    public func animation(_ animation: Animation? = .default) -> Self {
        var result = self
        result.transaction.animation = animation
        return result
    }
}
