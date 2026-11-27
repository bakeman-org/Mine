// SPDX-License-Identifier: MIT -- Swift conveniences over the public Core Data surface.
import CoreData
import Foundation
import _Concurrency

// Managed objects have a stable identity in a store. Declaring the conformance
// here lets ForEach/List and Identifiable-based APIs consume fetch results
// directly, matching the shape of the modern Core Data Swift API.
extension NSManagedObject: Identifiable {
    public var id: NSManagedObjectID { objectID }
}

extension NSManagedObject {
    /// Insert a new instance of the receiver's entity into `context`.
    public convenience init(context: NSManagedObjectContext) {
        let name = String(describing: Self.self)
        let entity = NSEntityDescription.entity(forEntityName: name, in: context)
        self.init(entity: entity, insertInto: context)
    }
}

extension NSManagedObjectContext {
    /// Typed fetch over the existing `executeFetchRequest:error:` primitive.
    public func fetch<T: NSManagedObject>(_ request: NSFetchRequest<T>) throws -> [T] {
        let untyped: NSFetchRequest<AnyObject> = unsafeBitCast(request, to: NSFetchRequest<AnyObject>.self)
        let objects = try fetch(untyped)
        return (objects as? [T]) ?? []
    }

    /// Typed count over the existing `countForFetchRequest:error:` primitive.
    public func count<T: NSManagedObject>(for request: NSFetchRequest<T>) throws -> Int {
        let untyped: NSFetchRequest<AnyObject> = unsafeBitCast(request, to: NSFetchRequest<AnyObject>.self)
        return try fetch(untyped).count
    }

    /// Run throwing work on the context's own queue and suspend the caller
    /// until it completes. The continuation is resumed exactly once by the
    /// context's perform block.
    public func perform<T>(_ block: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            perform {
                do { continuation.resume(returning: try block()) }
                catch { continuation.resume(throwing: error) }
            }
        }
    }
}
