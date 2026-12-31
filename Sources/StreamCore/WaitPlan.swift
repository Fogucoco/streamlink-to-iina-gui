import Foundation

/// When to look for a stream that has gone offline. Keeps the number of requests low, also when
/// somebody keeps pressing "Try Now", so that the site has no reason to block the user.
public struct WaitPlan {
    /// Why the last check found nothing to play.
    public enum Outcome: Equatable {
        case offline, connectionFailed, rateLimited

        /// nil: waiting can't help, for example when streamlink is gone.
        public init?(_ failure: Failure) {
            switch failure {
            case .offline, .qualityGone:
                self = .offline
            case .streamlink(let text):
                self = text.contains("429") || text.localizedCaseInsensitiveContains("too many requests")
                    ? .rateLimited : .connectionFailed
            default:
                return nil
            }
        }
    }

    /// A restart of the streaming software takes a minute or two, one of the computer up to ten.
    public static let limit: TimeInterval = 15 * 60
    static let quickPhase: TimeInterval = 3 * 60
    static let manualPauses: [TimeInterval] = [5, 10, 20, 30]
    static let manualMemory: TimeInterval = 2 * 60

    private let start: Date
    private var presses: [Date] = []
    /// When the next check runs by itself.
    public private(set) var nextCheck: Date
    /// When "Try Now" may be used again.
    public private(set) var manualFrom: Date

    public init(start: Date) {
        self.start = start
        nextCheck = start
        manualFrom = start
    }

    public var end: Date { start.addingTimeInterval(Self.limit) }

    /// Call when a check is over. Returns false when it is time to give up.
    public mutating func checkFinished(_ outcome: Outcome, at now: Date) -> Bool {
        guard now < end else { return false }
        if outcome == .rateLimited {
            nextCheck = now.addingTimeInterval(120)
            manualFrom = nextCheck
            return true
        }
        nextCheck = now.addingTimeInterval(now.timeIntervalSince(start) < Self.quickPhase ? 15 : 30)
        presses.removeAll { now.timeIntervalSince($0) > Self.manualMemory }
        manualFrom = now.addingTimeInterval(Self.manualPauses[min(presses.count, Self.manualPauses.count - 1)])
        return true
    }

    /// Returns whether a check by hand may start now, and counts it.
    public mutating func pressTryNow(at now: Date) -> Bool {
        guard now >= manualFrom else { return false }
        presses.append(now)
        return true
    }
}
