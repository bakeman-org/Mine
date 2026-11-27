// SPDX-License-Identifier: MIT
public import Foundation

extension Binding: Sequence where Value: MutableCollection {}
extension Binding: Collection where Value: MutableCollection {
    public typealias Index = Value.Index
    public typealias Element = Binding<Value.Element>
    public var startIndex: Value.Index { wrappedValue.startIndex }
    public var endIndex: Value.Index { wrappedValue.endIndex }
    public func index(after i: Value.Index) -> Value.Index { wrappedValue.index(after: i) }
    public func formIndex(after i: inout Value.Index) { wrappedValue.formIndex(after: &i) }
    public subscript(position: Value.Index) -> Binding<Value.Element> {
        var element = Binding<Value.Element>(get: { wrappedValue[position] }, set: { value, transaction in
            var updated = wrappedValue
            updated[position] = value
            location.set(updated, transaction: transaction)
        })
        element.transaction = transaction
        return element
    }
}
extension Binding: BidirectionalCollection where Value: MutableCollection & BidirectionalCollection {
    public func index(before i: Value.Index) -> Value.Index { wrappedValue.index(before: i) }
}
extension Binding: RandomAccessCollection where Value: MutableCollection & RandomAccessCollection {
    public func index(_ i: Index, offsetBy distance: Int) -> Index { wrappedValue.index(i, offsetBy: distance) }
    public func distance(from start: Index, to end: Index) -> Int { wrappedValue.distance(from: start, to: end) }
}

extension MutableCollection {
    public mutating func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        guard !source.isEmpty else { return }
        let original = Array(self)
        precondition(destination >= 0 && destination <= original.count)
        var moved = [Element](), retained = [Element]()
        moved.reserveCapacity(source.count)
        retained.reserveCapacity(original.count)
        var beforeDestination = 0
        for (offset, element) in original.enumerated() {
            if source.contains(offset) {
                moved.append(element)
                if offset < destination { beforeDestination += 1 }
            } else { retained.append(element) }
        }
        precondition(moved.count == source.count)
        retained.insert(contentsOf: moved, at: destination - beforeDestination)
        var position = startIndex
        for element in retained { self[position] = element; formIndex(after: &position) }
    }
}
