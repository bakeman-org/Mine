// SPDX-License-Identifier: MIT
public import CoreGraphics
public import Foundation
import MineSwiftUIHosting

public enum ColorRenderingMode: Sendable { case nonLinear, linear, extendedLinear }

final class CanvasCommands {
    var commands: [() -> Void] = []
    func draw() { for command in commands { command() } }
}

@frozen public struct GraphicsContext {
    @usableFromInline final class Storage {
        var commands: CanvasCommands
        var bounds: CGRect
        var opacity = 1.0
        var blendMode = BlendMode.normal
        var environment: EnvironmentValues
        var transform = CGAffineTransformIdentity
        var clips: [(Path, FillStyle, ClipOptions)] = []
        var filters: [(Filter, FilterOptions)] = []

        init(commands: CanvasCommands, bounds: CGRect, environment: EnvironmentValues) {
            self.commands = commands; self.bounds = bounds; self.environment = environment
        }
        func copy(commands: CanvasCommands? = nil) -> Storage {
            let copy = Storage(commands: commands ?? self.commands, bounds: bounds, environment: environment)
            copy.opacity = opacity; copy.blendMode = blendMode; copy.transform = transform
            copy.clips = clips; copy.filters = filters
            return copy
        }
    }
    @usableFromInline var storage: Storage

    fileprivate init(bounds: CGRect, environment: EnvironmentValues) {
        storage = Storage(commands: CanvasCommands(), bounds: bounds, environment: environment)
    }
    private mutating func mutate() {
        if !isKnownUniquelyReferenced(&storage) { storage = storage.copy() }
    }

    public var opacity: Double {
        get { storage.opacity }
        set { mutate(); storage.opacity = min(1, max(0, newValue)) }
    }
    public var blendMode: BlendMode {
        get { storage.blendMode }
        set { mutate(); storage.blendMode = newValue }
    }
    public var environment: EnvironmentValues {
        get { storage.environment }
        set { mutate(); storage.environment = newValue }
    }
    public var transform: CGAffineTransform {
        get { storage.transform }
        set { mutate(); storage.transform = newValue }
    }
    public mutating func concatenate(_ matrix: CGAffineTransform) {
        transform = CGAffineTransformConcat(matrix, transform)
    }
    public mutating func translateBy(x: CGFloat, y: CGFloat) { concatenate(CGAffineTransformMakeTranslation(x, y)) }
    public mutating func scaleBy(x: CGFloat, y: CGFloat) { concatenate(CGAffineTransformMakeScale(x, y)) }
    public mutating func rotate(by angle: Angle) { concatenate(CGAffineTransformMakeRotation(CGFloat(angle.radians))) }

    @frozen public struct BlendMode: RawRepresentable, Equatable, Sendable {
        public let rawValue: Int32
        public init(rawValue: Int32) { self.rawValue = rawValue }
        public static var normal: Self { .init(rawValue: Int32(kCGBlendModeNormal)) }
        public static var multiply: Self { .init(rawValue: Int32(kCGBlendModeMultiply)) }
        public static var screen: Self { .init(rawValue: Int32(kCGBlendModeScreen)) }
        public static var copy: Self { .init(rawValue: Int32(kCGBlendModeCopy)) }
        public static var sourceAtop: Self { .init(rawValue: Int32(kCGBlendModeSourceAtop)) }
        public static var destinationOut: Self { .init(rawValue: Int32(kCGBlendModeDestinationOut)) }
    }

    @frozen public struct ClipOptions: OptionSet, Sendable {
        public let rawValue: UInt32
        public init(rawValue: UInt32) { self.rawValue = rawValue }
        public static var inverse: Self { .init(rawValue: 1) }
    }
    @frozen public struct GradientOptions: OptionSet, Sendable {
        public let rawValue: UInt32
        public init(rawValue: UInt32) { self.rawValue = rawValue }
        public static var `repeat`: Self { .init(rawValue: 1) }
        public static var mirror: Self { .init(rawValue: 2) }
        public static var linearColor: Self { .init(rawValue: 4) }
    }
    @frozen public struct BlurOptions: OptionSet, Sendable {
        public let rawValue: UInt32
        public init(rawValue: UInt32) { self.rawValue = rawValue }
        public static var opaque: Self { .init(rawValue: 1) }
        public static var dithersResult: Self { .init(rawValue: 2) }
    }
    @frozen public struct ShadowOptions: OptionSet, Sendable {
        public let rawValue: UInt32
        public init(rawValue: UInt32) { self.rawValue = rawValue }
        public static var shadowOnly: Self { .init(rawValue: 1) }
        public static var shadowAbove: Self { .init(rawValue: 2) }
        public static var invertsAlpha: Self { .init(rawValue: 4) }
        public static var disablesGroup: Self { .init(rawValue: 8) }
    }
    @frozen public struct FilterOptions: OptionSet, Sendable {
        public let rawValue: UInt32
        public init(rawValue: UInt32) { self.rawValue = rawValue }
        public static var linearColor: Self { .init(rawValue: 1) }
    }

    public struct Filter {
        enum Operation {
            case blur(CGFloat, BlurOptions)
            case shadow(ShadowStyle, BlendMode, ShadowOptions)
        }
        let operation: Operation

        public static func blur(radius: CGFloat, options: BlurOptions = []) -> Self { .init(operation: .blur(radius, options)) }
        public static func shadow(color: Color = Color(white: 0, opacity: 0.33), radius: CGFloat,
                                  x: CGFloat = 0, y: CGFloat = 0, blendMode: BlendMode = .normal,
                                  options: ShadowOptions = []) -> Self {
            .init(operation: .shadow(.drop(color: color, radius: radius, x: x, y: y), blendMode, options))
        }

        func command() -> MineHostingEffect {
            switch operation {
            case let .blur(radius, options):
                .init(radius: Double(radius), offsetX: 0, offsetY: 0, red: 0, green: 0, blue: 0,
                      alpha: 0, kind: UInt32(options.contains(.opaque) ? MineHostingOpaqueBlur : MineHostingBlur), options: 0)
            case let .shadow(shadow, _, options):
                Self.shadowCommand(shadow, options)
            }
        }

        private static func shadowCommand(_ shadow: ShadowStyle, _ options: ShadowOptions) -> MineHostingEffect {
            var command = shadow.command(opacity: 1)
            command.options = options.rawValue & 7
            return command
        }
    }

    public struct Shading {
        enum Paint { case color(Color), foreground, gradient(GradientPaint, GradientOptions) }
        let paint: Paint
        public static var foreground: Self { .init(paint: .foreground) }
        public static func color(_ color: Color) -> Self { .init(paint: .color(color)) }
        public static func linearGradient(_ gradient: Gradient, startPoint: CGPoint, endPoint: CGPoint,
                                          options: GradientOptions = []) -> Self {
            .init(paint: .gradient(.init(gradient: gradient, geometry: .linear(startPoint, endPoint)), options))
        }
        public static func radialGradient(_ gradient: Gradient, center: CGPoint, startRadius: CGFloat, endRadius: CGFloat,
                                          options: GradientOptions = []) -> Self {
            .init(paint: .gradient(.init(gradient: gradient, geometry: .radial(center, startRadius, endRadius)), options))
        }
        public static func conicGradient(_ gradient: Gradient, center: CGPoint, angle: Angle = .zero,
                                         options: GradientOptions = []) -> Self {
            .init(paint: .gradient(.init(gradient: gradient,
                geometry: .angular(center, angle, .radians(angle.radians + 2 * .pi))), options))
        }
    }

    public mutating func clip(to path: Path, style: FillStyle = .init(), options: ClipOptions = []) {
        mutate()
        storage.clips.append((path.applying(transform), style, options))
    }
    public var clipBoundingRect: CGRect {
        let result = storage.clips.reduce(storage.bounds) { bounds, clip in
            clip.2.contains(.inverse) ? bounds : CGRectIntersection(bounds, clip.0.boundingRect)
        }
        return CGRectApplyAffineTransform(result, CGAffineTransformInvert(transform))
    }
    public mutating func addFilter(_ filter: Filter, options: FilterOptions = []) {
        mutate()
        storage.filters.append((filter, options))
    }

    private func record(in bounds: CGRect, _ draw: @escaping () -> Void) {
        let clips = storage.clips, filters = storage.filters
        let viewport = storage.bounds, transform = storage.transform, blend = blendMode.rawValue
        let extent = CGRectApplyAffineTransform(bounds, transform)
        storage.commands.commands.append {
            func drawing(_ index: Int) {
                if index == 0 { drawHostingTransform(transform, content: draw) }
                else { drawHostingEffect(filters[index - 1].0.command(), in: extent) { drawing(index - 1) } }
            }
            func clipping(_ index: Int) {
                if index == clips.count {
                    drawHostingBlend(blend, in: extent) { drawing(filters.count) }
                    return
                }
                let (clip, style, options) = clips[index]
                if options.contains(.inverse) {
                    var inverse = Path(viewport)
                    inverse.addPath(clip)
                    drawHostingClip(inverse, in: viewport, evenOdd: true) { clipping(index + 1) }
                } else {
                    drawHostingClip(clip, in: viewport, evenOdd: style.isEOFilled) { clipping(index + 1) }
                }
            }
            clipping(0)
        }
    }

    public func fill(_ path: Path, with shading: Shading, style: FillStyle = .init()) {
        let color = environment.foregroundColor
        let opacity = self.opacity
        let bounds = storage.bounds
        guard opacity > 0, !path.isEmpty else { return }
        record(in: path.boundingRect) {
            switch shading.paint {
            case let .gradient(gradient, options):
                gradient.draw(path, in: bounds, origin: .zero, style: style, opacity: opacity, options: options.rawValue)
            default:
                let ink: Color? = switch shading.paint { case let .color(value): value; default: color }
                mine_hosting_fill_path(path.nativePath, 0, 0, style.isEOFilled ? 1 : 0, style.isAntialiased ? 1 : 0,
                    ink?.red ?? -1, ink?.green ?? -1, ink?.blue ?? -1, (ink?.opacity ?? 1) * opacity)
            }
        }
    }
    public func stroke(_ path: Path, with shading: Shading, style: StrokeStyle) {
        fill(path.strokedPath(style), with: shading)
    }
    public func stroke(_ path: Path, with shading: Shading, lineWidth: CGFloat = 1) {
        stroke(path, with: shading, style: StrokeStyle(lineWidth: lineWidth))
    }

    public func drawLayer(content: (inout GraphicsContext) throws -> Void) rethrows {
        var child = GraphicsContext(bounds: storage.bounds, environment: environment)
        try content(&child)
        let commands = child.storage.commands
        record(in: storage.bounds) {
            let isolated = MineHostingEffect(radius: 0, offsetX: 0, offsetY: 0, red: 0, green: 0,
                                             blue: 0, alpha: 0, kind: UInt32(MineHostingBlur), options: 0)
            drawHostingEffect(isolated, in: storage.bounds) { commands.draw() }
        }
    }

    public func withCGContext(content: (CGContext) throws -> Void) rethrows {
        let bounds = storage.bounds
        let scale = mine_hosting_drawing_scale()
        let width = ceil(Double(bounds.width) * scale), height = ceil(Double(bounds.height) * scale)
        guard width >= 1, height >= 1, width <= 16384, height <= 16384,
              let space = CGColorSpaceCreateDeviceRGB()?.takeRetainedValue(),
              let bitmap = CGBitmapContextCreate(nil, Int(width), Int(height), 8, 0, space,
                  UInt32(kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little))?.takeRetainedValue() else { return }
        CGContextTranslateCTM(bitmap, 0, CGFloat(height))
        CGContextScaleCTM(bitmap, CGFloat(scale), -CGFloat(scale))
        try content(bitmap)
        guard let image = CGBitmapContextCreateImage(bitmap)?.takeRetainedValue() else { return }
        let opacity = self.opacity
        let snapshot = CanvasBitmap(image)
        record(in: bounds) { mine_hosting_draw_cg_image(snapshot.pointer, bounds, opacity) }
    }

    fileprivate func draw() { storage.commands.draw() }
}

private final class CanvasBitmap {
    let image: CGImage
    var pointer: UnsafeRawPointer { UnsafeRawPointer(Unmanaged.passUnretained(image).toOpaque()) }
    init(_ image: CGImage) { self.image = image }
}

public struct Canvas<Symbols: View>: PrimitiveView {
    public var isOpaque: Bool
    public var colorMode: ColorRenderingMode
    public var rendersAsynchronously: Bool
    public var renderer: (inout GraphicsContext, CGSize) -> Void
    public var symbols: Symbols

    public init(opaque: Bool = false, colorMode: ColorRenderingMode = .nonLinear,
                rendersAsynchronously: Bool = false, renderer: @escaping (inout GraphicsContext, CGSize) -> Void,
                @ViewBuilder symbols: () -> Symbols) {
        isOpaque = opaque; self.colorMode = colorMode; self.rendersAsynchronously = rendersAsynchronously
        self.renderer = renderer; self.symbols = symbols()
    }

    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let environment = inputs.context.environment
        let render = view.value.value.renderer
        return .init(LayoutNode(.canvas { bounds, opacity in
            var graphics = GraphicsContext(bounds: CGRect(origin: .zero, size: bounds.size), environment: environment)
            graphics.opacity = opacity
            render(&graphics, bounds.size)
            let local = Path(CGRect(origin: .zero, size: bounds.size))
            drawHostingTransform(CGAffineTransformMakeTranslation(bounds.minX, bounds.minY)) {
                drawHostingClip(local, in: CGRect(origin: .zero, size: bounds.size), evenOdd: false) { graphics.draw() }
            }
        }))
    }
}

extension Canvas where Symbols == EmptyView {
    public init(opaque: Bool = false, colorMode: ColorRenderingMode = .nonLinear,
                rendersAsynchronously: Bool = false, renderer: @escaping (inout GraphicsContext, CGSize) -> Void) {
        self.init(opaque: opaque, colorMode: colorMode, rendersAsynchronously: rendersAsynchronously,
                  renderer: renderer) { EmptyView() }
    }
}
