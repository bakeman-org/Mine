// SPDX-License-Identifier: MIT
public import AppKit
public import CoreGraphics
public import Foundation

@MainActor @preconcurrency
open class NSHostingView<Content: View>: NSView {
    private let hosted: MineViewHost<Content>

    open var rootView: Content {
        get { hosted.rootView }
        set {
            hosted.rootView = newValue
            invalidateIntrinsicContentSize()
        }
    }

    public required init(rootView: Content) {
        hosted = MineViewHost(rootView: rootView)
        super.init(frame: .zero)
        installRoot()
    }

    public required init?(coder: NSCoder, rootView: Content) {
        hosted = MineViewHost(rootView: rootView)
        super.init(coder: coder)
        installRoot()
    }

    public required override init?(coder: NSCoder) { return nil }

    private func installRoot() {
        var environment = EnvironmentValues()
        configureMinePlatformEnvironment(&environment)
        hosted.environment = environment
        let root = hosted.nsView
        root.frame = bounds
        root.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable
        addSubview(root)
    }

    open override var intrinsicContentSize: CGSize { hosted.layout() }
    open override var fittingSize: CGSize { hosted.layout() }
}

@MainActor @preconcurrency
open class NSHostingController<Content: View>: NSViewController {
    private var content: Content

    open var rootView: Content {
        get { content }
        set {
            content = newValue
            if _cocoaBoolValue(isViewLoaded) { (view as? NSHostingView<Content>)?.rootView = newValue }
        }
    }

    public required init(rootView: Content) {
        content = rootView
        super.init(nibName: nil, bundle: nil)
    }

    public required init?(coder: NSCoder, rootView: Content) {
        content = rootView
        super.init(coder: coder)
        view = NSHostingView(rootView: rootView)
    }

    public required override init?(coder: NSCoder) { return nil }

    open override func loadView() {
        view = NSHostingView(rootView: content)
    }
}
