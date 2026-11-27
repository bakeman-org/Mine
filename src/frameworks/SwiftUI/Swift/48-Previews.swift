// SPDX-License-Identifier: MIT
@_exported @_spi(MinePreviews) public import DeveloperToolsSupport

@available(macOS 14.0, *)
extension Preview {
    @MainActor
    public init(_ name: String? = nil, traits: PreviewTrait<Preview.ViewTraits>...,
                @ViewBuilder body: @escaping @MainActor () -> any View) {
        self.init(name: name, traits: traits, body: { body() })
    }
}

public enum PreviewPlatform: Sendable {
    case iOS, macOS, tvOS, watchOS, visionOS
}

@MainActor
public protocol _PreviewProvider {
    static var _platform: PreviewPlatform? { get }
    static var _previews: Any { get }
}

@MainActor
public protocol PreviewProvider: _PreviewProvider {
    associatedtype Previews: View
    @ViewBuilder static var previews: Previews { get }
    static var platform: PreviewPlatform? { get }
}

extension PreviewProvider {
    public static var platform: PreviewPlatform? { nil }
    public static var _platform: PreviewPlatform? { platform }
    public static var _previews: Any { previews }
}

public struct PreviewLayoutTraitKey: _ViewTraitKey {
    public static var defaultValue: PreviewLayout { .device }
}

public struct PreviewDisplayNameTraitKey: _ViewTraitKey {
    public static var defaultValue: String? { nil }
}

extension View {
    nonisolated public func previewLayout(_ layout: PreviewLayout) -> some View {
        _trait(PreviewLayoutTraitKey.self, layout)
    }
    nonisolated public func previewDisplayName(_ value: String?) -> some View {
        _trait(PreviewDisplayNameTraitKey.self, value)
    }
}

public struct InterfaceOrientation: Equatable, CaseIterable, Identifiable, Sendable {
    public let id: String
    public static let portrait = Self(id: "portrait"), portraitUpsideDown = Self(id: "portraitUpsideDown")
    public static let landscapeLeft = Self(id: "landscapeLeft"), landscapeRight = Self(id: "landscapeRight")
    public static let allCases = [portrait, portraitUpsideDown, landscapeLeft, landscapeRight]
}
public struct PreviewInterfaceOrientationTraitKey: _ViewTraitKey {
    public static let defaultValue = InterfaceOrientation.portrait
}
extension View {
    nonisolated public func previewInterfaceOrientation(_ orientation: InterfaceOrientation) -> some View {
        _trait(PreviewInterfaceOrientationTraitKey.self, orientation)
    }
}
