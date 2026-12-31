import Foundation

/// One AirPlay connection from Airfoil to a speaker. Every reconnect gets a new local port.
struct AirPlaySession: Hashable, Sendable {
    let localPort: UInt16
    let address: String
}

struct Room: Hashable, Sendable {
    /// Twelve uppercase hex digits, the form Airfoil's speaker ids start with.
    let mac: String
    let name: String
}

struct RoomReading: Equatable, Sendable {
    /// `source` is the room's CurrentURI, empty when nothing is loaded.
    enum State: Equatable, Sendable {
        case playing(source: String)
        case stopped(source: String)
        case other(String)
    }

    let room: Room
    let state: State
}

/// Decides from repeated readings which AirPlay sessions failed to start. Times are seconds of
/// system uptime, which stands still while the Mac sleeps.
struct RoomTracker {
    struct Limits {
        /// How long a session must have been watched before it can count as stuck.
        var grace: TimeInterval = 8
        var stoppedReadings = 3
        var maxAttempts = 3
        /// How long after connecting a session is read on every poll rather than now and then.
        var closeWatch: TimeInterval = 60
        var closeInterval: TimeInterval = 1
        var slowInterval: TimeInterval = 15
        var idleInterval: TimeInterval = 2
    }

    enum Event: Equatable {
        /// `after` is nil for a session that was already open when tracking began. `wasFixed` tells
        /// whether the room plays because it was reconnected.
        case playing(after: TimeInterval?, wasFixed: Bool)
        /// Reported on every reading until the caller reconnects the room or leaves it alone.
        case stuck(watchedFor: TimeInterval, attempt: Int)
        case gaveUp(attempts: Int)
        /// Stopped with Airfoil's own stream loaded, so the session did start.
        case stoppedAfterStarting
        case followsAnotherRoom
        /// Reported once for a session that has never been read by the end of the close watch.
        case unreadable
    }

    private enum Phase {
        case waiting
        /// Still read now and then, so that the room gets its attempts back once it plays.
        case leftAlone
        case played
    }

    private struct Session {
        let firstSeen: TimeInterval
        let openedBefore: Bool
        var phase = Phase.waiting
        var stoppedInARow = 0
        var lastRead: TimeInterval?
        /// Whether the room has answered, or its silence has been reported.
        var isAccountedFor = false
    }

    let limits: Limits
    private var sessions: [AirPlaySession: Session] = [:]
    private var attempts: [String: Int] = [:]
    /// Sessions that an attempt opened and that have neither played nor been given up on.
    private var reconnected: Set<AirPlaySession> = []
    private var sawFirstUpdate: Bool

    /// Pass `airfoilWasRunning` when Airfoil was up before tracking began, so sessions in the first
    /// update may be older than they look.
    init(limits: Limits = Limits(), airfoilWasRunning: Bool) {
        self.limits = limits
        sawFirstUpdate = !airfoilWasRunning
    }

    mutating func update(open: Set<AirPlaySession>, now: TimeInterval) {
        sessions = sessions.filter { open.contains($0.key) }
        reconnected.formIntersection(open)
        for session in open where sessions[session] == nil {
            sessions[session] = Session(firstSeen: now, openedBefore: !sawFirstUpdate)
        }
        sawFirstUpdate = true
    }

    func sessionsToRead(now: TimeInterval) -> [AirPlaySession] {
        sessions.filter { isDue($0.value, now: now) }.keys.sorted { $0.localPort < $1.localPort }
    }

    func delayUntilNextPoll(now: TimeInterval) -> TimeInterval {
        sessions.values.contains { isWatchedClosely($0, now: now) } ? limits.closeInterval : limits.idleInterval
    }

    /// Records one reading, nil when the room could not be read, and returns what it means.
    mutating func record(_ reading: RoomReading?, for key: AirPlaySession, now: TimeInterval) -> Event? {
        guard var session = sessions[key], session.phase != .played else { return nil }
        defer { sessions[key] = session }
        session.lastRead = now

        guard let reading else {
            session.stoppedInARow = 0
            guard !session.isAccountedFor, now - session.firstSeen >= limits.closeWatch else { return nil }
            session.isAccountedFor = true
            return .unreadable
        }
        session.isAccountedFor = true
        switch reading.state {
        case .playing(let source) where source.contains("airplay:"):
            session.phase = .played
            attempts[reading.room.mac] = nil
            let wasFixed = reconnected.remove(key) != nil
            return .playing(after: session.openedBefore ? nil : now - session.firstSeen, wasFixed: wasFixed)

        // Playing something else says nothing about this session, whose start may still have failed.
        case .playing, .other:
            session.stoppedInARow = 0
            return nil

        case .stopped(let source):
            guard session.phase == .waiting else { return nil }
            session.stoppedInARow += 1
            let watchedFor = now - session.firstSeen
            guard watchedFor >= limits.grace, session.stoppedInARow >= limits.stoppedReadings else { return nil }
            if source.contains("airplay:") {
                session.phase = .leftAlone
                return .stoppedAfterStarting
            }
            // "x-rincon:" names the room this one follows. "x-rincon-queue:" is the room's own queue.
            if source.hasPrefix("x-rincon:") {
                session.phase = .leftAlone
                return .followsAnotherRoom
            }
            let used = attempts[reading.room.mac, default: 0]
            guard used < limits.maxAttempts else {
                session.phase = .leftAlone
                reconnected.remove(key)
                return .gaveUp(attempts: used)
            }
            return .stuck(watchedFor: watchedFor, attempt: used + 1)
        }
    }

    /// Counts one try at reconnecting `room`. The count returns to zero once the room plays. If the
    /// session survived the try, it needs a new run of stopped readings before it is stuck again.
    /// `opened` is the session the try gave the room, if any.
    mutating func countAttempt(_ room: Room, on key: AirPlaySession, opened: AirPlaySession?) {
        attempts[room.mac, default: 0] += 1
        sessions[key]?.stoppedInARow = 0
        if let opened { reconnected.insert(opened) }
    }

    mutating func leaveAlone(_ key: AirPlaySession) {
        sessions[key]?.phase = .leftAlone
    }

    private func isWatchedClosely(_ session: Session, now: TimeInterval) -> Bool {
        session.phase == .waiting && now - session.firstSeen < limits.closeWatch
    }

    private func isDue(_ session: Session, now: TimeInterval) -> Bool {
        guard session.phase != .played else { return false }
        guard let lastRead = session.lastRead, !isWatchedClosely(session, now: now) else { return true }
        return now - lastRead >= limits.slowInterval
    }
}
