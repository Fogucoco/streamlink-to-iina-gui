import Foundation

/// Decides when IINA may be brought to the front and when this app's window may close.
///
/// An active process is not enough: IINA is active before its window exists, and when the last window on
/// screen closes at that moment, macOS can give the focus back to the browser.
public struct HandoverPlan {
    public enum Step: Equatable {
        case wait
        case activate
        case finish(Outcome)
    }

    public enum Outcome: Equatable {
        /// IINA is in front and has a window.
        case inFront
        /// The user has moved on to another app, which must not be interrupted.
        case userMovedOn
        case timedOut
    }

    /// What is on the screen right now.
    public struct Screen {
        let appIsActive, playerIsActive, playerHasWindow: Bool

        public init(appIsActive: Bool, playerIsActive: Bool, playerHasWindow: Bool) {
            self.appIsActive = appIsActive
            self.playerIsActive = playerIsActive
            self.playerHasWindow = playerHasWindow
        }
    }

    /// How long IINA may take to open its window. After that it is activated without one.
    static let windowLimit: TimeInterval = 3
    static let limit: TimeInterval = 5
    /// IINA must stay in front this long, because its first activation may not last.
    static let settling: TimeInterval = 0.3
    /// For macOS to react to a request before it is repeated.
    static let patience: TimeInterval = 0.5

    private let start: Date
    private var lastRequest: Date?
    private var inFrontSince: Date?
    private var nobodySince: Date?

    public init(start: Date) { self.start = start }

    public mutating func next(_ screen: Screen, at now: Date) -> Step {
        let elapsed = now.timeIntervalSince(start)
        guard elapsed < Self.limit else { return .finish(.timedOut) }

        if screen.playerIsActive {
            nobodySince = nil
            guard screen.playerHasWindow else {
                inFrontSince = nil
                return .wait
            }
            let since = inFrontSince ?? now
            inFrontSince = since
            return now.timeIntervalSince(since) >= Self.settling ? .finish(.inFront) : .wait
        }
        inFrontSince = nil

        guard screen.appIsActive else {
            // For a moment neither app is active while macOS switches between them.
            let since = nobodySince ?? now
            nobodySince = since
            return now.timeIntervalSince(since) >= Self.patience ? .finish(.userMovedOn) : .wait
        }
        nobodySince = nil

        guard screen.playerHasWindow || elapsed >= Self.windowLimit else { return .wait }
        if let lastRequest, now.timeIntervalSince(lastRequest) < Self.patience { return .wait }
        lastRequest = now
        return .activate
    }
}
