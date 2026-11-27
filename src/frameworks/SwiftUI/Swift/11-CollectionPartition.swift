//
//  ConcatenatedCollection.swift
//  OpenSwiftUICore
//
//  Status: Complete
//  Audited for 6.4.41


extension Collection {
    /// Finds the partition point in a collection based on a predicate.
    ///
    /// This method uses binary search to efficiently find the first position where the predicate
    /// returns `true`, assuming the collection is partitioned such that all elements for which
    /// the predicate returns `false` appear before all elements for which it returns `true`.
    ///
    /// ## Overview
    ///
    /// The partition point is useful for finding insertion points in sorted collections or
    /// locating boundaries between different categories of elements:
    ///
    /// ```swift
    /// let numbers = [1, 3, 5, 8, 10, 12, 15]
    /// let insertionPoint = numbers.partitionPoint { $0 >= 9 }
    /// // insertionPoint points to the element 10 (index 4)
    /// 
    /// let mixed = ["apple", "banana", "zebra"]
    /// let boundary = mixed.partitionPoint { $0 > "m" }
    /// // boundary points to "zebra" (first element > "m")
    /// ```
    ///
    /// ## Algorithm
    ///
    /// This method implements an efficient binary search algorithm:
    /// 1. Starts with the entire collection range
    /// 2. Repeatedly divides the search space in half
    /// 3. Tests the predicate at the midpoint
    /// 4. Narrows the search to the appropriate half
    /// 5. Continues until the partition point is found
    ///
    /// ## Performance
    ///
    /// - **Time complexity**: O(log n) where n is the number of elements
    /// - **Space complexity**: O(1) - uses constant additional storage
    ///
    /// The binary search approach makes this method very efficient even for large collections,
    /// requiring only logarithmic time relative to the collection size.
    ///
    /// ## Preconditions
    ///
    /// For correct results, the collection must be partitioned with respect to the predicate:
    /// - All elements for which the predicate returns `false` must appear before
    /// - All elements for which the predicate returns `true`
    ///
    /// If this precondition is not met, the result is undefined.
    ///
    /// - Parameter predicate: A closure that takes an element and returns `true` if the element
    ///   should be considered part of the "true" partition, `false` otherwise.
    /// - Returns: The index of the first element for which `predicate` returns `true`, or
    ///   `endIndex` if no such element exists.
    /// - Throws: Rethrows any error thrown by the predicate.
    ///
    /// - Complexity: O(log n), where n is the length of the collection.
    package func partitionPoint(where predicate: (Element) throws -> Bool) rethrows -> Index {
        let count = count
        guard count >= 1 else {
            return startIndex
        }
        
        var low = startIndex
        var remaining = count
        
        while remaining > 0 {
            let half = remaining / 2
            let mid = index(low, offsetBy: half)
            
            if try predicate(self[mid]) {
                remaining = half
            } else {
                low = index(after: mid)
                remaining &-= (half &+ 1)
            }
        }
        return low
    }
}
