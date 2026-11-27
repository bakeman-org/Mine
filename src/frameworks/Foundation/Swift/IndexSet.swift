// SPDX-License-Identifier: MIT -- value semantics over the shared coalesced NSIndexSet ranges.
@_exported import Foundation
public struct IndexSet: Hashable, Sequence, ExpressibleByArrayLiteral, _ObjectiveCBridgeable {
    public typealias Element=Int
    public typealias _ObjectiveCType=NSIndexSet
    private var storage: NSIndexSet
    public init() { storage=NSIndexSet() }
    public init(integer: Int) { precondition(integer>=0); storage=NSIndexSet(index: integer) }
    public init(integersIn range: Range<Int>) {
        precondition(range.lowerBound>=0)
        storage=NSIndexSet(indexesIn: NSRange(location: range.lowerBound, length: range.count))
    }
    public init(arrayLiteral elements: Int...) {
        let value: NSMutableIndexSet=NSMutableIndexSet()
        for element in elements { precondition(element>=0); value.add(element) }
        storage=value.copy() as! NSIndexSet
    }
    private init(_ storage: NSIndexSet) { self.storage=storage.copy() as! NSIndexSet }
    public var count: Int { storage.count }
    public var isEmpty: Bool { count==0 }
    public var first: Int? { storage.firstIndex==NSNotFound ? nil : storage.firstIndex }
    public var last: Int? { storage.lastIndex==NSNotFound ? nil : storage.lastIndex }
    public func contains(_ value: Int) -> Bool { value>=0 && storage.contains(value) }
    public static func ==(left: IndexSet,right: IndexSet) -> Bool { left.storage.isEqual(to: right.storage) }
    public func hash(into hasher: inout Hasher) { hasher.combine(count);hasher.combine(first);hasher.combine(last) }
    public struct Iterator: IteratorProtocol {
        let storage: NSIndexSet
        var current: Int
        public mutating func next() -> Int? {
            if current==NSNotFound { return nil }
            let result=current; current=storage.indexGreaterThanIndex(current); return result
        }
    }
    public func makeIterator() -> Iterator { Iterator(storage: storage,current: storage.firstIndex) }
    public mutating func insert(_ value: Int) -> (inserted: Bool, memberAfterInsert: Int) {
        precondition(value>=0); let existed=contains(value)
        let changed=storage.mutableCopy() as! NSMutableIndexSet
        changed.add(value); storage=changed.copy() as! NSIndexSet
        return (!existed,value)
    }
    public mutating func remove(_ value: Int) -> Int? {
        guard contains(value) else { return nil }
        let changed=storage.mutableCopy() as! NSMutableIndexSet
        changed.remove(value); storage=changed.copy() as! NSIndexSet;return value
    }
    public func _bridgeToObjectiveC() -> NSIndexSet { storage }
    public static func _forceBridgeFromObjectiveC(_ source: NSIndexSet,result: inout IndexSet?) { result=IndexSet(source) }
    public static func _conditionallyBridgeFromObjectiveC(_ source: NSIndexSet,result: inout IndexSet?) -> Bool { result=IndexSet(source);return true }
    public static func _unconditionallyBridgeFromObjectiveC(_ source: NSIndexSet?) -> IndexSet { source.map(IndexSet.init) ?? IndexSet() }
}
