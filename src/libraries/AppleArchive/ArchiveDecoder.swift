// SPDX-License-Identifier: MIT
import System
import Darwin
import Foundation
import _MineAppleArchiveShims

private let blockLimit = 64 * 1024 * 1024
private let supportedFlags = UInt64(1 | 8 | 16 | 32) | (UInt64(3) << 62)

private func readExactly(_ stream: ArchiveByteStream, count: Int, allowEnd: Bool = false) throws -> [UInt8]? {
    var bytes = [UInt8](repeating: 0, count: count)
    var position = 0
    while position < count {
        let received = try bytes.withUnsafeMutableBytes { buffer in
            try stream.read(into: UnsafeMutableRawBufferPointer(rebasing: buffer[position...]))
        }
        if received == 0 {
            if position == 0 && allowEnd { return nil }
            throw Errno.invalidArgument
        }
        position += received
    }
    return bytes
}

private func unsigned(_ bytes: [UInt8], _ position: Int, _ count: Int, bigEndian: Bool = false) -> UInt64 {
    var result: UInt64 = 0
    for i in 0..<count {
        let source = bigEndian ? position + i : position + count - 1 - i
        result = (result << 8) | UInt64(bytes[source])
    }
    return result
}

private func writeAll(_ stream: ArchiveByteStream, bytes: [UInt8]) throws {
    try bytes.withUnsafeBytes { buffer in
        var position = 0
        while position < buffer.count {
            let count = try stream.write(from: UnsafeRawBufferPointer(rebasing: buffer[position...]))
            guard count > 0 else { throw Errno.ioError }
            position += count
        }
    }
}

public extension ArchiveByteStream {
    static func decompressionStream(readingFrom input: ArchiveByteStream, flags: ArchiveFlags = [],
                                    threadCount: Int = 0) -> ArchiveByteStream? {
        guard threadCount >= 0, flags.rawValue & ~supportedFlags == 0,
              let output = temporaryFileStream() else { return nil }
        var completed = false
        defer { if !completed { try? output.close() } }
        do {
            let start = try input.seek(toOffset: 0, relativeTo: .current)
            let magic = try readExactly(input, count: 4)!
            if magic == Array("AA01".utf8) || magic == Array("YAA1".utf8) {
                _ = try input.seek(toOffset: start, relativeTo: .start)
                _ = try ArchiveByteStream.process(readingFrom: input, writingTo: output)
            } else {
                guard magic == Array("pbzz".utf8) else { return nil }
                let sizeBytes = try readExactly(input, count: 8)!
                let maximum = unsigned(sizeBytes, 0, 8, bigEndian: true)
                guard maximum > 0 && maximum <= UInt64(blockLimit) else { return nil }
                while let header = try readExactly(input, count: 16, allowEnd: true) {
                    let plainSize = unsigned(header, 0, 8, bigEndian: true)
                    let encodedSize = unsigned(header, 8, 8, bigEndian: true)
                    guard plainSize > 0 && plainSize <= maximum && encodedSize > 0 && encodedSize <= UInt64(blockLimit) else {
                        return nil
                    }
                    let encoded = try readExactly(input, count: Int(encodedSize))!
                    if plainSize == encodedSize {
                        try writeAll(output, bytes: encoded)
                    } else {
                        var plain = [UInt8](repeating: 0, count: Int(plainSize))
                        let valid = plain.withUnsafeMutableBytes { destination in
                            encoded.withUnsafeBytes { source in
                                mine_archive_zlib_decode(destination.bindMemory(to: UInt8.self).baseAddress!, destination.count,
                                                         source.bindMemory(to: UInt8.self).baseAddress!, source.count)
                            }
                        }
                        guard valid != 0 else { return nil }
                        try writeAll(output, bytes: plain)
                    }
                }
            }
            _ = try output.seek(toOffset: 0, relativeTo: .start)
            completed = true
            return output
        } catch { return nil }
    }
}

private func nextHeader(_ stream: ArchiveByteStream) throws -> ArchiveHeader? {
    guard let prefix = try readExactly(stream, count: 6, allowEnd: true) else { return nil }
    guard Array(prefix[0..<4]) == Array("AA01".utf8) || Array(prefix[0..<4]) == Array("YAA1".utf8) else {
        throw Errno.invalidArgument
    }
    let size = Int(unsigned(prefix, 4, 2))
    guard size >= 6 else { throw Errno.invalidArgument }
    let fields = try readExactly(stream, count: size - 6)!
    var position = 0
    var keys = Set<String>()
    var numbers = [String: UInt64]()
    var blobs = [(String, UInt64)]()
    var path: String?
    var modificationTime: (Int64, Int64)?
    while position < fields.count {
        guard fields.count - position >= 4 else { throw Errno.invalidArgument }
        let key = String(decoding: fields[position..<position + 3], as: UTF8.self)
        guard keys.insert(key).inserted else { throw Errno.invalidArgument }
        let type = fields[position + 3]
        position += 4
        if type == 42 { continue } // Flag field with no payload.
        if type == 80 { // String field with a 16-bit byte count.
            guard fields.count - position >= 2 else { throw Errno.invalidArgument }
            let count = Int(unsigned(fields, position, 2))
            position += 2
            guard count <= fields.count - position else { throw Errno.invalidArgument }
            var value = Array(fields[position..<position + count])
            position += count
            if value.last == 0 { value.removeLast() }
            guard !value.contains(0), let string = String(validating: value, as: UTF8.self) else {
                throw Errno.invalidArgument
            }
            if key == "PAT" { path = string }
            continue
        }
        if type == 83 || type == 84 { // Seconds, optionally followed by nanoseconds.
            let count = type == 83 ? 8 : 12
            guard count <= fields.count - position else { throw Errno.invalidArgument }
            let seconds = Int64(bitPattern: unsigned(fields, position, 8))
            let nanos = count == 12 ? Int64(unsigned(fields, position + 8, 4)) : 0
            guard nanos < 1_000_000_000 else { throw Errno.invalidArgument }
            if key == "MTM" { modificationTime = (seconds, nanos) }
            position += count
            continue
        }
        let integerSizes: [UInt8: Int] = [49: 1, 50: 2, 52: 4, 56: 8]
        let blobSizes: [UInt8: Int] = [65: 2, 66: 4, 67: 8]
        guard let count = integerSizes[type] ?? blobSizes[type] else { throw Errno.notSupported }
        guard count <= fields.count - position else { throw Errno.invalidArgument }
        let value = unsigned(fields, position, count)
        position += count
        if blobSizes[type] != nil { blobs.append((key, value)) }
        else { numbers[key] = value }
    }
    guard let path, !path.isEmpty, numbers["TYP"] != nil else { throw Errno.invalidArgument }
    for key in ["MOD", "UID", "GID"] {
        if let number = numbers[key], number > UInt32.max { throw Errno.invalidArgument }
    }
    return ArchiveHeader(path: FilePath(path), numbers: numbers, blobs: blobs, modificationTime: modificationTime)
}

private final class ExtractionRoot {
    let descriptor: FileDescriptor
    init(_ descriptor: Int32) { self.descriptor = FileDescriptor(rawValue: descriptor) }
    deinit { try? descriptor.close() }
}

public class ArchiveStream {
    private enum Direction {
        case decoder(ArchiveByteStream)
        case extractor(ExtractionRoot)
    }
    private let mutex = NSLock()
    private var direction: Direction?
    private let filter: ArchiveEntryFilter?
    private let flags: ArchiveFlags
    private var closed = false
    private var cancelled = false
    private var processing = false

    private init(_ direction: Direction, filter: ArchiveEntryFilter?, flags: ArchiveFlags) {
        self.direction = direction
        self.filter = filter
        self.flags = flags
    }
    deinit { precondition(closed, "ArchiveStream must be explicitly closed") }

    public static func decodeStream(readingFrom input: ArchiveByteStream, selectUsing filter: ArchiveEntryFilter? = nil,
                                    flags: ArchiveFlags = [], threadCount: Int = 0) -> ArchiveStream? {
        guard threadCount >= 0, flags.rawValue & ~supportedFlags == 0 else { return nil }
        return ArchiveStream(.decoder(input), filter: filter, flags: flags)
    }

    public static func extractStream(extractingTo path: FilePath, selectUsing filter: ArchiveEntryFilter? = nil,
                                     flags: ArchiveFlags = [], threadCount: Int = 0) -> ArchiveStream? {
        guard threadCount >= 0, flags.rawValue & ~supportedFlags == 0 else { return nil }
        let fd = path.withPlatformString { mine_archive_open_root($0) }
        guard fd >= 0 else { return nil }
        return ArchiveStream(.extractor(ExtractionRoot(fd)), filter: filter, flags: flags)
    }

    public func cancel() {
        mutex.lock()
        defer { mutex.unlock() }
        precondition(!closed, "ArchiveStream operation after close")
        cancelled = true
    }

    public func close() throws {
        mutex.lock()
        defer { mutex.unlock() }
        precondition(!closed, "ArchiveStream operation after close")
        closed = true
        direction = nil
    }

    private func begin() throws -> Direction {
        mutex.lock()
        defer { mutex.unlock() }
        guard !closed, !cancelled else { throw Errno.canceled }
        guard !processing else { throw Errno.resourceBusy }
        processing = true
        return direction!
    }

    private func finish() {
        mutex.lock()
        processing = false
        mutex.unlock()
    }

    private func checkActive() throws {
        mutex.lock()
        defer { mutex.unlock() }
        guard !closed, !cancelled else { throw Errno.canceled }
    }

    private static func notify(_ filter: ArchiveEntryFilter?, _ message: ArchiveHeader.EntryMessage,
                               _ header: ArchiveHeader, _ data: ArchiveHeader.EntryFilterData?) throws -> Bool {
        let status = filter?(message, header.path, data) ?? .ok
        if status.rawValue < 0 { throw Errno.canceled }
        return status.rawValue > 0
    }

    private static func attributes(_ header: ArchiveHeader, root: ExtractionRoot,
                                    value: ArchiveHeader.EntryAttributes, flags: ArchiveFlags) throws {
        let directory = header.numbers["TYP"] == 68
        let raw = header.path.withPlatformString { mine_archive_open_entry(root.descriptor.rawValue, $0, directory ? 1 : 2) }
        guard raw >= 0 else { throw Errno(rawValue: __error().pointee) }
        let fd = FileDescriptor(rawValue: raw)
        defer { try? fd.close() }
        let mode = UInt16(truncatingIfNeeded: value.mod ?? (directory ? 0o755 : 0o644))
        let result = mine_archive_set_attributes(raw, mode, value.uid.map(Int64.init) ?? -1,
            value.gid.map(Int64.init) ?? -1, Int64(value.mtm?.tv_sec ?? 0), Int64(value.mtm?.tv_nsec ?? 0),
            value.mtm == nil ? 0 : 1, flags.contains(.ignoreOperationNotPermitted) ? 1 : 0)
        guard result == 0 else { throw Errno(rawValue: __error().pointee) }
    }

    public static func process(readingFrom input: ArchiveStream, writingTo output: ArchiveStream,
                                selectUsing filter: ArchiveEntryFilter? = nil, flags: ArchiveFlags = [],
                                threadCount: Int = 0) throws -> Int {
        guard input !== output, threadCount >= 0, flags.rawValue & ~supportedFlags == 0 else {
            throw Errno.invalidArgument
        }
        let source = try input.begin()
        defer { input.finish() }
        let destination = try output.begin()
        defer { output.finish() }
        guard case let .decoder(bytes) = source, case let .extractor(root) = destination else {
            throw Errno.invalidArgument
        }
        var processed = 0
        var directories = [(ArchiveHeader, ArchiveHeader.EntryAttributes)]()
        while let header = try nextHeader(bytes) {
            try input.checkActive()
            try output.checkActive()
            _ = try notify(input.filter, .decodeReading, header, nil)
            let processSkip = try notify(filter, .processExclude, header, .header(header))
            let skip = try processSkip || notify(output.filter, .extractBegin, header, .header(header))
            try input.checkActive()
            try output.checkActive()
            let type = header.numbers["TYP"]!
            if !skip {
                guard type == 70 || type == 68 else { throw Errno.notSupported }
                guard header.blobs.allSatisfy({ $0.0 == "DAT" }) else { throw Errno.notSupported }
                guard !header.path.description.hasPrefix("/"),
                      !header.path.description.split(separator: "/").contains("..") else { throw Errno.invalidArgument }
                if type == 70 && (header.path.description == "." || header.path.description.hasSuffix("/")) {
                    throw Errno.invalidArgument
                }
                if type == 68 && header.blobs.contains(where: { $0.1 != 0 }) { throw Errno.invalidArgument }
                if let size = header.numbers["SIZ"], size != (header.blobs.first?.1 ?? 0) {
                    throw Errno.notSupported
                }
                if let bsdFlags = header.numbers["FLG"], bsdFlags != 0 { throw Errno.notSupported }
                if header.numbers["SLC"] != nil || header.numbers["HLC"] != nil || header.numbers["CLC"] != nil {
                    guard header.blobs.contains(where: { $0.0 == "DAT" }) else { throw Errno.notSupported }
                }
            }
            var fd: FileDescriptor?
            if !skip {
                let raw = header.path.withPlatformString { mine_archive_open_entry(root.descriptor.rawValue, $0, type == 68 ? 1 : 0) }
                guard raw >= 0 else { throw Errno(rawValue: __error().pointee) }
                fd = FileDescriptor(rawValue: raw)
            }
            do {
                for (_, size) in header.blobs {
                    var remaining = size
                    while remaining > 0 {
                        try input.checkActive()
                        try output.checkActive()
                        let chunk = try readExactly(bytes, count: Int(min(remaining, 65536)))!
                        if let fd {
                            try chunk.withUnsafeBytes { buffer in
                                var written = 0
                                while written < buffer.count {
                                    let count = try fd.write(UnsafeRawBufferPointer(rebasing: buffer[written...]))
                                    guard count > 0 else { throw Errno.ioError }
                                    written += count
                                }
                            }
                        }
                        remaining -= UInt64(chunk.count)
                    }
                }
                if let opened = fd {
                    fd = nil
                    try opened.close()
                }
                if !skip {
                    let value = ArchiveHeader.EntryAttributes(header)
                    if type == 68 {
                        directories.append((header, value))
                    } else {
                        _ = try notify(output.filter, .extractAttributes, header, .entryAttributes(value))
                        try input.checkActive()
                        try output.checkActive()
                        try attributes(header, root: root, value: value, flags: output.flags.union(flags))
                        _ = try notify(output.filter, .extractEnd, header, nil)
                    }
                    processed += 1
                }
            } catch {
                try? fd?.close()
                _ = try? notify(output.filter, .extractFail, header, nil)
                throw error
            }
        }
        for (header, value) in directories.reversed() {
            try input.checkActive()
            try output.checkActive()
            _ = try notify(output.filter, .extractAttributes, header, .entryAttributes(value))
            try input.checkActive()
            try output.checkActive()
            try attributes(header, root: root, value: value, flags: output.flags.union(flags))
            _ = try notify(output.filter, .extractEnd, header, nil)
        }
        return processed
    }
}
