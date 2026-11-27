// SPDX-License-Identifier: MIT -- NSTimer's Combine publisher, matching the
// reference Foundation overlay.
//
// `Timer.publish(every:on:in:)` is the documented way to turn a run-loop timer
// into a ConnectablePublisher; SwiftUI clients use it for periodic refresh.
// The timer itself is the real NSTimer that runs on the caller's run loop, and
// each subscriber owns an independent demand counter.

@_exported import Foundation

#if canImport(Combine)
import Combine

@available(macOS 10.15, iOS 13.0, tvOS 13.0, watchOS 6.0, *)
extension NSTimer {
    /// Returns a publisher that repeatedly emits the current date on the given
    /// interval.
    ///
    /// - Parameters:
    ///   - interval: The interval on which to publish events.
    ///   - tolerance: The allowed timing variance when emitting events. The
    ///     reference implementation ignores this value for scheduling, and so
    ///     does this one; it is still stored for inspection.
    ///   - runLoop: The run loop on which the timer runs.
    ///   - mode: The run loop mode in which the timer runs.
    ///   - options: Scheduler options passed to the timer.
    public static func publish(every interval: TimeInterval,
                               tolerance: TimeInterval? = nil,
                               on runLoop: NSRunLoop,
                               in mode: NSRunLoop.Mode,
                               options: NSRunLoop.SchedulerOptions? = nil) -> NSTimer.TimerPublisher {
        NSTimer.TimerPublisher(interval: interval, tolerance: tolerance, runLoop: runLoop,
                               mode: mode, options: options)
    }
}

@available(macOS 10.15, iOS 13.0, tvOS 13.0, watchOS 6.0, *)
extension NSRunLoop {
    /// Options a run-loop scheduler passes to a publisher.
    public struct SchedulerOptions: Sendable {
        public init() {}
    }
}

@available(macOS 10.15, iOS 13.0, tvOS 13.0, watchOS 6.0, *)
extension NSTimer {
    /// A publisher that repeatedly emits the current date on a given interval.
    public final class TimerPublisher: Combine.ConnectablePublisher {
        public typealias Output = Date
        public typealias Failure = Never

        public let interval: TimeInterval
        public let tolerance: TimeInterval?
        public let runLoop: NSRunLoop
        public let mode: NSRunLoop.Mode
        public let options: NSRunLoop.SchedulerOptions?

        private let lock = NSRecursiveLock()
        private var sides: [CombineIdentifier: (Date) -> Void] = [:]

        public init(interval: TimeInterval, tolerance: TimeInterval? = nil,
                    runLoop: NSRunLoop, mode: NSRunLoop.Mode,
                    options: NSRunLoop.SchedulerOptions? = nil) {
            self.interval = interval
            self.tolerance = tolerance
            self.runLoop = runLoop
            self.mode = mode
            self.options = options
        }

        public func receive<S: Combine.Subscriber>(subscriber: S)
        where S.Input == Date, S.Failure == Never {
            let inner = Inner(publisher: self, downstream: subscriber)
            lock.lock()
            sides[inner.combineIdentifier] = inner.send
            lock.unlock()
            subscriber.receive(subscription: inner)
        }

        public func connect() -> any Combine.Cancellable {
            // A repeating block timer is the real timer this publisher owns.
            guard let timer = NSTimer(fireDate: Date(timeIntervalSinceNow: interval)._bridgeToObjectiveC(),
                                      interval: interval, repeats: true,
                                      block: { [weak self] _ in self?.fire() }) else {
                return AnyCancellable {}
            }
            timer.tolerance = tolerance ?? 0
            // The ObjC run-loop method takes the bridgeable String spelling.
            runLoop.add(timer, forMode: mode)
            return TimerCancellation(timer: timer, publisher: self)
        }

        fileprivate func fire() {
            lock.lock()
            let senders = Array(sides.values)
            lock.unlock()
            let now = Date()
            for send in senders {
                send(now)
            }
        }

        fileprivate func disconnectAll() {
            lock.lock()
            sides.removeAll()
            lock.unlock()
        }

        fileprivate func disconnect(_ identifier: CombineIdentifier) {
            lock.lock()
            sides[identifier] = nil
            lock.unlock()
        }
    }

    private final class TimerCancellation: Combine.Cancellable {
        private let timer: NSTimer
        private weak var publisher: NSTimer.TimerPublisher?

        init(timer: NSTimer, publisher: NSTimer.TimerPublisher) {
            self.timer = timer
            self.publisher = publisher
        }

        func cancel() {
            publisher?.disconnectAll()
            timer.invalidate()
        }
    }

    private final class Inner<S: Combine.Subscriber>: Combine.Subscription
    where S.Input == Date, S.Failure == Never {
        private let identifier = CombineIdentifier()
        private let lock = NSRecursiveLock()
        private var downstream: S?
        private var pending = Subscribers.Demand.none
        private weak var publisher: NSTimer.TimerPublisher?

        init(publisher: NSTimer.TimerPublisher, downstream: S) {
            self.publisher = publisher
            self.downstream = downstream
        }

        var combineIdentifier: CombineIdentifier { identifier }

        func request(_ demand: Subscribers.Demand) {
            lock.lock()
            guard downstream != nil else {
                lock.unlock()
                return
            }
            pending = pending + demand
            lock.unlock()
        }

        func cancel() {
            lock.lock()
            downstream = nil
            publisher?.disconnect(identifier)
            lock.unlock()
        }

        func send(_ date: Date) {
            lock.lock()
            guard let downstream, pending != .none else {
                lock.unlock()
                return
            }
            pending = pending - .max(1)
            lock.unlock()
            let additional = downstream.receive(date)
            if additional != .none {
                lock.lock()
                pending = pending + additional
                lock.unlock()
            }
        }
    }
}
#endif
