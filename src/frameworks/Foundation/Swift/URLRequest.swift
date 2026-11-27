// SPDX-License-Identifier: MIT
@_exported import Foundation

private final class RequestStorage {
    let value: NSMutableURLRequest
    init(_ value: NSMutableURLRequest) { self.value = value }
}

public struct URLRequest: ReferenceConvertible, _ObjectiveCBridgeable {
    public typealias ReferenceType = NSURLRequest
    public typealias CachePolicy = NSURLRequest.CachePolicy
    public typealias NetworkServiceType = NSURLRequest.NetworkServiceType
    private var storage: RequestStorage

    public init(url: URL, cachePolicy: CachePolicy = .useProtocolCachePolicy, timeoutInterval: TimeInterval = 60) {
        storage = RequestStorage(NSMutableURLRequest(url: url._bridgeToObjectiveC(),
                                                     cachePolicy: cachePolicy, timeoutInterval: timeoutInterval))
    }
    private init(bridging request: NSURLRequest) {
        storage = RequestStorage(request.mutableCopy() as! NSMutableURLRequest)
    }
    private mutating func mutableRequest() -> NSMutableURLRequest {
        if !isKnownUniquelyReferenced(&storage) {
            storage = RequestStorage(storage.value.mutableCopy() as! NSMutableURLRequest)
        }
        return storage.value
    }
    public var url: URL? {
        get { storage.value.url.map(URL._unconditionallyBridgeFromObjectiveC) }
        set { mutableRequest().url = newValue?._bridgeToObjectiveC() }
    }
    public var mainDocumentURL: URL? {
        get { storage.value.mainDocumentURL.map(URL._unconditionallyBridgeFromObjectiveC) }
        set { mutableRequest().mainDocumentURL = newValue?._bridgeToObjectiveC() }
    }
    public var cachePolicy: CachePolicy {
        get { storage.value.cachePolicy }
        set { mutableRequest().cachePolicy = newValue }
    }
    public var timeoutInterval: TimeInterval {
        get { storage.value.timeoutInterval }
        set { mutableRequest().timeoutInterval = newValue }
    }
    public var networkServiceType: NetworkServiceType {
        get { storage.value.networkServiceType }
        set { mutableRequest().networkServiceType = newValue }
    }
    public var httpMethod: String? {
        get { storage.value.httpMethod }
        set { mutableRequest().httpMethod = newValue ?? "GET" }
    }
    public var httpBody: Data? {
        get { storage.value.httpBody.map(Data._unconditionallyBridgeFromObjectiveC) }
        set { mutableRequest().httpBody = newValue?._bridgeToObjectiveC() }
    }
    public var httpShouldHandleCookies: Bool {
        get { storage.value.httpShouldHandleCookies }
        set { mutableRequest().httpShouldHandleCookies = newValue }
    }
    public var allHTTPHeaderFields: [String: String]? {
        get {
            guard let fields = storage.value.allHTTPHeaderFields else { return nil }
            return mineStringValues(fields).compactMapValues { $0 as? String }
        }
        set { mutableRequest().allHTTPHeaderFields = newValue.map(mineStringDictionary) }
    }
    public func value(forHTTPHeaderField field: String) -> String? {
        storage.value.value(forHTTPHeaderField: field)
    }
    public mutating func setValue(_ value: String?, forHTTPHeaderField field: String) {
        mutableRequest().setValue(value, forHTTPHeaderField: field)
    }
    public mutating func addValue(_ value: String, forHTTPHeaderField field: String) {
        mutableRequest().addValue(value, forHTTPHeaderField: field)
    }
    public var description: String { url?.description ?? "url: nil" }
    public var debugDescription: String { description }
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.storage.value.isEqual(rhs.storage.value)
    }
    public func hash(into hasher: inout Hasher) { hasher.combine(storage.value.hash) }
    public static func _getObjectiveCType() -> Any.Type { NSURLRequest.self }
    @_semantics("convertToObjectiveC")
    public func _bridgeToObjectiveC() -> NSURLRequest { storage.value.copy() as! NSURLRequest }
    public static func _forceBridgeFromObjectiveC(_ source: NSURLRequest, result: inout URLRequest?) {
        result = URLRequest(bridging: source)
    }
    public static func _conditionallyBridgeFromObjectiveC(_ source: NSURLRequest, result: inout URLRequest?) -> Bool {
        result = URLRequest(bridging: source)
        return true
    }
    public static func _unconditionallyBridgeFromObjectiveC(_ source: NSURLRequest?) -> URLRequest {
        return URLRequest(bridging: source!)
    }
}

