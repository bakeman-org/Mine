// SPDX-License-Identifier: MIT
public import CoreGraphics
public import Foundation

public enum RoundedCornerStyle: Hashable, Sendable {
    case circular, continuous
}

public struct Angle: Animatable, Hashable, Sendable {
    public var radians: Double
    public var degrees: Double {
        get { radians * 180 / .pi }
        set { radians = newValue * .pi / 180 }
    }

    public init() { radians = 0 }
    public init(radians: Double) { self.radians = radians }
    public init(degrees: Double) { radians = degrees * .pi / 180 }
    public static func radians(_ radians: Double) -> Self { Self(radians: radians) }
    public static func degrees(_ degrees: Double) -> Self { Self(degrees: degrees) }
    public static var zero: Self { Self() }
    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.radians == rhs.radians }
    public var animatableData: Double {
        get { radians }
        set { radians = newValue }
    }
}

public struct Path: Equatable {
    private final class Storage {
        let path: CGMutablePath
        init(_ path: CGMutablePath) { self.path = path }
    }

    private var storage: Storage
    public var cgPath: CGPath { CGPathCreateCopy(storage.path)! }
    package var nativePath: CGPath { storage.path }
    public var isEmpty: Bool { CGPathIsEmpty(nativePath) }
    public var boundingRect: CGRect { CGPathGetPathBoundingBox(nativePath) }
    public var currentPoint: CGPoint? { isEmpty ? nil : CGPathGetCurrentPoint(nativePath) }

    public func subtracting(_ other: Path, eoFill: Bool = false) -> Path {
        guard let result = CGPathCreateCopyBySubtractingPath(nativePath, other.nativePath, eoFill) else { return Path() }
        return Path(result)
    }

    public init() { storage = Storage(CGPathCreateMutable()!) }
    public init(_ path: CGPath) { storage = Storage(CGPathCreateMutableCopy(path)!) }
    public init(_ rect: CGRect) {
        self.init()
        addRect(rect)
    }
    public init(ellipseIn rect: CGRect) {
        self.init()
        addEllipse(in: rect)
    }
    public init(roundedRect rect: CGRect, cornerRadius: CGFloat, style: RoundedCornerStyle = .continuous) {
        self.init()
        addRoundedRect(in: rect, cornerSize: CGSize(width: cornerRadius, height: cornerRadius), style: style)
    }
    public init(roundedRect rect: CGRect, cornerSize: CGSize, style: RoundedCornerStyle = .continuous) {
        self.init()
        addRoundedRect(in: rect, cornerSize: cornerSize, style: style)
    }
    public init(_ build: (inout Path) -> Void) {
        self.init()
        build(&self)
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.storage === rhs.storage || CGPathEqualToPath(lhs.nativePath, rhs.nativePath)
    }

    private mutating func prepareMutation() {
        if !isKnownUniquelyReferenced(&storage) {
            storage = Storage(CGPathCreateMutableCopy(nativePath)!)
        }
    }

    public mutating func move(to point: CGPoint) {
        prepareMutation()
        CGPathMoveToPoint(storage.path, nil, point.x, point.y)
    }
    public mutating func addLine(to point: CGPoint) {
        prepareMutation()
        CGPathAddLineToPoint(storage.path, nil, point.x, point.y)
    }
    public mutating func addQuadCurve(to point: CGPoint, control: CGPoint) {
        prepareMutation()
        CGPathAddQuadCurveToPoint(storage.path, nil, control.x, control.y, point.x, point.y)
    }
    public mutating func addCurve(to point: CGPoint, control1: CGPoint, control2: CGPoint) {
        prepareMutation()
        CGPathAddCurveToPoint(storage.path, nil, control1.x, control1.y, control2.x, control2.y, point.x, point.y)
    }
    public mutating func closeSubpath() {
        prepareMutation()
        CGPathCloseSubpath(storage.path)
    }
    public mutating func addPath(_ path: Path, transform: CGAffineTransform = CGAffineTransformIdentity) {
        prepareMutation()
        var transform = transform
        CGPathAddPath(storage.path, &transform, path.nativePath)
    }
    public mutating func addRect(_ rect: CGRect, transform: CGAffineTransform = CGAffineTransformIdentity) {
        prepareMutation()
        var transform = transform
        CGPathAddRect(storage.path, &transform, rect)
    }
    public mutating func addEllipse(in rect: CGRect, transform: CGAffineTransform = CGAffineTransformIdentity) {
        prepareMutation()
        var transform = transform
        CGPathAddEllipseInRect(storage.path, &transform, rect)
    }
    public mutating func addRoundedRect(in rect: CGRect, cornerSize: CGSize,
                                        style: RoundedCornerStyle = .continuous,
                                        transform: CGAffineTransform = CGAffineTransformIdentity) {
        let x = min(max(0, cornerSize.width), rect.width / 2)
        let y = min(max(0, cornerSize.height), rect.height / 2)
        if style == .circular || x <= 0 || y <= 0 {
            prepareMutation()
            var transform = transform
            CGPathAddRoundedRect(storage.path, &transform, rect, x, y)
            return
        }
        // Keep both cubic controls tangent to each straight edge for a continuous transition.
        let p = Path { path in
            let middle: CGFloat = 0.18
            let offset: CGFloat = 0.12
            let control1: CGFloat = 0.60
            let control2: CGFloat = 0.43
            func curve(_ cx: CGFloat, _ cy: CGFloat, _ sx: CGFloat, _ sy: CGFloat, _ reverse: Bool) {
                func point(_ a: CGFloat, _ b: CGFloat) -> CGPoint {
                    CGPoint(x: cx + sx * a * x, y: cy + sy * b * y)
                }
                func oriented(_ a: CGFloat, _ b: CGFloat) -> CGPoint {
                    reverse ? point(b, a) : point(a, b)
                }
                path.addCurve(to: oriented(middle, middle), control1: oriented(control1, 0),
                              control2: oriented(middle + offset, middle - offset))
                path.addCurve(to: oriented(0, 1), control1: oriented(middle - offset, middle + offset),
                              control2: oriented(0, control2))
            }
            let left = rect.minX, top = rect.minY, right = rect.maxX, bottom = rect.maxY
            path.move(to: CGPoint(x: left + x, y: top))
            path.addLine(to: CGPoint(x: right - x, y: top))
            curve(right, top, -1, 1, false)
            path.addLine(to: CGPoint(x: right, y: bottom - y))
            curve(right, bottom, -1, -1, true)
            path.addLine(to: CGPoint(x: left + x, y: bottom))
            curve(left, bottom, 1, -1, false)
            path.addLine(to: CGPoint(x: left, y: top + y))
            curve(left, top, 1, 1, true)
            path.closeSubpath()
        }
        addPath(p, transform: transform)
    }

    public mutating func addArc(center: CGPoint, radius: CGFloat, startAngle: Angle, endAngle: Angle,
                                 clockwise: Bool, transform: CGAffineTransform = CGAffineTransformIdentity) {
        prepareMutation()
        var transform = transform
        CGPathAddArc(storage.path, &transform, center.x, center.y, radius,
                     CGFloat(startAngle.radians), CGFloat(endAngle.radians), clockwise)
    }
    public mutating func addArc(tangent1End: CGPoint, tangent2End: CGPoint, radius: CGFloat,
                                 transform: CGAffineTransform = CGAffineTransformIdentity) {
        prepareMutation()
        var transform = transform
        CGPathAddArcToPoint(storage.path, &transform, tangent1End.x, tangent1End.y, tangent2End.x, tangent2End.y, radius)
    }
    public func applying(_ transform: CGAffineTransform) -> Path {
        if CGAffineTransformIsIdentity(transform) { return self }
        var result = Path()
        result.addPath(self, transform: transform)
        return result
    }
    public func contains(_ point: CGPoint, eoFill: Bool = false) -> Bool {
        CGPathContainsPoint(nativePath, nil, point, eoFill)
    }
}

extension Path: Shape {
    nonisolated public func path(in rect: CGRect) -> Path { self }
    public var animatableData: EmptyAnimatableData {
        get { .init() }
        set {}
    }
    public mutating func addLines(_ points: [CGPoint]) {
        guard let start = points.first else { return }
        move(to: start)
        for point in points.dropFirst() { addLine(to: point) }
    }
}
