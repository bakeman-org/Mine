// SPDX-License-Identifier: MIT
// Swift value API over the common CoreGraphics C geometry implementation.
extension CGAffineTransform {
    public init(translationX tx: CGFloat, y ty: CGFloat) {
        self = CGAffineTransformMakeTranslation(tx, ty)
    }
}
extension CGPoint {
    public func applying(_ transform: CGAffineTransform) -> CGPoint {
        CGPointApplyAffineTransform(self, transform)
    }
}
