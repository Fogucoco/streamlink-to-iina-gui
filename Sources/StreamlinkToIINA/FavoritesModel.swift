import Foundation
import StreamCore

/// The favorite channels and what their sites say about them. All windows share one.
@MainActor
final class FavoritesModel: ObservableObject {
    @Published private(set) var favorites: Favorites
    @Published private(set) var infos: [Channel: ChannelInfo] = [:]
    /// The order on screen. It stays as it is while the pointer is over the list, so that no row moves away under it.
    @Published private(set) var order: [Channel] = []
    @Published private(set) var checkedAt = Date()
    var isPointerInside = false { didSet { if !isPointerInside { sort() } } }

    /// Whether a window shows the list. Nothing is requested otherwise.
    var isShown: () -> Bool = { false }

    private static let interval: TimeInterval = 60
    /// Opening several windows in a row doesn't ask the sites again.
    private static let freshness: TimeInterval = 15
    private let checker: ChannelChecker
    private var timer: Timer?
    private var lastCheck = Date.distantPast

    private var launches: Launches

    init(favorites: Favorites = Favorites(), launches: Launches = Launches(), checker: ChannelChecker = ChannelChecker()) {
        self.favorites = favorites
        self.launches = launches
        self.checker = checker
        sort()
    }

    var isEmpty: Bool { favorites.all.isEmpty }
    func contains(_ channel: Channel) -> Bool { favorites.contains(channel) }
    func favorite(_ channel: Channel) -> Favorite? { favorites.all.first { $0.channel == channel } }

    // MARK: Captions

    /// What is known about channels that are not favorites.
    private var others: [Channel: ChannelInfo] = [:]

    func remember(_ info: ChannelInfo) { others[info.channel] = info }

    func caption(_ link: StreamLink, title: String) -> Caption {
        guard let channel = link.channel else { return Caption(name: title) }
        let favorite = favorite(channel), info = infos[channel] ?? others[channel]
        var caption = Caption(name: favorite?.name ?? info?.name ?? channel.name, channel: channel,
                              avatar: favorite?.avatar ?? info?.avatar)
        if case .live(let live) = info?.status { caption.detail = live.title }
        return caption
    }

    /// Asks the site about a channel that is being opened, unless its picture and title are known. Nothing depends on the answer.
    func learn(_ channel: Channel) async {
        if case .live = (infos[channel] ?? others[channel])?.status { return }
        if let info = await checker.check([channel])[channel], info.status != .unknown { remember(info) }
    }

    // MARK: Changes

    func add(_ added: [ChannelInfo]) {
        for info in added {
            favorites.add(Favorite(info))
            if info.status != .unknown { infos[info.channel] = info }
        }
        sort(always: true)
        let unknown = added.filter { $0.status == .unknown }.map(\.channel)
        if !unknown.isEmpty { check(unknown) }
    }

    func remove(_ channel: Channel) {
        favorites.remove(channel)
        infos[channel] = nil
        sort(always: true)
    }

    func toggle(_ channel: Channel) {
        if contains(channel) { remove(channel) } else { add([ChannelInfo(channel: channel, status: .unknown)]) }
    }

    /// Counts every stream that starts, also one from the browser: favorites that are started often go up.
    func started(_ channel: Channel) {
        launches.add(channel)
        sort()
    }

    func resetOrder() {
        launches.reset()
        sort(always: true)
    }

    func find(_ name: String) async -> NameSearch { await checker.find(name) }

    // MARK: Status

    /// Call when a window shows the list. Checks now, and then every minute for as long as the list is shown.
    func show() {
        isPointerInside = false     // the last window may have closed under the pointer
        if Date().timeIntervalSince(lastCheck) > Self.freshness { refresh() }
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: Self.interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    private func tick() {
        if isShown() { return refresh() }
        timer?.invalidate()
        timer = nil
    }

    private func refresh() {
        guard !isEmpty else { return }
        lastCheck = Date()
        check(favorites.all.map(\.channel))
    }

    private func check(_ channels: [Channel]) {
        Task {
            let found = await checker.check(channels)
            for (channel, info) in found where contains(channel) { infos[channel] = info }
            favorites.update(found)
            checkedAt = Date()
            sort()
        }
    }

    private func sort(always: Bool = false) {
        guard always || !isPointerInside else { return }
        let sorted = favorites.sorted(infos, launches: launches)
        if order != sorted { order = sorted }
    }

    /// Fixed states for the pictures of `--render-ui`.
    func preview(_ infos: [ChannelInfo], at now: Date) {
        for info in infos {
            favorites.add(Favorite(info))
            self.infos[info.channel] = info
        }
        checkedAt = now
        sort(always: true)
    }
}
