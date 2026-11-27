// SPDX-License-Identifier: MIT -- Swift path operations use the shared C implementation.
@_exported import CoreGraphics

public enum CGPathFillRule: Int {
    case winding = 0
    case evenOdd = 1
}

extension CGColor {
    public static var clear: CGColor { CGColorGetConstantColor(kCGColorClear)!.takeUnretainedValue() }
}

extension CGContext {
    public func setLineDash(phase: CGFloat, lengths: [CGFloat]) {
        lengths.withUnsafeBufferPointer { CGContextSetLineDash(self, phase, $0.baseAddress, $0.count) }
    }
    public func fillPath(using rule: CGPathFillRule = .winding) {
        if rule == .evenOdd { CGContextEOFillPath(self) } else { CGContextFillPath(self) }
    }
}

extension CGMutablePath {
    public func move(to point: CGPoint, transform: CGAffineTransform = CGAffineTransformIdentity) {
        var transform = transform
        CGPathMoveToPoint(self, &transform, point.x, point.y)
    }
    public func addLine(to point: CGPoint, transform: CGAffineTransform = CGAffineTransformIdentity) {
        var transform = transform
        CGPathAddLineToPoint(self, &transform, point.x, point.y)
    }
    public func addLines(between points: [CGPoint], transform: CGAffineTransform = CGAffineTransformIdentity) {
        var transform = transform
        points.withUnsafeBufferPointer { CGPathAddLines(self, &transform, $0.baseAddress, $0.count) }
    }
}

extension CGPath {
    public func contains(_ point: CGPoint, using rule: CGPathFillRule = .winding,
                         transform: CGAffineTransform = CGAffineTransformIdentity) -> Bool {
        var transform = transform
        return CGPathContainsPoint(self, &transform, point, rule == .evenOdd)
    }
}
