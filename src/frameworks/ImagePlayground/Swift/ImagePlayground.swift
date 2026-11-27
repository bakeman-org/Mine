// SPDX-License-Identifier: MIT
import AppKit
import Foundation
import _Concurrency

@MainActor
@objc
public class ImagePlaygroundViewController: NSViewController {
    @MainActor
    @objc
    public protocol Delegate: NSObjectProtocol {
        @objc(imagePlaygroundViewController:didCreateImageAt:)
        func imagePlaygroundViewController(_ controller: ImagePlaygroundViewController,
                                           didCreateImageAt imageURL: URL)
        @objc optional func imagePlaygroundViewControllerDidCancel(_ controller: ImagePlaygroundViewController)
    }

    @objc public weak var delegate: (any Delegate)?

    // This build has no configured on-device generation backend.
    @objc(available)
    public nonisolated dynamic class var isAvailable: Bool { false }

    public convenience override init() {
        self.init(nibName: nil, bundle: nil)
    }

    public override func loadView() {
        guard let container = NSView(frame: NSMakeRect(0, 0, 440, 118)),
              let message = NSTextField(frame: NSMakeRect(20, 61, 400, 29)) else { return }
        message.stringValue = "Image generation is unavailable on this system."
        message.isEditable = false
        message.isSelectable = true
        message.isBezeled = false
        message.drawsBackground = false
        container.addSubview(message)

        if let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancelPresentation(_:))) {
            cancel.frame = NSMakeRect(330, 15, 90, 30)
            container.addSubview(cancel)
        }
        view = container
    }

    @objc private func cancelPresentation(_ sender: Any?) {
        delegate?.imagePlaygroundViewControllerDidCancel?(self)
    }
}
