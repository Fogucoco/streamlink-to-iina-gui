import AppKit
import StreamCore
import SwiftUI

@MainActor
final class StreamWindowController: NSWindowController, NSWindowDelegate {
    let model: StreamModel
    var onClosed: ((StreamWindowController) -> Void)?
    /// Shows an error that must outlive the window.
    var showDialog: ((Failure) -> Void)?

    init(typed: Bool) {
        model = StreamModel(typed: typed)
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

        model.onStarted = { [weak window] in window?.close() }
        model.onFailure = { [weak self] failure in
            guard let self, let window = self.window else { return }
            if self.model.isTyped {
                Dialog.makeAlert(failure).beginSheetModal(for: window) { Dialog.handle($0, failure) }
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

/// An error dialog without a window to belong to. It is not modal, because a modal one would stop
/// other windows and requests from the Services menu.
@MainActor
final class Dialog: NSObject, NSWindowDelegate {
    private let failure: Failure
    private let alert: NSAlert
    private let onClosed: (Dialog, _ choseWaiting: Bool) -> Void

    /// `offersWaiting` adds a button for a stream that may come back.
    init(_ failure: Failure, context: String?, offersWaiting: Bool, onClosed: @escaping (Dialog, Bool) -> Void) {
        self.failure = failure
        self.onClosed = onClosed
        alert = Self.makeAlert(failure, context: context)
        if offersWaiting { alert.addButton(withTitle: tr("Wait for the Stream", "Подождать стрим")) }
        super.init()
    }

    func show() {
        for (index, button) in alert.buttons.enumerated() {
            button.tag = NSApplication.ModalResponse.alertFirstButtonReturn.rawValue + index
            button.target = self
            button.action = #selector(pressed(_:))
        }
        alert.layout()
        let window = alert.window
        window.level = .modalPanel
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func pressed(_ sender: NSButton) {
        let response = NSApplication.ModalResponse(rawValue: sender.tag)
        alert.window.orderOut(nil)
        Self.handle(response, failure)
        onClosed(self, response == .alertSecondButtonReturn)
    }

    func dismiss() { alert.window.orderOut(nil) }

    static func makeAlert(_ failure: Failure, context: String? = nil) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = failure.title
        alert.informativeText = [context, failure.message].compactMap { $0 }.joined(separator: "\n\n")
        alert.addButton(withTitle: "OK")
        if case .browserAccessDenied = failure {
            alert.addButton(withTitle: tr("Open Settings", "Открыть настройки"))
        }
        return alert
    }

    static func handle(_ response: NSApplication.ModalResponse, _ failure: Failure) {
        guard case .browserAccessDenied = failure, response == .alertSecondButtonReturn,
              let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") else { return }
        NSWorkspace.shared.open(url)
    }
}
