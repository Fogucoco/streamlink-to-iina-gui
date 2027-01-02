import AppKit
import StreamCore
import SwiftUI

/// Says that a stream is over, waits for it if the user wants, and tells when it is back.
@MainActor
final class WaitModel: ObservableObject {
    enum Phase: Equatable {
        /// Nothing is asked yet: the stream is over, and the user decides.
        case ended(Failure)
        case checking
        case paused(WaitPlan.Outcome)
        case gaveUp
        case broken(Failure)
    }

    @Published private(set) var phase: Phase
    @Published private(set) var secondsLeft = 0
    @Published private(set) var canTryNow = false
    let caption: Caption
    var onBack: (() -> Void)?

    private let link: StreamLink
    private var plan = WaitPlan(start: Date())
    private var process: ChildProcess?
    private var timer: Timer?
    private var attempt = 0

    init(link: StreamLink, caption: Caption, failure: Failure) {
        self.link = link
        self.caption = caption
        phase = .ended(failure)
    }

    /// How much of the time is over, from 0 to 1.
    var progress: Double { 1 - plan.end.timeIntervalSinceNow / WaitPlan.limit }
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
    func preview(_ phase: Phase, secondsLeft: Int = 0, canTryNow: Bool = false, since start: Date = Date()) {
        plan = WaitPlan(start: start)
        self.phase = phase
        self.secondsLeft = secondsLeft
        self.canTryNow = canTryNow
    }
}

struct WaitView: View {
    @ObservedObject var model: WaitModel
    let close: () -> Void

    var body: some View {
        WindowBody {
            CaptionView(caption: model.caption)
            Card {
                if case .broken(let failure) = model.phase {
                    BrokenRow(failure: failure)
                } else {
                    StepRow(state: state, text: status, detail: detail)
                }
                if isWaiting { CardBar(parts: [model.progress]) }
            }
            HStack {
                if isWaiting { TryNowButton(isEnabled: model.canTryNow, action: model.tryNow) }
                Spacer()
                Button(isWaiting ? tr("Stop Waiting", "Не ждать") : tr("Close", "Закрыть"), action: close)
                    .keyboardShortcut(.cancelAction)
                switch model.phase {
                case .ended: Button(tr("Wait for the Stream", "Подождать стрим"), action: model.start).keyboardShortcut(.defaultAction)
                case .gaveUp: Button(tr("Wait Again", "Ждать ещё"), action: model.start).keyboardShortcut(.defaultAction)
                default: EmptyView()
                }
            }
        }
    }

    private var isWaiting: Bool {
        switch model.phase {
        case .checking, .paused: return true
        case .ended, .gaveUp, .broken: return false
        }
    }

    private var state: StepRow.State {
        switch model.phase {
        case .checking, .paused(.offline): return .busy
        case .ended(.streamEnded), .gaveUp: return .over
        case .paused, .ended, .broken: return .warning
        }
    }

    private var status: String {
        switch model.phase {
        case .ended(let failure), .broken(let failure): return failure.title
        case .checking: return tr("Checking whether the stream is back", "Проверяю, вернулся ли стрим")
        case .paused(.offline): return tr("Waiting for the stream", "Жду стрим")
        case .paused(.connectionFailed): return tr("Couldn’t connect to the site", "Не удалось подключиться к сайту")
        case .paused(.rateLimited): return tr("The site asks for fewer requests", "Сайт просит не спешить с запросами")
        case .gaveUp: return tr("The stream didn’t come back", "Стрим так и не вернулся")
        }
    }

    private var detail: String {
        switch model.phase {
        case .ended(.streamEnded): return tr("If it was a technical problem, it may come back", "Если у стримера сбой, стрим может вернуться")
        case .ended: return tr("All attempts to reconnect failed", "Все попытки переподключиться не удались")
        case .checking: return tr("Waiting until \(model.endTime)", "Жду до \(model.endTime)")
        case .paused: return tr("Next check in \(model.secondsLeft) s, until \(model.endTime)", "Проверю через \(model.secondsLeft) с, жду до \(model.endTime)")
        case .gaveUp: return tr("You can wait for another 15 minutes", "Можно подождать ещё 15 минут")
        case .broken(let failure): return failure.message
        }
    }
}

/// As high as its text needs, because it may hold a command to copy.
private struct BrokenRow: View {
    let failure: Failure

    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 19)).foregroundStyle(.orange).frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(failure.title).fontWeight(.medium)
                Text(failure.message).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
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

    init(link: StreamLink, caption: Caption, failure: Failure) {
        model = WaitModel(link: link, caption: caption, failure: failure)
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
    }

    func windowWillClose(_ notification: Notification) {
        model.stop()
        onClosed?()
        onClosed = nil
    }
}
