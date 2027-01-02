import Foundation

/// A stream name reported by streamlink, ranked the way people compare qualities.
public struct Quality: Equatable, Hashable, Comparable {
    public let name: String
    /// 2 = video with a known height, 1 = named quality ("source", "live"), 0 = audio only.
    let kind: Int
    let height: Int
    let fps: Int

    public init(_ name: String) {
        self.name = name
        if let match = name.wholeMatch(of: /(\d+)p(\d+)?(?:[_+].*)?/), let height = Int(match.1) {
            kind = 2
            self.height = height
            fps = match.2.flatMap { Int($0) } ?? 30
        } else {
            kind = name.hasPrefix("audio") ? 0 : 1
            height = 0
            fps = 0
        }
    }

    var isVideoWithHeight: Bool { kind == 2 }
    private var rank: (Int, Int, Int) { (kind, height, fps) }

    public static func < (a: Quality, b: Quality) -> Bool {
        a.rank == b.rank ? a.name < b.name : a.rank < b.rank
    }

    /// The name without an fps of 30, which sites leave out or not.
    var limits: (lowest: String, highest: String) { ("\(height)p\(fps == 30 ? "" : "\(fps)")", "\(height)p\(fps)") }

    func isAtMost(_ other: Quality) -> Bool { rank <= other.rank }
}

public enum Qualities {
    /// Real qualities from best to worst, without streamlink's aliases and alternative copies.
    public static func sorted(_ names: some Sequence<String>) -> [Quality] {
        names.filter {
            !["best", "worst", "best-unfiltered", "worst-unfiltered"].contains($0)
                && $0.firstMatch(of: /_alt\d*$/) == nil
        }
        .map(Quality.init)
        .sorted(by: >)
    }

    /// The quality to preselect in `available`, which must be sorted from best to worst.
    public static func preselected(from available: [Quality], last: String?, otherwise: MissingQuality = .lower) -> Quality? {
        guard let last else { return available.first }
        if let same = available.first(where: { $0.name == last }) { return same }
        let wanted = Quality(last)
        let video = available.filter(\.isVideoWithHeight)
        guard wanted.isVideoWithHeight, !video.isEmpty else { return available.first }
        switch otherwise {
        case .lower, .ask: return video.first { $0.isAtMost(wanted) } ?? video.last
        case .higher: return video.last { wanted.isAtMost($0) } ?? video.first
        case .best: return available.first
        }
    }
}

/// What to play if a stream doesn't have the wanted quality.
public enum MissingQuality: String, CaseIterable {
    case lower, higher, best, ask
}

/// A quality in streamlink's words. It picks the first of `streams` that exists, so the list isn't needed first.
public struct QualityRequest: Equatable {
    public let name: String
    public let streams: String
    public let options: [String]

    public static let best = QualityRequest("best")

    /// This quality and no other one.
    public init(_ name: String) {
        self.name = name
        streams = name
        options = []
    }

    public init(_ name: String, otherwise: MissingQuality) {
        self.name = name
        let quality = Quality(name)
        switch otherwise {
        case _ where name == "best", .ask:
            (streams, options) = (name, [])
        case .lower where quality.isVideoWithHeight:
            // Without the higher ones, "best" is the next lower one. If nothing is left, streamlink has only the
            // "unfiltered" names.
            (streams, options) = ("\(name),best,worst-unfiltered", ["--stream-sorting-excludes", ">\(quality.limits.highest)"])
        case .higher where quality.isVideoWithHeight:
            (streams, options) = ("\(name),worst,best-unfiltered", ["--stream-sorting-excludes", "<\(quality.limits.lowest)"])
        default:
            (streams, options) = ("\(name),best", [])
        }
    }
}
