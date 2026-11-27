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

@_exported import _errno // Underlying Clang errno declarations.

// Mine preserves the public Darwin runtime namespace using Swift's supported
// moved-declaration ABI. 10.13 is Mine's minimum target, not a claim about the
// release in which Apple's SDK moved this declaration to its _errno overlay.
@available(macOS 10.13, *)
@_originallyDefinedIn(module: "Darwin", macOS 10.13)
public var errno : Int32 {
  get {
    return __error().pointee
  }
  set(val) {
    __error().pointee = val
  }
}
