import Foundation

@MainActor
protocol SpeakerControl {
    func isConnected(_ speaker: String) throws -> Bool
    func connect(_ speaker: String) throws
    func disconnect(_ speaker: String) throws
}

/// Disconnects one speaker in Airfoil and connects it again.
@MainActor
struct Reconnector {
    enum Outcome: Equatable {
        case reconnected(AirPlaySession)
        /// The speaker was connected again before the app asked for it.
        case connectedByHand
        /// Airfoil no longer had this session, so nothing was touched.
        case alreadyDisconnected
        /// Airfoil could not say whether the speaker is connected, so nothing was touched.
        case notTried(String)
        /// Airfoil shows the speaker as connected, but no new session was seen.
        case noNewSession(String?)
        /// Airfoil doesn't show the speaker as connected. It was just asked to connect it once more.
        case leftDisconnected(String?)
        case airfoilQuit
    }

    /// The shortest time between the disconnect and the new connection, even in a hurry.
    static let shortestPause: TimeInterval = 3
    /// Seconds after which an unanswered connect is sent again.
    static let retryInterval: TimeInterval = 10
    /// Seconds after the pause in which the speaker has to be connected again.
    static let deadline: TimeInterval = 30

    let airfoil: any SpeakerControl
    /// The open AirPlay sessions, nil once Airfoil has quit.
    let openSessions: () -> Set<AirPlaySession>?
    let uptime: () -> TimeInterval
    let sleep: (TimeInterval) async -> Void
    /// Whether to cut the pause short, because the user quit the app or turned reconnecting off.
    let isInHurry: () -> Bool

    /// Leaves the speaker off for `pause` seconds in between.
    func reconnect(_ speaker: String, session: AirPlaySession, pause: TimeInterval) async -> Outcome {
        guard let earlier = openSessions() else { return .airfoilQuit }
        do {
            guard try airfoil.isConnected(speaker), earlier.contains(session) else { return .alreadyDisconnected }
        } catch {
            return .notTried("\(error)")
        }

        // A failed disconnect may still have been carried out, for example when only the reply timed
        // out. So from here on every path but Airfoil quitting ends with the speaker connected or
        // with a connect sent.
        var problem: String?
        do { try airfoil.disconnect(speaker) } catch { problem = "\(error)" }
        let connectAt = uptime() + pause
        let giveUpAt = connectAt + Self.deadline
        await sleep(min(pause, Self.shortestPause))

        var connectSentAt: TimeInterval?
        while true {
            guard let open = openSessions() else { return .airfoilQuit }
            // While the old session is open, the disconnect may still be coming and take the new one along.
            if !open.contains(session),
               let opened = open.first(where: { $0.address == session.address && !earlier.contains($0) }) {
                return connectSentAt == nil ? .connectedByHand : .reconnected(opened)
            }

            let isLastTry = uptime() >= giveUpAt
            let connectIsDue = connectSentAt.map { uptime() - $0 >= Self.retryInterval }
                ?? (uptime() >= connectAt || isInHurry())
            if connectIsDue || isLastTry {
                let isConnected = (try? airfoil.isConnected(speaker)) == true
                if !isConnected {
                    do { try airfoil.connect(speaker) } catch { problem = "\(error)" }
                    connectSentAt = uptime()
                }
                if isLastTry { return isConnected ? .noNewSession(problem) : .leftDisconnected(problem) }
            }
            await sleep(0.5)
        }
    }
}
