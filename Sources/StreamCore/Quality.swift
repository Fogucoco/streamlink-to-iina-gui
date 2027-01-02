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

    /// Sites write "160p" or "160p30" for the same quality. People see the short name.
    public var shortName: String { name.replacing(/^(\d+p)30$/) { String($0.1) } }

    /// "720p" and "60 fps" for "720p60". 30 is usual, so it is left out.
    public var parts: (name: String, fps: String?) {
        guard name.wholeMatch(of: /\d+p\d*/) != nil else { return (name, nil) }
        return ("\(height)p", fps == 30 ? nil : "\(fps) fps")
    }

    /// The other way to write the same quality.
    var twin: String? {
        if let match = name.wholeMatch(of: /(\d+p)30/) { return String(match.1) }
        return name.wholeMatch(of: /\d+p/) == nil ? nil : name + "30"
    }

    public func isSame(as other: Quality) -> Bool { name == other.name || twin == other.name }

    /// The settings have only heights: "720p" means 720p60 if there is one.
    private var isAnyFps: Bool { name.wholeMatch(of: /\d+p/) != nil }

    /// Whether this is what the user has asked for, and not a replacement.
    public func satisfies(_ wanted: Quality) -> Bool {
        wanted.isAnyFps ? isVideoWithHeight && height == wanted.height : isSame(as: wanted)
    }

    /// Every name that satisfies a height, the best one first.
    var names: [String] { isAnyFps ? ["60", "50", "48", "", "30", "25", "24"].map { name + $0 } : [name] }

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
    /// `isExact`: "720p" was picked from a list and is better than 720p60. In the settings it means any frame rate.
    public static func preselected(from available: [Quality], last: String?, otherwise: MissingQuality = .lower,
                                   isExact: Bool = false) -> Quality? {
        guard let last else { return available.first }
        let wanted = Quality(last)
        if isExact, let same = available.first(where: { $0.isSame(as: wanted) }) { return same }
        if let same = available.first(where: { $0.satisfies(wanted) }) { return same }
        let video = available.filter(\.isVideoWithHeight)
        guard wanted.isVideoWithHeight, !video.isEmpty else { return available.first }
        // The same picture with another frame rate is closer than any other height.
        if let sameHeight = video.first(where: { $0.height == wanted.height }) { return sameHeight }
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

    /// Another quality may be played instead.
    public let hasReplacement: Bool

    /// This quality and no other one.
    public init(_ name: String) {
        self.name = name
        streams = name
        options = []
        hasReplacement = false
    }

    /// `name` is one of `Preferences.qualities`.
    public init(_ name: String, otherwise: MissingQuality) {
        self.name = name
        let quality = Quality(name)
        let names = quality.names.joined(separator: ",")
        hasReplacement = name != "best" && otherwise != .ask
        switch otherwise {
        case _ where name == "best", .ask:
            (streams, options) = (names, [])
        case .lower where quality.isVideoWithHeight:
            // Without the higher ones, "best" is the next lower one. If nothing is left, streamlink has only the
            // "unfiltered" names. Its plugin for YouTube sorts names with a frame rate separately, and a limit
            // counts only for names of its own kind, so there are two. In the second one, 1 is the lowest frame
            // rate: other plugins add it to the height, and 480p60 would let 540p through.
            (streams, options) = ("\(names),best,worst-unfiltered", ["--stream-sorting-excludes", ">\(name),>\(name)1"])
        case .higher where quality.isVideoWithHeight:
            (streams, options) = ("\(names),worst,best-unfiltered", ["--stream-sorting-excludes", "<\(name),<\(name)1"])
        default:
            (streams, options) = ("\(names),best", [])
        }
    }
}
