import Foundation

/// What the user has chosen. Sparkle keeps the choices about updates itself.
public struct Preferences {
    private let defaults: UserDefaults

    public init(_ defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// The qualities offered as a fixed default, from best to worst.
    public static let qualities = ["best", "1080p60", "1080p", "720p60", "720p", "480p", "360p", "160p", "audio_only"]

    /// nil: the quality picked last.
    public var fixedQuality: String? {
        get { defaults.string(forKey: "defaultQuality").flatMap { Self.qualities.contains($0) ? $0 : nil } }
        nonmutating set { defaults.set(newValue, forKey: "defaultQuality") }
    }

    /// The quality picked last, if it was not the preselected one.
    public var lastQuality: String? { defaults.string(forKey: "lastQuality") }

    /// The recommendation of iina-stream-chat, which also disappears once the plugin is installed.
    public var showsChatTip: Bool {
        get { defaults.object(forKey: "showsChatTip") as? Bool ?? true }
        nonmutating set { defaults.set(newValue, forKey: "showsChatTip") }
    }

    /// Whether the best quality will be preselected, whatever the stream offers.
    public var prefersBest: Bool { [nil, "best"].contains(fixedQuality ?? lastQuality) }

    /// The quality to preselect in `available`, which must be sorted from best to worst.
    public func preselected(from available: [Quality]) -> Quality? {
        let wanted = fixedQuality ?? lastQuality
        return Qualities.preselected(from: available, last: wanted == "best" ? nil : wanted)
    }

    /// Remembers a quality that was picked by hand. With a fixed quality, it counts for that stream only.
    /// A preselected one doesn't count: one stream with low qualities would lower the choice for good.
    public func picked(_ quality: String, preselected: String?) {
        if fixedQuality == nil, quality != preselected { defaults.set(quality, forKey: "lastQuality") }
    }
}
