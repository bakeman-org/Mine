// SPDX-License-Identifier: Apache-2.0 WITH Swift-exception
// Mine addition: Darwin serial-queue Swift overlay used by later Dispatch clients.
// Serial queues share their queue identity with Swift concurrency.

import _SwiftDispatchOverlayShims

extension OS_dispatch_queue_serial {
	public struct Attributes : OptionSet {
		public let rawValue: UInt64
		public init(rawValue: UInt64) { self.rawValue = rawValue }
	}

	public convenience init(
		label: String,
		qos: DispatchQoS = .unspecified,
		attributes: Attributes = [],
		autoreleaseFrequency: DispatchQueue.AutoreleaseFrequency = .inherit,
		target: DispatchQueue? = nil)
	{
		_ = attributes
		var attr: __OS_dispatch_queue_attr? = nil
		if autoreleaseFrequency != .inherit {
			attr = autoreleaseFrequency._attr(attr: attr)
		}
		if #available(macOS 10.10, iOS 8.0, *), qos != .unspecified {
			attr = __dispatch_queue_attr_make_with_qos_class(attr, qos.qosClass.rawValue, Int32(qos.relativePriority))
		}
		if #available(macOS 10.12, iOS 10.0, tvOS 10.0, watchOS 3.0, *) {
			self.init(__label: label, attr: attr, queue: target)
		} else {
			self.init(__label: label, attr: attr)
			if let tq = target { self.setTarget(queue: tq) }
		}
	}
}

#if canImport(_Concurrency)
import _Concurrency

@available(macOS 14.0, iOS 17.0, tvOS 17.0, watchOS 10.0, *)
@_silgen_name("mine_swift_dispatch_serial_executor")
private func serialExecutor(for queue: OS_dispatch_queue_serial_executor) -> UnownedSerialExecutor

@available(macOS 14.0, iOS 17.0, tvOS 17.0, watchOS 10.0, *)
@_silgen_name("swift_task_enqueueOnDispatchQueue")
private func enqueueOnQueue(_ job: UnownedJob, _ queue: OS_dispatch_queue_serial_executor)

@available(macOS 14.0, iOS 17.0, tvOS 17.0, watchOS 10.0, *)
extension OS_dispatch_queue_serial_executor: @unchecked Sendable, SerialExecutor {
    public func asUnownedSerialExecutor() -> UnownedSerialExecutor { serialExecutor(for: self) }
    public func enqueue(_ job: UnownedJob) { enqueueOnQueue(job, self) }
    @available(macOS 15.0, iOS 18.0, tvOS 18.0, watchOS 11.0, *)
    public func checkIsolated() { dispatchPrecondition(condition: .onQueue(self)) }
}
#endif
