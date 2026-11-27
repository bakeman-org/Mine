//===----------------------------------------------------------------------===//
//
// This source file is part of the Swift.org open source project
//
// Copyright (c) 2014 - 2019 Apple Inc. and the Swift project authors
// Licensed under Apache License v2.0 with Runtime Library Exception
//
// See https://swift.org/LICENSE.txt for license information
// See https://swift.org/CONTRIBUTORS.txt for the list of Swift project authors
//
//===----------------------------------------------------------------------===//

@_exported import Accelerate // Clang module

/// An enum that acts as a namespace for Swift overlays to vDSP based functions.
@available(macOS 10.15, iOS 13.0, tvOS 13.0, watchOS 6.0, *)
public enum vDSP {}

@available(macOS 10.15, iOS 13.0, tvOS 13.0, watchOS 6.0, *)
extension vDSP {
    /// Returns vector maximum magnitude; single-precision.
    ///
    /// - Parameter vector: The input vector.
    /// - Returns: The maximum magnitude in `vector`.
    @inlinable
    public static func maximumMagnitude<U>(_ vector: U) -> Float
        where
        U: AccelerateBuffer,
        U.Element == Float {
            
            let n = vDSP_Length(vector.count)
            var output = Float.nan
            
            vector.withUnsafeBufferPointer { v in
                vDSP_maxmgv(v.baseAddress!, 1,
                            &output,
                            n)
            }
            
            return output
    }
    
    /// Returns vector maximum magnitude; double-precision.
    ///
    /// - Parameter vector: The input vector.
    /// - Returns: The maximum magnitude in `vector`.
    @inlinable
    public static func maximumMagnitude<U>(_ vector: U) -> Double
        where
        U: AccelerateBuffer,
        U.Element == Double {
            
            let n = vDSP_Length(vector.count)
            var output = Double.nan
            
            vector.withUnsafeBufferPointer { v in
                vDSP_maxmgvD(v.baseAddress!, 1,
                             &output,
                             n)
            }
            
            return output
    }
}
