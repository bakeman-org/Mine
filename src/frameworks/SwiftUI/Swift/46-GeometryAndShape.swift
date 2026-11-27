// SPDX-License-Identifier: MIT
// Public SwiftUI geometry, shape, animation, and gesture types. Path math is
// real; rasterization of arbitrary shapes remains on the hosting layout node.

public import CoreGraphics
public import Foundation
public import AppKit

public protocol VectorArithmetic: AdditiveArithmetic {
    mutating func scale(by rhs: Double)
    var magnitudeSquared: Double { get }
}

extension Double: VectorArithmetic {
    public mutating func scale(by rhs: Double) { self *= rhs }
    public var magnitudeSquared: Double { self * self }
}

extension Float: VectorArithmetic {
    public mutating func scale(by rhs: Double) { self = Float(Double(self) * rhs) }
    public var magnitudeSquared: Double { Double(self) * Double(self) }
}

extension CGFloat: VectorArithmetic {
    public mutating func scale(by rhs: Double) { self = CGFloat(Double(self) * rhs) }
    public var magnitudeSquared: Double { Double(self) * Double(self) }
}

@frozen public struct EmptyAnimatableData: VectorArithmetic {
    public init() {}
    public static var zero: Self { Self() }
    public static func + (lhs: Self, rhs: Self) -> Self { Self() }
    public static func - (lhs: Self, rhs: Self) -> Self { Self() }
    public mutating func scale(by rhs: Double) {}
    public var magnitudeSquared: Double { 0 }
}

@frozen public struct AnimatablePair<First: VectorArithmetic, Second: VectorArithmetic>: VectorArithmetic {
    public var first: First
    public var second: Second
    public init(_ first: First, _ second: Second) {
        self.first = first
        self.second = second
    }
    public static var zero: Self { Self(.zero, .zero) }
    public static func + (lhs: Self, rhs: Self) -> Self { Self(lhs.first + rhs.first, lhs.second + rhs.second) }
    public static func - (lhs: Self, rhs: Self) -> Self { Self(lhs.first - rhs.first, lhs.second - rhs.second) }
    public mutating func scale(by rhs: Double) {
        first.scale(by: rhs)
        second.scale(by: rhs)
    }
    public var magnitudeSquared: Double { first.magnitudeSquared + second.magnitudeSquared }
}

public protocol Animatable {
    associatedtype AnimatableData: VectorArithmetic = EmptyAnimatableData
    var animatableData: AnimatableData { get set }
    static func _makeAnimatable(value: inout _GraphValue<Self>, inputs: _GraphInputs)
}

extension Animatable {
    public static func _makeAnimatable(value: inout _GraphValue<Self>, inputs: _GraphInputs) {
        value = inputs.context.animatedSource(value, path: inputs.path)
    }
}

extension Animatable where AnimatableData == EmptyAnimatableData {
    public var animatableData: EmptyAnimatableData { get { .zero } set {} }
    public static func _makeAnimatable(value: inout _GraphValue<Self>, inputs: _GraphInputs) {}
}

public struct UnitPoint: Equatable, Sendable {
    public var x, y: CGFloat
    public init(x: CGFloat, y: CGFloat) { self.x = x; self.y = y }
    public static let top = UnitPoint(x: 0.5, y: 0)
    public static let bottom = UnitPoint(x: 0.5, y: 1)
    public static let center = UnitPoint(x: 0.5, y: 0.5)
    public static let leading = UnitPoint(x: 0, y: 0.5)
    public static let trailing = UnitPoint(x: 1, y: 0.5)
    public static let topLeading = UnitPoint(x: 0, y: 0)
    public static let topTrailing = UnitPoint(x: 1, y: 0)
    public static let bottomLeading = UnitPoint(x: 0, y: 1)
}

public struct GeometryProxy {
    public var size: CGSize
    private var global: CGRect
    private var named: [AnyHashable: CGRect]
    public init(size: CGSize) { self.init(global: CGRect(origin: .zero, size: size), named: [:]) }
    package init(global: CGRect, named: [AnyHashable: CGRect]) {
        self.size = global.size; self.global = global; self.named = named
    }

    public func frame(in coordinateSpace: some CoordinateSpaceProtocol) -> CGRect { frame(in: coordinateSpace.coordinateSpace) }
    public func frame(in coordinateSpace: CoordinateSpace) -> CGRect {
        switch coordinateSpace {
        case .local: return CGRect(origin: .zero, size: size)
        case .global: return global
        case let .named(name): return named[name] ?? global
        }
    }
}

package final class GeometryLocation: MountedLocation {
    weak var context: HostingContext?
    var global: CGRect?
    var named: [AnyHashable: CGRect] = [:]
    init(context: HostingContext) { self.context = context }
    func update(global: CGRect, named: [AnyHashable: CGRect]) {
        guard self.global != global || self.named != named else { return }
        self.global = global; self.named = named
        context?.notify?()
    }
    package func detach() { context = nil }
}

public struct GeometryReader<Content: View>: PrimitiveView {
    package var content: (GeometryProxy) -> Content
    public init(@ViewBuilder content: @escaping (GeometryProxy) -> Content) { self.content = content }
    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let proposal = inputs.context.proposal
        let size = proposal.replacingUnspecifiedDimensions(by: .zero)
        let geometry = inputs.context.geometry(path: inputs.path)
        let snapshot = GeometryProxy(global: geometry.global ?? CGRect(origin: .zero, size: size), named: geometry.named)
        let child = view.value.value.content(snapshot)
        let node = Content._makeView(view: inputs.context.source(child, path: inputs.path + "/geometry"),
                                      inputs: .init(context: inputs.context, path: inputs.path + "/geometry")).node
        let root = LayoutNode(.geometry, children: [node])
        root.geometry = geometry
        return .init(root)
    }
}

public struct Animation: Equatable {
    package var duration: Double
    public static let `default` = Animation(duration: 0.35)
    public static let easeOut = Animation(duration: 0.35)
    public static let easeInOut = Animation(duration: 0.35)
    public static func linear(duration: Double) -> Animation { Animation(duration: duration) }
    public static func easeIn(duration: Double) -> Animation { Animation(duration: duration) }
    public static func easeOut(duration: Double) -> Animation { Animation(duration: duration) }
    public static func easeInOut(duration: Double) -> Animation { Animation(duration: duration) }
    public static func spring(response: Double, dampingFraction: Double, blendDuration: Double) -> Animation {
        _ = dampingFraction
        _ = blendDuration
        return Animation(duration: response)
    }
    public func delay(_ delay: Double) -> Animation {
        Animation(duration: duration + delay)
    }
}

public func withAnimation<Result>(_ animation: Animation? = .default, _ body: () throws -> Result) rethrows -> Result {
    var transaction = Transaction()
    transaction.animation = animation
    return try withTransaction(transaction, body)
}

private enum AnimationTransactionKey: TransactionKey {
    static let defaultValue: Animation? = nil
}

extension Transaction {
    public var animation: Animation? {
        get { self[AnimationTransactionKey.self] }
        set { self[AnimationTransactionKey.self] = newValue }
    }
}

extension Image {
    public init(systemName: String) {
        self.init(nsImage: NSImage(systemSymbolName: systemName, accessibilityDescription: nil) ?? NSImage(size: .zero))
        self.isSystemSymbol = true
    }
}

extension Color {
    public enum RGBColorSpace: Hashable {
        case sRGB
        case sRGBLinear
        case displayP3
    }
    public init(_ colorSpace: RGBColorSpace, red: Double, green: Double, blue: Double, opacity: Double = 1) {
        _ = colorSpace
        self.init(red: red, green: green, blue: blue, opacity: opacity)
    }
    public init(_ colorSpace: RGBColorSpace, white: Double, opacity: Double = 1) {
        _ = colorSpace
        self.init(white: white, opacity: opacity)
    }
}
