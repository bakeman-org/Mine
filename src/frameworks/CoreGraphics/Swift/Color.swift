// SPDX-License-Identifier: MIT
@_exported import CoreGraphics

extension CGColor {
    public var components: [CGFloat]? {
        guard let values = CGColorGetComponents(self) else { return nil }
        let source = UnsafeBufferPointer(start: values, count: CGColorGetNumberOfComponents(self))
        return source.map { CGFloat($0) }
    }
}
