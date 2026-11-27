import Darwin
import Foundation
// SPDX-License-Identifier: MIT -- own documented file/temporary byte streams.
import System

public protocol ArchiveByteStreamProtocol {
  func read(into buffer: UnsafeMutableRawBufferPointer) throws -> Int
  func read(into buffer: UnsafeMutableRawBufferPointer, atOffset offset: Int64) throws -> Int
  func write(from buffer: UnsafeRawBufferPointer) throws -> Int
  func write(from buffer: UnsafeRawBufferPointer, atOffset offset: Int64) throws -> Int
  func seek(toOffset offset: Int64, relativeTo origin: FileDescriptor.SeekOrigin) throws -> Int64
  func cancel()
  func close() throws
}

public class ArchiveByteStream: ArchiveByteStreamProtocol {
  private let descriptor: FileDescriptor
  private let automaticClose: Bool
  private let mutex = NSLock()
  private var closed = false
  private var cancelled = false
  private init(fd: FileDescriptor, automaticClose: Bool) {
    self.descriptor = fd
    self.automaticClose = automaticClose
  }
  deinit {
    precondition(closed, "ArchiveByteStream must be explicitly closed before deinitialization")
  }

  public static func fileStream(fd: FileDescriptor, automaticClose: Bool = true)
    -> ArchiveByteStream?
  {
    guard mine_archive_fd_supported(fd.rawValue) != 0 else { return nil }
    return ArchiveByteStream(fd: fd, automaticClose: automaticClose)
  }
  public static func fileStream(
    path: FilePath, mode: FileDescriptor.AccessMode, options: FileDescriptor.OpenOptions,
    permissions: FilePermissions
  ) -> ArchiveByteStream? {
    do {
      let fd = try FileDescriptor.open(path, mode, options: options, permissions: permissions)
      guard let stream = fileStream(fd: fd) else {
        try? fd.close()
        return nil
      }
      return stream
    } catch { return nil }
  }
  public static func temporaryFileStream() -> ArchiveByteStream? {
    let raw = mine_archive_temporary_fd()
    guard raw >= 0 else { return nil }
    return ArchiveByteStream(fd: FileDescriptor(rawValue: raw), automaticClose: true)
  }
  private func perform<Result>(_ body: (FileDescriptor) throws -> Result) throws -> Result {
    mutex.lock()
    defer { mutex.unlock() }
    precondition(!closed, "ArchiveByteStream operation after close")
    if cancelled { throw Errno.canceled }
    return try body(descriptor)
  }
  public func read(into buffer: UnsafeMutableRawBufferPointer) throws -> Int {
    try perform { try $0.read(into: buffer) }
  }
  public func read(into buffer: UnsafeMutableRawBufferPointer, atOffset offset: Int64) throws -> Int
  { try perform { try $0.read(fromAbsoluteOffset: offset, into: buffer) } }
  public func write(from buffer: UnsafeRawBufferPointer) throws -> Int {
    try perform { try $0.write(buffer) }
  }
  public func write(from buffer: UnsafeRawBufferPointer, atOffset offset: Int64) throws -> Int {
    try perform { try $0.write(toAbsoluteOffset: offset, buffer) }
  }
  public func seek(toOffset offset: Int64, relativeTo origin: FileDescriptor.SeekOrigin) throws
    -> Int64
  { try perform { try $0.seek(offset: offset, from: origin) } }
  public func cancel() {
    mutex.lock()
    defer { mutex.unlock() }
    precondition(!closed, "ArchiveByteStream operation after close")
    cancelled = true
  }
  public func close() throws {
    mutex.lock()
    defer { mutex.unlock() }
    precondition(!closed, "ArchiveByteStream operation after close")
    closed = true
    if automaticClose { try descriptor.close() }
  }
  public static func process(
    readingFrom input: ArchiveByteStream, writingTo output: ArchiveByteStream
  ) throws -> Int64 {
    guard input !== output else { throw Errno.invalidArgument }
    var storage = [UInt8](repeating: 0, count: 65536)
    var total: Int64 = 0
    while true {
      let n = try storage.withUnsafeMutableBytes { try input.read(into: $0) }
      if n == 0 { return total }
      try storage.withUnsafeBytes { bytes in
        var done = 0
        while done < n {
          let written = try output.write(from: UnsafeRawBufferPointer(rebasing: bytes[done..<n]))
          guard written > 0 else { throw Errno.ioError }
          done += written
        }
      }
      let sum = total.addingReportingOverflow(Int64(n))
      guard !sum.overflow else { throw Errno.invalidArgument }
      total = sum.partialValue
    }
  }
}
