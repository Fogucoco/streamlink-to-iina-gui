import AppKit
import StreamCore
import SwiftUI

@MainActor
final class StreamWindowController: NSWindowController, NSWindowDelegate {
    let model: StreamModel
    var onClosed: ((StreamWindowController) -> Void)?
    /// Shows an error that must outlive the window.
    var showDialog: ((Failure) -> Void)?

    init(typed: Bool, favorites: FavoritesModel) {
        model = StreamModel(typed: typed, favorites: favorites)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = appName
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        super.init(window: window)
        window.delegate = self
        let hosting = NSHostingController(rootView: StreamView(model: model, close: { [weak window] in window?.close() }))
        hosting.sizingOptions = [.preferredContentSize]
        window.contentViewController = hosting

        model.onChoice = { [weak self] choice, completion in
            guard let window = self?.window else { return }
            Sheet.present(on: window, { ChoiceView(choice: choice, answer: $0) }, completion: completion)
        }
        model.onStarted = { [weak window] in window?.close() }
        model.onFailure = { [weak self] failure in
            guard let self, let window = self.window else { return }
            if self.model.isTyped {
                Sheet.present(on: window, { done in ErrorView(failure: failure, close: { done(()) }) }, completion: { (_: Void) in })
            } else {
                self.showDialog?(failure)
                window.close()
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func present(offset: Int) {
        guard let window else { return }
        model.refreshChatTip()
        if model.phase == .input { model.favorites.show() }
        window.layoutIfNeeded()
        window.center()
        if offset > 0 {
            window.setFrameOrigin(NSPoint(x: window.frame.minX + CGFloat(offset * 24), y: window.frame.minY - CGFloat(offset * 24)))
        }
        bringToFront()
    }

    func bringToFront() {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        model.cancel()
        onClosed?(self)
    }
}
