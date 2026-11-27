// SPDX-License-Identifier: MIT
public import CoreGraphics
public import Foundation
import MineSwiftUIHosting

public enum ShapeRole: Hashable, Sendable {
    case fill, stroke, separator
}

public enum LayoutDirectionBehavior: Hashable, Sendable {
    case fixed, mirrors(in: LayoutDirection)
    public static var mirrors: Self { .mirrors(in: .rightToLeft) }
}

@frozen public struct FillStyle: Equatable, Sendable {
    public var isEOFilled: Bool
    public var isAntialiased: Bool
    public init(eoFill: Bool = false, antialiased: Bool = true) {
        isEOFilled = eoFill
        isAntialiased = antialiased
    }
}

@frozen public struct StrokeStyle: Equatable, Animatable, Sendable {
    public var lineWidth: CGFloat
    public var lineCap: CGLineCap
    public var lineJoin: CGLineJoin
    public var miterLimit: CGFloat
    public var dash: [CGFloat]
    public var dashPhase: CGFloat

    public init(lineWidth: CGFloat = 1, lineCap: CGLineCap = .butt, lineJoin: CGLineJoin = .miter,
                miterLimit: CGFloat = 10, dash: [CGFloat] = [], dashPhase: CGFloat = 0) {
        self.lineWidth = lineWidth
        self.lineCap = lineCap
        self.lineJoin = lineJoin
        self.miterLimit = miterLimit
        self.dash = dash
        self.dashPhase = dashPhase
    }

    public var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
        get { .init(lineWidth, .init(miterLimit, dashPhase)) }
        set {
            lineWidth = newValue.first
            miterLimit = newValue.second.first
            dashPhase = newValue.second.second
        }
    }
}

public protocol Shape: Animatable, View {
    nonisolated func path(in rect: CGRect) -> Path
    nonisolated static var role: ShapeRole { get }
    nonisolated func sizeThatFits(_ proposal: ProposedViewSize) -> CGSize
    nonisolated var layoutDirectionBehavior: LayoutDirectionBehavior { get }
}

public protocol InsettableShape: Shape {
    associatedtype InsetShape: InsettableShape
    nonisolated func inset(by amount: CGFloat) -> InsetShape
}

public struct ForegroundStyle: ShapeStyle {
    public init() {}
    public func resolve(in environment: EnvironmentValues) -> Color {
        environment.foregroundColor ?? .primary
    }
}

@frozen public struct _ImplicitShapeStyle: ShapeStyle {
    @inlinable init() {}
    public func resolve(in environment: EnvironmentValues) -> Color {
        environment.foregroundColor ?? .primary
    }
}

@frozen public struct HierarchicalShapeStyle: ShapeStyle {
    @usableFromInline var id: UInt32
    public static let primary = Self(id: 0)
    public static let secondary = Self(id: 1)
    public static let tertiary = Self(id: 2)
    public static let quaternary = Self(id: 3)
    public static let quinary = Self(id: 4)

    public func resolve(in environment: EnvironmentValues) -> Color {
        let levels = [1.0, 0.60, 0.30, 0.18, 0.10]
        if id == 1, let secondary = environment.secondaryForegroundColor { return secondary }
        return (environment.foregroundColor ?? .primary).opacity(levels[min(Int(id), levels.count-1)])
    }
}

extension ShapeStyle where Self == HierarchicalShapeStyle {
    public static var primary: Self { HierarchicalShapeStyle.primary }
    public static var secondary: Self { HierarchicalShapeStyle.secondary }
    public static var tertiary: Self { HierarchicalShapeStyle.tertiary }
    public static var quaternary: Self { HierarchicalShapeStyle.quaternary }
    public static var quinary: Self { HierarchicalShapeStyle.quinary }
}

extension Shape {
    nonisolated public static var role: ShapeRole { .fill }
    nonisolated public var layoutDirectionBehavior: LayoutDirectionBehavior { .mirrors }
    nonisolated public func sizeThatFits(_ proposal: ProposedViewSize) -> CGSize {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: 10, height: 10))
    }
    public var body: _ShapeView<Self, ForegroundStyle> {
        _ShapeView(shape: self, style: ForegroundStyle())
    }

    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let animated = inputs.context.animatedSource(view, path: inputs.path)
        let shape = animated.value.value
        return .init(LayoutNode(.vectorShape(ShapePresentation(shape, fill: FillStyle(),
            color: inputs.context.environment.foregroundColor, direction: inputs.context.environment.layoutDirection))))
    }

    nonisolated public static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs {
        .init(nodes: [Self._makeView(view: view, inputs: inputs.base).node])
    }

    public func fill<S: ShapeStyle>(_ content: S, style: FillStyle = FillStyle()) -> _ShapeView<Self, S> {
        _ShapeView(shape: self, style: content, fillStyle: style)
    }
    public func fill(style: FillStyle = FillStyle()) -> some View { fill(ForegroundStyle(), style: style) }
    public func stroke(style: StrokeStyle) -> some Shape { _StrokedShape(shape: self, style: style) }
    public func stroke(lineWidth: CGFloat = 1) -> some Shape { stroke(style: StrokeStyle(lineWidth: lineWidth)) }
    public func stroke<S: ShapeStyle>(_ content: S, style: StrokeStyle,
                                     antialiased: Bool = true) -> StrokeShapeView<Self, S, EmptyView> {
        StrokeShapeView(shape: self, style: content, strokeStyle: style, antialiased: antialiased,
                        background: EmptyView())
    }
    public func stroke<S: ShapeStyle>(_ content: S, lineWidth: CGFloat = 1,
                                     antialiased: Bool = true) -> StrokeShapeView<Self, S, EmptyView> {
        stroke(content, style: StrokeStyle(lineWidth: lineWidth), antialiased: antialiased)
    }
    public func offset(x: CGFloat = 0, y: CGFloat = 0) -> OffsetShape<Self> {
        OffsetShape(shape: self, offset: CGSize(width: x, height: y))
    }
    public func rotation(_ angle: Angle, anchor: UnitPoint = .center) -> RotatedShape<Self> {
        RotatedShape(shape: self, angle: angle, anchor: anchor)
    }
    public func scale(x: CGFloat, y: CGFloat, anchor: UnitPoint = .center) -> ScaledShape<Self> {
        ScaledShape(shape: self, scale: CGSize(width: x, height: y), anchor: anchor)
    }
    public func transform(_ transform: CGAffineTransform) -> TransformedShape<Self> {
        TransformedShape(shape: self, transform: transform)
    }
    public func size(width: CGFloat, height: CGFloat) -> some Shape {
        _SizedShape(shape: self, size: CGSize(width: width, height: height))
    }
}

extension InsettableShape {
    public func strokeBorder<S: ShapeStyle>(_ content: S, style: StrokeStyle,
                                           antialiased: Bool = true) -> StrokeBorderShapeView<Self, S, EmptyView> {
        StrokeBorderShapeView(shape: self, style: content, strokeStyle: style, antialiased: antialiased,
                              background: EmptyView())
    }
    public func strokeBorder<S: ShapeStyle>(_ content: S, lineWidth: CGFloat = 1,
                                           antialiased: Bool = true) -> StrokeBorderShapeView<Self, S, EmptyView> {
        strokeBorder(content, style: StrokeStyle(lineWidth: lineWidth), antialiased: antialiased)
    }
}

public struct _ShapeView<Content: Shape, Style: ShapeStyle>: PrimitiveView {
    package var shape: Content
    package var style: Style
    package var fillStyle: FillStyle
    public init(shape: Content, style: Style, fillStyle: FillStyle = FillStyle()) {
        self.shape = shape
        self.style = style
        self.fillStyle = fillStyle
    }
    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let value = view.value.value
        let environment = inputs.context.environment
        let animated = inputs.context.animatedSource(view[\.shape], path: inputs.path)
        let paint = shapePaint(value.style, in: environment)
        return .init(LayoutNode(.vectorShape(ShapePresentation(animated.value.value, fill: value.fillStyle,
            color: paint.color, gradient: paint.gradient, shadows: paint.shadows, direction: environment.layoutDirection))))
    }
}

public struct StrokeShapeView<Content: Shape, Style: ShapeStyle, Background: View>: PrimitiveView {
    package var shape: Content
    package var style: Style
    package var strokeStyle: StrokeStyle
    package var antialiased: Bool
    package var background: Background
    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let value = view.value.value
        let environment = inputs.context.environment
        let animated = inputs.context.animatedSource(view[\.shape], path: inputs.path)
        let path = _StrokedShape(shape: animated.value.value, style: value.strokeStyle)
        let child = Background._makeView(view: view[\.background],
            inputs: .init(context: inputs.context, path: inputs.path + "/background")).node
        let paint = shapePaint(value.style, in: environment)
        let stroke = LayoutNode(.vectorShape(ShapePresentation(path, fill: .init(antialiased: value.antialiased),
            color: paint.color, gradient: paint.gradient, shadows: paint.shadows, direction: environment.layoutDirection)))
        return .init(LayoutNode(.overlay(.center), children: [child, stroke]))
    }
}

public struct StrokeBorderShapeView<Content: InsettableShape, Style: ShapeStyle, Background: View>: PrimitiveView {
    package var shape: Content
    package var style: Style
    package var strokeStyle: StrokeStyle
    package var antialiased: Bool
    package var background: Background
    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let value = view.value.value
        let inset = value.shape.inset(by: value.strokeStyle.lineWidth / 2)
        let stroke = StrokeShapeView(shape: inset, style: value.style, strokeStyle: value.strokeStyle,
                                     antialiased: value.antialiased, background: value.background)
        return StrokeShapeView._makeView(view: inputs.context.source(stroke, path: inputs.path + "/border"),
                                        inputs: inputs)
    }
}

public struct _StrokedShape<Content: Shape>: Shape {
    public var shape: Content
    public var style: StrokeStyle
    public init(shape: Content, style: StrokeStyle) { self.shape = shape; self.style = style }
    nonisolated public static var role: ShapeRole { .stroke }
    nonisolated public var layoutDirectionBehavior: LayoutDirectionBehavior { shape.layoutDirectionBehavior }
    nonisolated public func sizeThatFits(_ proposal: ProposedViewSize) -> CGSize { shape.sizeThatFits(proposal) }
    nonisolated public func path(in rect: CGRect) -> Path {
        shape.path(in: rect).strokedPath(style)
    }
    public var animatableData: AnimatablePair<Content.AnimatableData, StrokeStyle.AnimatableData> {
        get { .init(shape.animatableData, style.animatableData) }
        set { shape.animatableData = newValue.first; style.animatableData = newValue.second }
    }
}

extension Path {
    public func strokedPath(_ style: StrokeStyle) -> Path {
        guard style.lineWidth > 0, style.lineWidth.isFinite else { return Path() }
        let pattern = style.dash.filter { $0.isFinite && $0 > 0 }
        let dashed = pattern.withUnsafeBufferPointer {
            $0.isEmpty ? nil : CGPathCreateCopyByDashingPath(nativePath, nil, style.dashPhase,
                                                             $0.baseAddress, $0.count)
        }
        let result = CGPathCreateCopyByStrokingPath(dashed ?? nativePath, nil, style.lineWidth,
                                                   style.lineCap, style.lineJoin, style.miterLimit)
        guard let result else { return Path() }
        return Path(result)
    }
}

@frozen public struct Rectangle: InsettableShape {
    @inlinable public init() {}
    nonisolated public func path(in rect: CGRect) -> Path { Path(rect) }
    nonisolated public func inset(by amount: CGFloat) -> _Inset { _Inset(amount: amount) }

    @frozen public struct _Inset: InsettableShape {
        @usableFromInline var amount: CGFloat

        nonisolated public func path(in rect: CGRect) -> Path {
            let inset = CGRectInset(rect, amount, amount)
            return CGRectIsEmpty(inset) ? Path() : Path(inset)
        }
        nonisolated public func inset(by amount: CGFloat) -> Self { Self(amount: self.amount + amount) }
        public var animatableData: CGFloat { get { amount } set { amount = newValue } }
    }
}

public struct Ellipse: InsettableShape {
    private var insetAmount: CGFloat = 0
    public init() {}
    nonisolated public func path(in rect: CGRect) -> Path {
        Path(ellipseIn: CGRectInset(rect, insetAmount, insetAmount))
    }
    nonisolated public func inset(by amount: CGFloat) -> Self {
        var result = self
        result.insetAmount += amount
        return result
    }
    public var animatableData: CGFloat {
        get { insetAmount }
        set { insetAmount = newValue }
    }
}

@frozen public struct Circle: InsettableShape {
    @inlinable public init() {}
    nonisolated public func path(in rect: CGRect) -> Path {
        _Inset(amount: 0).path(in: rect)
    }
    nonisolated public func inset(by amount: CGFloat) -> _Inset { _Inset(amount: amount) }

    @frozen public struct _Inset: InsettableShape {
        @usableFromInline var amount: CGFloat

        nonisolated public func path(in rect: CGRect) -> Path {
            let side = min(rect.width, rect.height) - 2 * amount
            guard side > 0 else { return Path() }
            return Path(ellipseIn: CGRect(x: rect.midX - side / 2, y: rect.midY - side / 2, width: side, height: side))
        }
        nonisolated public func inset(by amount: CGFloat) -> Self { Self(amount: self.amount + amount) }
        public var animatableData: CGFloat { get { amount } set { amount = newValue } }
    }
}

public struct Capsule: InsettableShape {
    public var style: RoundedCornerStyle
    private var insetAmount: CGFloat = 0
    public init(style: RoundedCornerStyle = .continuous) { self.style = style }
    public init() { self.init(style: .continuous) }
    nonisolated public func path(in rect: CGRect) -> Path {
        let adjusted = CGRectInset(rect, insetAmount, insetAmount)
        if CGRectIsEmpty(adjusted) { return Path() }
        return Path(roundedRect: adjusted, cornerRadius: min(adjusted.width, adjusted.height) / 2, style: style)
    }
    nonisolated public func inset(by amount: CGFloat) -> Self {
        var result = self
        result.insetAmount += amount
        return result
    }
    public var animatableData: CGFloat {
        get { insetAmount }
        set { insetAmount = newValue }
    }
}

public struct RoundedRectangle: InsettableShape {
    public var cornerSize: CGSize
    public var style: RoundedCornerStyle
    public init(cornerSize: CGSize, style: RoundedCornerStyle = .continuous) {
        self.cornerSize = cornerSize; self.style = style
    }
    public init(cornerRadius: CGFloat, style: RoundedCornerStyle = .continuous) {
        self.init(cornerSize: CGSize(width: cornerRadius, height: cornerRadius), style: style)
    }
    nonisolated public func path(in rect: CGRect) -> Path {
        Path(roundedRect: rect, cornerSize: cornerSize, style: style)
    }
    nonisolated public func inset(by amount: CGFloat) -> _Inset { _Inset(shape: self, amount: amount) }
    public var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(cornerSize.width, cornerSize.height) }
        set { cornerSize = CGSize(width: newValue.first, height: newValue.second) }
    }
    public struct _Inset: InsettableShape {
        package var shape: RoundedRectangle
        package var amount: CGFloat
        nonisolated public func path(in rect: CGRect) -> Path {
            let adjusted = CGRectInset(rect, amount, amount)
            if CGRectIsEmpty(adjusted) { return Path() }
            let corners = CGSize(width: max(0, shape.cornerSize.width - amount),
                                 height: max(0, shape.cornerSize.height - amount))
            return Path(roundedRect: adjusted, cornerSize: corners, style: shape.style)
        }
        nonisolated public func inset(by amount: CGFloat) -> Self {
            Self(shape: shape, amount: self.amount + amount)
        }
        public var animatableData: AnimatablePair<RoundedRectangle.AnimatableData, CGFloat> {
            get { .init(shape.animatableData, amount) }
            set { shape.animatableData = newValue.first; amount = newValue.second }
        }
    }
}

public struct OffsetShape<Content: Shape>: Shape {
    public var shape: Content
    public var offset: CGSize
    nonisolated public func path(in rect: CGRect) -> Path {
        shape.path(in: rect).applying(CGAffineTransformMakeTranslation(offset.width, offset.height))
    }
}

public struct RotatedShape<Content: Shape>: Shape {
    public var shape: Content
    public var angle: Angle
    public var anchor: UnitPoint
    nonisolated public func path(in rect: CGRect) -> Path {
        let transform = CGAffineTransformMakeRotation(CGFloat(angle.radians))
        return shape.path(in: rect).applying(aroundAnchor(transform, anchor: anchor, in: rect))
    }
}

public struct ScaledShape<Content: Shape>: Shape {
    public var shape: Content
    public var scale: CGSize
    public var anchor: UnitPoint
    nonisolated public func path(in rect: CGRect) -> Path {
        let transform = CGAffineTransformMakeScale(scale.width, scale.height)
        return shape.path(in: rect).applying(aroundAnchor(transform, anchor: anchor, in: rect))
    }
}

private func aroundAnchor(_ transform: CGAffineTransform, anchor: UnitPoint, in rect: CGRect) -> CGAffineTransform {
    let x = rect.minX + rect.width * anchor.x, y = rect.minY + rect.height * anchor.y
    let shifted = CGAffineTransformConcat(CGAffineTransformMakeTranslation(-x, -y), transform)
    return CGAffineTransformConcat(shifted, CGAffineTransformMakeTranslation(x, y))
}

public struct TransformedShape<Content: Shape>: Shape {
    public var shape: Content
    public var transform: CGAffineTransform
    nonisolated public func path(in rect: CGRect) -> Path { shape.path(in: rect).applying(transform) }
}

public struct _SizedShape<Content: Shape>: Shape {
    package var shape: Content
    package var size: CGSize
    nonisolated public func path(in rect: CGRect) -> Path {
        shape.path(in: CGRect(origin: rect.origin, size: size))
    }
    nonisolated public func sizeThatFits(_ proposal: ProposedViewSize) -> CGSize { size }
}

package struct ShapePresentation {
    private let makePath: (CGRect) -> Path
    var measure: (ProposedViewSize) -> CGSize
    let fill: FillStyle
    let color: Color?
    let gradient: GradientPaint?
    let shadows: [ShadowStyle]
    let mirror: Bool

    init<S: Shape>(_ shape: S, fill: FillStyle, color: Color?, gradient: GradientPaint? = nil,
                   shadows: [ShadowStyle] = [], direction: LayoutDirection) {
        makePath = { shape.path(in: $0) }
        measure = { shape.sizeThatFits($0) }
        self.fill = fill
        self.color = color
        self.gradient = gradient
        self.shadows = shadows
        mirror = shape.layoutDirectionBehavior == .mirrors(in: direction)
    }

    func draw(in rect: CGRect, foreground: (Double, Double, Double, Double)?, opacity: Double) {
        var path = makePath(CGRect(origin: .zero, size: rect.size))
        if mirror {
            path = path.applying(CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: rect.width, ty: 0))
        }
        let ink = color.map { ($0.red, $0.green, $0.blue, $0.opacity) } ?? foreground ?? (-1, -1, -1, 1)
        let outline = path.nativePath
        func draw(_ index: Int) {
            if index == 0, let gradient {
                gradient.draw(path, in: CGRect(origin: .zero, size: rect.size), origin: rect.origin,
                              style: fill, opacity: opacity)
            } else if index == 0 {
                mine_hosting_fill_path(outline, Double(rect.minX), Double(rect.minY), fill.isEOFilled ? 1 : 0,
                                       fill.isAntialiased ? 1 : 0, ink.0, ink.1, ink.2, ink.3 * opacity)
            } else {
                let bounds = CGRectOffset(path.boundingRect, rect.minX, rect.minY)
                drawHostingEffect(shadows[index - 1].command(opacity: opacity), in: bounds) { draw(index - 1) }
            }
        }
        draw(shadows.count)
    }
}
