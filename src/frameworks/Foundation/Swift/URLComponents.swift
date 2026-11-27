//===----------------------------------------------------------------------===//
//
// This source file is part of the Swift.org open source project
//
// Copyright (c) 2014 - 2017 Apple Inc. and the Swift project authors
// Licensed under Apache License v2.0 with Runtime Library Exception
//
// See https://swift.org/LICENSE.txt for license information
// See https://swift.org/CONTRIBUTORS.txt for the list of Swift project authors
//
//===----------------------------------------------------------------------===//
// Modified for Mine: URLComponents wraps the existing NSURLComponents storage.

@_exported import Foundation

@available(macOS 10.10, iOS 8.0, watchOS 2.0, tvOS 9.0, *)
public struct URLComponents : ReferenceConvertible, Equatable, Hashable {
    public typealias ReferenceType = NSURLComponents

    internal var _storage: NSURLComponents

    public init() {
        _storage = NSURLComponents()
    }

    public init?(string: __shared String) {
        guard let components = NSURLComponents(string: string) else { return nil }
        _storage = components
    }

    public init?(url: __shared URL, resolvingAgainstBaseURL resolve: Bool) {
        guard let components = NSURLComponents(url: url._bridgeToObjectiveC(), resolvingAgainstBaseURL: resolve) else {
            return nil
        }
        _storage = components
    }

    // Preserve the ownership convention used by previously compiled Mine clients.
    @_spi(MineCompatibility)
    @_silgen_name("$s10Foundation13URLComponentsV3url23resolvingAgainstBaseURLACSgAA0G0V_SbtcfC")
    public init?(_mineURL url: URL, resolvingAgainstBaseURL resolve: Bool) {
        self.init(url: url, resolvingAgainstBaseURL: resolve)
    }

    public var scheme: String? {
        get { _storage.scheme }
        set { uniqued(); _storage.scheme = newValue }
    }

    public var user: String? {
        get { _storage.user }
        set { uniqued(); _storage.user = newValue }
    }

    public var password: String? {
        get { _storage.password }
        set { uniqued(); _storage.password = newValue }
    }

    public var host: String? {
        get { _storage.host }
        set { uniqued(); _storage.host = newValue }
    }

    public var port: Int? {
        get { _storage.port?.intValue }
        set {
            uniqued()
            _storage.port = newValue.map { NSNumber(value: $0) }
        }
    }

    public var path: String? {
        get { _storage.path }
        set { uniqued(); _storage.path = newValue }
    }

    public var query: String? {
        get { _storage.query }
        set { uniqued(); _storage.query = newValue }
    }

    public var fragment: String? {
        get { _storage.fragment }
        set { uniqued(); _storage.fragment = newValue }
    }

    public var queryItems: [URLQueryItem]? {
        get {
            guard let items = _storage.queryItems else { return nil }
            var result: [URLQueryItem] = []
            for i in 0..<items.count {
                guard let query = items.object(at: i) as? NSURLQueryItem else { continue }
                result.append(URLQueryItem(name: query.name, value: query.value))
            }
            return result
        }
        set {
            uniqued()
            if let items = newValue {
                let array = NSMutableArray(capacity: items.count)!
                for item in items {
                    array.add(NSURLQueryItem(name: item.name, value: item.value))
                }
                _storage.queryItems = array
            } else {
                _storage.queryItems = nil
            }
        }
    }

    public var string: String? { _storage.string }
    public var url: URL? {
        guard let value = _storage.url else { return nil }
        return URL._unconditionallyBridgeFromObjectiveC(value)
    }

    public var description: String { string ?? "" }
    public var debugDescription: String { description }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(string)
    }

    public static func == (lhs: URLComponents, rhs: URLComponents) -> Bool {
        lhs.string == rhs.string
    }

    private mutating func uniqued() {
        if !isKnownUniquelyReferenced(&_storage) {
            _storage = _storage.copy() as! NSURLComponents
        }
    }
}

extension URLComponents : _ObjectiveCBridgeable {
    @_semantics("convertToObjectiveC")
    public func _bridgeToObjectiveC() -> NSURLComponents {
        return _storage
    }

    public static func _forceBridgeFromObjectiveC(_ x: NSURLComponents, result: inout URLComponents?) {
        if !_conditionallyBridgeFromObjectiveC(x, result: &result) {
            fatalError("Unable to bridge \(_ObjectiveCType.self) to \(self)")
        }
    }

    public static func _conditionallyBridgeFromObjectiveC(_ x: NSURLComponents, result: inout URLComponents?) -> Bool {
        var components = URLComponents()
        components._storage = x.copy() as! NSURLComponents
        result = components
        return true
    }

    @_effects(readonly)
    public static func _unconditionallyBridgeFromObjectiveC(_ source: NSURLComponents?) -> URLComponents {
        var result: URLComponents?
        _forceBridgeFromObjectiveC(source!, result: &result)
        return result!
    }
}
