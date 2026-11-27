// SPDX-License-Identifier: MIT
import Foundation

/// A type identifier backed by Mine's shared, immutable reference objects.
public struct UTType: ReferenceConvertible, _ObjectiveCBridgeable, @unchecked Sendable {
    public typealias ReferenceType = UTTypeReference
    private let reference: ReferenceType

    private init(reference: ReferenceType) { self.reference = reference }

    public init?(_ identifier: String) {
        guard let reference = ReferenceType(identifier) else { return nil }
        self.init(reference: reference)
    }

    public init?(filenameExtension: String, conformingTo supertype: UTType) {
        self.init(filenameExtension: filenameExtension, parent: supertype)
    }

    public init?(filenameExtension: String) {
        self.init(filenameExtension: filenameExtension, parent: nil)
    }

    private init?(filenameExtension: String, parent: UTType?) {
        guard let reference = ReferenceType(filenameExtension: filenameExtension, conformingTo: parent?.reference)
        else { return nil }
        self.init(reference: reference)
    }

    public init?(mimeType: String, conformingTo supertype: UTType) {
        self.init(mimeType: mimeType, parent: supertype)
    }

    public init?(mimeType: String) {
        self.init(mimeType: mimeType, parent: nil)
    }

    private init?(mimeType: String, parent: UTType?) {
        guard let reference = ReferenceType(mimeType: mimeType, conformingTo: parent?.reference)
        else { return nil }
        self.init(reference: reference)
    }

    public init(exportedAs identifier: String, conformingTo parentType: UTType? = nil) {
        guard let reference = ReferenceType.mineExported(identifier, conformingTo: parentType?.reference) else {
            preconditionFailure("Invalid or conflicting exported type identifier: \(identifier)")
        }
        self.init(reference: reference)
    }

    public var identifier: String { reference.identifier }
    public var preferredFilenameExtension: String? { reference.preferredFilenameExtension }
    public var preferredMIMEType: String? { reference.preferredMIMEType }
    public var localizedDescription: String? { reference.localizedDescription }
    public var isDeclared: Bool { reference.isDeclared }
    public var isDynamic: Bool { reference.isDynamic }
    public var isPublic: Bool { reference.isPublicType }
    public var description: String { identifier }
    public var debugDescription: String { identifier }

    public static func == (lhs: UTType, rhs: UTType) -> Bool { lhs.identifier == rhs.identifier }
    public func hash(into hasher: inout Hasher) { hasher.combine(identifier) }
    public func conforms(to type: UTType) -> Bool { reference.conforms(to: type.reference) }
    public func isSubtype(of type: UTType) -> Bool { self != type && conforms(to: type) }
    public func isSupertype(of type: UTType) -> Bool { type.isSubtype(of: self) }

    public func _bridgeToObjectiveC() -> ReferenceType { reference }
    public static func _forceBridgeFromObjectiveC(_ source: ReferenceType, result: inout UTType?) {
        result = UTType(reference: source)
    }
    public static func _conditionallyBridgeFromObjectiveC(_ source: ReferenceType, result: inout UTType?) -> Bool {
        result = UTType(reference: source)
        return true
    }
    public static func _unconditionallyBridgeFromObjectiveC(_ source: ReferenceType?) -> UTType {
        guard let source else { preconditionFailure("Missing Objective-C UTType") }
        return UTType(reference: source)
    }

    private static func declared(_ identifier: String) -> UTType {
        guard let type = UTType(identifier) else { preconditionFailure("Missing built-in type: \(identifier)") }
        return type
    }

    public static var archive: UTType { declared("public.archive") }
    public static var bookmark: UTType { declared("public.bookmark") }
    public static var bundle: UTType { declared("com.apple.bundle") }
    public static var data: UTType { declared("public.data") }
    public static var directory: UTType { declared("public.directory") }
    public static var folder: UTType { declared("public.folder") }
    public static var image: UTType { declared("public.image") }
    public static var item: UTType { declared("public.item") }
    public static var pdf: UTType { declared("com.adobe.pdf") }
    public static var text: UTType { declared("public.text") }
    public static var url: UTType { declared("public.url") }
    public static var xml: UTType { declared("public.xml") }
    public static var jpeg: UTType { declared("public.jpeg") }
    public static var png: UTType { declared("public.png") }
    public static var audio: UTType { declared("public.audio") }
    public static var audiovisualContent: UTType { declared("public.audiovisual-content") }
    public static var movie: UTType { declared("public.movie") }
    public static var mp3: UTType { declared("public.mp3") }
    public static var mpeg4Audio: UTType { declared("public.mpeg-4-audio") }
    public static var aiff: UTType { declared("public.aiff-audio") }
    public static var wav: UTType { declared("com.microsoft.waveform-audio") }
}

extension NSItemProvider {
    public func loadFileRepresentation(for contentType: UTType, openInPlace: Bool = false,
        completionHandler: @escaping @Sendable (URL?, Bool, Error?) -> Void) -> NSProgress {
        mineFileRepresentation(contentType.identifier, openInPlace: openInPlace,
            filenameExtension: contentType.preferredFilenameExtension) { url, original, error in
                completionHandler(url.map(URL._unconditionallyBridgeFromObjectiveC), original, error)
            }
    }
}
