import Foundation

/// A favorite channel, with what is needed to show it before its site answers.
public struct Favorite: Equatable {
    public let channel: Channel
    public var name: String
    public var avatar: URL?

    public init(channel: Channel, name: String? = nil, avatar: URL? = nil) {
        self.channel = channel
        self.name = name ?? channel.name
        self.avatar = avatar
    }

    public init(_ info: ChannelInfo) { self.init(channel: info.channel, name: info.name, avatar: info.avatar) }
}

/// The user's favorite channels, kept in the app's settings.
public struct Favorites {
    private static let key = "favorites"
    private let defaults: UserDefaults
    public private(set) var all: [Favorite]

    public init(_ defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let stored = defaults.array(forKey: Self.key) as? [[String: String]] ?? []
        all = stored.compactMap { item in
            item["url"].flatMap(Channel.init(url:)).map {
                Favorite(channel: $0, name: item["name"], avatar: item["avatar"].flatMap(URL.init))
            }
        }
    }

    public func contains(_ channel: Channel) -> Bool { all.contains { $0.channel == channel } }

    public mutating func add(_ favorite: Favorite) {
        guard !contains(favorite.channel) else { return }
        all.append(favorite)
        save()
    }

    public mutating func remove(_ channel: Channel) {
        all.removeAll { $0.channel == channel }
        save()
    }

    /// Keeps the names and pictures up to date. Empty answers change nothing.
    public mutating func update(_ infos: [Channel: ChannelInfo]) {
        let old = all
        for index in all.indices {
            guard let info = infos[all[index].channel] else { continue }
            if let name = info.name { all[index].name = name }
            if let avatar = info.avatar { all[index].avatar = avatar }
        }
        if all != old { save() }
    }

    /// Live channels first, by viewers. Equal ones by how often they were started lately, then as they were added.
    public func sorted(_ infos: [Channel: ChannelInfo], launches: Launches, at now: Date = Date()) -> [Channel] {
        all.enumerated().map { index, favorite in
            let rank = ChannelInfo.rank(infos[favorite.channel]?.status)
            return (key: (rank.0, rank.1, -launches.count(favorite.channel, at: now), index), channel: favorite.channel)
        }
        .sorted { $0.key < $1.key }
        .map(\.channel)
    }

    private func save() {
        defaults.set(all.map { favorite in
            var item = ["url": favorite.channel.url, "name": favorite.name]
            item["avatar"] = favorite.avatar?.absoluteString
            return item
        }, forKey: Self.key)
    }
}
