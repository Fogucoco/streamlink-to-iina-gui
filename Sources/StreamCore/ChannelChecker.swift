import Foundation

/// Asks Twitch and Kick about channels, with few requests.
public actor ChannelChecker {
    /// Returns the reply and its HTTP status.
    public typealias Fetch = @Sendable (URLRequest) async throws -> (Data, Int)

    /// How long a site is left alone after "429 Too Many Requests".
    static let pause: TimeInterval = 120
    static let parallelRequests = 4

    private let fetch: Fetch
    private let now: @Sendable () -> Date
    private var pausedUntil: [Channel.Platform: Date] = [:]

    public init(fetch: @escaping Fetch = ChannelChecker.load, now: @escaping @Sendable () -> Date = { Date() }) {
        self.fetch = fetch
        self.now = now
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 15
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }()

    public static let load: Fetch = { request in
        let (data, response) = try await session.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    /// Every channel gets an answer, `.unknown` if its site gave none.
    public func check(_ channels: [Channel]) async -> [Channel: ChannelInfo] {
        async let twitch = checkTwitch(channels.filter { $0.platform == .twitch })
        async let kick = checkKick(channels.filter { $0.platform == .kick })
        let infos = await twitch + kick
        return Dictionary(infos.map { ($0.channel, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private func checkTwitch(_ channels: [Channel]) async -> [ChannelInfo] {
        var infos: [ChannelInfo] = []
        for start in stride(from: 0, to: channels.count, by: TwitchAPI.maxChannels) {
            let part = Array(channels[start..<min(start + TwitchAPI.maxChannels, channels.count)])
            if let (reply, code) = await ask(.twitch, TwitchAPI.request(part)), code == 200 {
                infos += TwitchAPI.parse(reply, part)
            } else {
                infos += part.map { ChannelInfo(channel: $0, status: .unknown) }
            }
        }
        return infos
    }

    private func checkKick(_ channels: [Channel]) async -> [ChannelInfo] {
        // Kick has no request for several channels.
        var results = await withTaskGroup(of: (info: ChannelInfo, stream: Int?).self) { group in
            var waiting = channels[...], results: [(info: ChannelInfo, stream: Int?)] = []
            func startNext() {
                guard let channel = waiting.popFirst() else { return }
                group.addTask {
                    guard let (reply, code) = await self.ask(.kick, KickAPI.request(channel)) else {
                        return (ChannelInfo(channel: channel, status: .unknown), nil)
                    }
                    return KickAPI.parse(reply, code: code, channel)
                }
            }
            for _ in 0..<Self.parallelRequests { startNext() }
            while let result = await group.next() {
                results.append(result)
                startNext()
            }
            return results
        }
        let streams = results.compactMap(\.stream)
        guard !streams.isEmpty, let (reply, code) = await ask(.kick, KickAPI.viewersRequest(streams)), code == 200 else {
            return results.map(\.info)
        }
        let viewers = KickAPI.parseViewers(reply)
        for index in results.indices {
            guard let stream = results[index].stream, let count = viewers[stream],
                  case .live(var live) = results[index].info.status else { continue }
            live.viewers = count
            results[index].info.status = .live(live)
        }
        return results.map(\.info)
    }

    /// nil: no answer, or the site is being left alone.
    private func ask(_ platform: Channel.Platform, _ request: URLRequest) async -> (Data, Int)? {
        if let until = pausedUntil[platform], now() < until { return nil }
        guard let (reply, code) = try? await fetch(request) else { return nil }
        if code == 429 {
            pausedUntil[platform] = now().addingTimeInterval(Self.pause)
            return nil
        }
        return (reply, code)
    }

    /// Looks for a name on both sites at the same time.
    public func find(_ name: String) async -> NameSearch {
        let twitch = Channel(.twitch, name), kick = Channel(.kick, name)
        let infos = await check([twitch, kick].compactMap { $0 })
        var kickInfo = kick.flatMap { infos[$0] }
        // Kick's addresses often have "-" where the name has "_".
        if kickInfo?.status == .missing, name.contains("_"),
           let other = Channel(.kick, name.replacingOccurrences(of: "_", with: "-")) {
            kickInfo = await check([other])[other]
        }
        return NameSearch(name: name, twitch: twitch.flatMap { infos[$0] }, kick: kickInfo)
    }
}

/// What both sites say about a name.
public struct NameSearch: Equatable {
    public let name: String
    /// nil: the site doesn't allow such a name.
    public let twitch, kick: ChannelInfo?

    public init(name: String, twitch: ChannelInfo?, kick: ChannelInfo?) {
        self.name = name
        self.twitch = twitch
        self.kick = kick
    }

    private var infos: [ChannelInfo] { [twitch, kick].compactMap { $0 } }
    /// Channels that exist, also if they are offline or banned.
    public var found: [ChannelInfo] { infos.filter { ![.missing, .unknown].contains($0.status) } }
    /// Sites that gave no answer.
    public var silent: [ChannelInfo] { infos.filter { $0.status == .unknown } }

    public enum Decision: Equatable {
        case take(ChannelInfo)
        case choose([ChannelInfo])
        /// A site didn't answer, so the user has to say where the channel is.
        case chooseBlindly([ChannelInfo])
        case notFound
    }

    /// Which channel to open. `.notFound`: nobody with this name is live.
    public var opening: Decision {
        if !silent.isEmpty { return .chooseBlindly(found + silent) }
        let live = found.filter { if case .live = $0.status { return true } else { return false } }
        if live.count > 1 { return .choose(live) }
        return live.first.map(Decision.take) ?? .notFound
    }

    /// "Twitch: offline" and "Kick: doesn't exist", on two lines.
    var summary: String {
        infos.map { info in
            let status: String
            switch info.status {
            case .live: status = tr("live", "в эфире")
            case .offline: status = tr("offline", "офлайн")
            case .banned(let permanently):
                status = permanently ? tr("banned permanently", "в бане навсегда") : tr("banned", "в бане")
            case .missing: status = tr("doesn’t exist", "не существует")
            case .unavailable: status = tr("not available", "недоступен")
            case .unknown: status = tr("no answer", "нет ответа")
            }
            return "\(info.channel.platform.name): \(status)"
        }.joined(separator: "\n")
    }

    /// Which channel becomes a favorite. Being live doesn't matter.
    public var favorite: Decision {
        if !silent.isEmpty { return .chooseBlindly(found + silent) }
        if found.count > 1 { return .choose(found) }
        return found.first.map(Decision.take) ?? .notFound
    }
}
