import Darwin
// MARK: - AtomicBuffer

// FIXME:
// Replace with Swift's Mutex and Atomic to simplify cross-platform maintain cost
// https://github.com/swiftlang/swift-evolution/blob/main/proposals/0433-mutex.md
// https://github.com/swiftlang/swift-evolution/blob/main/proposals/0410-atomics.md
#if canImport(Darwin)
private final class AtomicBuffer<Value>: ManagedBuffer<os_unfair_lock_s, Value> {
    static func allocate(value: Value) -> AtomicBuffer<Value> {
        let buffer = AtomicBuffer.create(minimumCapacity: 1) { buffer in
            os_unfair_lock_s()
        }
        buffer.withUnsafeMutablePointerToElements { pointer in
            pointer.initialize(to: value)
        }
        return unsafeDowncast(buffer, to: AtomicBuffer<Value>.self)
    }

    deinit {
        withUnsafeMutablePointerToElements { pointer in
            _ = pointer.deinitialize(count: 1)
        }
    }
}
#else
private final class AtomicBuffer<Value>: ManagedBuffer<NSLock, Value> {
    static func allocate(value: Value) -> AtomicBuffer<Value> {
        let buffer = AtomicBuffer.create(minimumCapacity: 1) { buffer in
            NSLock()
        }
        buffer.withUnsafeMutablePointerToElements { pointer in
            pointer.initialize(to: value)
        }
        return unsafeDowncast(buffer, to: AtomicBuffer<Value>.self)
    }

    deinit {
        withUnsafeMutablePointerToElements { pointer in
            _ = pointer.deinitialize(count: 1)
        }
    }
}
#endif

// MARK: - AtomicBox

@propertyWrapper
package struct AtomicBox<Value> {
    private let buffer: AtomicBuffer<Value>
    
    package init(wrappedValue: Value) {
        buffer = AtomicBuffer.allocate(value: wrappedValue)
    }
    
    @inline(__always)
    package var wrappedValue: Value {
        get {
            #if canImport(Darwin)
            buffer.withUnsafeMutablePointerToHeader { os_unfair_lock_lock($0) }
            defer { buffer.withUnsafeMutablePointerToHeader { os_unfair_lock_unlock($0) } }
            #else
            buffer.withUnsafeMutablePointerToHeader { $0.pointee.lock() }
            defer { buffer.withUnsafeMutablePointerToHeader { $0.pointee.unlock() } }
            #endif
            return buffer.withUnsafeMutablePointerToElements { $0.pointee }
        }
        nonmutating _modify {
            #if canImport(Darwin)
            buffer.withUnsafeMutablePointerToHeader { os_unfair_lock_lock($0) }
            defer { buffer.withUnsafeMutablePointerToHeader { os_unfair_lock_unlock($0) } }
            #else
            buffer.withUnsafeMutablePointerToHeader { $0.pointee.lock() }
            defer { buffer.withUnsafeMutablePointerToHeader { $0.pointee.unlock() } }
            #endif
            yield &buffer.withUnsafeMutablePointerToElements { $0 }.pointee
        }
    }

    @inline(__always)
    package func access<T>(_ body: (inout Value) throws -> T) rethrows -> T {
        try body(&wrappedValue)
    }
    
    package var projectedValue: AtomicBox<Value> { self }
}

extension AtomicBox: @unchecked Sendable where Value: Sendable {}

extension AtomicBox where Value: ExpressibleByNilLiteral {
    package init() {
        self.init(wrappedValue: nil)
    }
}
