// SPDX-License-Identifier: MIT
public import AppKit
public import CoreGraphics
public import Foundation

private final class MountedPopover: NSObject, NSPopoverDelegate, MountedLocation {
    private let popup = NSPopover()!
    private var controller: NSHostingController<AnyView>?
    private var onDismiss: (() -> Void)?
    private var revision = 0, applied = -1
    private var arrow: NSRectEdge?
    var updateCount: Int { revision += 1; return revision }

    @MainActor func place(host: NSView, source: CGRect, edge: NSRectEdge, binding: Binding<Bool>,
                          revision: Int, detachable: Bool, content: () -> AnyView) {
        guard binding.wrappedValue else {
            if _cocoaBoolValue(popup.isShown) { popup.close() }
            return
        }
        guard host.window != nil else { return }
        if controller == nil || applied != revision {
            let root = AnyView(content().environment(\.isPresented,true)
                .environment(\.dismiss,DismissAction { binding.wrappedValue = false }))
            if let controller { controller.rootView = root }
            else { controller = NSHostingController(rootView: root) }
            popup.contentViewController = controller
            let size = controller!.view.fittingSize
            let resolved = CGSize(width: max(size.width,1), height: max(size.height,1))
            if popup.contentSize != resolved { popup.contentSize = resolved }
            applied = revision
        }
        onDismiss = { if binding.wrappedValue { binding.wrappedValue = false } }
        if !_cocoaBoolValue(popup.isShown) {
            popup.behavior = NSPopoverBehaviorTransient
            popup.delegate = self
            popup.show(relativeTo: source, of: host, preferredEdge: edge)
        } else if arrow != edge {
            popup.show(relativeTo: source, of: host, preferredEdge: edge)
        } else if popup.positioningRect != source { popup.positioningRect = source }
        arrow = edge
    }
    func popoverDidClose(_ notification: NSNotification!) {
        onDismiss?()
        controller = nil
        applied = -1
    }
    func detach() {
        onDismiss = nil
        popup.delegate = nil
        if _cocoaBoolValue(popup.isShown) { popup.close() }
        controller = nil
    }
}
private struct PopoverView<Base: View, Content: View>: PrimitiveView {
    let base: Base
    let binding: Binding<Bool>
    let anchor: PopoverAttachmentAnchor
    let arrows: Edge.Set?
    let detachable: Bool
    let build: () -> Content
    nonisolated static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let result = Base._makeView(view: view[\.base], inputs: .init(context: inputs.context,
                                                                    path: inputs.path + "/popover-body"))
        let key = inputs.path + "#popover"
        let context = inputs.context
        context.active.insert(inputs.path)
        let mount: MountedPopover
        if let existing = context.locations[key] as? MountedPopover { mount = existing }
        else { mount = MountedPopover(); context.locations[key] = mount }
        let value = view.value.value, direction = context.environment.layoutDirection
        let revision = mount.updateCount
        let previous = result.node.placeInHost
        result.node.placeInHost = { host, frame in
            previous?(host,frame)
            let source: CGRect
            switch value.anchor {
            case .point(let point):
                source = CGRect(x: frame.minX + point.x*frame.width, y: frame.minY + point.y*frame.height,
                                width: 0, height: 0)
            case .rect(let rect): source = rect.resolve(in: frame)
            }
            // AppKit's preferred edge is the side of the anchor on which the panel appears.
            let arrows = value.arrows ?? .all
            let edge: NSRectEdge = arrows.contains(.top) ? .rectEdgeMinY :
                arrows.contains(.bottom) ? .rectEdgeMaxY :
                arrows.contains(.leading) ? (direction == .leftToRight ? .rectEdgeMaxX : .rectEdgeMinX) :
                                            (direction == .leftToRight ? .rectEdgeMinX : .rectEdgeMaxX)
            MainActor.assumeIsolated {
                mount.place(host: host, source: source, edge: edge, binding: value.binding,
                            revision: revision, detachable: value.detachable) { AnyView(value.build()) }
            }
        }
        return result
    }
}
extension View {
    nonisolated public func popoverCore<Content: View>(isPresented: Binding<Bool>, attachmentAnchor: PopoverAttachmentAnchor,
        arrowEdges: Edge.Set?, isDetachable: Bool, @ViewBuilder content: @escaping () -> Content) -> some View {
        PopoverView(base: self, binding: isPresented, anchor: attachmentAnchor, arrows: arrowEdges,
                    detachable: isDetachable, build: content)
    }
    nonisolated public func popover<Content: View>(isPresented: Binding<Bool>,
        attachmentAnchor: PopoverAttachmentAnchor = .rect(.bounds), arrowEdge: Edge = .top,
        @ViewBuilder content: @escaping () -> Content) -> some View {
        popoverCore(isPresented: isPresented, attachmentAnchor: attachmentAnchor, arrowEdges: Edge.Set(arrowEdge),
                    isDetachable: false, content: content)
    }
}
