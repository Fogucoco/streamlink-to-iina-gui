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
    public static func preselected(from available: [Quality], last: String?) -> Quality? {
        guard let last else { return available.first }
        if let same = available.first(where: { $0.name == last }) { return same }
        let wanted = Quality(last)
        let video = available.filter(\.isVideoWithHeight)
        guard wanted.isVideoWithHeight, !video.isEmpty else { return available.first }
        return video.first { $0.isAtMost(wanted) } ?? video.last
    }
}
