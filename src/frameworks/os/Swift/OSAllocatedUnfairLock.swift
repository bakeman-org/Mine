// SPDX-License-Identifier: MIT
// Mine overlay for os.OSAllocatedUnfairLock. Uses Foundation locking over
// allocated state; not a bit-identical Darwin unfair lock.

import Foundation

@available(macOS 13.0, iOS 16.0, tvOS 16.0, watchOS 9.0, *)
public struct OSAllocatedUnfairLock<State>: @unchecked Sendable {
    private final class Storage: @unchecked Sendable {
        var state: State
        let lock = NSLock()
        init(_ state: State) { self.state = state }
    }

    private let storage: Storage

    public init(initialState: State) {
        storage = Storage(initialState)
    }

    public init(uncheckedState initialState: State) {
        storage = Storage(initialState)
    }

    public func lock() { storage.lock.lock() }
    public func unlock() { storage.lock.unlock() }

    public func withLock<R>(_ body: (inout State) throws -> R) rethrows -> R {
        storage.lock.lock()
        defer { storage.lock.unlock() }
        return try body(&storage.state)
    }

    public func withLockUnchecked<R>(_ body: (inout State) throws -> R) rethrows -> R {
        try withLock(body)
    }
}
