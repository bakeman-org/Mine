/* SPDX-License-Identifier: MIT -- independently implemented resource values. */
import Foundation
#if MINE_PREVIEWS
import CoreGraphics
import _Concurrency
#endif

@available(macOS 14.0, *)
public struct ImageResource: Hashable, @unchecked Sendable {
    @_spi(MineAssetResolution) public let name: String
    @_spi(MineAssetResolution) public let bundle: NSBundle

    public init(name: String, bundle: NSBundle) {
        self.name = name
        self.bundle = bundle
    }
}

@available(macOS 14.0, *)
public struct ColorResource: Hashable, @unchecked Sendable {
    @_spi(MineAssetResolution) public let name: String
    @_spi(MineAssetResolution) public let bundle: NSBundle

    public init(name: String, bundle: NSBundle) {
        self.name = name
        self.bundle = bundle
    }
}

#if MINE_PREVIEWS
@available(macOS 10.15, *)
@_originallyDefinedIn(module: "SwiftUI", macOS 14.0)
public enum PreviewLayout: Sendable {
    case device
    case fixed(width: CGFloat, height: CGFloat)
    case sizeThatFits
    @available(macOS 14.0, *)
    case fixed3D(width: CGFloat, height: CGFloat, depth: CGFloat)
}

@available(macOS 14.0, *)
public struct PreviewUnavailable: Error {
    public init() {}
}

@available(macOS 14.0, *)
public struct Preview {
    public enum ViewTraits {}
    public enum InterfaceOrientation: Sendable {
        case portrait, portraitUpsideDown, landscapeLeft, landscapeRight
    }
    @_spi(MinePreviews) public let name: String?
    @_spi(MinePreviews) public let layout: PreviewLayout
    @_spi(MinePreviews) public let orientation: InterfaceOrientation?
    private let content: @MainActor () throws -> Any

    @MainActor @_spi(MinePreviews)
    public init(name: String?, traits: [PreviewTrait<ViewTraits>], body: @escaping @MainActor () throws -> Any) {
        self.name = name
        let combined = traits.reduce(into: PreviewTrait<ViewTraits>(layout: nil)) { $0.merge($1) }
        self.layout = combined.layout ?? .device
        self.orientation = combined.orientation
        self.content = body
    }

    @_spi(MinePreviews) public static var unavailable: Preview {
        Preview(name: nil, layout: .device, orientation: nil, content: { throw PreviewUnavailable() })
    }

    private init(name: String?, layout: PreviewLayout, orientation: InterfaceOrientation?,
                 content: @escaping @MainActor () throws -> Any) {
        self.name = name
        self.layout = layout
        self.orientation = orientation
        self.content = content
    }

    @MainActor @_spi(MinePreviews) public func makeContent() throws -> Any {
        try content()
    }
}

@available(macOS 14.0, *)
@MainActor public struct PreviewTrait<T>: Sendable {
    fileprivate var layout: PreviewLayout?
    fileprivate var orientation: Preview.InterfaceOrientation?

    fileprivate init(layout: PreviewLayout? = nil, orientation: Preview.InterfaceOrientation? = nil) {
        self.layout = layout
        self.orientation = orientation
    }

    fileprivate mutating func merge(_ other: Self) {
        if let layout = other.layout { self.layout = layout }
        if let orientation = other.orientation { self.orientation = orientation }
    }

    public init(_ traits: Self...) {
        self.init(layout: nil, orientation: nil)
        for trait in traits { merge(trait) }
    }

    public static func fixedLayout(width: CGFloat, height: CGFloat) -> Self {
        Self(layout: .fixed(width: width, height: height))
    }

    public static func fixedLayout(width: CGFloat, height: CGFloat, depth: CGFloat) -> Self {
        Self(layout: .fixed3D(width: width, height: height, depth: depth))
    }
}

@available(macOS 14.0, *)
extension PreviewTrait where T == Preview.ViewTraits {
    public static var defaultLayout: Self { Self(layout: .device) }
    public static var sizeThatFitsLayout: Self { Self(layout: .sizeThatFits) }
    public static var portrait: Self { Self(orientation: .portrait) }
    public static var portraitUpsideDown: Self { Self(orientation: .portraitUpsideDown) }
    public static var landscapeLeft: Self { Self(orientation: .landscapeLeft) }
    public static var landscapeRight: Self { Self(orientation: .landscapeRight) }
}

@available(macOS 14.0, *)
public protocol PreviewRegistry {
    static var fileID: String { get }
    static var line: Int { get }
    static var column: Int { get }
    static var preview: Preview { get }
    static func makePreview() throws -> Preview
}

@available(macOS 14.0, *)
extension PreviewRegistry {
    public static var preview: Preview {
        (try? makePreview()) ?? .unavailable
    }
}
#endif
