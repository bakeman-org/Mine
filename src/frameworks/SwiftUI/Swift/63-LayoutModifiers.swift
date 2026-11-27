// SPDX-License-Identifier: MIT
public import CoreGraphics
public import Foundation

protocol LayoutNodeModifier: ViewModifier where Body == Never {
    static func nodeKind(_ modifier: _GraphValue<Self>, inputs: _ViewInputs) -> LayoutNode.Kind
}

extension LayoutNodeModifier {
    public func body(content: Content) -> Never { preconditionFailure("This modifier is a layout primitive") }

    nonisolated public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
        body: @escaping (_Graph, _ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        let kind = nodeKind(modifier, inputs: inputs)
        return .init(LayoutNode(kind, children: [body(_Graph(), inputs).node]))
    }

    nonisolated public static func _makeViewList(modifier: _GraphValue<Self>, inputs: _ViewListInputs,
        body: @escaping (_Graph, _ViewListInputs) -> _ViewListOutputs) -> _ViewListOutputs {
        let kind = nodeKind(modifier, inputs: inputs.base)
        return .init(nodes: body(_Graph(), inputs).nodes.map { LayoutNode(kind, children: [$0]) })
    }

    nonisolated public static func _viewListCount(inputs: _ViewListCountInputs,
                                                 body: (_ViewListCountInputs) -> Int?) -> Int? { body(inputs) }
}

@frozen public struct _FrameLayout: LayoutNodeModifier {
    @usableFromInline let width, height: CGFloat?
    @usableFromInline let alignment: Alignment

    public init(width: CGFloat?, height: CGFloat?, alignment: Alignment) {
        self.width = width.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        self.height = height.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        self.alignment = alignment
    }

    static func nodeKind(_ modifier: _GraphValue<Self>, inputs: _ViewInputs) -> LayoutNode.Kind {
        let frame = modifier.value.value
        return .frame(frame.width, frame.height, frame.alignment)
    }
}

@frozen public struct _FixedSizeLayout: LayoutNodeModifier {
    @usableFromInline var horizontal, vertical: Bool

    @inlinable public init(horizontal: Bool = true, vertical: Bool = true) {
        self.horizontal = horizontal
        self.vertical = vertical
    }

    static func nodeKind(_ modifier: _GraphValue<Self>, inputs: _ViewInputs) -> LayoutNode.Kind {
        let fixed = modifier.value.value
        return .fixedSize(fixed.horizontal, fixed.vertical)
    }
}

@frozen public enum ContentMode: Hashable, CaseIterable, Sendable { case fit, fill }

@frozen public struct _AspectRatioLayout: LayoutNodeModifier {
    public var aspectRatio: CGFloat?
    public var contentMode: ContentMode

    @inlinable public init(aspectRatio: CGFloat? = nil, contentMode: ContentMode) {
        self.aspectRatio = aspectRatio
        self.contentMode = contentMode
    }

    static func nodeKind(_ modifier: _GraphValue<Self>, inputs: _ViewInputs) -> LayoutNode.Kind {
        .aspectRatio(modifier.value.value)
    }

    func measure(_ child: LayoutNode, width: CGFloat?, height: CGFloat?, direction: LayoutDirection,
                 spacerAxis: StackAxis?) -> CGSize {
        let offeredWidth = width.flatMap { $0.isFinite ? max(0, $0) : nil }
        let offeredHeight = height.flatMap { $0.isFinite ? max(0, $0) : nil }
        let ratio: CGFloat
        if let explicit = aspectRatio, explicit > 0, explicit.isFinite {
            ratio = explicit
        } else {
            let ideal = child.measure(width: nil, height: nil, direction: direction, spacerAxis: spacerAxis)
            if offeredWidth == nil && offeredHeight == nil { return ideal }
            let natural = ideal.width / ideal.height
            ratio = natural.isFinite && natural > 0 ? natural : 1
        }
        let targetHeight: CGFloat
        switch (offeredWidth, offeredHeight) {
        case let (w?, h?): targetHeight = contentMode == .fit ? min(w / ratio, h) : max(w / ratio, h)
        case let (w?, nil): targetHeight = w / ratio
        case let (nil, h?): targetHeight = h
        default: return child.measure(width: nil, height: nil, direction: direction, spacerAxis: spacerAxis)
        }
        let targetWidth = targetHeight * ratio
        return child.measure(width: targetWidth.isFinite ? targetWidth : offeredWidth,
                             height: targetHeight.isFinite ? targetHeight : offeredHeight,
                             direction: direction, spacerAxis: spacerAxis)
    }
}

@frozen public struct _FlexFrameLayout: LayoutNodeModifier {
    @usableFromInline let minWidth, idealWidth, maxWidth, minHeight, idealHeight, maxHeight: CGFloat?
    @usableFromInline let alignment: Alignment

    public init(minWidth: CGFloat? = nil, idealWidth: CGFloat? = nil, maxWidth: CGFloat? = nil,
                minHeight: CGFloat? = nil, idealHeight: CGFloat? = nil, maxHeight: CGFloat? = nil,
                alignment: Alignment = .center) {
        func bounds(_ minimum: CGFloat?, _ ideal: CGFloat?, _ maximum: CGFloat?) -> (CGFloat?, CGFloat?, CGFloat?) {
            let minimum = minimum.flatMap { $0.isFinite ? max(0, $0) : nil }
            let ideal = ideal.flatMap { $0.isFinite ? max(minimum ?? 0, $0) : nil }
            let maximum = maximum.flatMap { $0.isNaN ? nil : max(ideal ?? minimum ?? 0, $0) }
            return (minimum, ideal, maximum)
        }
        (self.minWidth, self.idealWidth, self.maxWidth) = bounds(minWidth, idealWidth, maxWidth)
        (self.minHeight, self.idealHeight, self.maxHeight) = bounds(minHeight, idealHeight, maxHeight)
        self.alignment = alignment
    }

    static func nodeKind(_ modifier: _GraphValue<Self>, inputs: _ViewInputs) -> LayoutNode.Kind {
        .flexFrame(modifier.value.value)
    }

    func measure(_ child: LayoutNode, width: CGFloat?, height: CGFloat?, direction: LayoutDirection,
                 spacerAxis: StackAxis?) -> CGSize {
        func proposal(_ offered: CGFloat?, _ minimum: CGFloat?, _ ideal: CGFloat?, _ maximum: CGFloat?) -> CGFloat? {
            (offered ?? ideal).map { min(max($0, minimum ?? 0), maximum ?? .infinity) }
        }
        func length(_ child: CGFloat, _ offered: CGFloat?, _ suggested: CGFloat?, _ minimum: CGFloat?,
                    _ ideal: CGFloat?, _ maximum: CGFloat?) -> CGFloat {
            if offered == nil, let ideal { return ideal }
            switch (minimum, maximum) {
            case let (minimum?, maximum?): return min(max(suggested ?? child, minimum), maximum)
            case let (minimum?, nil): return max(min(suggested ?? .infinity, child), minimum)
            case let (nil, maximum?): return min(max(suggested ?? 0, child), maximum)
            default: return child
            }
        }
        let proposedWidth = proposal(width, minWidth, idealWidth, maxWidth)
        let proposedHeight = proposal(height, minHeight, idealHeight, maxHeight)
        let size = child.measure(width: proposedWidth, height: proposedHeight, direction: direction, spacerAxis: spacerAxis)
        let result = CGSize(width: length(size.width, width, proposedWidth, minWidth, idealWidth, maxWidth),
                            height: length(size.height, height, proposedHeight, minHeight, idealHeight, maxHeight))
        let placedWidth = idealWidth == nil && width == nil && result.width > (minWidth ?? -.infinity) &&
                          result.width < (maxWidth ?? .infinity) ? nil : result.width
        let placedHeight = idealHeight == nil && height == nil && result.height > (minHeight ?? -.infinity) &&
                           result.height < (maxHeight ?? .infinity) ? nil : result.height
        if placedWidth != proposedWidth || placedHeight != proposedHeight {
            _ = child.measure(width: placedWidth, height: placedHeight, direction: direction, spacerAxis: spacerAxis)
        }
        return result
    }
}

@frozen public struct _OverlayModifier<Overlay: View>: ViewModifier {
    public var overlay: Overlay
    public var alignment: Alignment

    @inlinable public init(overlay: Overlay, alignment: Alignment = .center) {
        self.overlay = overlay
        self.alignment = alignment
    }

    public func body(content: Content) -> Never { preconditionFailure("This modifier is a layout primitive") }

    nonisolated public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
        body: @escaping (_Graph, _ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        .init(secondaryLayer(modifier[\.overlay], primary: body(_Graph(), inputs).node,
            alignment: modifier.value.value.alignment, behind: false, inputs: inputs))
    }

    nonisolated public static func _makeViewList(modifier: _GraphValue<Self>, inputs: _ViewListInputs,
        body: @escaping (_Graph, _ViewListInputs) -> _ViewListOutputs) -> _ViewListOutputs {
        .init(nodes: body(_Graph(), inputs).nodes.enumerated().map { index, node in
            secondaryLayer(modifier[\.overlay], primary: node, alignment: modifier.value.value.alignment,
                behind: false, inputs: .init(context: inputs.base.context, path: inputs.base.path + "/\(index)"))
        })
    }

    nonisolated public static func _viewListCount(inputs: _ViewListCountInputs,
        body: (_ViewListCountInputs) -> Int?) -> Int? { body(inputs) }
}

@frozen public struct _BackgroundModifier<Background: View>: ViewModifier {
    public var background: Background
    public var alignment: Alignment

    @inlinable public init(background: Background, alignment: Alignment = .center) {
        self.background = background
        self.alignment = alignment
    }

    public func body(content: Content) -> Never { preconditionFailure("This modifier is a layout primitive") }

    nonisolated public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
        body: @escaping (_Graph, _ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        .init(secondaryLayer(modifier[\.background], primary: body(_Graph(), inputs).node,
            alignment: modifier.value.value.alignment, behind: true, inputs: inputs))
    }

    nonisolated public static func _makeViewList(modifier: _GraphValue<Self>, inputs: _ViewListInputs,
        body: @escaping (_Graph, _ViewListInputs) -> _ViewListOutputs) -> _ViewListOutputs {
        .init(nodes: body(_Graph(), inputs).nodes.enumerated().map { index, node in
            secondaryLayer(modifier[\.background], primary: node, alignment: modifier.value.value.alignment,
                behind: true, inputs: .init(context: inputs.base.context, path: inputs.base.path + "/\(index)"))
        })
    }

    nonisolated public static func _viewListCount(inputs: _ViewListCountInputs,
        body: (_ViewListCountInputs) -> Int?) -> Int? { body(inputs) }
}

@frozen public struct _OverlayStyleModifier<Style: ShapeStyle>: ViewModifier {
    public var style: Style
    public var ignoresSafeAreaEdges: Edge.Set

    @inlinable public init(style: Style, ignoresSafeAreaEdges: Edge.Set) {
        self.style = style
        self.ignoresSafeAreaEdges = ignoresSafeAreaEdges
    }

    public func body(content: Content) -> Never { preconditionFailure("This modifier is a layout primitive") }

    private static func overlay(_ modifier: Self, primary: LayoutNode, inputs: _ViewInputs) -> LayoutNode {
        makeStyleLayer(modifier.style, primary: primary, behind: false, environment: inputs.context.environment)
    }

    nonisolated public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
        body: @escaping (_Graph, _ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        .init(overlay(modifier.value.value, primary: body(_Graph(), inputs).node, inputs: inputs))
    }

    nonisolated public static func _makeViewList(modifier: _GraphValue<Self>, inputs: _ViewListInputs,
        body: @escaping (_Graph, _ViewListInputs) -> _ViewListOutputs) -> _ViewListOutputs {
        .init(nodes: body(_Graph(), inputs).nodes.map { overlay(modifier.value.value, primary: $0, inputs: inputs.base) })
    }

    nonisolated public static func _viewListCount(inputs: _ViewListCountInputs,
        body: (_ViewListCountInputs) -> Int?) -> Int? { body(inputs) }
}

@frozen public struct _BackgroundStyleModifier<Style: ShapeStyle>: ViewModifier {
    public var style: Style
    public var ignoresSafeAreaEdges: Edge.Set

    @inlinable public init(style: Style, ignoresSafeAreaEdges: Edge.Set) {
        self.style = style
        self.ignoresSafeAreaEdges = ignoresSafeAreaEdges
    }

    public func body(content: Content) -> Never { preconditionFailure("This modifier is a layout primitive") }

    nonisolated public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
        body: @escaping (_Graph, _ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        .init(makeStyleLayer(modifier.value.value.style, primary: body(_Graph(), inputs).node,
                            behind: true, environment: inputs.context.environment))
    }

    nonisolated public static func _makeViewList(modifier: _GraphValue<Self>, inputs: _ViewListInputs,
        body: @escaping (_Graph, _ViewListInputs) -> _ViewListOutputs) -> _ViewListOutputs {
        let style = modifier.value.value.style
        return .init(nodes: body(_Graph(), inputs).nodes.map {
            makeStyleLayer(style, primary: $0, behind: true, environment: inputs.base.context.environment)
        })
    }

    nonisolated public static func _viewListCount(inputs: _ViewListCountInputs,
        body: (_ViewListCountInputs) -> Int?) -> Int? { body(inputs) }
}

private func makeStyleLayer<Style: ShapeStyle>(_ style: Style, primary: LayoutNode, behind: Bool,
                                               environment: EnvironmentValues) -> LayoutNode {
    let paint = shapePaint(style, in: environment)
    let shape = ShapePresentation(Rectangle(), fill: FillStyle(), color: paint.color,
                                  gradient: paint.gradient, shadows: paint.shadows, direction: environment.layoutDirection)
    return makeSecondaryLayer(primary: primary, layer: LayoutNode(.vectorShape(shape)), alignment: .center, behind: behind)
}

private func secondaryLayer<Secondary: View>(_ view: _GraphValue<Secondary>, primary: LayoutNode,
    alignment: Alignment, behind: Bool, inputs: _ViewInputs) -> LayoutNode {
    let layerPath = inputs.path + (behind ? "/background" : "/overlay")
    let child = Secondary._makeView(view: view, inputs: .init(context: inputs.context, path: layerPath)).node
    return makeSecondaryLayer(primary: primary, layer: child, alignment: alignment, behind: behind)
}

func makeSecondaryLayer(primary: LayoutNode, layer: LayoutNode, alignment: Alignment, behind: Bool) -> LayoutNode {
    let node = LayoutNode(.secondaryLayer(alignment, behind), children: behind ? [layer, primary] : [primary, layer])
    node.layoutPriority = primary.layoutPriority
    node.layoutSpacing = primary.layoutSpacing
    return node
}

@frozen public struct _PaddingLayout: LayoutNodeModifier {
    public var edges: Edge.Set
    public var insets: EdgeInsets?

    public init(edges: Edge.Set = .all, insets: EdgeInsets?) { self.edges = edges; self.insets = insets }

    static func nodeKind(_ modifier: _GraphValue<Self>, inputs: _ViewInputs) -> LayoutNode.Kind {
        let padding = modifier.value.value
        let amount = padding.insets ?? EdgeInsets(_all: 16)
        return .padding(EdgeInsets(top: padding.edges.contains(.top) ? amount.top : 0,
                                  leading: padding.edges.contains(.leading) ? amount.leading : 0,
                                  bottom: padding.edges.contains(.bottom) ? amount.bottom : 0,
                                  trailing: padding.edges.contains(.trailing) ? amount.trailing : 0))
    }
}

@frozen public struct _PositionLayout: LayoutNodeModifier {
    public var position: CGPoint
    public init(position: CGPoint) { self.position = position }
    static func nodeKind(_ modifier: _GraphValue<Self>, inputs: _ViewInputs) -> LayoutNode.Kind {
        .position(modifier.value.value.position)
    }
}

@frozen public struct _HiddenModifier: LayoutNodeModifier {
    public init() {}
    static func nodeKind(_ modifier: _GraphValue<Self>, inputs: _ViewInputs) -> LayoutNode.Kind { .hidden }
}

@frozen public struct _CompositingGroupEffect: LayoutNodeModifier, Equatable {
    @inlinable public init() {}
    static func nodeKind(_ modifier: _GraphValue<Self>, inputs: _ViewInputs) -> LayoutNode.Kind { .compositingGroup }
}

@frozen public struct _AllowsHitTestingModifier: LayoutNodeModifier, Equatable {
    public var allowsHitTesting: Bool
    @inlinable public init(allowsHitTesting: Bool) { self.allowsHitTesting = allowsHitTesting }
    static func nodeKind(_ modifier: _GraphValue<Self>, inputs: _ViewInputs) -> LayoutNode.Kind {
        .hitTesting(modifier.value.value.allowsHitTesting)
    }
}

@frozen public struct _ContentShapeModifier<ContentShape: Shape>: LayoutNodeModifier {
    public var shape: ContentShape
    public var eoFill: Bool

    @inlinable public init(shape: ContentShape, eoFill: Bool = false) {
        self.shape = shape
        self.eoFill = eoFill
    }

    static func nodeKind(_ modifier: _GraphValue<Self>, inputs: _ViewInputs) -> LayoutNode.Kind {
        let value = modifier.value.value
        let direction = inputs.context.environment.layoutDirection
        return .contentShape({ rect in
            let path = value.shape.path(in: rect)
            guard value.shape.layoutDirectionBehavior == .mirrors(in: direction) else { return path }
            return path.applying(CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: rect.width, ty: 0))
        }, value.eoFill)
    }
}

@frozen public struct _OpacityEffect: LayoutNodeModifier, Animatable, Equatable {
    public var opacity: Double
    public init(opacity: Double) { self.opacity = opacity }
    public var animatableData: Double { get { opacity } set { opacity = newValue } }
    static func nodeKind(_ modifier: _GraphValue<Self>, inputs: _ViewInputs) -> LayoutNode.Kind {
        .opacity(inputs.context.animatedSource(modifier, path: inputs.path).value.value.opacity)
    }
}

public enum BlendMode: Equatable, Sendable {
    case normal, multiply, screen, overlay, darken, lighten, colorDodge, colorBurn, softLight, hardLight
    case difference, exclusion, hue, saturation, color, luminosity, sourceAtop, destinationOver, destinationOut
    case plusDarker, plusLighter

    var mode: Int32 {
        switch self {
        case .normal: Int32(kCGBlendModeNormal)
        case .multiply: Int32(kCGBlendModeMultiply)
        case .screen: Int32(kCGBlendModeScreen)
        case .overlay: Int32(kCGBlendModeOverlay)
        case .darken: Int32(kCGBlendModeDarken)
        case .lighten: Int32(kCGBlendModeLighten)
        case .colorDodge: Int32(kCGBlendModeColorDodge)
        case .colorBurn: Int32(kCGBlendModeColorBurn)
        case .softLight: Int32(kCGBlendModeSoftLight)
        case .hardLight: Int32(kCGBlendModeHardLight)
        case .difference: Int32(kCGBlendModeDifference)
        case .exclusion: Int32(kCGBlendModeExclusion)
        case .hue: Int32(kCGBlendModeHue)
        case .saturation: Int32(kCGBlendModeSaturation)
        case .color: Int32(kCGBlendModeColor)
        case .luminosity: Int32(kCGBlendModeLuminosity)
        case .sourceAtop: Int32(kCGBlendModeSourceAtop)
        case .destinationOver: Int32(kCGBlendModeDestinationOver)
        case .destinationOut: Int32(kCGBlendModeDestinationOut)
        case .plusDarker: Int32(kCGBlendModePlusDarker)
        case .plusLighter: Int32(kCGBlendModePlusLighter)
        }
    }
}

@frozen public struct _BlendModeEffect: LayoutNodeModifier, Equatable {
    public var blendMode: BlendMode

    @inlinable public init(blendMode: BlendMode) { self.blendMode = blendMode }

    static func nodeKind(_ modifier: _GraphValue<Self>, inputs: _ViewInputs) -> LayoutNode.Kind {
        .blend(modifier.value.value.blendMode.mode)
    }
}

@frozen public struct _OffsetEffect: LayoutNodeModifier, Animatable, Equatable {
    public var offset: CGSize
    public init(offset: CGSize) { self.offset = offset }
    public var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(offset.width, offset.height) }
        set { offset = CGSize(width: newValue.first, height: newValue.second) }
    }
    static func nodeKind(_ modifier: _GraphValue<Self>, inputs: _ViewInputs) -> LayoutNode.Kind {
        let offset = inputs.context.animatedSource(modifier, path: inputs.path).value.value.offset
        return .transform { _, direction in
            CGAffineTransformMakeTranslation(direction == .rightToLeft ? -offset.width : offset.width, offset.height)
        }
    }
}

private func effectAnchor(_ point: UnitPoint, in rect: CGRect, direction: LayoutDirection) -> CGPoint {
    let x = direction == .rightToLeft ? 1 - point.x : point.x
    return CGPoint(x: rect.minX + x * rect.width, y: rect.minY + point.y * rect.height)
}

@frozen public struct _ScaleEffect: LayoutNodeModifier, Animatable, Equatable {
    public var scale: CGSize
    public var anchor: UnitPoint
    public init(scale: CGSize, anchor: UnitPoint = .center) { self.scale = scale; self.anchor = anchor }
    public var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>> {
        get { .init(.init(scale.width, scale.height), .init(anchor.x, anchor.y)) }
        set {
            scale = CGSize(width: newValue.first.first, height: newValue.first.second)
            anchor = UnitPoint(x: newValue.second.first, y: newValue.second.second)
        }
    }
    static func nodeKind(_ modifier: _GraphValue<Self>, inputs: _ViewInputs) -> LayoutNode.Kind {
        let effect = inputs.context.animatedSource(modifier, path: inputs.path).value.value
        return .transform { rect, direction in
            let center = effectAnchor(effect.anchor, in: rect, direction: direction)
            return CGAffineTransform(a: effect.scale.width, b: 0, c: 0, d: effect.scale.height,
                tx: center.x * (1 - effect.scale.width), ty: center.y * (1 - effect.scale.height))
        }
    }
}

@frozen public struct _RotationEffect: LayoutNodeModifier, Animatable, Equatable {
    public var angle: Angle
    public var anchor: UnitPoint
    public init(angle: Angle, anchor: UnitPoint = .center) { self.angle = angle; self.anchor = anchor }
    public var animatableData: AnimatablePair<Double, AnimatablePair<CGFloat, CGFloat>> {
        get { .init(angle.radians, .init(anchor.x, anchor.y)) }
        set { angle.radians = newValue.first; anchor = UnitPoint(x: newValue.second.first, y: newValue.second.second) }
    }
    static func nodeKind(_ modifier: _GraphValue<Self>, inputs: _ViewInputs) -> LayoutNode.Kind {
        let effect = inputs.context.animatedSource(modifier, path: inputs.path).value.value
        return .transform { rect, direction in
            let center = effectAnchor(effect.anchor, in: rect, direction: direction)
            let angle = direction == .rightToLeft ? -effect.angle.radians : effect.angle.radians
            let rotation = CGAffineTransformMakeRotation(CGFloat(angle))
            let projected = CGPointApplyAffineTransform(center, rotation)
            return CGAffineTransform(a: rotation.a, b: rotation.b, c: rotation.c, d: rotation.d,
                                     tx: center.x - projected.x, ty: center.y - projected.y)
        }
    }
}

public struct _ShadowEffect: LayoutNodeModifier, Animatable {
    public var color: Color
    public var radius, x, y: CGFloat
    public init(color: Color, radius: CGFloat, x: CGFloat, y: CGFloat) {
        self.color = color; self.radius = radius; self.x = x; self.y = y
    }
    public var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
        get { .init(radius, .init(x, y)) }
        set { radius = newValue.first; x = newValue.second.first; y = newValue.second.second }
    }
    static func nodeKind(_ modifier: _GraphValue<Self>, inputs: _ViewInputs) -> LayoutNode.Kind {
        let shadow = inputs.context.animatedSource(modifier, path: inputs.path).value.value
        return .shadow(.drop(color: shadow.color, radius: shadow.radius, x: shadow.x, y: shadow.y))
    }
}

extension View {
    @inlinable nonisolated public func compositingGroup() -> some View { modifier(_CompositingGroupEffect()) }
    @inlinable nonisolated public func allowsHitTesting(_ enabled: Bool) -> some View {
        modifier(_AllowsHitTestingModifier(allowsHitTesting: enabled))
    }
    @inlinable nonisolated public func contentShape<S: Shape>(_ shape: S, eoFill: Bool = false) -> some View {
        modifier(_ContentShapeModifier(shape: shape, eoFill: eoFill))
    }
    @inlinable nonisolated public func blendMode(_ mode: BlendMode) -> some View {
        modifier(_BlendModeEffect(blendMode: mode))
    }
    @inlinable nonisolated public func fixedSize(horizontal: Bool, vertical: Bool) -> some View {
        modifier(_FixedSizeLayout(horizontal: horizontal, vertical: vertical))
    }
    @inlinable nonisolated public func fixedSize() -> some View { fixedSize(horizontal: true, vertical: true) }
    @inlinable nonisolated public func aspectRatio(_ aspectRatio: CGFloat? = nil, contentMode: ContentMode) -> some View {
        modifier(_AspectRatioLayout(aspectRatio: aspectRatio, contentMode: contentMode))
    }
    @inlinable nonisolated public func aspectRatio(_ aspectRatio: CGSize, contentMode: ContentMode) -> some View {
        self.aspectRatio(aspectRatio.height > 0 ? aspectRatio.width / aspectRatio.height : nil, contentMode: contentMode)
    }
    @inlinable nonisolated public func scaledToFit() -> some View { aspectRatio(contentMode: .fit) }
    @inlinable nonisolated public func scaledToFill() -> some View { aspectRatio(contentMode: .fill) }
    @inlinable nonisolated public func overlay<Overlay: View>(_ overlay: Overlay, alignment: Alignment = .center) -> some View {
        modifier(_OverlayModifier(overlay: overlay, alignment: alignment))
    }
    @inlinable nonisolated public func overlay<Overlay: View>(alignment: Alignment = .center,
        @ViewBuilder content: () -> Overlay) -> some View { overlay(content(), alignment: alignment) }
    @inlinable nonisolated public func overlay<Style: ShapeStyle>(_ style: Style,
        ignoresSafeAreaEdges edges: Edge.Set = .all) -> some View {
        modifier(_OverlayStyleModifier(style: style, ignoresSafeAreaEdges: edges))
    }
    @inlinable nonisolated public func background<Background: View>(_ background: Background,
        alignment: Alignment = .center) -> some View { modifier(_BackgroundModifier(background: background, alignment: alignment)) }
    @inlinable nonisolated public func background<Background: View>(alignment: Alignment = .center,
        @ViewBuilder content: () -> Background) -> some View { background(content(), alignment: alignment) }
    @inlinable nonisolated public func background<Style: ShapeStyle>(_ style: Style,
        ignoresSafeAreaEdges edges: Edge.Set = .all) -> some View {
        modifier(_BackgroundStyleModifier(style: style, ignoresSafeAreaEdges: edges))
    }
    nonisolated public func position(_ point: CGPoint) -> some View { modifier(_PositionLayout(position: point)) }
    nonisolated public func position(x: CGFloat = 0, y: CGFloat = 0) -> some View { position(CGPoint(x: x, y: y)) }
    nonisolated public func hidden() -> some View { modifier(_HiddenModifier()) }
    nonisolated public func offset(_ offset: CGSize) -> some View { modifier(_OffsetEffect(offset: offset)) }
    nonisolated public func offset(x: CGFloat = 0, y: CGFloat = 0) -> some View { offset(CGSize(width: x, height: y)) }
    nonisolated public func scaleEffect(_ scale: CGSize, anchor: UnitPoint = .center) -> some View {
        modifier(_ScaleEffect(scale: scale, anchor: anchor))
    }
    nonisolated public func scaleEffect(_ scale: CGFloat, anchor: UnitPoint = .center) -> some View {
        scaleEffect(CGSize(width: scale, height: scale), anchor: anchor)
    }
    nonisolated public func scaleEffect(x: CGFloat = 1, y: CGFloat = 1, anchor: UnitPoint = .center) -> some View {
        scaleEffect(CGSize(width: x, height: y), anchor: anchor)
    }
    nonisolated public func rotationEffect(_ angle: Angle, anchor: UnitPoint = .center) -> some View {
        modifier(_RotationEffect(angle: angle, anchor: anchor))
    }
    nonisolated public func shadow(color: Color = Color(white: 0, opacity: 0.33), radius: CGFloat,
                                   x: CGFloat = 0, y: CGFloat = 0) -> some View {
        modifier(_ShadowEffect(color: color, radius: radius, x: x, y: y))
    }
}

private struct DrawingGroupEffect: LayoutNodeModifier {
    var opaque: Bool
    var mode: ColorRenderingMode
    static func nodeKind(_ modifier: _GraphValue<Self>, inputs: _ViewInputs) -> LayoutNode.Kind {
        .drawingGroup(modifier.value.value.opaque, modifier.value.value.mode)
    }
}
extension View {
    nonisolated public func drawingGroup(opaque: Bool = false, colorMode: ColorRenderingMode = .nonLinear) -> some View {
        modifier(DrawingGroupEffect(opaque: opaque, mode: colorMode))
    }
}
