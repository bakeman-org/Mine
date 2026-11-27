// SPDX-License-Identifier: MIT
public import CoreGraphics
public import Foundation
import AppKit

private enum BackgroundColorKey: EnvironmentKey { static let defaultValue: Color? = nil }

@frozen public struct BackgroundStyle: ShapeStyle {
    @inlinable public init() {}
    public func resolve(in environment: EnvironmentValues) -> Color {
        environment[BackgroundColorKey.self] ?? Color(white: environment.colorScheme == .dark ? 0.12 : 0.96)
    }
}

public struct Material: ShapeStyle, Equatable, Sendable {
    private var thickness: UInt8
    public static let ultraThin = Self(thickness: 0)
    public static let thin = Self(thickness: 1)
    public static let regular = Self(thickness: 2)
    public static let thick = Self(thickness: 3)
    public static let ultraThick = Self(thickness: 4)
    public static let bar = Self(thickness: 5)

    public func resolve(in environment: EnvironmentValues) -> Color {
        let amounts = [0.34, 0.48, 0.64, 0.76, 0.88, 0.81]
        let ink = BackgroundStyle().resolve(in: environment)
        return ink.opacity(amounts[Int(thickness)])
    }
}

extension ShapeStyle where Self == BackgroundStyle {
    public static var background: Self { .init() }
}
extension ShapeStyle where Self == Material {
    public static var ultraThinMaterial: Self { .ultraThin }
    public static var thinMaterial: Self { .thin }
    public static var regularMaterial: Self { .regular }
    public static var thickMaterial: Self { .thick }
    public static var ultraThickMaterial: Self { .ultraThick }
    public static var bar: Self { Material.bar }
}

@frozen public struct _EnvironmentBackgroundStyleModifier<Style: ShapeStyle>: ViewModifier {
    @usableFromInline var style: Style
    @inlinable init(style: Style) { self.style = style }
    public func body(content: Content) -> Never { preconditionFailure("Background style is a graph modifier") }

    private static func apply<T>(_ modifier: Self, context: HostingContext, _ body: () -> T) -> T {
        let previous = context.environment
        context.environment[BackgroundColorKey.self] = resolveStyle(modifier.style, in: previous)
        context.environment.backgroundMaterial = modifier.style as? Material
        defer { context.environment = previous }
        return body()
    }

    nonisolated public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
        body: @escaping (_Graph, _ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        apply(modifier.value.value, context: inputs.context) { body(_Graph(), inputs) }
    }

    nonisolated public static func _makeViewList(modifier: _GraphValue<Self>, inputs: _ViewListInputs,
        body: @escaping (_Graph, _ViewListInputs) -> _ViewListOutputs) -> _ViewListOutputs {
        apply(modifier.value.value, context: inputs.base.context) { body(_Graph(), inputs) }
    }
}

@frozen public struct _InsettableBackgroundShapeModifier<Style: ShapeStyle, Bounds: InsettableShape>: ViewModifier {
    public var style: Style
    public var shape: Bounds
    public var fillStyle: FillStyle

    @inlinable public init(style: Style, shape: Bounds, fillStyle: FillStyle) {
        self.style = style; self.shape = shape; self.fillStyle = fillStyle
    }

    public func body(content: Content) -> Never { preconditionFailure("Background style is a rendering primitive") }

    private static func decorate(_ modifier: Self, primary: LayoutNode, environment: EnvironmentValues) -> LayoutNode {
        let paint = shapePaint(modifier.style, in: environment)
        let shape = ShapePresentation(modifier.shape, fill: modifier.fillStyle, color: paint.color,
                                      gradient: paint.gradient, shadows: paint.shadows, direction: environment.layoutDirection)
        return makeSecondaryLayer(primary: primary, layer: LayoutNode(.vectorShape(shape)), alignment: .center, behind: true)
    }

    nonisolated public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
        body: @escaping (_Graph, _ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        .init(decorate(modifier.value.value, primary: body(_Graph(), inputs).node, environment: inputs.context.environment))
    }

    nonisolated public static func _makeViewList(modifier: _GraphValue<Self>, inputs: _ViewListInputs,
        body: @escaping (_Graph, _ViewListInputs) -> _ViewListOutputs) -> _ViewListOutputs {
        .init(nodes: body(_Graph(), inputs).nodes.map {
            decorate(modifier.value.value, primary: $0, environment: inputs.base.context.environment)
        })
    }
}

extension View {
    @inlinable nonisolated public func backgroundStyle<Style: ShapeStyle>(_ style: Style) -> some View {
        modifier(_EnvironmentBackgroundStyleModifier(style: style))
    }

    @inlinable nonisolated public func background<Style: ShapeStyle, Bounds: InsettableShape>(_ style: Style,
        in shape: Bounds, fillStyle: FillStyle = FillStyle()) -> some View {
        modifier(_InsettableBackgroundShapeModifier(style: style, shape: shape, fillStyle: fillStyle))
    }
}
