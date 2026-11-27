// SPDX-License-Identifier: MIT
// The official Swift core's Foundation SPI owns the native string storage.
// Mine's Objective-C NSString methods provide actual Cocoa storage access.
@_spi(Foundation) import Swift
import _MineFoundationValueShims

extension NSString {
    public convenience init(stringLiteral value: StaticString) {
        self.init(string: value.withUTF8Buffer { String(decoding: $0, as: UTF8.self) })
    }
}

extension String: _ObjectiveCBridgeable {
    public typealias _ObjectiveCType = NSString
    public func _bridgeToObjectiveC() -> NSString {
        return _bridgeToObjectiveCImpl() as! NSString
    }
    public static func _forceBridgeFromObjectiveC(_ source: NSString, result: inout String?) {
        result = String(_cocoaString: source)
    }
    public static func _conditionallyBridgeFromObjectiveC(_ source: NSString, result: inout String?) -> Bool {
        result = String(_cocoaString: source)
        return true
    }
    public static func _unconditionallyBridgeFromObjectiveC(_ source: NSString?) -> String {
        guard let source else { return "" }
        return String(_cocoaString: source)
    }
}

extension String {
    /// Bridges an Objective-C string through the same storage-adopting path the
    /// bridging protocol uses. This spelling is what Objective-C-acquired
    /// clients link against for `String(nsString)`.
    public init(_ cocoaString: NSString) {
        self = String._unconditionallyBridgeFromObjectiveC(cocoaString)
    }
}

// Route the Swift variadic ABI through the same formatting and output path as
// Objective-C clients. withVaList keeps referenced objects alive for the call.
public func NSLog(_ format: String, _ args: CVarArg...) {
    withVaList(args) { arguments in
        NSLogv(format, arguments)
    }
}

extension String {
    public typealias CompareOptions = NSStringCompareOptions

    public init(format: __shared String, _ args: CVarArg...) {
        self = withVaList(args) { arguments in
            String._unconditionallyBridgeFromObjectiveC(NSString(format: format, arguments: arguments))
        }
    }

    public init(format: __shared String, locale: __shared Locale?, _ args: CVarArg...) {
        self.init(format: format, locale: locale, arguments: args)
    }

    public init(format: __shared String, locale: __shared Locale?, arguments: __shared [CVarArg]) {
        self = withVaList(arguments) { arguments in
            let object = NSString(format: format, locale: locale?._bridgeToObjectiveC(), arguments: arguments)
            return String._unconditionallyBridgeFromObjectiveC(object)
        }
    }

    public static func localizedStringWithFormat(_ format: String, _ arguments: CVarArg...) -> String {
        withVaList(arguments) {
            String._unconditionallyBridgeFromObjectiveC(NSString(format: format, locale: NSLocale.current(), arguments: $0))
        }
    }

    public init(contentsOf url: __shared URL, encoding: Encoding) throws {
        let string = try NSString(contentsOf: url._bridgeToObjectiveC(), encoding: encoding.rawValue)
        self = String._unconditionallyBridgeFromObjectiveC(string)
    }

    public init(contentsOfFile path: __shared String, encoding: Encoding) throws {
        let string = try NSString(contentsOfFile: path, encoding: encoding.rawValue)
        self = String._unconditionallyBridgeFromObjectiveC(string)
    }
}

extension NSStringCompareOptions {
    public static let caseInsensitive = Self(rawValue: 1)
    public static let literal = Self(rawValue: 2)
    public static let backwards = Self(rawValue: 4)
    public static let anchored = Self(rawValue: 8)
    public static let numeric = Self(rawValue: 64)
    public static let diacriticInsensitive = Self(rawValue: 128)
    public static let widthInsensitive = Self(rawValue: 256)
    public static let forcedOrdering = Self(rawValue: 512)
    public static let regularExpression = Self(rawValue: 1024)
}

// NSObject's existing CVarArg witness autoreleases the bridged object so that
// its pointer remains valid throughout the synchronous Darwin variadic call.
extension String: CVarArg {
    public var _cVarArgEncoding: [Int] { _bridgeToObjectiveC()._cVarArgEncoding }
}

extension Array: CVarArg {
    public var _cVarArgEncoding: [Int] { _bridgeToObjectiveC()._cVarArgEncoding }
}

extension NSPredicate {
    @nonobjc public convenience init(format: __shared String, _ args: CVarArg...) {
        self.init(format: format, arguments: getVaList(args))
    }
}

// Foundation substring search is canonical, case-sensitive and locale-unaware;
// reuse NSString's ICU path rather than byte-searching Swift UTF-8 storage.
extension StringProtocol {
    public var capitalized: String {
        String(self)._bridgeToObjectiveC().capitalized
    }

    public func caseInsensitiveCompare<T: StringProtocol>(_ other: T) -> ComparisonResult {
        String(self)._bridgeToObjectiveC().caseInsensitiveCompare(String(other))
    }

    public func localizedStandardCompare<T: StringProtocol>(_ other: T) -> ComparisonResult {
        String(self)._bridgeToObjectiveC().localizedStandardCompare(String(other))
    }

    public func compare<T: StringProtocol>(_ other: T, options: NSStringCompareOptions = [],
                                          range: Range<String.Index>? = nil, locale: Locale? = nil) -> ComparisonResult {
        let value = String(self)
        let ns = value._bridgeToObjectiveC()
        let selection = range.map { NSRange($0, in: self) } ?? NSRange(location: 0, length: ns.length)
        return ns.compare(String(other), options: options, range: selection, locale: locale?._bridgeToObjectiveC())
    }

    public func trimmingCharacters(in set: CharacterSet) -> String {
        String(self)._bridgeToObjectiveC().trimmingCharacters(in: set._bridgeToObjectiveC())
    }

    public func rangeOfCharacter(from set: CharacterSet, options: NSStringCompareOptions = [],
                                 range: Range<String.Index>? = nil) -> Range<String.Index>? {
        let string = String(self)
        let bridged = string._bridgeToObjectiveC()
        let searchRange = range.map { NSRange($0, in: self) } ?? NSRange(location: 0, length: bridged.length)
        let result = bridged.rangeOfCharacter(from: set._bridgeToObjectiveC(), options: options, range: searchRange)
        let units = utf16
        guard result.location != NSNotFound,
              let lower = units.index(units.startIndex, offsetBy: result.location, limitedBy: units.endIndex),
              let upper = units.index(lower, offsetBy: result.length, limitedBy: units.endIndex)
        else { return nil }
        return lower..<upper
    }

    public var removingPercentEncoding: String? {
        String(self)._bridgeToObjectiveC().removingPercentEncoding
    }

    public func addingPercentEncoding(withAllowedCharacters set: CharacterSet) -> String? {
        String(self)._bridgeToObjectiveC().addingPercentEncoding(withAllowedCharacters: set._bridgeToObjectiveC())
    }

    public func contains<T: StringProtocol>(_ other: T) -> Bool {
        String(self)._bridgeToObjectiveC().range(of: String(other)).location != NSNotFound
    }

    public func components<T: StringProtocol>(separatedBy separator: T) -> [String] {
        guard let parts = String(self)._bridgeToObjectiveC().components(separatedBy: String(separator)) else {
            return []
        }
        return (0..<parts.count).map { index in
            String._unconditionallyBridgeFromObjectiveC(parts.object(at: index) as? NSString)
        }
    }

    public func components(separatedBy separators: CharacterSet) -> [String] {
        guard let parts = String(self)._bridgeToObjectiveC().components(separatedBy: separators._bridgeToObjectiveC()) else {
            return []
        }
        return (0..<parts.count).map { index in
            String._unconditionallyBridgeFromObjectiveC(parts.object(at: index) as? NSString)
        }
    }

    public func replacingOccurrences<Target: StringProtocol, Replacement: StringProtocol>(
        of target: Target,
        with replacement: Replacement,
        options: NSStringCompareOptions = [],
        range searchRange: Range<String.Index>? = nil
    ) -> String {
        let s = String(self)
        let ns = s._bridgeToObjectiveC()
        let nsRange = searchRange.map { NSRange($0, in: s) } ?? NSRange(location: 0, length: ns.length)
        return MineReplaceOccurrences(s, String(target), String(replacement), options, nsRange)
    }

    public func range<T: StringProtocol>(
        of aString: T,
        options: NSStringCompareOptions = [],
        range searchRange: Range<String.Index>? = nil,
        locale: Locale? = nil
    ) -> Range<String.Index>? {
        let s = String(self)
        let ns = s._bridgeToObjectiveC()
        let nsRange = searchRange.map { NSRange($0, in: s) } ?? NSRange(location: 0, length: ns.length)
        let found = ns.range(
            of: String(aString),
            options: options,
            range: nsRange,
            locale: locale?._bridgeToObjectiveC()
        )
        return Range(found, in: s)
    }
}

extension AnyHashable {
    public func _bridgeToObjectiveC() -> NSObject {
        _bridgeAnythingToObjectiveC(base) as! NSObject
    }

    public static func _unconditionallyBridgeFromObjectiveC(_ source: NSObject?) -> AnyHashable {
        if let source { return AnyHashable(source) }
        return AnyHashable(Optional<AnyHashable>.none)
    }
}

public func NSLocalizedString(_ key: String, tableName: String? = nil,
                              bundle: NSBundle = NSBundle.main()!,
                              value: String = "", comment: String) -> String {
    return bundle.localizedString(forKey: key, value: value, table: tableName)
}
