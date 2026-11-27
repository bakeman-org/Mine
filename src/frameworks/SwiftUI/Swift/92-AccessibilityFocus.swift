// SPDX-License-Identifier: MIT
public import CoreGraphics
public struct AccessibilityTechnologies: OptionSet, Sendable {
    public let rawValue: UInt16
    public init(rawValue: UInt16) { self.rawValue = rawValue }
    public static let voiceOver = Self(rawValue: 1), switchControl = Self(rawValue: 2)
    public static let fullKeyboardAccess = Self(rawValue: 4), voiceControl = Self(rawValue: 8), hoverText = Self(rawValue: 16)
}

@propertyWrapper public struct AccessibilityFocusState<Value: Hashable>: DynamicProperty {
    @State private var value: Value
    private let empty: Value
    private let technologies: AccessibilityTechnologies
    private init(_ initial: Value, _ technologies: AccessibilityTechnologies) {
        _value = State(wrappedValue: initial)
        empty = initial
        self.technologies = technologies
    }
    public init() where Value == Bool { self.init(false, [.voiceOver, .switchControl]) }
    public init(for technologies: AccessibilityTechnologies) where Value == Bool { self.init(false, technologies) }
    public init<T: Hashable>() where Value == T? { self.init(nil, [.voiceOver, .switchControl]) }
    public init<T: Hashable>(for technologies: AccessibilityTechnologies) where Value == T? { self.init(nil, technologies) }
    public var wrappedValue: Value {
        get { value }
        nonmutating set { value = newValue }
    }
    public var projectedValue: Binding { .init(value: _value.projectedValue, empty: empty, technologies: technologies) }
    public mutating func update() { _value.update() }

    @propertyWrapper public struct Binding {
        fileprivate let value: SwiftUI.Binding<Value>
        fileprivate let empty: Value
        fileprivate let technologies: AccessibilityTechnologies
        public var wrappedValue: Value {
            get { value.wrappedValue }
            nonmutating set { value.wrappedValue = newValue }
        }
        public var projectedValue: Self { self }
    }
}

extension View {
    nonisolated public func accessibilityFocused<Value: Hashable>(_ binding: AccessibilityFocusState<Value>.Binding,
        equals value: Value) -> some View {
        var presentation = AccessibilityPresentation()
        if !binding.technologies.isEmpty {
            presentation.focus = FocusBinding(isFocused: { binding.wrappedValue == value }, set: { selected in
                if selected { binding.wrappedValue = value }
                else if binding.wrappedValue == value { binding.wrappedValue = binding.empty }
            })
        }
        return modifier(AccessibilityAttachmentModifier(presentation: presentation))
    }
    nonisolated public func accessibilityFocused(_ binding: AccessibilityFocusState<Bool>.Binding) -> some View {
        accessibilityFocused(binding, equals: true)
    }
}

public enum PopoverAttachmentAnchor {
    case rect(Anchor<CGRect>.Source), point(UnitPoint)
}
