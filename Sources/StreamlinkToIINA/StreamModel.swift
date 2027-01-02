import AppKit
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
    @Published var text = "" { didSet { if text != oldValue { hint = nil } } }
    /// What is wrong with the text in the field.
    @Published private(set) var hint: String?
    /// The field is hidden behind the plus button. Without favorites it is always shown.
    @Published private(set) var isFieldOpen = false
    /// A name is being looked up on Twitch and Kick.
    @Published private(set) var isSearching = false
    /// For IINA's window.
    private(set) var title = ""
    /// For this one.
    @Published private(set) var caption = Caption(name: "")
    @Published private(set) var qualities: [Quality] = []
    /// What is being started.
    @Published private(set) var request = QualityRequest.best
    /// What streamlink has found for `request`.
    @Published private(set) var found: Quality?
    /// The user picks a quality for every stream, so there is nothing to change while it starts.
    @Published private(set) var isManual = false
    /// The quality comes from the list, so there is no reason to offer another one.
    @Published private(set) var isPicked = false
    /// The stream is there. It may still wait for an answer about an update.
    @Published private(set) var isLoaded = false
    /// Data arrives and IINA is opening, so it is too late for another quality.
    @Published private(set) var isOpening = false
    @Published var selection: String?
    @Published private(set) var showsChatTip = false
    /// The recommendation was just hidden, and its place says for a moment that it won't come back.
    @Published private(set) var isChatTipLeaving = false

    /// The link was typed, so the window stays open after an error.
    private(set) var isTyped: Bool
    var onFailure: ((Failure) -> Void)?
    var onStarted: (() -> Void)?
    var onChatTipHidden: (() -> Void)?
    /// Asks on which site a channel is. An empty answer means "cancel".
    var onChoice: ((ChannelChoice, @escaping ([ChannelInfo]) -> Void) -> Void)?
    /// Starts a session and keeps it after the window is gone. `onEvent` tells whether the window dealt with the event.
    var play: ((StreamLink, _ quality: QualityRequest, _ title: String, _ onEvent: @escaping (PlayerSession.Event) -> Bool) throws -> PlayerSession)?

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

    func refreshChatTip() {
        guard !isChatTipLeaving else { return }
        showsChatTip = settings.showsChatTip && !ChatPlugin.isInstalled()
    }

    /// The same switch as in the Settings window.
    func hideChatTip() {
        settings.showsChatTip = false
        isChatTipLeaving = true
        onChatTipHidden?()
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            self?.isChatTipLeaving = false
            self?.refreshChatTip()
        }
    }

    // MARK: Favorites

    func openField() { isFieldOpen = true }

    func closeField() {
        cancel()
        text = ""
        isFieldOpen = false
    }

    /// Whether the field has a name or a channel, and not a link to something else.
    var canAdd: Bool {
        switch ChannelInput(text) {
        case .name: return true
        case .link(let link): return link.channel != nil
        case nil: return false
        }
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
                case .choose(let infos): self?.ask(.init(purpose: .favorite, name: search.name, channels: infos)) { self?.finishAdding($0) }
                case .chooseBlindly(let infos):
                    self?.ask(.init(purpose: .favorite, name: search.name, channels: infos, silent: search.silent)) { self?.finishAdding($0) }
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

    /// Plays a favorite.
    func play(_ channel: Channel) {
        guard phase == .input, let link = StreamLink(channel.url) else { return }
        begin(link, title: nil)
    }

    // MARK: Steps

    func readTab(_ source: Source) {
        phase = .readingTab
        title = source.name
        caption = Caption(name: source.name, icon: "globe")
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
                        self.begin(link, title: tab.title)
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
            begin(link, title: nil)
        case .name(let name):
            search(name) { [weak self] search in
                switch search.opening {
                case .take(let info): self?.open(info)
                case .choose(let infos): self?.ask(.init(purpose: .open, name: search.name, channels: infos)) { self?.open($0[0]) }
                case .chooseBlindly(let infos):
                    self?.ask(.init(purpose: .open, name: search.name, channels: infos, silent: search.silent)) { self?.open($0[0]) }
                case .notFound: self?.fail(search.found.isEmpty ? .channelNotFound(search.name) : .channelNotLive(search))
                }
            }
        case nil:
            fail(.notWebLink)
        }
    }

    /// The quality that was picked for this stream only.
    var pickedQuality: String? { phase == .starting && request != settings.request ? request.name : nil }

    /// Starts a stream again after an update.
    func open(_ link: StreamLink, title: String, quality: String?) {
        begin(link, title: title, request: quality.map { QualityRequest($0) })
    }

    private func open(_ info: ChannelInfo) {
        guard let link = StreamLink(info.channel.url) else { return }
        if info.status != .unknown { favorites.remember(info) }
        begin(link, title: Self.title(info.name ?? info.channel.name, info.status))
    }

    /// Starts the stream in the wanted quality. Getting the list first would take as long again.
    private func begin(_ link: StreamLink, title: String?, request: QualityRequest? = nil) {
        self.link = link
        isManual = settings.request == nil
        LogStore.shared.write("link: \(link.original)")
        if let channel = link.channel {
            Task { [weak self] in
                await self?.favorites.learn(channel)
                self?.updateCaption()
            }
        }
        if let title = title ?? link.channel.map(knownTitle) {
            self.title = title
            updateCaption()
            if let request = request ?? settings.request { start(request) } else { lookUp() }
        } else {
            self.title = link.fallbackTitle
            updateCaption()
            lookUp(playsAtOnce: true)   // only the list comes with a title
        }
    }

    private func updateCaption() {
        if let link { caption = favorites.caption(link, title: title) }
    }

    private func knownTitle(_ channel: Channel) -> String {
        Self.title(favorites.favorite(channel)?.name ?? channel.name, favorites.infos[channel]?.status)
    }

    private static func title(_ name: String, _ status: ChannelInfo.Status?) -> String {
        guard case .live(let live) = status, let text = live.title else { return name }
        return name + " – " + text
    }

    /// Stops the stream that is being started and shows the list.
    func chooseQuality() {
        guard phase == .starting, !isOpening else { return }
        lookUp()
    }

    private func lookUp(playsAtOnce: Bool = false) {
        guard let link else { return }
        let current = nextAttempt()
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
                            guard playsAtOnce, let wanted = self.settings.request, let name = self.selection else { return }
                            if wanted == .best || wanted.hasReplacement || info.qualities.contains(where: { $0.satisfies(Quality(wanted.name)) }) {
                                self.start(QualityRequest(name))
                            }
                        }
                    }
                }
            } catch { fail(.unexpected(error.localizedDescription)) }
        }
    }

    private func show(_ info: StreamInfo) {
        if let title = info.title { self.title = title }
        updateCaption()
        qualities = info.qualities
        preselected = settings.preselected(from: info.qualities)?.name
        selection = preselected
        phase = .choosing
        LogStore.shared.write("qualities: \(qualities.map(\.name).joined(separator: ", ")); preselected \(preselected ?? "-")")
    }

    func playSelection() {
        guard phase == .choosing, let selection else { return }
        settings.picked(selection, preselected: preselected)
        start(QualityRequest(selection))
    }

    /// Plays the best quality instead of what the window is waiting for.
    func playBest() {
        guard phase == .lookingUp || phase == .starting, !isOpening else { return }
        start(.best)
    }

    private func start(_ request: QualityRequest) {
        guard let link, let play else { return }
        let isListed = phase == .choosing
        let current = nextAttempt()
        isPicked = isListed
        self.request = request
        found = nil
        isLoaded = false
        phase = .starting
        do {
            session = try play(link, request, title) { [weak self] event in
                guard let self, self.attempt == current else { return false }
                switch event {
                case .quality(let name):
                    self.found = Quality(name)
                case .ready:
                    self.isLoaded = true
                case .started:
                    self.isOpening = true
                    // Normally .opened follows at once. Don't wait for it forever.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in self?.letGo(attempt: current) }
                case .opened(let pid):
                    Handover.activate(pid: pid) { [weak self] in self?.letGo(attempt: current) }
                case .failed(.qualityGone) where !isListed:
                    self.lookUp()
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

    /// IINA is in front. From here on the window must not stop it.
    private func letGo(attempt: Int) {
        guard self.attempt == attempt else { return }
        session = nil
        onStarted?()
    }

    /// Stops everything that is still running for this window.
    func cancel() { _ = nextAttempt() }

    /// "Cancel" for one stream. Returns whether the window goes back to the favorites; otherwise it has to close.
    func returnToFavorites() -> Bool {
        guard isTyped else { return false }
        cancel()
        phase = .input
        favorites.show()
        return true
    }

    private func nextAttempt() -> Int {
        attempt += 1
        hint = nil
        let quitsPlayer = isOpening
        isOpening = false
        isSearching = false
        process?.kill()
        process = nil
        if quitsPlayer { session?.quitPlayer() } else { session?.cancel() }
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
        if phase == .input, isFieldOpen || favorites.isEmpty, let hint = failure.hint {
            self.hint = hint
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
                .announcement: hint, .priority: NSAccessibilityPriorityLevel.high.rawValue,
            ])
        } else {
            onFailure?(failure)
        }
    }

    /// Fixed states for the screenshots of `--render-ui`.
    func preview(_ phase: Phase, title: String = "", qualities: [String] = [], tip: Bool = false, leaving: Bool = false,
                 link: String? = nil, field: String? = nil, hint: String? = nil, quality: String = "best", found: String? = nil,
                 picked: Bool = false, loaded: Bool = false, opening: Bool = false) {
        request = QualityRequest(quality, otherwise: picked ? .ask : .lower)
        self.found = found.map(Quality.init)
        isPicked = picked
        self.link = link.flatMap(StreamLink.init)
        text = field ?? ""
        isFieldOpen = field != nil
        self.phase = phase
        self.title = title
        caption = self.link.map { favorites.caption($0, title: title) } ?? Caption(name: title, icon: phase == .readingTab ? "globe" : "play.rectangle")
        isLoaded = loaded
        isOpening = opening
        self.hint = hint
        self.qualities = Qualities.sorted(qualities)
        selection = self.qualities.dropFirst().first?.name
        showsChatTip = tip
        isChatTipLeaving = leaving
    }
}
