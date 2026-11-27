// SPDX-License-Identifier: MIT
public import AppKit
public import CoreGraphics
public import Foundation
package import OpenAttributeGraphShims

@frozen public struct SubmitTriggers: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static var text: Self { Self(rawValue: 1) }
    public static var search: Self { Self(rawValue: 2) }
}

private struct SubmitHandler {
    var triggers: SubmitTriggers
    var action: () -> Void
}
private enum SubmitHandlerKey: EnvironmentKey { static let defaultValue: [SubmitHandler] = [] }

private struct SubmitWriter<Content: View>: PrimitiveView {
    let handler: SubmitHandler
    let content: Content

    nonisolated static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let environment = inputs.context.environment
        inputs.context.environment[SubmitHandlerKey.self].append(view.value.value.handler)
        defer { inputs.context.environment = environment }
        return Content._makeView(view: view[\.content], inputs: .init(context: inputs.context,
            path: inputs.path + "/submit"))
    }
}
extension View {
    nonisolated public func onSubmit(of triggers: SubmitTriggers = .text, _ action: @escaping () -> Void) -> some View {
        SubmitWriter(handler: SubmitHandler(triggers: triggers, action: action), content: self)
    }
}

public protocol TextFieldStyle {
    associatedtype Body: View
    @ViewBuilder func _body(configuration: TextField<_Label>) -> Body
}

@frozen public struct _Label: PrimitiveView {
    @usableFromInline var content: AnyView
    package init<V: View>(_ content: V) { self.content = AnyView(content) }
    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        AnyView._makeView(view: view[\.content], inputs: inputs)
    }
}

private enum PlainFieldKey: EnvironmentKey { static let defaultValue = false }
private struct StyledField: PrimitiveView {
    var field: TextField<_Label>
    var plain: Bool
    nonisolated static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let environment = inputs.context.environment
        inputs.context.environment[PlainFieldKey.self] = view.value.value.plain
        defer { inputs.context.environment = environment }
        return TextField<_Label>._makeView(view: view[\.field], inputs: inputs)
    }
}

public struct PlainTextFieldStyle: TextFieldStyle {
    public init() {}
    public func _body(configuration: TextField<_Label>) -> some View { StyledField(field: configuration, plain: true) }
}
public struct RoundedBorderTextFieldStyle: TextFieldStyle {
    public init() {}
    public func _body(configuration: TextField<_Label>) -> some View { StyledField(field: configuration, plain: false) }
}
extension TextFieldStyle where Self == PlainTextFieldStyle {
    public static var plain: Self { .init() }
}
extension TextFieldStyle where Self == RoundedBorderTextFieldStyle {
    public static var roundedBorder: Self { .init() }
}

private enum TextFieldStyleKey: EnvironmentKey {
    static let defaultValue: ((TextField<_Label>) -> AnyView)? = nil
}
private enum DisableAutocorrectionKey: EnvironmentKey { static let defaultValue: Bool? = nil }

extension EnvironmentValues {
    public var disableAutocorrection: Bool? {
        get { self[DisableAutocorrectionKey.self] }
        set { self[DisableAutocorrectionKey.self] = newValue }
    }
}
extension View {
    nonisolated public func disableAutocorrection(_ disable: Bool?) -> some View {
        environment(\.disableAutocorrection, disable)
    }
    nonisolated public func autocorrectionDisabled(_ disable: Bool = true) -> some View {
        disableAutocorrection(disable)
    }
}
extension EnvironmentValues {
    fileprivate var fieldStyle: ((TextField<_Label>) -> AnyView)? {
        get { self[TextFieldStyleKey.self] }
        set { self[TextFieldStyleKey.self] = newValue }
    }
}
extension View {
    nonisolated public func textFieldStyle<S: TextFieldStyle>(_ style: S) -> some View {
        environment(\.fieldStyle, { AnyView(style._body(configuration: $0)) })
    }
}

public struct TextField<Label: View>: PrimitiveView {
    var text: Binding<String>
    var label: Label
    var prompt: Text?
    var editing: (Bool) -> Void
    var commit: () -> Void

    fileprivate init(text: Binding<String>, label: Label, prompt: Text?, editing: @escaping (Bool) -> Void,
                     commit: @escaping () -> Void) {
        self.text = text; self.label = label; self.prompt = prompt; self.editing = editing; self.commit = commit
    }
    public init(text: Binding<String>, @ViewBuilder label: () -> Label) {
        self.init(text: text, label: label(), prompt: nil, editing: { _ in }, commit: {})
    }

    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let value = view.value.value
        let environment = inputs.context.environment
        if let style = environment.fieldStyle {
            inputs.context.environment.fieldStyle = nil
            defer { inputs.context.environment = environment }
            let field = TextField<_Label>(text: value.text, label: _Label(value.label), prompt: value.prompt,
                                          editing: value.editing, commit: value.commit)
            return AnyView._makeView(view: inputs.context.source(style(field), path: inputs.path + "/text-field-style"),
                                     inputs: .init(context: inputs.context, path: inputs.path + "/text-field-style"))
        }
        let label = Label._makeView(view: view[\.label], inputs: .init(context: inputs.context,
                                                                      path: inputs.path + "/text-field-label")).node
        let title = label.frames().filter { $0.kind == "text" }.map(\.text).joined(separator: " ")
        let prompt = value.prompt?.plainString ?? title
        let field = inputs.context.textField(path: inputs.path)
        field.configure(text: value.text, prompt: prompt, editing: value.editing, commit: value.commit,
                        environment: environment)
        return .init(LayoutNode(.textField(field.view)))
    }
}

extension TextField where Label == Text {
    public init<S: StringProtocol>(_ title: S, text: Binding<String>, onEditingChanged: @escaping (Bool) -> Void = { _ in },
                                  onCommit: @escaping () -> Void = {}) {
        self.init(text: text, label: Text(title), prompt: nil, editing: onEditingChanged, commit: onCommit)
    }
    public init(_ titleKey: LocalizedStringKey, text: Binding<String>, onEditingChanged: @escaping (Bool) -> Void,
                onCommit: @escaping () -> Void) {
        self.init(text: text, label: Text(titleKey), prompt: nil, editing: onEditingChanged, commit: onCommit)
    }
    public init(_ titleKey: LocalizedStringKey, text: Binding<String>, prompt: Text? = nil) {
        self.init(text: text, label: Text(titleKey), prompt: prompt, editing: { _ in }, commit: {})
    }
}

extension Text {
    var plainString: String {
        switch storage {
        case let .verbatim(text): text
        case let .anyTextStorage(text): text.runs.map(\.string).joined()
        }
    }
}

package final class MountedTextField: NSObject, NSTextFieldDelegate, MountedRecord {
    package let subgraph: Subgraph
    let view: NSTextField
    private var value: Binding<String>?
    private var editing: ((Bool) -> Void)?
    private var submitted: (() -> Void)?
    private var font: Font?
    private var plain: Bool?
    private var valid = true
    private var disableAutocorrection: Bool?

    init(context: HostingContext) {
        subgraph = Subgraph(graph: context.graph)
        view = NSTextField(frame: .zero)
        super.init()
        view.delegate = self
        view.target = self
        view.action = NSSelectorFromString("commitText:")
        view.isContinuous = _cocoaBool(true)
    }

    func configure(text: Binding<String>, prompt: String, editing: @escaping (Bool) -> Void,
                   commit: @escaping () -> Void, environment: EnvironmentValues) {
        value = text
        self.editing = editing
        disableAutocorrection = environment.disableAutocorrection
        applyAutocorrection()
        view.isEnabled = _cocoaBool(environment.isEnabled)
        let actions = environment[SubmitHandlerKey.self].filter { $0.triggers.contains(.text) }
        submitted = { actions.forEach { $0.action() }; commit() }
        if view.placeholderString != prompt { view.placeholderString = prompt }
        if view.currentEditor == nil && view.stringValue != text.wrappedValue { view.stringValue = text.wrappedValue }
        let desiredFont = environment.font ?? .body
        if font != desiredFont { font = desiredFont; view.font = desiredFont.platformFont() }
        let desiredPlain = environment[PlainFieldKey.self]
        if plain != desiredPlain {
            plain = desiredPlain
            view.isBezeled = _cocoaBool(!desiredPlain)
            view.isBordered = _cocoaBool(false)
            view.drawsBackground = _cocoaBool(!desiredPlain)
        }
    }

    private func applyAutocorrection() {
        guard let editor = view.currentEditor as? NSTextView else { return }
        let enabled = disableAutocorrection.map { !$0 } ??
            (_cocoaBoolValue(NSUserDefaults.standard().bool(forKey: "NSAutomaticSpellingCorrectionEnabled")))
        editor.isAutomaticSpellingCorrectionEnabled = _cocoaBool(enabled)
    }

    @objc package func controlTextDidBeginEditing(_ notification: NSNotification) {
        applyAutocorrection()
        editing?(true)
    }
    @objc package func controlTextDidChange(_ notification: NSNotification) { synchronize() }
    @objc package func controlTextDidEndEditing(_ notification: NSNotification) { synchronize(); editing?(false) }
    @objc private func commitText(_ sender: NSTextField) { synchronize(); submitted?() }

    private func synchronize() {
        if let value, let text = view.stringValue, value.wrappedValue != text { value.wrappedValue = text }
    }

    package func invalidate() {
        guard valid else { return }
        valid = false
        view.delegate = nil; view.target = nil; view.removeFromSuperview()
        subgraph.invalidate()
    }
}
