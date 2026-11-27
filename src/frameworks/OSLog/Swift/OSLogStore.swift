// SPDX-License-Identifier: MIT
@_exported import OSLog
import Foundation

extension OSLogStore {
    public func getEntries(
        with options: OSLogEnumerator.Options = [],
        at position: OSLogPosition? = nil,
        matching predicate: NSPredicate? = nil
    ) throws -> AnySequence<OSLogEntry> {
        let enumerator = try _entries(with: options, at: position, matching: predicate)
        var entries: [OSLogEntry] = []
        while let entry = enumerator.nextObject() as? OSLogEntry {
            entries.append(entry)
        }
        return AnySequence(entries)
    }
}
