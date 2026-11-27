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

@_exported import SceneKit
import CoreGraphics

public typealias SCNFloat = CGFloat

extension SCNVector3 {
  public init(_ x: Float, _ y: Float, _ z: Float) {
    self.init(x: SCNFloat(x), y: SCNFloat(y), z: SCNFloat(z))
  }
  public init(_ x: CGFloat, _ y: CGFloat, _ z: CGFloat) {
    self.init(x: SCNFloat(x), y: SCNFloat(y), z: SCNFloat(z))
  }
  public init(_ x: Double, _ y: Double, _ z: Double) {
    self.init(SCNFloat(x), SCNFloat(y), SCNFloat(z))
  }
}
