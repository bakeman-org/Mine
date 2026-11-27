// SPDX-License-Identifier: MIT
public import CoreGraphics
public import Foundation
public import AppKit
package import OpenAttributeGraphShims

public struct ScrollView<Content: View>: PrimitiveView {
    var content: Content
    var axes: Axis.Set
    var showsIndicators: Bool

    public init(_ axes: Axis.Set = .vertical, showsIndicators: Bool = true, @ViewBuilder content: () -> Content) {
        self.axes = axes
        self.showsIndicators = showsIndicators
        self.content = content()
    }

    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let value = view.value.value
        let viewport = inputs.context.scrollView(path: inputs.path)
        viewport.tracksViewport = false
        let previous = inputs.context.scrollViewport
        inputs.context.scrollViewport = value.axes.contains(.vertical) ? viewport : nil
        defer { inputs.context.scrollViewport = previous }
        let nodes = Content._makeViewList(view: view[\.content], inputs: .init(base:
            .init(context: inputs.context, path: inputs.path + "/scroll-content"))).nodes
        return .init(viewport.node(nodes: nodes, axes: value.axes,
            showsIndicators: value.showsIndicators, spacing: 0, direction: inputs.context.environment.layoutDirection))
    }
}

public protocol ListStyle {}
@frozen public struct PlainListStyle: ListStyle { public init() {} }
@frozen public struct DefaultListStyle: ListStyle { public init() {} }
extension ListStyle where Self == PlainListStyle {
    public static var plain: Self { PlainListStyle() }
}
extension ListStyle where Self == DefaultListStyle {
    public static var automatic: Self { DefaultListStyle() }
}
private enum PlainListKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    fileprivate var usesPlainList: Bool {
        get { self[PlainListKey.self] }
        set { self[PlainListKey.self] = newValue }
    }
}
extension View {
    nonisolated public func listStyle<Style: ListStyle>(_ style: Style) -> some View {
        environment(\.usesPlainList, style is PlainListStyle)
    }
}

public struct List<SelectionValue: Hashable, Content: View>: PrimitiveView {
    var content: Content

    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let nodes = Content._makeViewList(view: view[\.content], inputs: .init(base:
            .init(context: inputs.context, path: inputs.path + "/list-rows"))).nodes
        let horizontalInset: CGFloat = inputs.context.environment.usesPlainList ? 0 : 8
        let rows = nodes.enumerated().map { index, row in
            var inset = LayoutNode(.padding(EdgeInsets(top: 5, leading: horizontalInset, bottom: 5, trailing: horizontalInset)), children: [row])
            if let background = row.viewTraits[ObjectIdentifier(ListRowBackgroundTraitKey.self)] as? AnyView {
                let path = inputs.path + "/row-background" + String(index)
                let decoration = AnyView._makeView(view: inputs.context.source(background, path: path),
                                                   inputs: .init(context: inputs.context, path: path)).node
                inset = LayoutNode(.secondaryLayer(.center, true), children: [decoration, inset])
            }
            inset.collectionIdentity = row.collectionIdentity
            let next = index + 1 < nodes.count ? nodes[index+1].sectionStart : nil
            let top = index == 0 && row.sectionStart == .visible
            let bottom = (row.sectionEnd == .visible || next == .visible) ||
                (index < nodes.count-1 && row.sectionEnd != .hidden && next != .hidden)
            if top { inset = LayoutNode(.stack(.leading,0),children:[LayoutNode(.divider),inset]) }
            guard bottom else { return inset }
            let divider = LayoutNode(.divider)
            return LayoutNode(.custom { _, proposal, direction in
                let size = inset.measure(width: proposal.width, height: nil, direction: direction)
                inset.frame.origin = .zero
                let leading = max(0, min(size.width, inset.dimensions[.listRowSeparatorLeading]))
                let trailing = max(leading, min(size.width, inset.dimensions[.listRowSeparatorTrailing]))
                _ = divider.measure(width: trailing - leading, height: 1, direction: direction)
                divider.frame.origin = CGPoint(x: direction == .rightToLeft ? size.width - trailing : leading, y: size.height)
                return CGSize(width: size.width, height: size.height + 1)
            }, children: [inset, divider])
        }
        return .init(inputs.context.scrollView(path: inputs.path).node(nodes: rows, axes: .vertical,
            showsIndicators: true, spacing: 0, direction: inputs.context.environment.layoutDirection))
    }
}

extension List where SelectionValue == Never {
    public init(@ViewBuilder content: () -> Content) { self.content = content() }
}

public struct Section<Parent, Content, Footer> {
    var header: Parent
    var content: Content
    var footer: Footer
    var isExpanded: Binding<Bool>?
}

extension Section: View, PrimitiveView where Parent: View, Content: View, Footer: View {
    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        .init(LayoutNode(.stack(.leading, 5), children: _makeViewList(view: view, inputs: .init(base: inputs)).nodes))
    }

    nonisolated public static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs {
        func region<Region: View>(_ value: _GraphValue<Region>, _ name: String) -> [LayoutNode] {
            Region._makeViewList(view: value, inputs: .init(base:
                .init(context: inputs.base.context, path: inputs.base.path + name))).nodes
        }
        let header = region(view[\.header], "/header")
        for row in header { row.accessibility.added.insert(.isHeader) }
        let content = view.value.value.isExpanded?.wrappedValue == false ? [] : region(view[\.content], "/rows")
        let footer = region(view[\.footer], "/footer")
        if let placement = inputs.base.context.pinnedSection {
            return .init(nodes: [placement.section(header: header, content: content, footer: footer)])
        }
        let rows = header + content + footer
        let separators = inputs.base.context.environment.sectionSeparators
        rows.first?.sectionStart = separators.top
        rows.last?.sectionEnd = separators.bottom
        return .init(nodes: rows)
    }
}

extension Section where Parent: View, Content: View, Footer: View {
    public init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Parent, @ViewBuilder footer: () -> Footer) {
        self.init(header: header(), content: content(), footer: footer(), isExpanded: nil)
    }
}
extension Section where Parent == EmptyView, Content: View, Footer == EmptyView {
    public init(@ViewBuilder content: () -> Content) {
        self.init(header: EmptyView(), content: content(), footer: EmptyView(), isExpanded: nil)
    }
}
extension Section where Parent == Text, Content: View, Footer == EmptyView {
    public init<S: StringProtocol>(_ title: S, @ViewBuilder content: () -> Content) {
        self.init(header: Text(verbatim: String(title)), content: content(), footer: EmptyView(), isExpanded: nil)
    }
    public init(_ titleKey: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        self.init(header: Text(titleKey), content: content(), footer: EmptyView(), isExpanded: nil)
    }
}

private struct ScrollBody: PrimitiveView {
    let nodes: [LayoutNode]
    let spacing: Double

    nonisolated static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let value = view.value.value
        return .init(LayoutNode(.stack(.leading, value.spacing), children: value.nodes))
    }
}

private final class HostingScrollSurface: NSScrollView {
    private var restoreTimer: NSTimer?
    override func scrollWheel(_ event: NSEvent!) {
        guard let clip = contentView as? HostingElasticClip else { super.scrollWheel(event); return }
        restoreTimer?.invalidate()
        clip.elastic = true
        super.scrollWheel(event)
        restoreTimer = NSTimer.scheduledTimer(withTimeInterval: 0.09, repeats: _cocoaBool(false)) { [weak self, weak clip] _ in
            guard let self, let clip else { return }
            clip.elastic = false
            clip.scroll(to: clip.bounds.origin)
            self.restoreTimer = nil
        }
    }
    var viewportChanged: (() -> Void)?
    private var lastVisible = CGRect.zero

    override func reflectScrolledClipView(_ clip: NSClipView!) {
        super.reflectScrolledClipView(clip)
        let visible = documentVisibleRect
        if visible != lastVisible {
            lastVisible = visible
            viewportChanged?()
        }
    }
}

package final class MountedScrollView: MountedRecord {
    package let subgraph: Subgraph
    private let scroll = HostingScrollSurface(frame: .zero)!
    private let document = MineViewHost(rootView: ScrollBody(nodes: [], spacing: 0))
    private var valid = true
    private var rows: [LayoutNode] = []
    var tracksViewport = false
    var scrollSettings = ScrollSettings()
    var hasFlashed = false
    var visible: CGRect { scroll.documentVisibleRect }

    init(context: HostingContext) {
        subgraph = Subgraph(graph: context.graph)
        scroll.contentView = HostingElasticClip(frame: .zero)
        scroll.drawsBackground = _cocoaBool(false)
        scroll.autohidesScrollers = _cocoaBool(true)
        scroll.documentView = document.nsView
        scroll.viewportChanged = { [weak self, weak context] in
            if self?.tracksViewport == true { context?.notify?() }
        }
    }

    func node(nodes: [LayoutNode], axes: Axis.Set, showsIndicators: Bool, spacing: Double,
              direction: LayoutDirection) -> LayoutNode {
        rows = nodes
        let settings = scrollSettings
        if let clip = scroll.contentView as? HostingElasticClip { clip.settings = settings; clip.axes = axes }
        scroll.hasVerticalScroller = _cocoaBool(axes.contains(.vertical) && settings.verticalIndicator.shows(showsIndicators))
        scroll.hasHorizontalScroller = _cocoaBool(axes.contains(.horizontal) && settings.horizontalIndicator.shows(showsIndicators))
        document.rootView = ScrollBody(nodes: nodes, spacing: spacing)
        document.environment.layoutDirection = direction
        let scrollNode = LayoutNode(.platform(scroll, { [weak self, document, scroll] proposal in
            let natural = document.layout(width: axes.contains(.horizontal) ? nil : proposal.width,
                                          height: axes.contains(.vertical) ? nil : proposal.height)
            let viewport = proposal.replacingUnspecifiedDimensions(by: natural)
            let extent = CGSize(width: max(natural.width, viewport.width), height: max(natural.height, viewport.height))
            let oldOrigin = scroll.contentView?.bounds.origin ?? .zero
            let frame = CGRect(origin: .zero, size: extent)
            if document.nsView.frame != frame { document.nsView.frame = frame }
            if let clip = scroll.contentView {
                clip.scroll(to: oldOrigin)
                scroll.reflectScrolledClipView(clip)
            }
            if let self, settings.flashOnAppear, !self.hasFlashed {
                self.hasFlashed = true
                scroll.flashScrollers()
            }
            return viewport
        }))
        scrollNode.hostedSubhost = HostedSubhost(
            frames: { [weak scroll, document] origin in
                guard let scroll else { return [] }
                let offset = CGPoint(x: origin.x - scroll.contentView.bounds.origin.x,
                                     y: origin.y - scroll.contentView.bounds.origin.y)
                return document.frameSnapshot().map { frame in
                    var copy = frame
                    copy.rect = copy.rect.offsetBy(dx: offset.x, dy: offset.y)
                    return copy
                }
            },
            mouse: { [weak scroll, document] point, phase in
                guard let scroll else { return }
                let local = CGPoint(x: point.x - scroll.frame.minX + scroll.contentView.bounds.origin.x,
                                    y: point.y - scroll.frame.minY + scroll.contentView.bounds.origin.y)
                document.sendMouse(x: local.x, y: local.y, phase: phase)
            })
        return scrollNode
    }

    func scroll(to id: AnyHashable, anchor: UnitPoint?) -> Bool {
        guard valid, let clip = scroll.contentView else { return false }
        for row in rows {
            guard let rect = row.targetFrame(id) else { continue }
            if let anchor {
                let size = visible.size
                clip.scroll(to: CGPoint(x: rect.minX + anchor.x * (rect.width - size.width),
                                        y: rect.minY + anchor.y * (rect.height - size.height)))
            } else {
                _ = document.nsView.scrollRectToVisible(rect)
            }
            return true
        }
        return false
    }

    package func invalidate() {
        guard valid else { return }
        valid = false
        scroll.viewportChanged = nil
        scroll.documentView = nil
        scroll.removeFromSuperview()
        subgraph.invalidate()
    }
}

extension HostingContext {
    func scrollView(path: String) -> MountedScrollView {
        let key = path + "/scroll-view"
        active.insert(key)
        if let existing = records[key] as? MountedScrollView {
            existing.scrollSettings = environment.scrollSettings
            scrollReader?.add(existing)
            return existing
        }
        let created = MountedScrollView(context: self)
        records[key] = created
        created.scrollSettings = environment.scrollSettings
        scrollReader?.add(created)
        return created
    }
}

public struct ListRowBackgroundTraitKey: _ViewTraitKey {
    public static var defaultValue: AnyView? { nil }
}
extension View {
    nonisolated public func listRowBackground<V: View>(_ view: V?) -> some View {
        _trait(ListRowBackgroundTraitKey.self, view.map { AnyView($0) })
    }
}
