// SPDX-License-Identifier: MIT -- the public formatting protocol family.
//
// Foundation.FormatStyle / ParseableFormatStyle / ParseStrategy are separate
// public protocols from the generic style value types; SwiftUI and application
// code link against their protocol descriptors by name. They are declared here
// with the reference signatures so any style (including user-defined ones) can
// conform, exactly like the system framework.

@_exported import Foundation

/// A type that can convert a given data type into a representation.
@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
public protocol FormatStyle: Decodable, Encodable, Hashable {
    associatedtype FormatInput
    associatedtype FormatOutput
    func format(_ value: FormatInput) -> FormatOutput
    /// Returns a copy with `locale` set, or an unmodified self when the style
    /// is locale-independent.
    func locale(_ locale: Locale) -> Self
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension FormatStyle {
    public func locale(_ locale: Locale) -> Self { self }
}

/// A type that parses a representation back into its input type.
@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
public protocol ParseableFormatStyle: FormatStyle {
    associatedtype Strategy: ParseStrategy
    where FormatInput == Strategy.ParseOutput, FormatOutput == Strategy.ParseInput
    var parseStrategy: Strategy { get }
}

/// A type that converts a representation into a value.
@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
public protocol ParseStrategy: Decodable, Encodable, Hashable {
    associatedtype ParseInput
    associatedtype ParseOutput
    func parse(_ value: ParseInput) throws -> ParseOutput
}
