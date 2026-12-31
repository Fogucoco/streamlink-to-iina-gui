import AppKit
import StreamCore
import SwiftUI

/// Waits for a stream that has gone offline and tells when it is back.
@MainActor
final class WaitModel: ObservableObject {
    enum Phase: Equatable {
        case checking
        case paused(WaitPlan.Outcome)
        case gaveUp
        case broken(Failure)
    }

    @Published private(set) var phase = Phase.checking
    @Published private(set) var secondsLeft = 0
    @Published private(set) var canTryNow = false
    let title: String
    var onBack: (() -> Void)?

    private let link: StreamLink
    private var plan = WaitPlan(start: Date())
    private var process: ChildProcess?
    private var timer: Timer?
    private var attempt = 0

    init(link: StreamLink, title: String) {
        self.link = link
        self.title = title
    }

    var endTime: String { plan.end.formatted(date: .omitted, time: .shortened) }

    func start() {
        stop()
        plan = WaitPlan(start: Date())
        check()
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        attempt += 1
        timer?.invalidate()
        timer = nil
        process?.kill()
        process = nil
    }

    func tryNow() {
        guard case .paused = phase, plan.pressTryNow(at: Date()) else { return }
        check()
    }

    private func tick() {
        guard case .paused = phase else { return }
        let now = Date()
        if now >= plan.nextCheck { return check() }
        let left = Int(plan.nextCheck.timeIntervalSince(now).rounded(.up))
        if secondsLeft != left { secondsLeft = left }
        if canTryNow != (now >= plan.manualFrom) { canTryNow.toggle() }
    }

    private func check() {
        attempt += 1
        let current = attempt
        phase = .checking
        canTryNow = false
        guard let streamlink = ToolFinder().streamlink() else { return finish(.broken(.streamlinkMissing)) }
        do {
            process = try StreamInfo.lookup(link, streamlink: streamlink) { [weak self] result in
                MainActor.assumeIsolated {
                    guard let self, self.attempt == current else { return }
                    self.process = nil
                    self.handle(result)
                }
            }
        } catch { finish(.broken(.unexpected(error.localizedDescription))) }
    }

    private func handle(_ result: Result<StreamInfo, Failure>) {
        guard case .failure(let failure) = result else {
            LogStore.shared.write("waiting: \(link.playbackURL) is back")
            stop()
            onBack?()
            return
        }
        LogStore.shared.write("waiting: \(failure)")
        guard let outcome = WaitPlan.Outcome(failure) else { return finish(.broken(failure)) }
        guard plan.checkFinished(outcome, at: Date()) else { return finish(.gaveUp) }
        phase = .paused(outcome)
        tick()
    }

    private func finish(_ phase: Phase) {
        stop()
        self.phase = phase
    }

    /// Fixed states for the pictures of `--render-ui`.
    func preview(_ phase: Phase, secondsLeft: Int = 0, canTryNow: Bool = false) {
        self.phase = phase
        self.secondsLeft = secondsLeft
        self.canTryNow = canTryNow
    }
}

struct WaitView: View {
    @ObservedObject var model: WaitModel
    let close: () -> Void

    var body: some View {
        ProgressCard(title: model.title, isBusy: isWaiting, status: status, detail: detail) {
            if isWaiting {
                TryNowButton(isEnabled: model.canTryNow, action: model.tryNow)
            } else if model.phase == .gaveUp {
                Button(tr("Wait Again", "Ждать ещё"), action: model.start)
            }
            Spacer()
            Button(isWaiting ? tr("Stop Waiting", "Не ждать") : tr("Close", "Закрыть"), action: close)
                .keyboardShortcut(.cancelAction)
        }
    }

    private var isWaiting: Bool {
        switch model.phase {
        case .checking, .paused: return true
        case .gaveUp, .broken: return false
        }
    }

    private var status: String {
        switch model.phase {
        case .checking: return tr("Checking whether the stream is back…", "Проверяю, вернулся ли стрим…")
        case .paused(.offline): return tr("The channel is still offline.", "Канал пока не в эфире.")
        case .paused(.connectionFailed): return tr("Couldn’t connect to the site.", "Не удалось подключиться к сайту.")
        case .paused(.rateLimited): return tr("The site asks for fewer requests. Taking a longer pause.",
                                              "Сайт просит не спешить с запросами. Делаю паузу подольше.")
        case .gaveUp: return tr("The stream did not come back.", "Стрим так и не вернулся.")
        case .broken(let failure): return failure.title
        }
    }

    private var detail: String {
        switch model.phase {
        case .checking: return tr("Waiting until \(model.endTime).", "Жду до \(model.endTime).")
        case .paused: return tr("Next try in \(model.secondsLeft) s. Waiting until \(model.endTime).",
                                "Повтор через \(model.secondsLeft) с. Жду до \(model.endTime).")
        case .gaveUp: return tr("You can wait for another 15 minutes.", "Можно подождать ещё 15 минут.")
        case .broken(let failure): return failure.message
        }
    }
}

/// The look shared by the windows that wait for a stream.
struct ProgressCard<Buttons: View>: View {
    let title: String
    let isBusy: Bool
    let status: String
    let detail: String
    @ViewBuilder let buttons: Buttons

    var body: some View {
        VStack(spacing: 14) {
            Text(title).font(.headline).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
            VStack(spacing: 10) {
                if isBusy { ProgressView() }
                Text(status)
                Text(detail).foregroundStyle(.secondary).monospacedDigit()
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: 110)
            HStack { buttons }
        }
        .padding(20)
        .frame(width: 400)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct TryNowButton: View {
    let isEnabled: Bool
    let action: () -> Void

    var body: some View {
        Button(tr("Try Now", "Повторить сейчас"), action: action)
            .disabled(!isEnabled)
            .help(tr("Becomes available after a short pause, so that the site doesn’t block you for too many requests",
                     "Становится доступна после небольшой паузы, чтобы сайт не ограничил вас за частые запросы"))
    }
}

@MainActor
final class WaitWindowController: NSWindowController, NSWindowDelegate {
    let model: WaitModel
    /// Called once, when the window closes for any reason.
    var onClosed: (() -> Void)?

    init(link: StreamLink, title: String) {
        model = WaitModel(link: link, title: title)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 220),
                              styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.title = appName
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        super.init(window: window)
        window.delegate = self
        let hosting = NSHostingController(rootView: WaitView(model: model, close: { [weak window] in window?.close() }))
        hosting.sizingOptions = [.preferredContentSize]
        window.contentViewController = hosting
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func present() {
        window?.layoutIfNeeded()
        window?.center()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        model.start()
    }

    func windowWillClose(_ notification: Notification) {
        model.stop()
        onClosed?()
        onClosed = nil
    }
}
