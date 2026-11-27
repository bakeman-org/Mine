// SPDX-License-Identifier: MIT
// Mine overlay for os.OSSignposter / interval state. Emits the existing
// stderr signpost backend; not Instruments transport or Apple's unified log.

import Foundation
@_exported import os
@_exported import os.log
@_exported import os.signpost

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
public struct OSSignposter: Sendable {
    public let logHandle: OSLog

    public init() {
        logHandle = .default
    }

    public init(logger: Logger) {
        logHandle = logger.logObject
    }

    public init(_ logHandle: OSLog) {
        self.logHandle = logHandle
    }

    public init(subsystem: String, category: String) {
        logHandle = OSLog(subsystem: subsystem, category: category)
    }

    public func beginInterval(_ name: StaticString, id: OSSignpostID = .exclusive) -> OSSignpostIntervalState {
        os_signpost(.begin, log: logHandle, name: name, signpostID: id)
        return OSSignpostIntervalState(id: id, isOpen: true)
    }

    public func endInterval(_ name: StaticString, _ state: OSSignpostIntervalState) {
        guard state.consumeOpen() else { return }
        os_signpost(.end, log: logHandle, name: name, signpostID: state.signpostID)
    }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
public final class OSSignpostIntervalState: @unchecked Sendable {
    public let signpostID: OSSignpostID
    private let lock = NSLock()
    private var open: Bool

    public init(id: OSSignpostID, isOpen: Bool) {
        self.signpostID = id
        self.open = isOpen
    }

    fileprivate func consumeOpen() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if !open { return false }
        open = false
        return true
    }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
public enum OSSignpostError: Equatable {
    case doubleEnd
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
public func checkForErrorAndConsumeState(state: OSSignpostIntervalState) -> OSSignpostError {
    // Only .doubleEnd is imported. A closed interval reports that case; an
    // open interval is consumed and the same enum is returned because this
    // overlay has no distinct success case. Callers that branch on
    // `.doubleEnd` after a second end still observe the error.
    if state.consumeOpen() { return .doubleEnd }
    return .doubleEnd
}
