// SPDX-License-Identifier: MIT
import System
import Darwin

public struct ArchiveFlags: OptionSet, Hashable {
    public let rawValue: UInt64
    public init(rawValue: UInt64) { self.rawValue = rawValue }
    public static let ignoreOperationNotPermitted = Self(rawValue: 1 << 0)
    public static let archiveDeduplicateData = Self(rawValue: 1 << 1)
    public static let replaceAttributes = Self(rawValue: 1 << 3)
    public static let extractNoAutoDeduplicate = Self(rawValue: 1 << 4)
    public static let extractNoAutoSparse = Self(rawValue: 1 << 5)
    public static func verbosity(level: Int) -> Self {
        Self(rawValue: UInt64(max(0, min(level, 3))) << 62)
    }
}

public final class ArchiveHeader {
    public struct EntryMessage: RawRepresentable, Hashable, CustomStringConvertible {
        public let rawValue: UInt32
        public init(rawValue: UInt32) { self.rawValue = rawValue }
        public static let extractBegin = Self(rawValue: 20)
        public static let extractEnd = Self(rawValue: 21)
        public static let extractFail = Self(rawValue: 22)
        public static let extractAttributes = Self(rawValue: 23)
        public static let processExclude = Self(rawValue: 50)
        public static let decodeReading = Self(rawValue: 60)
        public var description: String { "EntryMessage(\(rawValue))" }
    }

    public struct EntryMessageStatus: RawRepresentable, Hashable, CustomStringConvertible {
        public let rawValue: Int32
        public init(rawValue: Int32) { self.rawValue = rawValue }
        public static let cancel = Self(rawValue: -1)
        public static let ok = Self(rawValue: 0)
        public static let skip = Self(rawValue: 1)
        public var description: String { "EntryMessageStatus(\(rawValue))" }
    }

    public final class EntryAttributes {
        public var mod: UInt32?
        public var uid: UInt32?
        public var gid: UInt32?
        public var mtm: timespec?
        internal init(_ header: ArchiveHeader) {
            mod = header.numbers["MOD"].map { UInt32(truncatingIfNeeded: $0) }
            uid = header.numbers["UID"].map { UInt32(truncatingIfNeeded: $0) }
            gid = header.numbers["GID"].map { UInt32(truncatingIfNeeded: $0) }
            mtm = header.modificationTime.map { timespec(tv_sec: Int($0.0), tv_nsec: Int($0.1)) }
        }
    }

    public final class EntryXATBlob {
        public let bytes: [UInt8]
        internal init(bytes: [UInt8]) { self.bytes = bytes }
    }

    public enum EntryFilterData {
        case entryAttributes(EntryAttributes)
        case entryXAT(EntryXATBlob)
        case header(ArchiveHeader)
    }

    public struct EntryType: RawRepresentable, Hashable {
        public let rawValue: UInt32
        public init(rawValue: UInt32) { self.rawValue = rawValue }
        public static let regularFile = Self(rawValue: 70)
        public static let directory = Self(rawValue: 68)
    }
    internal let path: FilePath
    public var entryPath: FilePath? { path }
    public var entryType: EntryType? {
        numbers["TYP"].flatMap { UInt32(exactly: $0) }.map { EntryType(rawValue: $0) }
    }
    internal let numbers: [String: UInt64]
    internal let blobs: [(String, UInt64)]
    internal let modificationTime: (Int64, Int64)?
    internal init(path: FilePath, numbers: [String: UInt64], blobs: [(String, UInt64)],
                  modificationTime: (Int64, Int64)?) {
        self.path = path
        self.numbers = numbers
        self.blobs = blobs
        self.modificationTime = modificationTime
    }
}

public typealias ArchiveEntryFilter = (ArchiveHeader.EntryMessage, FilePath,
                                      ArchiveHeader.EntryFilterData?) -> ArchiveHeader.EntryMessageStatus
