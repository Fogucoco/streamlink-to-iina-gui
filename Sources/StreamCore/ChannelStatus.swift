import Foundation

/// A channel as its site describes it.
public struct ChannelInfo: Equatable {
    public enum Status: Equatable {
        case live(Live)
        case offline
        case banned(permanently: Bool)
        case missing
        /// The site knows the channel but doesn't show it, for another reason than a ban.
        case unavailable
        /// The site gave no answer. This must never look like "offline".
        case unknown
    }

    public struct Live: Equatable {
        /// nil: the streamer hides it.
        public var viewers: Int?
        public let start: Date?
        public let game: String?
        public let title: String?

        public init(viewers: Int?, start: Date?, game: String?, title: String?) {
            self.viewers = viewers
            self.start = start
            self.game = game
            self.title = title
        }
    }

    public let channel: Channel
    /// As the streamer writes it. nil when the site doesn't say.
    public var name: String?
    public var avatar: URL?
    public var status: Status

    public init(channel: Channel, name: String? = nil, avatar: URL? = nil, status: Status) {
        self.channel = channel
        self.name = name
        self.avatar = avatar
        self.status = status
    }

    /// The order in the list: live channels by viewers, then the others.
    static func rank(_ status: Status?) -> (Int, Int) {
        switch status {
        case .live(let live): return live.viewers.map { (0, -$0) } ?? (1, 0)
        case .offline: return (2, 0)
        case nil, .unknown: return (3, 0)
        case .banned: return (4, 0)
        case .unavailable, .missing: return (5, 0)
        }
    }
}

extension ChannelInfo.Live {
    public var viewersText: String? {
        viewers?.formatted(.number.locale(Locale(identifier: tr("en_US", "ru_RU"))))
    }

    /// "3 h 12 min". Days for streams that never end.
    public func duration(at now: Date) -> String? {
        guard let start else { return nil }
        let minutes = max(0, Int(now.timeIntervalSince(start)) / 60)
        let (days, hours, rest) = (minutes / 1440, minutes / 60 % 24, minutes % 60)
        let day = tr("d", "д"), hour = tr("h", "ч"), minute = tr("min", "мин")
        if days > 0 { return "\(days) \(day) \(hours) \(hour)" }
        return hours > 0 ? "\(hours) \(hour) \(rest) \(minute)" : "\(rest) \(minute)"
    }
}

/// Twitch's website API. It is not official and needs no login.
enum TwitchAPI {
    /// The public id of Twitch's own website, which streamlink uses too.
    private static let clientID = "kimne78kx3ncx6brgo4mv6wki5h1ko"
    /// Twitch refuses lists of more than 35 queries.
    static let maxChannels = 30
    /// A banned user is found only through `user(lookupType: ALL)`, and only the other field tells about the ban.
    private static let query = """
        query($name: String!) { \
        user(login: $name, lookupType: ALL) { displayName profileImageURL(width: 150) } \
        userResultByLogin(login: $name) { __typename \
        ... on User { stream { createdAt viewersCount title game { displayName } } } \
        ... on UserDoesNotExist { reason } } }
        """

    /// A list with one query per channel. Twitch allows only 15 channels in a single query.
    static func request(_ channels: [Channel]) -> URLRequest {
        var request = URLRequest(url: URL(string: "https://gql.twitch.tv/gql")!)
        request.httpMethod = "POST"
        request.setValue(clientID, forHTTPHeaderField: "Client-ID")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: channels.map {
            ["query": query, "variables": ["name": $0.name]] as [String: Any]
        })
        return request
    }

    /// The answers come in the order of the queries.
    static func parse(_ reply: Data, _ channels: [Channel]) -> [ChannelInfo] {
        let answers = (try? JSONSerialization.jsonObject(with: reply)) as? [[String: Any]] ?? []
        return channels.enumerated().map { index, channel in
            let answer = answers.count == channels.count ? answers[index] : [:]
            let data = answer["data"] as? [String: Any]
            let hasErrors = (answer["errors"] as? [Any])?.isEmpty == false
            let user = data?["user"] as? [String: Any]
            return ChannelInfo(channel: channel, name: text(user?["displayName"]),
                               avatar: text(user?["profileImageURL"]).flatMap(URL.init),
                               status: status(data?["userResultByLogin"] as? [String: Any], hasErrors: hasErrors))
        }
    }

    /// With an error, null means that Twitch couldn't find out, not that there is no stream.
    private static func status(_ user: [String: Any]?, hasErrors: Bool) -> ChannelInfo.Status {
        switch user?["__typename"] as? String {
        case "User":
            guard let value = user?["stream"] else { return .unknown }
            guard let stream = value as? [String: Any] else { return hasErrors ? .unknown : .offline }
            return .live(.init(viewers: stream["viewersCount"] as? Int,
                               start: (stream["createdAt"] as? String).flatMap { try? Date($0, strategy: .iso8601) },
                               game: text((stream["game"] as? [String: Any])?["displayName"]), title: text(stream["title"])))
        case "UserDoesNotExist":
            switch user?["reason"] as? String {
            case "UNKNOWN": return .missing
            case "TOS_INDEFINITE": return .banned(permanently: true)
            case let reason? where reason.hasPrefix("TOS"): return .banned(permanently: false)
            default: return .unavailable
            }
        default:
            return .unknown
        }
    }
}

/// Kick's website API. It is not official and needs no login.
enum KickAPI {
    static func request(_ channel: Channel) -> URLRequest {
        request("https://kick.com/api/v2/channels/\(channel.name)")
    }

    /// Whether the streamers show their viewers, and how many there are.
    static func viewersRequest(_ streams: [Int]) -> URLRequest {
        request("https://kick.com/current-viewers?" + streams.map { "ids%5B%5D=\($0)" }.joined(separator: "&"))
    }

    private static func request(_ url: String) -> URLRequest {
        var request = URLRequest(url: URL(string: url)!)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    /// `stream` is the id of the live stream, for `viewersRequest`.
    static func parse(_ reply: Data, code: Int, _ channel: Channel) -> (info: ChannelInfo, stream: Int?) {
        if code == 404 { return (ChannelInfo(channel: channel, status: .missing), nil) }
        guard code == 200, let data = try? JSONSerialization.jsonObject(with: reply) as? [String: Any],
              data["slug"] is String else { return (ChannelInfo(channel: channel, status: .unknown), nil) }
        let user = data["user"] as? [String: Any]
        var info = ChannelInfo(channel: channel, name: text(user?["username"]),
                               avatar: text(user?["profile_pic"]).flatMap(URL.init), status: .offline)
        if data["is_banned"] as? Bool == true {
            info.status = .banned(permanently: false)
            return (info, nil)
        }
        guard let stream = data["livestream"] as? [String: Any], stream["is_live"] as? Bool != false else { return (info, nil) }
        let category = (stream["categories"] as? [[String: Any]])?.first
        info.status = .live(.init(viewers: stream["viewer_count"] as? Int,
                                  start: text(stream["start_time"] ?? stream["created_at"]).flatMap(date),
                                  game: text(category?["name"]), title: text(stream["session_title"])))
        return (info, stream["id"] as? Int)
    }

    /// Viewers by stream id; nil for a hidden number. Streams that are not in the reply are left out.
    static func parseViewers(_ reply: Data) -> [Int: Int?] {
        let items = (try? JSONSerialization.jsonObject(with: reply)) as? [[String: Any]] ?? []
        var viewers: [Int: Int?] = [:]
        for item in items {
            guard let id = item["livestream_id"] as? Int, let count = item["viewers"] as? Int else { continue }
            viewers.updateValue(item["show_view_count"] as? Bool == false ? nil : count, forKey: id)
        }
        return viewers
    }

    /// "2027-01-02 06:27:21", in UTC.
    private static func date(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.date(from: text)
    }
}

/// Text on one line, or nil if there is none.
private func text(_ value: Any?) -> String? {
    let text = (value as? String)?.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
    return text?.isEmpty == false ? text : nil
}
