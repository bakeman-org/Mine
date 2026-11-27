// SPDX-License-Identifier: MIT
@_exported import Foundation

@available(macOS 12.0, iOS 15.0, watchOS 8.0, tvOS 15.0, *)
extension BinaryFloatingPoint {
    /// `formatted()` uses the same ICU-backed number style as `Text(…)`, so an
    /// unconfigured format never disagrees with `.formatted(.number)`.
    public func formatted() -> String {
        FloatingPointFormatStyle<Self>().format(self)
    }
}
