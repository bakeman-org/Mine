// SPDX-License-Identifier: MIT -- CommonMark parsing into the shared AttributedString value.
import MineMarkdown

@available(macOS 12, *)
extension AttributedString {
    public struct MarkdownParsingOptions: Sendable {
        public enum FailurePolicy: Int, Sendable { case throwError, returnPartiallyParsedIfPossible }
        public enum InterpretedSyntax: Int, Sendable { case full, inlineOnly, inlineOnlyPreservingWhitespace }
        public var allowsExtendedAttributes: Bool
        public var interpretedSyntax: InterpretedSyntax
        public var failurePolicy: FailurePolicy
        public var languageCode: String?
        public var appliesSourcePositionAttributes: Bool
        public init(allowsExtendedAttributes: Bool = false, interpretedSyntax: InterpretedSyntax = .full,
                    failurePolicy: FailurePolicy = .throwError, languageCode: String? = nil) {
            self.allowsExtendedAttributes = allowsExtendedAttributes
            self.interpretedSyntax = interpretedSyntax
            self.failurePolicy = failurePolicy
            self.languageCode = languageCode
            self.appliesSourcePositionAttributes = false
        }
        @available(macOS 13, *)
        public init(allowsExtendedAttributes: Bool = false, interpretedSyntax: InterpretedSyntax = .full,
                    failurePolicy: FailurePolicy = .throwError, languageCode: String? = nil,
                    appliesSourcePositionAttributes: Bool = false) {
            self.init(allowsExtendedAttributes: allowsExtendedAttributes, interpretedSyntax: interpretedSyntax,
                      failurePolicy: failurePolicy, languageCode: languageCode)
            self.appliesSourcePositionAttributes = appliesSourcePositionAttributes
        }
    }
    public struct MarkdownSourcePosition: Hashable, Codable, Sendable {
        public let startLine: Int, startColumn: Int, endLine: Int, endColumn: Int
        public init(startLine: Int, startColumn: Int, endLine: Int, endColumn: Int) {
            self.startLine=startLine; self.startColumn=startColumn
            self.endLine=endLine; self.endColumn=endColumn
        }
    }
}

@available(macOS 12, *)
public struct PresentationIntent: Hashable, Codable, CustomDebugStringConvertible, Sendable {
    public struct TableColumn: Hashable, Codable, Sendable {
        public enum Alignment: Int, Hashable, Codable, Sendable { case left, center, right }
        public var alignment: Alignment
        public init(alignment: Alignment) { self.alignment=alignment }
    }
    public enum Kind: Hashable, Codable, CustomDebugStringConvertible, Sendable {
        case paragraph, header(level: Int), orderedList, unorderedList, listItem(ordinal: Int)
        case codeBlock(languageHint: String?), blockQuote, thematicBreak
        case table(columns: [TableColumn]), tableHeaderRow, tableRow(rowIndex: Int), tableCell(columnIndex: Int)
        public var debugDescription: String {
            switch self {
            case .paragraph: return "paragraph"
            case let .header(level): return "header(level: \(level))"
            case .orderedList: return "orderedList"
            case .unorderedList: return "unorderedList"
            case let .listItem(ordinal): return "listItem(ordinal: \(ordinal))"
            case let .codeBlock(hint): return "codeBlock(languageHint: \(hint ?? ""))"
            case .blockQuote: return "blockQuote"
            case .thematicBreak: return "thematicBreak"
            case let .table(columns): return "table(columns: \(columns.count))"
            case .tableHeaderRow: return "tableHeaderRow"
            case let .tableRow(index): return "tableRow(rowIndex: \(index))"
            case let .tableCell(index): return "tableCell(columnIndex: \(index))"
            }
        }
    }
    public struct IntentType: Hashable, Codable, CustomDebugStringConvertible, Sendable {
        public var kind: Kind
        public var identity: Int
        public var debugDescription: String { "\(kind.debugDescription)#\(identity)" }
    }
    public var components: [IntentType]
    public init(_ kind: Kind, identity: Int, parent: PresentationIntent? = nil) {
        components=[IntentType(kind: kind, identity: identity)] + (parent?.components ?? [])
    }
    public init(types: [IntentType]) { components=types }
    public var count: Int { components.count }
    public var isValid: Bool {
        var identities=Set<Int>()
        return !components.isEmpty && components.allSatisfy { $0.identity>0 && identities.insert($0.identity).inserted }
    }
    public var indentationLevel: Int {
        components.reduce(0) { count, value in
            switch value.kind { case .orderedList, .unorderedList: return count+1; default: return count }
        }
    }
    public var debugDescription: String { components.map(\.debugDescription).joined(separator: " <- ") }
}

@available(macOS 12, *)
extension InlinePresentationIntent: Hashable, Codable {
    public func hash(into hasher: inout Hasher) { hasher.combine(rawValue) }
    public init(from decoder: Decoder) throws {
        self.init(rawValue: try decoder.singleValueContainer().decode(UInt.self))
    }
    public func encode(to encoder: Encoder) throws {
        var value=encoder.singleValueContainer(); try value.encode(rawValue)
    }
}

@available(macOS 12, *)
extension AttributeScopes.FoundationAttributes {
    public enum InlinePresentationIntentAttribute: CodableAttributedStringKey, ObjectiveCConvertibleAttributedStringKey {
        public typealias Value=InlinePresentationIntent
        public typealias ObjectiveCValue=NSNumber
        public static let name="NSInlinePresentationIntent"
        public static func objectiveCValue(for value: Value) throws -> NSNumber { NSNumber(value: value.rawValue) }
        public static func value(for object: NSNumber) throws -> Value { Value(rawValue: object.uintValue) }
    }
    public enum PresentationIntentAttribute: CodableAttributedStringKey {
        public typealias Value=PresentationIntent
        public static let name="NSPresentationIntent"
    }
    public enum MarkdownSourcePositionAttribute: CodableAttributedStringKey {
        public typealias Value=AttributedString.MarkdownSourcePosition
        public static let name="NSMarkdownSourcePosition"
    }
}

@available(macOS 12, *)
private struct MineMarkdownDocument: Decodable {
    struct Block: Decodable {
        var kind: String, identity: Int, argument: Int, hint: String, alignments: String
        var intent: PresentationIntent.Kind? {
            switch kind {
            case "paragraph": return .paragraph
            case "header": return .header(level: argument)
            case "orderedList": return .orderedList
            case "unorderedList": return .unorderedList
            case "listItem": return .listItem(ordinal: argument)
            case "codeBlock": return .codeBlock(languageHint: hint.isEmpty ? nil : hint)
            case "blockQuote": return .blockQuote
            case "thematicBreak": return .thematicBreak
            case "table": return .table(columns: alignments.utf8.map {
                PresentationIntent.TableColumn(alignment: $0==99 ? .center : $0==114 ? .right : .left)
            })
            case "tableHeaderRow": return .tableHeaderRow
            case "tableRow": return .tableRow(rowIndex: argument)
            case "tableCell": return .tableCell(columnIndex: argument)
            default: return nil
            }
        }
    }
    struct Run: Decodable {
        var start: Int, length: Int, intent: UInt, link: String, image: String, source: [Int], blocks: [Block]
    }
    var text: String, partial: Bool, runs: [Run]
}

@available(macOS 12, *)
extension AttributedString {
    public init(markdown: String, options: MarkdownParsingOptions = .init(), baseURL: URL? = nil) throws {
        var flags: UInt32 = options.interpretedSyntax == .full ? 0 : UInt32(MINE_MARKDOWN_INLINE)
        if options.interpretedSyntax == .inlineOnlyPreservingWhitespace { flags |= UInt32(MINE_MARKDOWN_PRESERVE_WHITESPACE) }
        if options.allowsExtendedAttributes { flags |= UInt32(MINE_MARKDOWN_EXTENDED_ATTRIBUTES) }
        if options.failurePolicy == .returnPartiallyParsedIfPossible { flags |= UInt32(MINE_MARKDOWN_PARTIAL) }
        let source=Array(markdown.utf8)
        let required=source.withUnsafeBytes {
            mine_markdown_parse($0.baseAddress?.assumingMemoryBound(to: CChar.self), $0.count, flags, nil, 0)
        }
        if required<0 {
            throw CocoaError(required == -45 ? .featureUnsupported : .formatting)
        }
        var output=[UInt8](repeating: 0, count: required)
        let count=source.withUnsafeBytes { input in
            output.withUnsafeMutableBytes {
                mine_markdown_parse(input.baseAddress?.assumingMemoryBound(to: CChar.self), input.count,
                                    flags, $0.baseAddress?.assumingMemoryBound(to: CChar.self), $0.count)
            }
        }
        guard count==required else { throw CocoaError(.formatting) }
        let data=output.withUnsafeBytes { Data(bytes: $0.baseAddress!, count: $0.count) }
        let document=try JSONDecoder().decode(MineMarkdownDocument.self, from: data)
        var result=AttributedString(document.text)
        for run in document.runs {
            guard run.start>=0, run.length>=0, run.start<=document.text.utf8.count,
                  run.length<=document.text.utf8.count-run.start else { throw CocoaError(.formatting) }
            let first=document.text.utf8.index(document.text.utf8.startIndex, offsetBy: run.start)
            let last=document.text.utf8.index(first, offsetBy: run.length)
            guard let lowerString=String.Index(first, within: document.text),
                  let upperString=String.Index(last, within: document.text),
                  let lower=AttributedString.Index(lowerString, within: result),
                  let upper=AttributedString.Index(upperString, within: result) else { throw CocoaError(.formatting) }
            var attributes=AttributeContainer()
            if run.intent != 0 {
                attributes[AttributeScopes.FoundationAttributes.InlinePresentationIntentAttribute.self] = InlinePresentationIntent(rawValue: run.intent)
            }
            if !run.link.isEmpty, let url=URL(string: run.link, relativeTo: baseURL) {
                attributes[AttributeScopes.FoundationAttributes.LinkAttribute.self] = url
            }
            if !run.image.isEmpty, let url=URL(string: run.image, relativeTo: baseURL) {
                attributes[AttributeScopes.FoundationAttributes.ImageURLAttribute.self] = url
                attributes[AttributeScopes.FoundationAttributes.AlternateDescriptionAttribute.self] = String(document.text[lowerString..<upperString])
            }
            if let language=options.languageCode { attributes[AttributeScopes.FoundationAttributes.LanguageIdentifierAttribute.self]=language }
            var parent: PresentationIntent?
            for block in run.blocks {
                guard let kind=block.intent else { throw CocoaError(.formatting) }
                parent=PresentationIntent(kind, identity: block.identity, parent: parent)
            }
            if let parent { attributes[AttributeScopes.FoundationAttributes.PresentationIntentAttribute.self]=parent }
            if options.appliesSourcePositionAttributes, run.source.count==4, run.source[0]>0 {
                attributes[AttributeScopes.FoundationAttributes.MarkdownSourcePositionAttribute.self] =
                    MarkdownSourcePosition(startLine: run.source[0], startColumn: run.source[1], endLine: run.source[2], endColumn: run.source[3])
            }
            result[lower..<upper].mergeAttributes(attributes)
        }
        self=result
    }
}
