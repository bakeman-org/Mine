// SPDX-License-Identifier: MIT
import Observation
import RegexBuilder

@Observable
final class Reading {
    var value = 17
    var unrelated = 23
    @ObservationIgnored var cached = 29
}

final class Notifications: @unchecked Sendable {
    var values: [Int] = []
}

struct CheckFailure: Error {
    let detail: String
}

func expect(_ condition: Bool, _ detail: String) throws {
    guard condition else { throw CheckFailure(detail: detail) }
}

func checkObservation() throws {
    let reading = Reading()
    let other = Reading()
    let changes = Notifications()
    let initial = withObservationTracking { reading.value + reading.cached } onChange: {
        changes.values.append(reading.value)
    }
    try expect(initial == 46, "wrong value from the tracking body")
    reading.unrelated += 1
    reading.cached += 1
    other.value += 1
    try expect(changes.values.isEmpty, "unrelated access triggered a notification")
    reading.value = 42
    reading.value = 44
    try expect(changes.values == [17], "tracked property did not notify once before setting")

    let combined = withObservationTracking { reading.value + other.value } onChange: {
        changes.values.append(other.value)
    }
    try expect(combined == 62, "wrong value from tracking two instances")
    other.value = 101
    reading.value += 1
    try expect(changes.values == [17, 18], "observing two instances did not notify once")
}

func checkRegex() throws {
    let pattern = try Regex<AnyRegexOutput>(#"(\p{Alphabetic}+)[ ]+(\p{Nd}+)"#)
    let found = try pattern.firstMatch(in: "前缀 café ٣٤!")
    let alphabetic = found.flatMap { $0.output[1].substring }
    try expect(alphabetic == "café", "Unicode alphabetic capture: \(String(describing: alphabetic))")
    try expect(found?.output[2].substring == "٣٤", "Unicode decimal capture")
    let partial = try pattern.wholeMatch(in: "café ٣٤!")
    try expect(partial == nil, "wholeMatch accepted trailing input")
    let rejected: Bool
    do {
        _ = try Regex<AnyRegexOutput>("(")
        rejected = false
    } catch {
        rejected = true
    }
    try expect(rejected, "the parser accepted an unclosed capture")

    let typed = #/(?<name>\p{Alphabetic}+)-([0-9]+)/#
    let literal = try typed.wholeMatch(in: "商品-32")
    try expect(literal?.output.name == "商品" && literal?.output.2 == "32", "typed regex literal capture")

    let builder = Regex {
        Anchor.startOfSubject
        Capture { OneOrMore(.word) }
        ":"
        TryCapture { OneOrMore(.digit) } transform: { Int($0) }
        Anchor.endOfSubject
    }
    let match = try builder.wholeMatch(in: "memory:2026")
    try expect(match?.output.1 == "memory" && match?.output.2 == 2026, "RegexBuilder typed transform")
    let failedTransform = try builder.wholeMatch(in: "memory:11223344556677889900112233445566")
    try expect(failedTransform == nil, "RegexBuilder accepted an overflowing transform")
}

do {
    try checkObservation()
    try checkRegex()
    print("Swift Observation and RegexBuilder runtime passed")
} catch let error as CheckFailure {
    print("Check failed: \(error.detail)")
} catch {
    print("Unexpected runtime error: \(error)")
}
