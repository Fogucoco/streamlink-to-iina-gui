import AppKit
import StreamCore
import SwiftUI

/// Shows how the player script tries to bring a stuck live stream back.
@MainActor
final class TroubleModel: ObservableObject {
    @Published private(set) var trouble = PlayerSession.Trouble.noData
    @Published private(set) var secondsLeft = 0
    @Published private(set) var canTryNow = false
    let caption: Caption
    var onTryNow: (() -> Void)?
    var onGiveUp: (() -> Void)?

    private var retryAt = Date()
    private var manualFrom = Date()
    private var timer: Timer?

    init(caption: Caption) { self.caption = caption }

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
        WindowBody {
            CaptionView(caption: model.caption)
            Card {
                StepRow(state: isBusy ? .busy : .warning, text: status, detail: detail)
                CardBar(parts: (1...attempts.total).map { $0 <= attempts.used ? 1 : 0 })
            }
            HStack {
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
    }

    private var isBusy: Bool {
        if case .retry = model.trouble { return false }
        return true
    }

    /// The bar is there from the start, so that the window keeps its size.
    private var attempts: (used: Int, total: Int) {
        switch model.trouble {
        case .noData: return (0, 8)
        case .connecting(let attempt, let total): return (attempt, max(1, total))
        case .retry(let attempt, let total, _): return (attempt - 1, max(1, total))
        }
    }

    private var status: String {
        switch model.trouble {
        case .noData: return tr("No data is coming in", "Данные не приходят")
        case .connecting: return tr("Connecting to the stream", "Подключаюсь к стриму")
        case .retry(let attempt, _, _):
            return attempt == 1 ? tr("The connection was lost", "Соединение потеряно") : tr("Couldn’t connect", "Не удалось подключиться")
        }
    }

    private var detail: String {
        switch model.trouble {
        case .noData: return tr("If it doesn’t come back, the app reconnects by itself", "Если не поможет, приложение переподключится само")
        case .connecting(let attempt, let total): return tr("Attempt \(attempt) of \(total)", "Попытка \(attempt) из \(total)")
        case .retry(let attempt, let total, _):
            return tr("Attempt \(attempt) of \(total) in \(model.secondsLeft) s", "Попытка \(attempt) из \(total) через \(model.secondsLeft) с")
        }
    }
}

@MainActor
final class TroubleWindowController: NSWindowController, NSWindowDelegate {
    let model: TroubleModel
    var onClosed: (() -> Void)?

    init(caption: Caption) {
        model = TroubleModel(caption: caption)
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
