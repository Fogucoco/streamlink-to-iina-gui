import Foundation

/// A live Twitch or Kick channel. The rules follow src/core/channel.ts of iina-stream-chat, so the
/// app and the plugin agree on what a channel is.
public struct Channel: Hashable, Sendable {
    public enum Platform: CaseIterable, Sendable {
        case twitch, kick
        public var name: String { self == .twitch ? "Twitch" : "Kick" }
    }
    public let platform: Platform
    public let name: String

    private static let twitchPages: Set<String> = [
        "directory", "downloads", "drops", "friends", "inventory", "jobs", "login", "logout", "messages",
        "moderator", "p", "popout", "prime", "privacy", "products", "search", "settings", "signup", "store",
        "subs", "subscriptions", "turbo", "u", "videos", "wallet",
    ]
    private static let kickPages: Set<String> = [
        "api", "browse", "categories", "category", "clips", "dashboard", "following", "search",
        "settings", "subscriptions", "video", "videos",
    ]

    /// nil if the site doesn't allow such a name.
    public init?(_ platform: Platform, _ rawName: String) {
        let name = rawName.lowercased()
        switch platform {
        case .twitch:
            guard name.wholeMatch(of: /[a-z0-9_]{1,25}/) != nil, !Self.twitchPages.contains(name) else { return nil }
        case .kick:
            guard name.wholeMatch(of: /[a-z0-9_-]{1,64}/) != nil, !Self.kickPages.contains(name) else { return nil }
        }
        self.platform = platform
        self.name = name
    }

    /// Recordings, clips and other pages give nil.
    public init?(url: String) {
        guard let parts = URLComponents(string: url), var host = parts.host?.lowercased() else { return nil }
        for prefix in ["www.", "m."] where host.hasPrefix(prefix) {
            host.removeFirst(prefix.count)
            break
        }
        let segments = parts.path.split(separator: "/").map(String.init)
        switch host {
        case "player.twitch.tv":
            guard let name = parts.queryItems?.first(where: { $0.name == "channel" })?.value else { return nil }
            self.init(.twitch, name)
        case "twitch.tv":
            if segments.count == 3, segments[0] == "popout", segments[2] == "chat" {
                self.init(.twitch, segments[1])
            } else if segments.count == 1 {
                self.init(.twitch, segments[0])
            } else {
                return nil
            }
        case "kick.com", "player.kick.com":
            guard segments.count == 1 else { return nil }
            self.init(.kick, segments[0])
        default:
            return nil
        }
    }

    public var url: String {
        switch platform {
        case .twitch: return "https://www.twitch.tv/\(name)"
        case .kick: return "https://kick.com/\(name)"
        }
    }
}

/// An http or https link, with what the player needs to know about it.
public struct StreamLink: Equatable {
    public let original: String
    public let channel: Channel?

    public init?(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.contains(where: \.isWhitespace),
              let parts = URLComponents(string: text),
              ["http", "https"].contains(parts.scheme?.lowercased()),
              let host = parts.host, !host.isEmpty else { return nil }
        original = text
        channel = Channel(url: text)
    }

    /// Only channels are live: a recording would start from the beginning after a reconnect.
    public var isLive: Bool { channel != nil }
    /// What streamlink opens. Channels get a clean URL, which also covers popout and embed links.
    public var playbackURL: String { channel?.url ?? original }
    /// For iina-stream-chat-url. mpv splits the option at commas.
    public var chatURL: String { playbackURL.replacingOccurrences(of: ",", with: "%2C") }
    public var fallbackTitle: String { channel?.name ?? original }
}
