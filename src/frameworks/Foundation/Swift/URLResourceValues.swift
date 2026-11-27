//===----------------------------------------------------------------------===//
//
// This source file is part of the Swift.org open source project
//
// Copyright (c) 2014 - 2017 Apple Inc. and the Swift project authors
// Licensed under Apache License v2.0 with Runtime Library Exception
//
// See https://swift.org/LICENSE.txt for license information
// See https://swift.org/CONTRIBUTORS.txt for the list of Swift project authors
//
//===----------------------------------------------------------------------===//
// Modified for Mine: URLResourceValues stores keyed resource values from NSURL.

@_exported import Foundation

public typealias URLResourceKey = NSURLResourceKey

@available(macOS 10.10, iOS 8.0, watchOS 2.0, tvOS 9.0, *)
public struct URLResourceValues {
    public var allValues: [URLResourceKey : Any]

    public init() { allValues = [:] }
    public init(allValues: [URLResourceKey : Any]) { self.allValues = allValues }

    public var name: String? {
        get { allValues[.nameKey] as? String }
        set { allValues[.nameKey] = newValue }
    }

    public var isDirectory: Bool? {
        get { allValues[.isDirectoryKey] as? Bool }
        set { allValues[.isDirectoryKey] = newValue }
    }

    public var isRegularFile: Bool? {
        get { allValues[.isRegularFileKey] as? Bool }
        set { allValues[.isRegularFileKey] = newValue }
    }

    public var fileSize: Int? {
        get { allValues[.fileSizeKey] as? Int }
        set { allValues[.fileSizeKey] = newValue }
    }

    public var path: String? {
        get { allValues[.pathKey] as? String }
        set { allValues[.pathKey] = newValue }
    }
}
