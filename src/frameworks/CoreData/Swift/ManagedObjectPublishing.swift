// SPDX-License-Identifier: MIT
@_exported import CoreData
import Combine

@available(macOS 10.15, *)
extension NSManagedObject: ObservableObject {
    public var objectWillChange: ObservableObjectPublisher {
        if let existing = mineObservationPublisher() as? ObservableObjectPublisher {
            return existing
        }
        let publisher = ObservableObjectPublisher()
        mineSetObservationPublisher(publisher, changeHandler: { publisher.send() })
        return publisher
    }
}
