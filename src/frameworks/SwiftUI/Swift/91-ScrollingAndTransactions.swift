// SPDX-License-Identifier: MIT
public import CoreGraphics
public import Foundation
import AppKit

public struct ScrollBounceBehavior: Equatable, Sendable {
    fileprivate var mode: UInt8
    public static let automatic = Self(mode: 0), always = Self(mode: 1), basedOnSize = Self(mode: 2)
    func permits(extent: CGFloat, viewport: CGFloat) -> Bool { mode == 1 || extent > viewport }
}
public struct ScrollIndicatorVisibility: Equatable, Sendable {
    fileprivate var mode: UInt8
    public static let automatic = Self(mode: 0), visible = Self(mode: 1), hidden = Self(mode: 2), never = Self(mode: 3)
    func shows(_ inherited: Bool) -> Bool { mode == 0 ? inherited : mode == 1 }
}
struct ScrollSettings {
    var flashOnAppear = false
    var horizontalBounce = ScrollBounceBehavior.automatic, verticalBounce = ScrollBounceBehavior.automatic
    var horizontalIndicator = ScrollIndicatorVisibility.automatic, verticalIndicator = ScrollIndicatorVisibility.automatic
}
private enum ScrollSettingsKey: EnvironmentKey { static let defaultValue = ScrollSettings() }
extension EnvironmentValues {
    var scrollSettings: ScrollSettings {
        get { self[ScrollSettingsKey.self] }
        set { self[ScrollSettingsKey.self] = newValue }
    }
}
extension View {
    nonisolated public func scrollBounceBehavior(_ behavior: ScrollBounceBehavior, axes: Axis.Set = .vertical) -> some View {
        transformEnvironment(\.scrollSettings) {
            if axes.contains(.horizontal) { $0.horizontalBounce = behavior }
            if axes.contains(.vertical) { $0.verticalBounce = behavior }
        }
    }
    nonisolated public func scrollIndicators(_ visibility: ScrollIndicatorVisibility, axes: Axis.Set = [.vertical, .horizontal]) -> some View {
        transformEnvironment(\.scrollSettings) {
            if axes.contains(.horizontal) { $0.horizontalIndicator = visibility }
            if axes.contains(.vertical) { $0.verticalIndicator = visibility }
        }
    }
}

// AppKit clamps clip bounds for normal scrolling. A wheel gesture can temporarily
// displace the clip on either allowed axis; its timer then restores constrained bounds.
final class HostingElasticClip: NSClipView {
    var settings = ScrollSettings()
    var axes: Axis.Set = []
    var elastic = false
    override func constrainBoundsRect(_ rect: CGRect) -> CGRect {
        var bounds = super.constrainBoundsRect(rect)
        guard elastic, let document = documentView else { return bounds }
        func damp(_ proposed: CGFloat, _ constrained: CGFloat, length: CGFloat) -> CGFloat {
            let distance = proposed - constrained, limit = length * 0.2
            guard limit > 0 else { return constrained }
            return constrained + distance / (1 + abs(distance)/limit)
        }
        if axes.contains(.horizontal) && settings.horizontalBounce.permits(extent: document.frame.width, viewport: bounds.width) {
            bounds.origin.x = damp(rect.origin.x, bounds.origin.x, length: bounds.width)
        }
        if axes.contains(.vertical) && settings.verticalBounce.permits(extent: document.frame.height, viewport: bounds.height) {
            bounds.origin.y = damp(rect.origin.y, bounds.origin.y, length: bounds.height)
        }
        return bounds
    }
}

@frozen public struct _TransactionModifier: ViewModifier {
    public var transform: (inout Transaction) -> Void
    public init(transform: @escaping (inout Transaction) -> Void) { self.transform = transform }
    public func body(content: Content) -> Never { preconditionFailure("Transaction is a graph modifier") }
    private func apply<Output>(_ inputs: _ViewInputs, _ body: () -> Output) -> Output {
        let context = inputs.context
        let prior = context.animation
        var transaction = Transaction.current
        transaction.animation = prior
        transform(&transaction)
        context.animation = transaction.animation
        defer { context.animation = prior }
        return withTransaction(transaction) { body() }
    }
    nonisolated public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
        body: @escaping (_Graph, _ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        modifier.value.value.apply(inputs) { body(_Graph(), inputs) }
    }
    nonisolated public static func _makeViewList(modifier: _GraphValue<Self>, inputs: _ViewListInputs,
        body: @escaping (_Graph, _ViewListInputs) -> _ViewListOutputs) -> _ViewListOutputs {
        modifier.value.value.apply(inputs.base) { body(_Graph(), inputs) }
    }
    nonisolated public static func _viewListCount(inputs: _ViewListCountInputs,
        body: (_ViewListCountInputs) -> Int?) -> Int? { body(inputs) }
}
extension View {
    nonisolated public func transaction(_ transform: @escaping (inout Transaction) -> Void) -> some View {
        modifier(_TransactionModifier(transform: transform))
    }
}

struct SectionSeparatorSettings {
    var top = Visibility.automatic, bottom = Visibility.automatic
}
private enum SectionSeparatorKey: EnvironmentKey { static let defaultValue = SectionSeparatorSettings() }
extension EnvironmentValues {
    var sectionSeparators: SectionSeparatorSettings {
        get { self[SectionSeparatorKey.self] }
        set { self[SectionSeparatorKey.self] = newValue }
    }
}
extension View {
    nonisolated public func listSectionSeparator(_ visibility: Visibility, edges: VerticalEdge.Set = .all) -> some View {
        transformEnvironment(\.sectionSeparators) {
            if edges.contains(.top) { $0.top = visibility }
            if edges.contains(.bottom) { $0.bottom = visibility }
        }
    }
    nonisolated public func scrollIndicatorsFlash(onAppear: Bool) -> some View {
        transformEnvironment(\.scrollSettings) { $0.flashOnAppear = onAppear }
    }
}
