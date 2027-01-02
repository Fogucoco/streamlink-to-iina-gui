import Foundation
import StreamCore

/// The state of one window, from the link to the start of playback.
@MainActor
final class StreamModel: ObservableObject {
    enum Phase: Equatable {
        case input          // favorites and the field for a link or name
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
    /// The field is hidden behind the plus button. Without favorites it is always shown.
    @Published private(set) var isFieldOpen = false
    /// A name is being looked up on Twitch and Kick.
    @Published private(set) var isSearching = false
    @Published private(set) var title = ""
    @Published private(set) var qualities: [Quality] = []
    @Published var selection: String?
    @Published private(set) var showsChatTip = false
    @Published var chatTipExpanded = false

    /// The link was typed, so the window stays open after an error.
    private(set) var isTyped: Bool
    var onFailure: ((Failure) -> Void)?
    var onStarted: (() -> Void)?
    var onChatTipHidden: (() -> Void)?
    /// Asks on which site a channel is. An empty answer means "cancel".
    var onChoice: ((ChannelChoice, @escaping ([ChannelInfo]) -> Void) -> Void)?
    /// Starts a session and keeps it after the window is gone. `onEvent` tells whether the window dealt with the event.
    var play: ((StreamLink, _ quality: String, _ title: String, _ onEvent: @escaping (PlayerSession.Event) -> Bool) throws -> PlayerSession)?

    let favorites: FavoritesModel
    private(set) var link: StreamLink?
    private var preselected: String?
    private var process: ChildProcess?
    private var session: PlayerSession?
    /// Replies that belong to an older attempt are ignored.
    private var attempt = 0
    private let settings = Preferences()

    init(typed: Bool, favorites: FavoritesModel) {
        isTyped = typed
        self.favorites = favorites
        phase = typed ? .input : .readingTab
    }

    func refreshChatTip() { showsChatTip = settings.showsChatTip && !ChatPlugin.isInstalled() }

    /// The same switch as in the Settings window.
    func hideChatTip() {
        settings.showsChatTip = false
        onChatTipHidden?()
    }

    // MARK: Favorites

    func openField() { isFieldOpen = true }

    func closeField() {
        cancel()
        text = ""
        isFieldOpen = false
    }

    /// Adds the channel in the field to the favorites. Being live doesn't matter.
    func addFavorite() {
        guard phase == .input, !isSearching else { return }
        switch ChannelInput(text) {
        case .link(let link):
            guard let channel = link.channel else { return fail(.notChannel) }
            finishAdding([ChannelInfo(channel: channel, status: .unknown)])
        case .name(let name):
            search(name) { [weak self] search in
                switch search.favorite {
                case .take(let info): self?.finishAdding([info])
                case .choose(let infos): self?.ask(.favorite(search.name, infos)) { self?.finishAdding($0) }
                case .chooseBlindly(let infos):
                    self?.ask(.favoriteBlindly(search.name, infos, silent: search.silent)) { self?.finishAdding($0) }
                case .notFound: self?.fail(.channelNotFound(search.name))
                }
            }
        case nil:
            fail(.notWebLink)
        }
    }

    private func ask(_ choice: ChannelChoice, then: @escaping ([ChannelInfo]) -> Void) {
        onChoice?(choice) { if !$0.isEmpty { then($0) } }
    }

    private func finishAdding(_ infos: [ChannelInfo]) {
        favorites.add(infos)
        closeField()
    }

    private func search(_ name: String, then: @escaping (NameSearch) -> Void) {
        let current = nextAttempt()
        isSearching = true
        Task {
            let result = await favorites.find(name)
            guard attempt == current else { return }
            isSearching = false
            then(result)
        }
    }

    /// Plays without showing the list of qualities.
    func play(_ channel: Channel) {
        guard phase == .input, let link = StreamLink(channel.url) else { return }
        var title = favorites.favorite(channel)?.name ?? channel.name
        if case .live(let live) = favorites.infos[channel]?.status, let text = live.title { title += " – " + text }
        if settings.prefersBest {
            self.link = link
            self.title = title
            LogStore.shared.write("favorite: \(link.original)")
            start(quality: "best")
        } else {
            lookUp(link, title: title, playsAtOnce: true)
        }
    }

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

    /// Fills in the link and goes on, as if the user had typed it.
    func submit(_ link: String) {
        text = link
        submit()
    }

    func submit() {
        guard phase == .input, !isSearching, !text.isEmpty else { return }
        switch ChannelInput(text) {
        case .link(let link):
            lookUp(link, title: nil)
        case .name(let name):
            search(name) { [weak self] search in
                switch search.opening {
                case .take(let info): self?.open(info)
                case .choose(let infos): self?.ask(.open(search.name, infos)) { self?.open($0[0]) }
                case .chooseBlindly(let infos): self?.ask(.openBlindly(search.name, infos, silent: search.silent)) { self?.open($0[0]) }
                case .notFound: self?.fail(search.found.isEmpty ? .channelNotFound(search.name) : .channelNotLive(search))
                }
            }
        case nil:
            fail(.notWebLink)
        }
    }

    private func open(_ info: ChannelInfo) {
        guard let link = StreamLink(info.channel.url) else { return }
        lookUp(link, title: info.name)
    }

    private func lookUp(_ link: StreamLink, title: String?, playsAtOnce: Bool = false) {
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
                        case .success(let info):
                            self.show(info)
                            if playsAtOnce { self.playSelection() }
                        }
                    }
                }
            } catch { fail(.unexpected(error.localizedDescription)) }
        }
    }

    private func show(_ info: StreamInfo) {
        if let title = info.title { self.title = title }
        qualities = info.qualities
        preselected = settings.preselected(from: info.qualities)?.name
        selection = preselected
        phase = .choosing
        LogStore.shared.write("qualities: \(qualities.map(\.name).joined(separator: ", ")); preselected \(preselected ?? "-")")
    }

    func playSelection() {
        guard phase == .choosing, let selection else { return }
        settings.picked(selection, preselected: preselected)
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
                    Handover.activate(pid: pid) { [weak self] in
                        if self?.attempt == current { self?.onStarted?() }
                    }
                case .failed(let failure):
                    self.fail(failure)
                case .trouble, .moving, .ended, .finished:
                    return false
                }
                return true
            }
        } catch let failure as Failure {
            fail(failure)
        } catch { fail(.unexpected(error.localizedDescription)) }
    }

    /// Stops everything that is still running for this window.
    func cancel() { _ = nextAttempt() }

    private func nextAttempt() -> Int {
        attempt += 1
        isSearching = false
        process?.kill()
        process = nil
        session?.cancel()
        session = nil
        return attempt
    }

    private func fail(_ failure: Failure) {
        cancel()
        LogStore.shared.write("error: \(failure)")
        if case .noLink = failure {     // the user can paste the link instead
            isTyped = true
            openField()
        }
        if isTyped {
            phase = .input
            favorites.show()
        }
        onFailure?(failure)
    }

    /// Fixed states for the screenshots of `--render-ui`.
    func preview(_ phase: Phase, title: String = "", qualities: [String] = [], tip: Bool = false, expanded: Bool = false,
                 link: String? = nil, field: String? = nil) {
        self.link = link.flatMap(StreamLink.init)
        text = field ?? ""
        isFieldOpen = field != nil
        self.phase = phase
        self.title = title
        self.qualities = Qualities.sorted(qualities)
        selection = self.qualities.dropFirst().first?.name
        showsChatTip = tip
        chatTipExpanded = expanded
    }
}
