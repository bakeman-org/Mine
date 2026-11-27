// SPDX-License-Identifier: MIT
public import CoreGraphics
public import Foundation
import MineSwiftUIHosting

@frozen public struct Gradient: Equatable, Sendable {
    @frozen public struct Stop: Equatable, Sendable {
        public var color: Color
        public var location: CGFloat
        public init(color: Color, location: CGFloat) { self.color = color; self.location = location }
    }
    public var stops: [Stop]
    public init(stops: [Stop]) { self.stops = stops }
    public init(colors: [Color]) {
        let denominator = CGFloat(max(1, colors.count - 1))
        stops = colors.enumerated().map { Stop(color: $0.element, location: CGFloat($0.offset) / denominator) }
    }
}

package struct GradientPaint {
    enum Geometry {
        case linear(CGPoint, CGPoint)
        case radial(CGPoint, CGFloat, CGFloat)
        case angular(CGPoint, Angle, Angle)
        case unitLinear(UnitPoint, UnitPoint)
        case unitRadial(UnitPoint, CGFloat, CGFloat)
        case unitElliptical(UnitPoint, CGFloat, CGFloat)
        case unitAngular(UnitPoint, Angle, Angle)
    }
    var gradient: Gradient
    var geometry: Geometry

    func draw(_ path: Path, in bounds: CGRect, origin: CGPoint, style: FillStyle, opacity: Double, options: UInt32 = 0) {
        guard !path.isEmpty, opacity > 0 else { return }
        if case let .unitElliptical(center, start, end) = geometry {
            guard bounds.width > 0, bounds.height > 0 else { return }
            let local = CGAffineTransform(a: bounds.width, b: 0, c: 0, d: bounds.height,
                                          tx: bounds.minX, ty: bounds.minY)
            let unitPath = path.applying(CGAffineTransformInvert(local))
            let placement = CGAffineTransform(a: local.a, b: 0, c: 0, d: local.d,
                                              tx: origin.x + local.tx, ty: origin.y + local.ty)
            let radial = GradientPaint(gradient: gradient, geometry: .radial(
                CGPoint(x: center.x, y: center.y), start, end))
            drawHostingTransform(placement) {
                radial.draw(unitPath, in: CGRect(x: 0, y: 0, width: 1, height: 1), origin: .zero,
                            style: style, opacity: opacity, options: options)
            }
            return
        }
        let values = gradient.stops.enumerated().filter { $0.element.location.isFinite }.sorted {
            $0.element.location == $1.element.location ? $0.offset < $1.offset : $0.element.location < $1.element.location
        }
        let stops = values.map {
            let color = $0.element.color
            return MineHostingGradientStop(location: Double(max(0, min(1, $0.element.location))),
                red: color.red, green: color.green, blue: color.blue, alpha: color.opacity * opacity)
        }
        guard let last = stops.last else { return }
        func absolute(_ point: UnitPoint) -> CGPoint {
            CGPoint(x: bounds.minX + point.x * bounds.width, y: bounds.minY + point.y * bounds.height)
        }
        let placement: Geometry
        switch geometry {
        case let .unitLinear(start, end): placement = .linear(absolute(start), absolute(end))
        case let .unitRadial(center, start, end): placement = .radial(absolute(center), start, end)
        case let .unitAngular(center, start, end): placement = .angular(absolute(center), start, end)
        default: placement = geometry
        }
        let mode: UInt32, center: CGPoint, axisX: Double, axisY: Double, denominator: Double
        switch placement {
        case let .linear(start, end):
            mode = UInt32(MineHostingLinearGradient)
            center = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
            axisX = Double(end.x - start.x); axisY = Double(end.y - start.y)
            denominator = axisX * axisX + axisY * axisY
        case let .radial(at, start, end):
            mode = UInt32(MineHostingRadialGradient); center = at
            axisX = Double(max(0, start)); axisY = 0; denominator = Double(end) - axisX
        case let .angular(at, start, end):
            mode = UInt32(MineHostingAngularGradient); center = at
            let sweep = end.radians - start.radians
            let turn = 2 * Double.pi
            denominator = max(-turn, min(turn, sweep))
            axisX = (end.radians - denominator).truncatingRemainder(dividingBy: turn)
            axisY = 0
        default: return
        }
        guard center.x.isFinite, center.y.isFinite, axisX.isFinite, axisY.isFinite, denominator.isFinite else { return }
        if stops.count == 1 || (mode == MineHostingAngularGradient ? denominator == 0 : denominator <= 0) {
            mine_hosting_fill_path(path.nativePath, Double(origin.x), Double(origin.y), style.isEOFilled ? 1 : 0,
                                   style.isAntialiased ? 1 : 0, last.red, last.green, last.blue, last.alpha)
            return
        }
        stops.withUnsafeBufferPointer {
            mine_hosting_draw_gradient(path.nativePath, Double(origin.x), Double(origin.y), style.isEOFilled ? 1 : 0,
                                       mode, options, Double(center.x), Double(center.y), axisX, axisY, denominator,
                                       $0.baseAddress, $0.count)
        }
    }
}

package protocol GradientShapeStyle: ShapeStyle, PrimitiveView {
    var paint: GradientPaint { get }
}

extension GradientShapeStyle {
    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let environment = inputs.context.environment
        var presentation = ShapePresentation(Rectangle(), fill: .init(), color: nil,
            gradient: view.value.value.paint, direction: environment.layoutDirection)
        presentation.measure = { $0.replacingUnspecifiedDimensions() }
        return .init(LayoutNode(.vectorShape(presentation)))
    }
}

@frozen public struct LinearGradient: GradientShapeStyle, Sendable {
    @usableFromInline var gradient: Gradient
    @usableFromInline var startPoint, endPoint: UnitPoint
    public init(gradient: Gradient, startPoint: UnitPoint, endPoint: UnitPoint) {
        self.gradient = gradient; self.startPoint = startPoint; self.endPoint = endPoint
    }
    public init(colors: [Color], startPoint: UnitPoint, endPoint: UnitPoint) {
        self.init(gradient: Gradient(colors: colors), startPoint: startPoint, endPoint: endPoint)
    }
    public init(stops: [Gradient.Stop], startPoint: UnitPoint, endPoint: UnitPoint) {
        self.init(gradient: Gradient(stops: stops), startPoint: startPoint, endPoint: endPoint)
    }
    package var paint: GradientPaint { .init(gradient: gradient, geometry: .unitLinear(startPoint, endPoint)) }
}

@frozen public struct RadialGradient: GradientShapeStyle, Sendable {
    @usableFromInline var gradient: Gradient
    @usableFromInline var center: UnitPoint
    @usableFromInline var startRadius, endRadius: CGFloat
    public init(gradient: Gradient, center: UnitPoint, startRadius: CGFloat, endRadius: CGFloat) {
        self.gradient = gradient; self.center = center; self.startRadius = startRadius; self.endRadius = endRadius
    }
    public init(colors: [Color], center: UnitPoint, startRadius: CGFloat, endRadius: CGFloat) {
        self.init(gradient: Gradient(colors: colors), center: center, startRadius: startRadius, endRadius: endRadius)
    }
    package var paint: GradientPaint { .init(gradient: gradient, geometry: .unitRadial(center, startRadius, endRadius)) }
}

@frozen public struct EllipticalGradient: GradientShapeStyle, Sendable {
    @usableFromInline var gradient: Gradient
    @usableFromInline var center: UnitPoint
    @usableFromInline var startRadiusFraction, endRadiusFraction: CGFloat

    public init(gradient: Gradient, center: UnitPoint = .center,
                startRadiusFraction: CGFloat = 0, endRadiusFraction: CGFloat = 0.5) {
        self.gradient = gradient
        self.center = center
        self.startRadiusFraction = startRadiusFraction
        self.endRadiusFraction = endRadiusFraction
    }
    public init(colors: [Color], center: UnitPoint = .center, startRadiusFraction: CGFloat = 0, endRadiusFraction: CGFloat = 0.5) {
        self.init(gradient: Gradient(colors: colors), center: center,
                  startRadiusFraction: startRadiusFraction, endRadiusFraction: endRadiusFraction)
    }
    public init(stops: [Gradient.Stop], center: UnitPoint = .center, startRadiusFraction: CGFloat = 0, endRadiusFraction: CGFloat = 0.5) {
        self.init(gradient: Gradient(stops: stops), center: center,
                  startRadiusFraction: startRadiusFraction, endRadiusFraction: endRadiusFraction)
    }
    package var paint: GradientPaint { .init(gradient: gradient, geometry: .unitElliptical(center, startRadiusFraction, endRadiusFraction)) }
}
extension ShapeStyle where Self == EllipticalGradient {
    public static func ellipticalGradient(_ gradient: Gradient, center: UnitPoint = .center,
        startRadiusFraction: CGFloat = 0, endRadiusFraction: CGFloat = 0.5) -> Self {
        .init(gradient: gradient, center: center, startRadiusFraction: startRadiusFraction, endRadiusFraction: endRadiusFraction)
    }
}

@frozen public struct AngularGradient: GradientShapeStyle, Sendable {
    @usableFromInline var gradient: Gradient
    @usableFromInline var center: UnitPoint
    @usableFromInline var startAngle, endAngle: Angle
    public init(gradient: Gradient, center: UnitPoint, startAngle: Angle, endAngle: Angle) {
        self.gradient = gradient; self.center = center; self.startAngle = startAngle; self.endAngle = endAngle
    }
    public init(gradient: Gradient, center: UnitPoint, angle: Angle = .zero) {
        self.init(gradient: gradient, center: center, startAngle: angle, endAngle: .radians(angle.radians + 2 * .pi))
    }
    package var paint: GradientPaint { .init(gradient: gradient, geometry: .unitAngular(center, startAngle, endAngle)) }
}

extension ShapeStyle where Self == LinearGradient {
    public static func linearGradient(_ gradient: Gradient, startPoint: UnitPoint, endPoint: UnitPoint) -> Self {
        .init(gradient: gradient, startPoint: startPoint, endPoint: endPoint)
    }
}
extension ShapeStyle where Self == RadialGradient {
    public static func radialGradient(_ gradient: Gradient, center: UnitPoint, startRadius: CGFloat, endRadius: CGFloat) -> Self {
        .init(gradient: gradient, center: center, startRadius: startRadius, endRadius: endRadius)
    }
}
extension ShapeStyle where Self == AngularGradient {
    public static func angularGradient(_ gradient: Gradient, center: UnitPoint, startAngle: Angle, endAngle: Angle) -> Self {
        .init(gradient: gradient, center: center, startAngle: startAngle, endAngle: endAngle)
    }
    public static func conicGradient(_ gradient: Gradient, center: UnitPoint, angle: Angle = .zero) -> Self {
        .init(gradient: gradient, center: center, angle: angle)
    }
}
