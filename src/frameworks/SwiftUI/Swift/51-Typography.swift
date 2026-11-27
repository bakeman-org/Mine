// SPDX-License-Identifier: MIT
public import AppKit
public import CoreGraphics
public import Foundation
import MineSwiftUIHosting

public struct Font: Hashable, Sendable {
    public enum Design: Hashable, Sendable {
        case `default`, serif, rounded, monospaced
    }

    public struct Weight: Hashable, Sendable {
        package var value: Double
        public static var ultraLight: Self { Self(value: -0.8) }
        public static var thin: Self { Self(value: -0.6) }
        public static var light: Self { Self(value: -0.4) }
        public static var regular: Self { Self(value: 0) }
        public static var medium: Self { Self(value: 0.23) }
        public static var semibold: Self { Self(value: 0.30) }
        public static var bold: Self { Self(value: 0.40) }
        public static var heavy: Self { Self(value: 0.56) }
        public static var black: Self { Self(value: 0.62) }
        public static func == (lhs: Self, rhs: Self) -> Bool { lhs.value == rhs.value }
        public func hash(into hasher: inout Hasher) { hasher.combine(value) }
    }

    public enum TextStyle: Hashable, Sendable {
        case largeTitle, title, title2, title3, headline, subheadline, body, callout
        case footnote, caption, caption2

        package var size: Double {
            switch self {
            case .largeTitle: 26
            case .title: 22
            case .title2: 17
            case .title3: 15
            case .headline, .body: 13
            case .subheadline, .callout: 12
            case .footnote: 10
            case .caption, .caption2: 10
            }
        }
    }

    package var size: Double
    package var weight: Weight?
    package var design: Design
    package var name: String?
    package var tabularDigits = false
    package var scalingStyle: TextStyle?

    public static func system(size: CGFloat, weight: Weight? = nil, design: Design? = nil) -> Self {
        Self(size: size.isFinite && size > 0 ? Double(size) : 13, weight: weight,
             design: design ?? .default, name: nil)
    }

    public static func system(_ style: TextStyle, design: Design? = nil, weight: Weight? = nil) -> Self {
        system(size: CGFloat(style.size), weight: weight ?? (style == .headline ? .semibold : nil),
               design: design)
    }

    public static func custom(_ name: String, fixedSize: CGFloat) -> Self {
        var font = system(size: fixedSize)
        font.name = name
        return font
    }

    public static func custom(_ name: String, size: CGFloat) -> Self { custom(name, size: size, relativeTo: .body) }
    public static func custom(_ name: String, size: CGFloat, relativeTo style: TextStyle) -> Self {
        var font = custom(name, fixedSize: size)
        font.scalingStyle = style
        return font
    }
    func scaled(in environment: EnvironmentValues) -> Self {
        guard let scalingStyle else { return self }
        var font = self
        font.size *= environment.dynamicTypeSize.fontScale(relativeTo: scalingStyle)
        font.scalingStyle = nil
        return font
    }
    public static var largeTitle: Self { system(.largeTitle) }
    public static var title: Self { system(.title) }
    public static var title2: Self { system(.title2) }
    public static var title3: Self { system(.title3) }
    public static var headline: Self { system(.headline) }
    public static var subheadline: Self { system(.subheadline) }
    public static var body: Self { system(.body) }
    public static var callout: Self { system(.callout) }
    public static var footnote: Self { system(.footnote) }
    public static var caption: Self { system(.caption) }
    public static var caption2: Self { system(.caption2) }

    public func weight(_ weight: Weight) -> Self {
        var result = self
        result.weight = weight
        return result
    }

    public func monospacedDigit() -> Self {
        var result = self
        result.tabularDigits = true
        return result
    }

    public func monospaced() -> Self {
        var result = self
        result.design = .monospaced
        return result
    }

    package func platformFont() -> NSFont {
        let designIndex: Int32 = switch design {
        case .default: 0
        case .serif: 1
        case .rounded: 2
        case .monospaced: 3
        }
        let value: UnsafeMutableRawPointer? = if let name {
            name.withCString { mine_hosting_font($0, size, weight?.value ?? 0, designIndex,
                                                 tabularDigits ? 1 : 0) }
        } else {
            mine_hosting_font(nil, size, weight?.value ?? 0, designIndex, tabularDigits ? 1 : 0)
        }
        return value.map { Unmanaged<NSFont>.fromOpaque($0).takeRetainedValue() }
            ?? NSFont.systemFont(ofSize: CGFloat(size))
    }
}

public enum TextAlignment: Equatable, Hashable, Sendable {
    case leading, center, trailing
}

extension Text {
    public enum TruncationMode: Hashable, Sendable {
        case head, middle, tail
    }
    public enum Case: Hashable, Sendable {
        case uppercase, lowercase
    }

    public func font(_ font: Font?) -> Text {
        var result = self
        result.modifiers.append(.font(font))
        return result
    }

    public func fontWeight(_ weight: Font.Weight?) -> Text {
        var result = self
        result.modifiers.append(.weight(weight))
        return result
    }

    public func foregroundColor(_ color: Color?) -> Text {
        var result = self
        result.modifiers.append(.foregroundColor(color))
        return result
    }

    public func foregroundStyle<S: ShapeStyle>(_ style: S) -> Text {
        var result = self
        result.modifiers.append(.foregroundStyle(AnyTextShapeStyle(style)))
        return result
    }

    public func monospacedDigit() -> Text {
        var result = self
        result.modifiers.append(.monospacedDigit)
        return result
    }
}

public protocol ShapeStyle {
    associatedtype Resolved: ShapeStyle = Never
    func resolve(in environment: EnvironmentValues) -> Resolved
}

extension ShapeStyle where Resolved == Never {
    public func resolve(in environment: EnvironmentValues) -> Never {
        preconditionFailure("This style has no further resolution")
    }
}

extension Color: ShapeStyle {}
extension Never: ShapeStyle {}

package func resolveStyle<S: ShapeStyle>(_ style: S, in environment: EnvironmentValues) -> Color? {
    if style is ForegroundStyle { return environment.foregroundColor ?? .primary }
    return shapePaint(style, in: environment).color
}

@usableFromInline package final class AnyTextShapeStyle: Equatable {
    let color: (EnvironmentValues) -> Color?
    init<S: ShapeStyle>(_ style: S) { color = { resolveStyle(style, in: $0) } }
    @usableFromInline package static func == (lhs: AnyTextShapeStyle, rhs: AnyTextShapeStyle) -> Bool {
        lhs === rhs
    }
}

extension AttributeScopes {
    public struct SwiftUIAttributes: AttributeScope {
        public enum ForegroundColorAttribute: AttributedStringKey {
            public typealias Value = Color
            public static let name = "SwiftUI.ForegroundColor"
        }
        public enum FontAttribute: AttributedStringKey {
            public typealias Value = SwiftUI.Font
            public static let name = "SwiftUI.Font"
        }
        public let foregroundColor: ForegroundColorAttribute
        public let font: FontAttribute
        public let foundation: FoundationAttributes
    }
    public var swiftUI: SwiftUIAttributes.Type { SwiftUIAttributes.self }
}

extension AttributeDynamicLookup {
    public subscript<T: AttributedStringKey>(dynamicMember keyPath: KeyPath<AttributeScopes.SwiftUIAttributes, T>) -> T {
        self[T.self]
    }
}

private enum FontKey: EnvironmentKey { static let defaultValue: Font? = nil }
private enum ForegroundColorKey: EnvironmentKey { static let defaultValue: Color? = nil }
private enum SecondaryForegroundColorKey: EnvironmentKey { static let defaultValue: Color? = nil }
private enum TextAlignmentKey: EnvironmentKey { static let defaultValue = TextAlignment.leading }
private enum TextCaseKey: EnvironmentKey { static let defaultValue: Text.Case? = nil }
private enum TextTruncationKey: EnvironmentKey { static let defaultValue = Text.TruncationMode.tail }
private enum TextLineLimitKey: EnvironmentKey { static let defaultValue: Int? = nil }
private enum TextLineSpacingKey: EnvironmentKey { static let defaultValue: CGFloat = 0 }
private enum MinimumScaleFactorKey: EnvironmentKey { static let defaultValue: CGFloat = 1 }
private enum MonospacedDigitsKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    public var font: Font? {
        get { self[FontKey.self] }
        set { self[FontKey.self] = newValue }
    }
    public var foregroundColor: Color? {
        get { self[ForegroundColorKey.self] }
        set { self[ForegroundColorKey.self] = newValue }
    }
    package var secondaryForegroundColor: Color? {
        get { self[SecondaryForegroundColorKey.self] }
        set { self[SecondaryForegroundColorKey.self] = newValue }
    }
    public var multilineTextAlignment: TextAlignment {
        get { self[TextAlignmentKey.self] }
        set { self[TextAlignmentKey.self] = newValue }
    }
    public var textCase: Text.Case? {
        get { self[TextCaseKey.self] }
        set { self[TextCaseKey.self] = newValue }
    }
    public var truncationMode: Text.TruncationMode {
        get { self[TextTruncationKey.self] }
        set { self[TextTruncationKey.self] = newValue }
    }
    public var lineLimit: Int? {
        get { self[TextLineLimitKey.self] }
        set { self[TextLineLimitKey.self] = newValue }
    }
    public var lineSpacing: CGFloat {
        get { self[TextLineSpacingKey.self] }
        set { self[TextLineSpacingKey.self] = newValue }
    }
    public var minimumScaleFactor: CGFloat {
        get { self[MinimumScaleFactorKey.self] }
        set { self[MinimumScaleFactorKey.self] = newValue.isFinite ? min(1, max(0, newValue)) : 1 }
    }
    package var monospacedDigits: Bool {
        get { self[MonospacedDigitsKey.self] }
        set { self[MonospacedDigitsKey.self] = newValue }
    }
}

extension View {
    public func environment<Value>(_ keyPath: WritableKeyPath<EnvironmentValues, Value>, _ value: Value) -> some View {
        modifier(_EnvironmentKeyWritingModifier(keyPath: keyPath, value: value))
    }
    public func font(_ font: Font?) -> some View { environment(\.font, font) }
    public func multilineTextAlignment(_ alignment: TextAlignment) -> some View {
        environment(\.multilineTextAlignment, alignment)
    }
    public func textCase(_ textCase: Text.Case?) -> some View { environment(\.textCase, textCase) }
    public func truncationMode(_ mode: Text.TruncationMode) -> some View { environment(\.truncationMode, mode) }
    public func lineLimit(_ number: Int?) -> some View { environment(\.lineLimit, number) }
    public func lineSpacing(_ amount: CGFloat) -> some View { environment(\.lineSpacing, amount) }
    public func minimumScaleFactor(_ factor: CGFloat) -> some View { environment(\.minimumScaleFactor, factor) }
    public func monospacedDigit() -> some View { environment(\.monospacedDigits, true) }
    @inlinable nonisolated public func foregroundStyle<S: ShapeStyle>(_ style: S) -> some View {
        modifier(_ForegroundStyleModifier(style: style))
    }
    @inlinable nonisolated public func foregroundStyle<S: ShapeStyle, T: ShapeStyle>(_ primary: S, _ secondary: T) -> some View {
        modifier(_ForegroundStyleModifier2(primary: primary, secondary: secondary))
    }
}

@frozen public struct _ForegroundStyleModifier<Style: ShapeStyle>: ViewModifier {
    public var style: Style
    @inlinable public init(style: Style) { self.style = style }
    public func body(content: Content) -> Never { preconditionFailure("Foreground style is a rendering primitive") }

    nonisolated public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
        body: @escaping (_Graph, _ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        let primary = resolveStyle(modifier.value.value.style, in: inputs.context.environment)
        return withForeground(primary, nil, in: inputs.context) { body(_Graph(), inputs) }
    }

    nonisolated public static func _makeViewList(modifier: _GraphValue<Self>, inputs: _ViewListInputs,
        body: @escaping (_Graph, _ViewListInputs) -> _ViewListOutputs) -> _ViewListOutputs {
        let primary = resolveStyle(modifier.value.value.style, in: inputs.base.context.environment)
        return withForeground(primary, nil, in: inputs.base.context) { body(_Graph(), inputs) }
    }

    nonisolated public static func _viewListCount(inputs: _ViewListCountInputs,
        body: (_ViewListCountInputs) -> Int?) -> Int? { body(inputs) }
}

@frozen public struct _ForegroundStyleModifier2<S: ShapeStyle, T: ShapeStyle>: ViewModifier {
    public var primary: S
    public var secondary: T
    @inlinable public init(primary: S, secondary: T) { self.primary = primary; self.secondary = secondary }
    public func body(content: Content) -> Never { preconditionFailure("Foreground style is a rendering primitive") }

    private static func apply<R>(_ modifier: Self, context: HostingContext, body: () -> R) -> R {
        let environment = context.environment
        return withForeground(resolveStyle(modifier.primary, in: environment),
            resolveStyle(modifier.secondary, in: environment), in: context, body)
    }

    nonisolated public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
        body: @escaping (_Graph, _ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        apply(modifier.value.value, context: inputs.context) { body(_Graph(), inputs) }
    }

    nonisolated public static func _makeViewList(modifier: _GraphValue<Self>, inputs: _ViewListInputs,
        body: @escaping (_Graph, _ViewListInputs) -> _ViewListOutputs) -> _ViewListOutputs {
        apply(modifier.value.value, context: inputs.base.context) { body(_Graph(), inputs) }
    }

    nonisolated public static func _viewListCount(inputs: _ViewListCountInputs,
        body: (_ViewListCountInputs) -> Int?) -> Int? { body(inputs) }
}

private func withForeground<T>(_ primary: Color?, _ secondary: Color?, in context: HostingContext, _ body: () -> T) -> T {
    let previous = context.environment
    if let primary { context.environment.foregroundColor = primary }
    context.environment.secondaryForegroundColor = secondary
    defer { context.environment = previous }
    return body()
}

package struct TextRun: Equatable {
    let string: String
    let font: Font?
    let color: Color?
    var modifiers: [Text.Modifier] = []
}

package final class TextPresentation {
    let string: String
    let attributed: NSMutableAttributedString
    let defaultFont: NSFont
    let settings: MineHostingTextLayout
    private let minimumScale: Double
    private var previousWidth: Double?
    private var lines: AnyObject?
    private var layoutScale = 1.0
    private var idealWidth: Double?

    init(runs: [TextRun], font: Font, color: Color?, environment: EnvironmentValues) {
        let baseFont = font.scaled(in: environment).platformFont()
        defaultFont = baseFont
        minimumScale = Double(environment.minimumScaleFactor)
        let lineLimit = environment.lineLimit.map { max(1, $0) } ?? 0
        let truncation: Int32 = switch environment.truncationMode {
        case .head: 0
        case .middle: 1
        case .tail: 2
        }
        let alignment: Int32 = switch environment.multilineTextAlignment {
        case .leading: environment.layoutDirection == .rightToLeft ? 2 : 0
        case .center: 1
        case .trailing: environment.layoutDirection == .rightToLeft ? 0 : 2
        }
        settings = .init(lineLimit: lineLimit, spacing: Double(environment.lineSpacing),
                         truncation: truncation, alignment: alignment)
        let content = NSMutableAttributedString(string: "")!
        attributed = content
        var combined = ""
        for run in runs {
            let text: String = switch environment.textCase {
            case .uppercase: run.string.uppercased()
            case .lowercase: run.string.lowercased()
            case nil: run.string
            }
            combined += text
            var segment = run.font ?? font
            var ink = run.color ?? color
            for modifier in run.modifiers {
                switch modifier {
                case .pointSize(let size): segment.size = size
                case .font(let other): segment = other ?? font
                case .weight(let weight): segment.weight = weight
                case .foregroundColor(let value): ink = value ?? color
                case .foregroundStyle(let style): ink = style.color(environment) ?? ink
                case .monospacedDigit: segment = segment.monospacedDigit()
                case .accessibilityLabel: break
                }
            }
            let native = segment == font ? baseFont : segment.scaled(in: environment).platformFont()
            text.withCString {
                let destination = Unmanaged.passUnretained(content).toOpaque()
                let nativeFont = Unmanaged.passUnretained(native).toOpaque()
                mine_hosting_append_text(destination, $0, text.utf8.count, nativeFont,
                    ink?.red ?? -1, ink?.green ?? -1, ink?.blue ?? -1, ink?.opacity ?? 1)
            }
        }
        string = combined
    }

    private func nativeLayout(_ width: Double) -> AnyObject? {
        mine_hosting_text_layout(Unmanaged.passUnretained(attributed).toOpaque(),
            Unmanaged.passUnretained(defaultFont).toOpaque(), width, settings)
            .map { Unmanaged<AnyObject>.fromOpaque($0).takeRetainedValue() }
    }

    private func layout(_ width: Double) -> UnsafeMutableRawPointer? {
        if previousWidth != width {
            previousWidth = width
            layoutScale = 1
            if width > 0 && settings.lineLimit == 1 && minimumScale < 1 {
                if idealWidth == nil, let ideal = nativeLayout(-1) {
                    var measured = 0.0, height = 0.0
                    mine_hosting_text_layout_size(Unmanaged.passUnretained(ideal).toOpaque(), &measured, &height)
                    idealWidth = measured
                }
                if let idealWidth, idealWidth > width { layoutScale = max(minimumScale, width / idealWidth) }
            }
            lines = nativeLayout(width / layoutScale)
        }
        return lines.map { Unmanaged.passUnretained($0).toOpaque() }
    }

    func measure(_ width: CGFloat?) -> CGSize {
        var resultWidth = 0.0, resultHeight = 0.0
        mine_hosting_text_layout_size(layout(width.map(Double.init) ?? -1), &resultWidth, &resultHeight)
        return CGSize(width: resultWidth * layoutScale, height: resultHeight * layoutScale)
    }

    func baselines() -> (CGFloat, CGFloat) {
        var first = 0.0, last = 0.0
        mine_hosting_text_layout_baselines(layout(previousWidth ?? -1), &first, &last)
        return (CGFloat(first * layoutScale), CGFloat(last * layoutScale))
    }

    func draw(_ rect: CGRect, opacity: Double, foreground: (Double, Double, Double, Double)?) {
        let ink = foreground ?? (-1, -1, -1, 1)
        let lines = layout(previousWidth ?? Double(rect.width))
        let scale = CGFloat(layoutScale)
        if scale == 1 {
            mine_hosting_text_layout_draw(lines, Double(rect.minX), Double(rect.minY), Double(rect.width), Double(rect.height),
                                          ink.0, ink.1, ink.2, ink.3, opacity)
        } else {
            let transform = CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: rect.minX, ty: rect.minY)
            drawHostingTransform(transform) {
                mine_hosting_text_layout_draw(lines,0,0,Double(rect.width/scale),Double(rect.height/scale),
                                              ink.0,ink.1,ink.2,ink.3,opacity)
            }
        }
    }
}

extension Text {
    public init(_ attributedContent: AttributedString) {
        let runs = attributedContent.runs.map { run in
            TextRun(string: String(attributedContent[run.range].characters), font: run.font,
                    color: run.foregroundColor)
        }
        storage = .anyTextStorage(AnyTextStorage(runs: runs))
    }
}

extension Text {
    private var concatenationRuns: [TextRun] {
        let runs: [TextRun]
        switch storage {
        case .verbatim(let string): runs = [.init(string: string, font: nil, color: nil)]
        case .anyTextStorage(let value): runs = value.runs
        }
        return runs.map { var run = $0; run.modifiers += modifiers; return run }
    }
    public static func + (lhs: Text, rhs: Text) -> Text {
        var value = Text(verbatim: "")
        value.storage = .anyTextStorage(AnyTextStorage(runs: lhs.concatenationRuns + rhs.concatenationRuns))
        return value
    }
    public init<F: FormatStyle>(_ input: F.FormatInput, format: F) where F.FormatInput: Equatable, F.FormatOutput == String {
        self.init(verbatim: format.format(input))
    }
}
extension View {
    nonisolated public func fontWeight(_ weight: Font.Weight?) -> some View {
        transformEnvironment(\.font) { font in
            var updated = font ?? .body
            updated.weight = weight
            font = updated
        }
    }
}
