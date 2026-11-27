// SPDX-License-Identifier: MIT
import AppleArchive
import Foundation
import OSLog
import System
import os

let stream = ArchiveByteStream.fileStream(
    path: FilePath(CommandLine.arguments[1]), mode: .readOnly, options: [], permissions: []
)!
let decoded = ArchiveByteStream.decompressionStream(readingFrom: stream)!
let expected = Array(String(repeating: "mine-archive\n", count: 1024).utf8)
var actual = [UInt8](repeating: 0, count: expected.count)
let read = try actual.withUnsafeMutableBytes { try decoded.read(into: $0) }
precondition(read == expected.count && actual == expected)
let end = try decoded.seek(toOffset: 0, relativeTo: .end)
precondition(end == Int64(expected.count))
try decoded.close()
try stream.close()

let logger = Logger(subsystem: "mine.swift.probe", category: "media")
let store = try OSLogStore(scope: .currentProcessIdentifier)
let predicate = NSPredicate(format: "subsystem == %@", "mine.swift.probe")
let earlier = try store.getEntries(matching: predicate)
os_log("overlay value=%{public}d secret=%{private}d", log: logger.logObject, Int32(37), Int32(97123))
os_log("second record", log: logger.logObject)
let unrelated = Logger(subsystem: "mine.swift.other", category: "media")
os_log("excluded record", log: unrelated.logObject)
let records = try store.getEntries(with: .reverse, matching: predicate)
let expectedMessages = ["second record", "overlay value=37 secret=<private>"]
let level: OSLogEntryLog.Level = .notice
let category: OSLogEntry.StoreCategory = .shortTerm
precondition(Array(earlier).isEmpty)
precondition(records.map(\.composedMessage) == expectedMessages)
precondition(records.compactMap { ($0 as? OSLogEntryLog)?.category } == ["media", "media"])
precondition(records.allSatisfy { $0.storeCategory == category && ($0 as? OSLogEntryLog)?.level == level })
precondition(records.map(\.composedMessage) == expectedMessages)
let sinceBoot = try store.getEntries(at: store.position(timeIntervalSinceLatestBoot: 0), matching: predicate)
precondition(sinceBoot.map(\.composedMessage) == expectedMessages.reversed())
let atEnd = try store.getEntries(at: store.position(timeIntervalSinceEnd: 0))
precondition(atEnd.map(\.composedMessage) == ["excluded record"])
let systemUnavailable: Bool
do {
    _ = try OSLogStore(scope: .system)
    systemUnavailable = false
} catch {
    systemUnavailable = true
}
precondition(systemUnavailable)
let prefix = String(repeating: "x", count: 510)
(prefix + "€").withCString { os_log("%{public}s", log: logger.logObject, $0) }
let longRecordPosition = store.position(timeIntervalSinceEnd: 0)
let longRecords = try store.getEntries(at: longRecordPosition, matching: predicate)
precondition(longRecords.map(\.composedMessage) == [prefix])
let signposter = OSSignposter(logger: logger)
let interval = signposter.beginInterval("verify")
signposter.endInterval("verify", interval)
signposter.endInterval("verify", interval)
let lock = OSAllocatedUnfairLock(initialState: 1)
lock.withLock { $0 += 4 }
precondition(lock.withLock { $0 } == 5)
print("Swift System file IO, AppleArchive zlib and OSLog queries executed")
