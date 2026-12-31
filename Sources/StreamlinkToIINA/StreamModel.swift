import AppKit
import StreamCore

/// The state of one window, from the link to the start of playback.
@MainActor
final class StreamModel: ObservableObject {
    enum Phase: Equatable {
        case input          // waiting for a typed link
        case readingTab     // asking the browser
        case lookingUp      // streamlink --json is running
        case choosing
        case starting       // waiting for the first data; IINA is not open yet
    }

    /// A tab of a browser that the service was started from.
    struct Source {
        let bundleID: String
        let name: String
    }

    @Published private(set) var phase: Phase
    @Published var text = ""
    @Published private(set) var title = ""
    @Published private(set) var qualities: [Quality] = []
    @Published var selection: String?
    @Published private(set) var showsChatTip = false
    @Published var chatTipExpanded = false

    /// The link was typed, so the window stays open after an error.
    private(set) var isTyped: Bool
    var onFailure: ((Failure) -> Void)?
    var onStarted: (() -> Void)?
    /// Starts a session and keeps it after the window is gone. `onEvent` tells whether the window dealt with the event.
    var play: ((StreamLink, _ quality: String, _ title: String, _ onEvent: @escaping (PlayerSession.Event) -> Bool) throws -> PlayerSession)?

    private(set) var link: StreamLink?
    private var preselected: String?
    private var process: ChildProcess?
    private var session: PlayerSession?
    /// Replies that belong to an older attempt are ignored.
    private var attempt = 0
    private static let lastQualityKey = "lastQuality"

    init(typed: Bool) {
        isTyped = typed
        phase = typed ? .input : .readingTab
    }

    func refreshChatTip() { showsChatTip = !ChatPlugin.isInstalled() }

    // MARK: Steps

    func readTab(_ source: Source) {
        phase = .readingTab
        title = source.name
        let current = nextAttempt()
        do {
            process = try Browser.readTab(of: source.bundleID, name: source.name) { [weak self] result in
                MainActor.assumeIsolated {
                    guard let self, self.attempt == current else { return }
                    switch result {
                    case .failure(let failure):
                        self.fail(failure)
                    case .success(let tab):
                        guard let link = StreamLink(tab.url) else { return self.fail(.noLink(browser: source.name)) }
                        self.lookUp(link, title: tab.title)
                    }
                }
            }
        } catch { fail(.unexpected(error.localizedDescription)) }
    }

    func submit() {
        guard phase == .input, !text.isEmpty else { return }
        guard let link = StreamLink(text) else { return fail(.notWebLink) }
        lookUp(link, title: nil)
    }

    private func lookUp(_ link: StreamLink, title: String?) {
        self.link = link
        self.title = title ?? link.fallbackTitle
        let current = nextAttempt()
        LogStore.shared.write("link: \(link.original)")
        switch ToolFinder().all() {
        case .failure(let failure):
            fail(failure)
        case .success(let tools):
            phase = .lookingUp
            do {
                process = try StreamInfo.lookup(link, streamlink: tools.streamlink) { [weak self] result in
                    MainActor.assumeIsolated {
                        guard let self, self.attempt == current else { return }
                        self.process = nil
                        switch result {
                        case .failure(let failure): self.fail(failure)
                        case .success(let info): self.show(info)
                        }
                    }
                }
            } catch { fail(.unexpected(error.localizedDescription)) }
        }
    }

    private func show(_ info: StreamInfo) {
        if let title = info.title { self.title = title }
        qualities = info.qualities
        preselected = Qualities.preselected(from: info.qualities,
                                            last: UserDefaults.standard.string(forKey: Self.lastQualityKey))?.name
        selection = preselected
        phase = .choosing
        LogStore.shared.write("qualities: \(qualities.map(\.name).joined(separator: ", ")); preselected \(preselected ?? "-")")
    }

    func playSelection() {
        guard phase == .choosing, let selection else { return }
        // Only a choice made by hand counts. Otherwise one stream with low qualities would replace it.
        if selection != preselected { UserDefaults.standard.set(selection, forKey: Self.lastQualityKey) }
        start(quality: selection)
    }

    /// Stops the lookup and plays the best quality.
    func skip() {
        guard phase == .lookingUp else { return }
        start(quality: "best")
    }

    private func start(quality: String) {
        guard let link, let play else { return }
        let current = nextAttempt()
        phase = .starting
        do {
            session = try play(link, quality, title) { [weak self] event in
                guard let self, self.attempt == current else { return false }
                switch event {
                case .started:
                    self.session = nil      // from here on the window must not stop it
                    // Normally .opened follows at once. Don't wait for it forever.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
                        if self?.attempt == current { self?.onStarted?() }
                    }
                case .opened(let pid):
                    self.handOver(to: pid, attempt: current)
                case .failed(let failure):
                    self.fail(failure)
                case .ended, .finished:
                    return false
                }
                return true
            }
        } catch let failure as Failure {
            fail(failure)
        } catch { fail(.unexpected(error.localizedDescription)) }
    }

    /// Brings IINA to the front, then closes the window. macOS lets only the active app pass its place on,
    /// so the window has to stay until IINA has taken over.
    private func handOver(to pid: Int32, attempt current: Int) {
        guard NSApp.isActive, let iina = NSRunningApplication(processIdentifier: pid) else {
            onStarted?()    // the user has moved on to another app: don't interrupt
            return
        }
        if #available(macOS 14, *) {
            NSApp.yieldActivation(to: iina)
            iina.activate(from: .current, options: .activateAllWindows)
        } else {
            iina.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
        }
        waitForHandOver(to: iina, attempt: current, until: Date().addingTimeInterval(2))
    }

    private func waitForHandOver(to iina: NSRunningApplication, attempt current: Int, until deadline: Date) {
        guard attempt == current else { return }
        if iina.isActive || Date() > deadline {
            LogStore.shared.write("IINA in front: \(iina.isActive)")
            onStarted?()
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            self?.waitForHandOver(to: iina, attempt: current, until: deadline)
        }
    }

    /// Stops everything that is still running for this window.
    func cancel() { _ = nextAttempt() }

    private func nextAttempt() -> Int {
        attempt += 1
        process?.kill()
        process = nil
        session?.cancel()
        session = nil
        return attempt
    }

    private func fail(_ failure: Failure) {
        cancel()
        LogStore.shared.write("error: \(failure)")
        if case .noLink = failure { isTyped = true }    // the user can paste the link instead
        if isTyped { phase = .input }
        onFailure?(failure)
    }

    /// Fixed states for the screenshots of `--render-ui`.
    func preview(_ phase: Phase, title: String = "", qualities: [String] = [], tip: Bool = false, expanded: Bool = false) {
        self.phase = phase
        self.title = title
        self.qualities = Qualities.sorted(qualities)
        selection = self.qualities.dropFirst().first?.name
        showsChatTip = tip
        chatTipExpanded = expanded
    }
}
