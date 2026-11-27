// SPDX-License-Identifier: MIT
import _MineFoundationValueShims

public typealias Scanner = NSScanner

extension NSScanner {
    public enum NumberRepresentation {
        case decimal, hexadecimal
    }

    @nonobjc
    public func scanDouble(representation: NumberRepresentation = .decimal) -> Double? {
        var result: Double = 0
        let scanned = representation == .decimal ? scanDouble(&result) : scanHexDouble(&result)
        return scanned ? result : nil
    }

    @nonobjc
    public func scanFloat(representation: NumberRepresentation = .decimal) -> Float? {
        var result: Float = 0
        let scanned = representation == .decimal ? scanFloat(&result) : scanHexFloat(&result)
        return scanned ? result : nil
    }

    @nonobjc
    public func scanCharacters(from set: CharacterSet) -> String? {
        MineScanCharacters(self, set._bridgeToObjectiveC())
    }

    /// Scans a signed integer in the given representation, advancing the scan
    /// location exactly like the floating-point scanners do. Overflowing input
    /// is rejected instead of wrapping.
    @nonobjc
    public func scanInt(representation: NumberRepresentation = .decimal) -> Int? {
        scanIntegerValue(representation: representation).flatMap { Int(exactly: $0) }
    }

    public func scanInt32(representation: NumberRepresentation = .decimal) -> Int32? {
        scanIntegerValue(representation: representation).flatMap { Int32(exactly: $0) }
    }

    public func scanInt64(representation: NumberRepresentation = .decimal) -> Int64? {
        scanIntegerValue(representation: representation).flatMap { Int64(exactly: $0) }
    }

    public func scanUInt64(representation: NumberRepresentation = .decimal) -> UInt64? {
        guard let parsed = scanIntegerValue(representation: representation), parsed >= 0 else {
            return nil
        }
        return UInt64(parsed)
    }

    /// Real scanning over the scanner's own string and position: leading
    /// characters-to-be-skipped are honoured, the optional sign is consumed,
    /// and digits are accumulated with overflow detection.
    private func scanIntegerValue(representation: NumberRepresentation) -> Int64? {
        let text = string as NSString
        let length = text.length
        let skip = charactersToBeSkipped
        var position = scanLocation
        while position < length {
            let scalar = text.character(at: position)
            if let skip, !skip.longCharacterIsMember(UInt32(scalar)) { break }
            position += 1
        }
        let start = position
        var negative = false
        if position < length {
            let sign = text.character(at: position)
            if sign == 0x2D {
                negative = true
                position += 1
            } else if sign == 0x2B {
                position += 1
            }
        }
        let radix: Int64 = representation == .hexadecimal ? 16 : 10
        if representation == .hexadecimal, position + 2 <= length,
           text.character(at: position) == 0x30 {
            let marker = position + 1 < length ? text.character(at: position + 1) : 0
            if marker == 0x78 || marker == 0x58 {
                position += 2
            }
        }
        var digits = 0
        var value: Int64 = 0
        while position < length {
            let character = text.character(at: position)
            let digit: Int64
            switch character {
            case 0x30...0x39:
                digit = Int64(character - 0x30)
            case 0x61...0x66 where radix == 16:
                digit = Int64(character - 0x61) + 10
            case 0x41...0x46 where radix == 16:
                digit = Int64(character - 0x41) + 10
            default:
                digit = radix
            }
            if digit >= radix { break }
            let (multiplied, overflow) = value.multipliedReportingOverflow(by: radix)
            if overflow { return nil }
            let (sum, carry) = multiplied.addingReportingOverflow(digit)
            if carry { return nil }
            value = sum
            digits += 1
            position += 1
        }
        guard digits > 0 else {
            // No digits: the scanner must not consume the sign either.
            _ = start
            return nil
        }
        if negative {
            if value == Int64.min || -value < 0 { return nil }
            value = -value
        }
        scanLocation = position
        return value
    }
}
