import AppKit
import StreamCore
import SwiftUI

/// Shows how the player script tries to bring a stuck live stream back.
@MainActor
final class TroubleModel: ObservableObject {
    @Published private(set) var trouble = PlayerSession.Trouble.noData
    @Published private(set) var secondsLeft = 0
    @Published private(set) var canTryNow = false
    let title: String
    var onTryNow: (() -> Void)?
    var onGiveUp: (() -> Void)?

    private var retryAt = Date()
    private var manualFrom = Date()
    private var timer: Timer?

    init(title: String) { self.title = title }

    func update(_ trouble: PlayerSession.Trouble) {
        self.trouble = trouble
        canTryNow = false
        timer?.invalidate()
        timer = nil
        guard case .retry(_, _, let seconds) = trouble else { return }
        retryAt = Date().addingTimeInterval(seconds)
        // The script insists on the same pause of 5 seconds.
        manualFrom = Date().addingTimeInterval(5)
        tick()
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func tryNow() {
        canTryNow = false
        manualFrom = .distantFuture
        onTryNow?()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        let now = Date()
        let left = max(0, Int(retryAt.timeIntervalSince(now).rounded(.up)))
        if secondsLeft != left { secondsLeft = left }
        let can = now >= manualFrom && left > 0
        if canTryNow != can { canTryNow = can }
    }
}

struct TroubleView: View {
    @ObservedObject var model: TroubleModel
    let close: () -> Void

    var body: some View {
        ProgressCard(title: model.title, isBusy: true, status: status, detail: detail) {
            TryNowButton(isEnabled: model.canTryNow, action: model.tryNow)
            Spacer()
            Button(tr("Hide", "Скрыть"), action: close).keyboardShortcut(.cancelAction)
                .help(tr("The app keeps trying in the background", "Приложение продолжит попытки в фоне"))
            Button(tr("Stop Trying", "Прекратить")) {
                model.onGiveUp?()
                close()
            }
            .help(tr("Don’t reconnect any more", "Больше не переподключаться"))
        }
    }

    private var status: String {
        switch model.trouble {
        case .noData: return tr("The stream sends no data. Waiting for the connection…", "Данные не приходят. Жду, пока связь вернётся…")
        case .connecting: return tr("Connecting to the stream…", "Пробую подключиться к стриму…")
        case .retry(let attempt, _, _):
            return attempt == 1 ? tr("The connection was lost.", "Соединение потеряно.") : tr("Couldn’t connect.", "Не удалось подключиться.")
        }
    }

    private var detail: String {
        switch model.trouble {
        case .noData: return tr("If this doesn’t help, the app will reconnect by itself.", "Если не поможет, приложение переподключится само.")
        case .connecting(let attempt, let total): return tr("Attempt \(attempt) of \(total).", "Попытка \(attempt) из \(total).")
        case .retry(let attempt, let total, _):
            return tr("Next try in \(model.secondsLeft) s. Attempt \(attempt) of \(total).",
                      "Повтор через \(model.secondsLeft) с. Попытка \(attempt) из \(total).")
        }
    }
}

@MainActor
final class TroubleWindowController: NSWindowController, NSWindowDelegate {
    let model: TroubleModel
    var onClosed: (() -> Void)?

    init(title: String) {
        model = TroubleModel(title: title)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 220),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = appName
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        super.init(window: window)
        window.delegate = self
        let hosting = NSHostingController(rootView: TroubleView(model: model, close: { [weak window] in window?.close() }))
        hosting.sizingOptions = [.preferredContentSize]
        window.contentViewController = hosting
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Comes and goes by itself, so it takes no focus from the app in use.
    func present() {
        window?.layoutIfNeeded()
        window?.center()
        window?.orderFrontRegardless()
    }

    func windowWillClose(_ notification: Notification) {
        model.stop()
        onClosed?()
        onClosed = nil
    }
}
