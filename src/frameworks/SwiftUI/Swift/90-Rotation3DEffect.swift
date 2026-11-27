// SPDX-License-Identifier: MIT
public import CoreGraphics
import MineSwiftUIHosting

struct ViewProjection {
    let row0, row1, row2: SIMD3<Double>
    var affine: CGAffineTransform? {
        guard row2.x == 0, row2.y == 0, row2.z > 0 else { return nil }
        return CGAffineTransform(a: row0.x / row2.z, b: row1.x / row2.z,
                                 c: row0.y / row2.z, d: row1.y / row2.z,
                                 tx: row0.z / row2.z, ty: row1.z / row2.z)
    }
    func unproject(_ point: CGPoint) -> CGPoint? {
        let a = row0 - row2 * point.x, b = row1 - row2 * point.y
        let det = a.x*b.y - a.y*b.x
        guard det.isFinite, abs(det) > 1e-12 else { return nil }
        let x = (a.y*b.z - a.z*b.y) / det, y = (a.z*b.x - a.x*b.z) / det
        guard x.isFinite, y.isFinite, row2.x*x + row2.y*y + row2.z > 0 else { return nil }
        return CGPoint(x: x, y: y)
    }
    func draw(in bounds: CGRect, content: () -> Void) {
        if let affine { drawHostingTransform(affine, content: content); return }
        let elements = [row0.x,row0.y,row0.z, row1.x,row1.y,row1.z, row2.x,row2.y,row2.z]
        withoutActuallyEscaping(content) { callback in
            var callback = callback
            withUnsafeMutablePointer(to: &callback) { context in
                elements.withUnsafeBufferPointer { matrix in
                    mine_hosting_draw_projective(matrix.baseAddress, bounds, context) {
                        $0!.assumingMemoryBound(to: (() -> Void).self).pointee()
                    }
                }
            }
        }
    }
}

@frozen public struct _Rotation3DEffect: LayoutNodeModifier, Animatable, Equatable {
    public var angle: Angle
    public var axis: (x: CGFloat, y: CGFloat, z: CGFloat)
    public var anchor: UnitPoint
    public var anchorZ: CGFloat
    public var perspective: CGFloat
    public init(angle: Angle, axis: (x: CGFloat, y: CGFloat, z: CGFloat), anchor: UnitPoint = .center,
                anchorZ: CGFloat = 0, perspective: CGFloat = 1) {
        self.angle = angle
        self.axis = axis
        self.anchor = anchor
        self.anchorZ = anchorZ
        self.perspective = perspective
    }
    public typealias AnimatableData = AnimatablePair<Double, AnimatablePair<CGFloat, AnimatablePair<CGFloat,
        AnimatablePair<CGFloat, AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>>>>>>
    public var animatableData: AnimatableData {
        get { .init(angle.radians, .init(axis.x, .init(axis.y, .init(axis.z, .init(
            .init(anchor.x, anchor.y), .init(anchorZ, perspective)))))) }
        set {
            angle = .radians(newValue.first)
            let x = newValue.second, y = x.second, z = y.second, anchorPair = z.second
            axis = (x.first, y.first, z.first)
            anchor = UnitPoint(x: anchorPair.first.first, y: anchorPair.first.second)
            anchorZ = anchorPair.second.first
            perspective = anchorPair.second.second
        }
    }
    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.animatableData == rhs.animatableData }

    func projection(in rect: CGRect, direction: LayoutDirection) -> ViewProjection {
        let mirror = direction == .rightToLeft ? -1.0 : 1.0
        let scale = (axis.x*axis.x + axis.y*axis.y + axis.z*axis.z).squareRoot()
        guard scale.isFinite, scale > 0, angle.radians != 0 else {
            return ViewProjection(row0: .init(1,0,0), row1: .init(0,1,0), row2: .init(0,0,1))
        }
        // Rodrigues' formula followed by the homogeneous perspective divide.
        let x = axis.x/scale, y = axis.y/scale, z = axis.z/scale
        let rotation = CGAffineTransformMakeRotation(angle.radians)
        let c = rotation.a, s = rotation.b, t = 1-c
        let rx = SIMD3(c+x*x*t, x*y*t-z*s, x*z*t+y*s)
        let ry = SIMD3(y*x*t+z*s, c+y*y*t, y*z*t-x*s)
        let rz = SIMD3(z*x*t-y*s, z*y*t+x*s, c+z*z*t)
        let ax = rect.minX + (mirror < 0 ? 1 - anchor.x : anchor.x)*rect.width
        let ay = rect.minY + anchor.y*rect.height
        func row(_ coefficients: SIMD3<Double>) -> SIMD3<Double> {
            let xx = coefficients.x * mirror
            return .init(xx, coefficients.y, -xx*ax - coefficients.y*ay - coefficients.z*anchorZ)
        }
        let depth = max(rect.width, rect.height)
        let denominator = SIMD3<Double>(0,0,1) - row(rz)*(depth > 0 ? perspective/depth : 0)
        return ViewProjection(row0: row(rx)*mirror + denominator*ax,
                              row1: row(ry) + denominator*ay, row2: denominator)
    }
    static func nodeKind(_ modifier: _GraphValue<Self>, inputs: _ViewInputs) -> LayoutNode.Kind {
        .projective(inputs.context.animatedSource(modifier, path: inputs.path).value.value)
    }
}
extension View {
    nonisolated public func rotation3DEffect(_ angle: Angle, axis: (x: CGFloat, y: CGFloat, z: CGFloat),
        anchor: UnitPoint = .center, anchorZ: CGFloat = 0, perspective: CGFloat = 1) -> some View {
        modifier(_Rotation3DEffect(angle: angle, axis: axis, anchor: anchor, anchorZ: anchorZ, perspective: perspective))
    }
}
