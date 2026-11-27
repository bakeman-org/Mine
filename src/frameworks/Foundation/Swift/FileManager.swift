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
// Modified for Mine: NSFileManager.enumerator(at:includingPropertiesForKeys:options:errorHandler:)
// over the existing ObjC NSDirectoryEnumerator.

@_exported import Foundation

extension NSFileManager {
    @available(macOS 10.6, iOS 4.0, watchOS 2.0, tvOS 9.0, *)
    @nonobjc
    public func enumerator(
        at url: URL,
        includingPropertiesForKeys keys: [URLResourceKey]?,
        options mask: NSDirectoryEnumerationOptions = [],
        errorHandler handler: ((URL, Error) -> Bool)? = nil
    ) -> NSDirectoryEnumerator? {
        __enumeratorAtURL(
            url as NSURL,
            includingPropertiesForKeys: keys as NSArray?,
            options: mask,
            errorHandler: { item, error in
                guard let handler = handler, let item = item, let error = error else {
                    return true
                }
                return handler(item as URL, error)
            }
        )
    }
}
