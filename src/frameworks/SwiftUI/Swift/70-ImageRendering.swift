// SPDX-License-Identifier: MIT
public import CoreGraphics
public import Foundation
@_spi(MineAssetResolution) public import DeveloperToolsSupport
import AppKit

public struct SymbolRenderingMode: Equatable, Sendable {
    private enum Storage: UInt8, Sendable { case monochrome, multicolor, hierarchical, palette }
    private let storage: Storage
    public static let monochrome = Self(storage: .monochrome)
    public static let multicolor = Self(storage: .multicolor)
    public static let hierarchical = Self(storage: .hierarchical)
    public static let palette = Self(storage: .palette)
}

private enum ImageScaleKey: EnvironmentKey { static let defaultValue = Image.Scale.medium }
private enum SymbolRenderingModeKey: EnvironmentKey { static let defaultValue: SymbolRenderingMode? = nil }

extension EnvironmentValues {
    public var imageScale: Image.Scale {
        get { self[ImageScaleKey.self] }
        set { self[ImageScaleKey.self] = newValue }
    }
    public var symbolRenderingMode: SymbolRenderingMode? {
        get { self[SymbolRenderingModeKey.self] }
        set { self[SymbolRenderingModeKey.self] = newValue }
    }
}

extension View {
    nonisolated public func imageScale(_ scale: Image.Scale) -> some View { environment(\.imageScale, scale) }
    nonisolated public func symbolRenderingMode(_ mode: SymbolRenderingMode?) -> some View {
        environment(\.symbolRenderingMode, mode)
    }
}

extension Image {
    @available(macOS 14.0, *)
    public init(_ resource: ImageResource) { self.init(resource.name, bundle: resource.bundle) }
}
