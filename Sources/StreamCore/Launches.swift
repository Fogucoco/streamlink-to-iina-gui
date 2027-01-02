import Foundation

/// When the streams of each channel were started, for the order of the favorites. Only the last 30 days are kept.
public struct Launches {
    static let period: TimeInterval = 30 * 24 * 3600
    private static let key = "launches"
    private let defaults: UserDefaults
    private var times: [String: [Date]]

    public init(_ defaults: UserDefaults = .standard) {
        self.defaults = defaults
        times = defaults.dictionary(forKey: Self.key) as? [String: [Date]] ?? [:]
    }

    public mutating func add(_ channel: Channel, at now: Date = Date()) {
        times[channel.url, default: []].append(now)
        times = times.mapValues { $0.filter { Self.isRecent($0, now) } }.filter { !$0.value.isEmpty }
        defaults.set(times, forKey: Self.key)
    }

    public func count(_ channel: Channel, at now: Date = Date()) -> Int {
        times[channel.url]?.filter { Self.isRecent($0, now) }.count ?? 0
    }

    public mutating func reset() {
        times = [:]
        defaults.removeObject(forKey: Self.key)
    }

    private static func isRecent(_ time: Date, _ now: Date) -> Bool { now.timeIntervalSince(time) < period }
}
