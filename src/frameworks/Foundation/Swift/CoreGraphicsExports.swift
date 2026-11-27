// SPDX-License-Identifier: MIT
// Re-export the real source-built Swift CoreGraphics value types.
@_exported import CoreGraphics

// Public aliases to the same imported C nominal types, including their real Swift extensions.
public typealias CGPoint = CoreGraphics.CGPoint
public typealias CGSize = CoreGraphics.CGSize
public typealias CGRect = CoreGraphics.CGRect
