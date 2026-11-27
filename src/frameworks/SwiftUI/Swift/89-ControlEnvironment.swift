// SPDX-License-Identifier: MIT
public import CoreGraphics

public struct ButtonBorderShape: Equatable, Sendable {
    private enum Kind: Equatable { case automatic, capsule, circle, rectangle, rounded(CGFloat) }
    private var kind: Kind
    public static let automatic = Self(kind: .automatic), capsule = Self(kind: .capsule)
    public static let circle = Self(kind: .circle), rectangle = Self(kind: .rectangle)
    public static let roundedRectangle = Self(kind: .rounded(5))
    public static func roundedRectangle(radius: CGFloat) -> Self { Self(kind: .rounded(max(0, radius))) }

    var enforcesSquare: Bool { kind == .circle }
    func cornerRadius(size: CGSize) -> CGFloat {
        let limit = min(size.width, size.height) / 2
        switch kind {
        case .automatic: return min(5, limit)
        case .capsule, .circle: return limit
        case .rectangle: return 0
        case .rounded(let radius): return min(radius, limit)
        }
    }
}

public enum UserInterfaceSizeClass: Hashable, Sendable { case compact, regular }
private enum ButtonBorderKey: EnvironmentKey { static let defaultValue = ButtonBorderShape.automatic }
private enum BackgroundMaterialKey: EnvironmentKey { static let defaultValue: Material? = nil }
private enum HorizontalSizeClassKey: EnvironmentKey { static let defaultValue: UserInterfaceSizeClass? = .regular }
private enum VerticalSizeClassKey: EnvironmentKey { static let defaultValue: UserInterfaceSizeClass? = .regular }
private enum TintColorKey: EnvironmentKey { static let defaultValue: Color? = nil }

extension EnvironmentValues {
    public var _buttonBorderShape: ButtonBorderShape {
        get { self[ButtonBorderKey.self] }
        set { self[ButtonBorderKey.self] = newValue }
    }
    public var backgroundMaterial: Material? {
        get { self[BackgroundMaterialKey.self] }
        set { self[BackgroundMaterialKey.self] = newValue }
    }
    public var horizontalSizeClass: UserInterfaceSizeClass? {
        get { self[HorizontalSizeClassKey.self] }
        set { self[HorizontalSizeClassKey.self] = newValue }
    }
    public var verticalSizeClass: UserInterfaceSizeClass? {
        get { self[VerticalSizeClassKey.self] }
        set { self[VerticalSizeClassKey.self] = newValue }
    }
    public var tintColor: Color? {
        get { self[TintColorKey.self] }
        set { self[TintColorKey.self] = newValue }
    }
}
extension View {
    nonisolated public func buttonBorderShape(_ shape: ButtonBorderShape) -> some View { environment(\._buttonBorderShape, shape) }
    nonisolated public func tint(_ tint: Color?) -> some View { environment(\.tintColor, tint) }
    nonisolated public func accentColor(_ color: Color?) -> some View { environment(\.tintColor, color) }
}

public struct SwitchToggleStyle: ToggleStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        DefaultToggle(isOn: configuration.$isOn, label: configuration.label, drawsSwitch: true)
    }
}
extension ToggleStyle where Self == SwitchToggleStyle { public static var `switch`: Self { Self() } }
