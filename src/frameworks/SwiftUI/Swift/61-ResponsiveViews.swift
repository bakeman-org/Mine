// SPDX-License-Identifier: MIT
public import Foundation
public import CoreGraphics

public enum DynamicTypeSize: Int, CaseIterable, Comparable, Sendable {
    case xSmall, small, medium, large, xLarge, xxLarge, xxxLarge
    case accessibility1, accessibility2, accessibility3, accessibility4, accessibility5

    public var isAccessibilitySize: Bool { self >= .accessibility1 }
    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

    fileprivate var scale: Double {
        switch self {
        case .xSmall: 0.82
        case .small: 0.88
        case .medium: 0.94
        case .large: 1
        case .xLarge: 1.12
        case .xxLarge: 1.24
        case .xxxLarge: 1.35
        case .accessibility1: 1.64
        case .accessibility2: 1.94
        case .accessibility3: 2.35
        case .accessibility4: 2.76
        case .accessibility5: 3.12
        }
    }
}

private enum DynamicTypeSizeKey: EnvironmentKey { static let defaultValue = DynamicTypeSize.large }
extension EnvironmentValues {
    public var dynamicTypeSize: DynamicTypeSize {
        get { self[DynamicTypeSizeKey.self] }
        set { self[DynamicTypeSizeKey.self] = newValue }
    }
}

extension View {
    nonisolated public func dynamicTypeSize(_ size: DynamicTypeSize) -> some View {
        environment(\.dynamicTypeSize, size)
    }

    nonisolated public func dynamicTypeSize<T: RangeExpression>(_ range: T) -> some View where T.Bound == DynamicTypeSize {
        let allowed = DynamicTypeSize.allCases.filter { range.contains($0) }
        return transformEnvironment(\.dynamicTypeSize) { value in
            guard let minimum = allowed.first, let maximum = allowed.last else { return }
            value = min(max(value, minimum), maximum)
        }
    }
}

@propertyWrapper public struct ScaledMetric<Value: BinaryFloatingPoint>: DynamicProperty {
    private let base: Value
    private let style: Font.TextStyle
    @Environment(\.dynamicTypeSize) private var size

    public init(wrappedValue: Value) { self.init(wrappedValue: wrappedValue, relativeTo: .body) }
    public init(wrappedValue: Value, relativeTo textStyle: Font.TextStyle) { base = wrappedValue; style = textStyle }
    public var wrappedValue: Value { base * Value(size.fontScale(relativeTo: style)) }
}

extension DynamicTypeSize {
    func fontScale(relativeTo style: Font.TextStyle) -> Double {
        let amplitude = style.size > Font.TextStyle.body.size ? 0.78 :
                        style.size < Font.TextStyle.body.size ? 0.89 : 1
        return 1 + (scale - 1) * amplitude
    }
}

@frozen public struct ViewThatFits<Content: View>: PrimitiveView {
    @usableFromInline var _tree: _VariadicView.Tree<_SizeFittingRoot, Content>

    @inlinable public init(in axes: Axis.Set = [.horizontal, .vertical], @ViewBuilder content: () -> Content) {
        _tree = .init(_SizeFittingRoot(axes: axes), content: content)
    }

    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        _VariadicView.Tree<_SizeFittingRoot, Content>._makeView(view: view[\._tree], inputs: inputs)
    }
}

@frozen public struct _SizeFittingRoot: _VariadicView_ViewRoot {
    @usableFromInline var axes: Axis.Set

    @inlinable init(axes: Axis.Set) { self.axes = axes }

    nonisolated public static func _makeView<Content: View>(root: _GraphValue<Self>, content: _GraphValue<Content>,
                                                          inputs: _ViewInputs) -> _ViewOutputs {
        let candidates = Content._makeViewList(view: content, inputs: .init(base: .init(
            context: inputs.context, path: inputs.path + "/fitting-candidates"))).nodes
        return .init(LayoutNode(.fitting(root.value.value.axes, candidates)))
    }
}

public enum TimelineScheduleMode: Sendable { case normal, lowFrequency }
public protocol TimelineSchedule {
    typealias Mode = TimelineScheduleMode
    associatedtype Entries: Sequence where Entries.Element == Date
    func entries(from startDate: Date, mode: Mode) -> Entries
}

public struct PeriodicTimelineSchedule: TimelineSchedule {
    public struct Entries: Sequence, IteratorProtocol {
        var nextDate: Date?
        var interval: TimeInterval

        public mutating func next() -> Date? {
            guard let date = nextDate else { return nil }
            let following = date.addingTimeInterval(interval)
            nextDate = following > date && following.timeIntervalSinceReferenceDate.isFinite ? following : nil
            return date
        }
    }

    private var start: Date
    private var interval: TimeInterval
    public init(from startDate: Date, by interval: TimeInterval) { start = startDate; self.interval = interval }
    public func entries(from startDate: Date, mode: Mode) -> Entries {
        guard interval.isFinite, interval > 0 else { return Entries(nextDate: nil, interval: 0) }
        let steps = max(0, (startDate.timeIntervalSince(start) / interval).rounded(.down))
        let first = start.addingTimeInterval(steps * interval)
        return Entries(nextDate: first.timeIntervalSinceReferenceDate.isFinite ? first : nil, interval: interval)
    }
}

public struct EveryMinuteTimelineSchedule: TimelineSchedule {
    public init() {}
    public func entries(from startDate: Date, mode: Mode) -> PeriodicTimelineSchedule.Entries {
        let time = startDate.timeIntervalSinceReferenceDate
        let minute = Date(timeIntervalSinceReferenceDate: (time / 60).rounded(.down) * 60)
        return PeriodicTimelineSchedule(from: minute, by: 60).entries(from: startDate, mode: mode)
    }
}

public struct AnimationTimelineSchedule: TimelineSchedule {
    private var minimumInterval: Double?
    private var paused: Bool
    public init(minimumInterval: Double? = nil, paused: Bool = false) {
        self.minimumInterval = minimumInterval
        self.paused = paused
    }
    public func entries(from startDate: Date, mode: Mode) -> PeriodicTimelineSchedule.Entries {
        guard !paused else { return .init(nextDate: nil, interval: 0) }
        let minimum = mode == .lowFrequency ? 1 : 1.0 / 60
        let interval = max(minimum, minimumInterval ?? minimum)
        return PeriodicTimelineSchedule(from: startDate, by: interval).entries(from: startDate, mode: mode)
    }
}

public struct ExplicitTimelineSchedule<S: Sequence>: TimelineSchedule where S.Element == Date {
    private var dates: [Date]
    public init(_ dates: S) { self.dates = dates.sorted() }
    public func entries(from startDate: Date, mode: Mode) -> ArraySlice<Date> {
        var low = 0, high = dates.count
        while low < high {
            let middle = low + (high - low) / 2
            if dates[middle] < startDate { low = middle + 1 } else { high = middle }
        }
        return dates[max(0, low - 1)...]
    }
}

extension TimelineSchedule where Self == AnimationTimelineSchedule {
    public static var animation: Self { .init() }
    public static func animation(minimumInterval: Double? = nil, paused: Bool = false) -> Self {
        Self(minimumInterval: minimumInterval, paused: paused)
    }
}
extension TimelineSchedule where Self == EveryMinuteTimelineSchedule {
    public static var everyMinute: Self { .init() }
}
extension TimelineSchedule where Self == PeriodicTimelineSchedule {
    public static func periodic(from startDate: Date, by interval: TimeInterval) -> Self {
        Self(from: startDate, by: interval)
    }
}
extension TimelineSchedule {
    public static func explicit<S: Sequence>(_ dates: S) -> ExplicitTimelineSchedule<S>
        where Self == ExplicitTimelineSchedule<S>, S.Element == Date {
        Self(dates)
    }
}

package final class MountedTimeline: MountedLocation {
    weak var context: HostingContext?
    var date: Date?
    private var deadline: Date?
    private var timer: NSTimer?

    init(context: HostingContext) { self.context = context }

    func update<S: TimelineSchedule>(_ schedule: S, at now: Date) -> TimeInterval? {
        // An animation schedule is defined relative to its last callback.
        // Repeated layout before the pending tick keeps the existing deadline.
        let anchor = schedule is AnimationTimelineSchedule ? date ?? now : now
        var iterator = schedule.entries(from: anchor, mode: .normal).makeIterator()
        var next: Date?
        while let entry = iterator.next() {
            if entry > now { next = entry; break }
            if date == nil || entry >= date! { date = entry }
        }
        if next != deadline {
            timer?.invalidate()
            timer = nil
            deadline = next
            if let next {
                timer = NSTimer.scheduledTimer(withTimeInterval: max(0.001, next.timeIntervalSince(now)), repeats: _cocoaBool(false)) { [weak self] _ in
                    guard let self else { return }
                    self.deadline = nil
                    self.timer = nil
                    self.context?.notify?()
                }
            }
        }
        if let next { return next.timeIntervalSince(date ?? now) }
        return nil
    }

    package func detach() { timer?.invalidate(); timer = nil; deadline = nil; context = nil }
    deinit { timer?.invalidate() }
}

public struct TimelineView<Schedule: TimelineSchedule, Content> {
    public struct Context {
        public enum Cadence: Int, Comparable, Sendable {
            case live, seconds, minutes
            public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
        }
        public var date: Date
        public var cadence: Cadence
    }

    var schedule: Schedule
    var content: (Context) -> Content
}

extension TimelineView: View, PrimitiveView where Content: View {
    public init(_ schedule: Schedule, @ViewBuilder content: @escaping (Context) -> Content) {
        self.schedule = schedule
        self.content = content
    }

    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let value = view.value.value
        let now = Date()
        let timeline = inputs.context.timeline(path: inputs.path)
        let interval = timeline.update(value.schedule, at: now) ?? 1
        let cadence: Context.Cadence = interval < 1 ? .live : interval < 60 ? .seconds : .minutes
        let context = Context(date: timeline.date ?? now, cadence: cadence)
        let content = MainActor.assumeIsolated { value.content(context) }
        let path = inputs.path + "/timeline-content"
        return Content._makeView(view: inputs.context.source(content, path: path),
                                 inputs: .init(context: inputs.context, path: path))
    }
}
