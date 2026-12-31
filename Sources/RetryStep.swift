import Foundation

/// How the app paces its attempts at one room: five quick ones, then one about every 15 seconds, then
/// one a minute. The later ones leave the room off for longer, in case a short pause isn't enough.
struct RetryStep: Equatable {
    static let quickAttempts = 5
    /// About five minutes' worth. A room gets no more than these when the app is not to retry forever.
    static let limit = 20

    /// Seconds the last connection gets to start playing before this attempt.
    let patience: TimeInterval
    /// Seconds between the disconnect and the new connection.
    let pause: TimeInterval

    init(attempt: Int) {
        switch attempt {
        case ...Self.quickAttempts: (patience, pause) = (3, 3)
        case ...Self.limit: (patience, pause) = (5, 10)
        default: (patience, pause) = (50, 10)
        }
    }

    /// A room that stays stuck for days must not fill the log.
    static func isLogged(attempt: Int) -> Bool {
        attempt <= limit || attempt.isMultiple(of: 60)
    }
}
