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
            choice.makeAlert().beginSheetModal(for: window) { completion(choice.answer($0)) }
        }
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

/// A question about a name that was found on both sites, or that one of them said nothing about.
enum ChannelChoice {
    case favorite(String, [ChannelInfo])
    case favoriteBlindly(String, [ChannelInfo], silent: [ChannelInfo])
    case open(String, [ChannelInfo])
    case openBlindly(String, [ChannelInfo], silent: [ChannelInfo])

    private var channels: [ChannelInfo] {
        switch self {
        case .favorite(_, let infos), .favoriteBlindly(_, let infos, _), .open(_, let infos), .openBlindly(_, let infos, _):
            return infos
        }
    }

    /// A window shows one stream, so only favorites can be taken from both sites.
    private var allowsBoth: Bool {
        switch self {
        case .favorite, .favoriteBlindly: return channels.count > 1
        case .open, .openBlindly: return false
        }
    }

    /// One button per site, one for both, and "Cancel".
    private var answers: [(title: String, infos: [ChannelInfo])] {
        var answers = channels.map { ($0.channel.platform.name, [$0]) }
        if allowsBoth { answers.append((tr("Both", "Оба"), channels)) }
        return answers + [(tr("Cancel", "Отмена"), [])]
    }

    @MainActor func makeAlert() -> NSAlert {
        let alert = NSAlert()
        switch self {
        case .favorite(let name, _):
            alert.messageText = tr("“\(name)” is on Twitch and Kick", "«\(name)» есть и на Twitch, и на Kick")
            alert.informativeText = tr("They may be different people. Which channel should become a favorite?",
                                       "Это могут быть разные люди. Какой канал добавить в избранное?")
        case .favoriteBlindly(let name, _, let silent):
            let sites = silent.map(\.channel.platform.name).joined(separator: tr(" and ", " и "))
            alert.messageText = tr("No answer from \(sites)", "Нет ответа от \(sites)")
            alert.informativeText = tr("It is not clear where the channel “\(name)” is. Where should it be added from?",
                                       "Непонятно, где находится канал «\(name)». Откуда его добавить?")
        case .open(let name, let infos):
            alert.messageText = tr("“\(name)” is live on Twitch and Kick", "«\(name)» в эфире и на Twitch, и на Kick")
            let viewers = infos.compactMap { info -> String? in
                guard case .live(let live) = info.status else { return nil }
                return info.channel.platform.name + ": " + (live.viewersText.map { tr("\($0) viewers", "зрителей: \($0)") }
                    ?? tr("viewers hidden", "число зрителей скрыто"))
            }
            alert.informativeText = viewers.joined(separator: "\n")
        case .openBlindly(let name, _, let silent):
            let sites = silent.map(\.channel.platform.name).joined(separator: tr(" and ", " и "))
            alert.messageText = tr("No answer from \(sites)", "Нет ответа от \(sites)")
            alert.informativeText = tr("It is not clear where “\(name)” is live. Which site should be opened?",
                                       "Непонятно, где «\(name)» в эфире. Какую площадку открыть?")
        }
        for answer in answers { alert.addButton(withTitle: answer.title) }
        alert.buttons.last?.keyEquivalent = "\u{1b}"
        return alert
    }

    func answer(_ response: NSApplication.ModalResponse) -> [ChannelInfo] {
        let index = response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        return answers.indices.contains(index) ? answers[index].infos : []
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
        alert = Self.makeAlert(failure, context: context, offersWaiting: offersWaiting)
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

    static func makeAlert(_ failure: Failure, context: String? = nil, offersWaiting: Bool = false) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = failure.title
        alert.informativeText = [context, failure.message].compactMap { $0 }.joined(separator: "\n\n")
        alert.addButton(withTitle: "OK")
        if case .browserAccessDenied = failure {
            alert.addButton(withTitle: tr("Open Settings", "Открыть настройки"))
        }
        if offersWaiting { alert.addButton(withTitle: tr("Wait for the Stream", "Подождать стрим")) }
        return alert
    }

    static func handle(_ response: NSApplication.ModalResponse, _ failure: Failure) {
        guard case .browserAccessDenied = failure, response == .alertSecondButtonReturn,
              let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") else { return }
        NSWorkspace.shared.open(url)
    }
}
