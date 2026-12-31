import AppKit

let timestamp: DateFormatter = {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
    return formatter
}()

func log(_ message: String) {
    print("\(timestamp.string(from: Date())) \(message)")
}

func seconds(_ interval: TimeInterval) -> String {
    "\(Int(interval.rounded())) s"
}

/// Watches Airfoil's AirPlay sessions and reconnects the rooms that never start playing.
@MainActor
final class Watcher {
    private let dryRun: Bool
    private let sonos = SonosClient()
    private var rooms: [AirPlaySession: Room] = [:]
    private var skippedAddresses: Set<String> = []
    private var isReconnecting = false
    private var isStopping = false

    init(dryRun: Bool) {
        self.dryRun = dryRun
    }

    /// Ends the process, but not in the middle of a reconnect, which would leave the room off.
    func stop() {
        if isReconnecting { isStopping = true } else { exit(0) }
    }

    func run() async {
        // Airfoil is an LSUIElement app, so NSWorkspace posts no launch notification for it. The list
        // of running applications does include it.
        let (changes, signal) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        let observation = NSWorkspace.shared.observe(\.runningApplications) { _, _ in signal.yield() }
        defer { observation.invalidate() }

        var change = changes.makeAsyncIterator()
        var isFirst = true
        while true {
            if let airfoil = Airfoil.running() {
                log("watching Airfoil (pid \(airfoil.pid))")
                await reportPermission(airfoil)
                await watch(airfoil, wasRunning: isFirst)
                log("Airfoil quit")
                // macOS can list the process for a moment after it has gone.
                try? await Task.sleep(for: .seconds(2))
            } else {
                if isFirst { log("waiting for Airfoil to start") }
                await change.next()
            }
            isFirst = false
        }
    }

    /// Returns when this Airfoil process has quit.
    private func watch(_ airfoil: Airfoil, wasRunning: Bool) async {
        var tracker = RoomTracker(airfoilWasRunning: wasRunning)
        while airfoil.isRunning {
            if let open = Connections.airPlaySessions(of: airfoil.pid) {
                tracker.update(open: checkable(open), now: uptime())
                rooms = rooms.filter { open.contains($0.key) }
            }
            // One room at a time. The others are read again before their turn.
            var stuck: AirPlaySession?
            for (session, reading) in await read(tracker.sessionsToRead(now: uptime())) {
                guard let event = tracker.record(reading, for: session, now: uptime()), let room = reading?.room
                else { continue }
                if case .stuck = event { stuck = stuck ?? session } else { report(event, room) }
            }
            if let stuck { await reconnect(stuck, airfoil, &tracker) }
            try? await Task.sleep(for: .seconds(tracker.delayUntilNextPoll(now: uptime())))
        }
    }

    private func reconnect(_ session: AirPlaySession, _ airfoil: Airfoil, _ tracker: inout RoomTracker) async {
        let permission = await airfoil.requestPermission()
        // Reading the other rooms or answering the permission prompt takes time, in which this room may
        // have started.
        guard let reading = await read([session]).first?.1,
              let event = tracker.record(reading, for: session, now: uptime())
        else { return }
        let room = reading.room
        guard case .stuck(let watchedFor, let attempt) = event else {
            report(event, room)
            return
        }
        log("\(room.name): stuck, connected but not playing after \(seconds(watchedFor))")
        if case .denied = permission {
            log("\(room.name): not reconnected, macOS does not allow this helper to control Airfoil")
            tracker.leaveAlone(session)
            return
        }
        let progress = "attempt \(attempt) of \(tracker.limits.maxAttempts)"
        do {
            let speaker = try airfoil.speaker(for: room)
            if dryRun {
                let isConnected = try airfoil.isConnected(speaker)
                log("\(room.name): dry run, "
                    + (isConnected ? "would reconnect it (\(progress))" : "Airfoil shows it as off, would leave it"))
                tracker.leaveAlone(session)
                return
            }

            isReconnecting = true
            let reconnector = Reconnector(
                airfoil: airfoil,
                openSessions: { Connections.airPlaySessions(of: airfoil.pid) ?? (airfoil.isRunning ? [session] : nil) },
                uptime: uptime,
                pause: { try? await Task.sleep(for: .seconds($0)) }
            )
            let outcome = await reconnector.reconnect(speaker, session: session)
            isReconnecting = false
            report(outcome, room, progress)
            if isStopping { exit(0) }
            if outcome == .alreadyDisconnected {
                tracker.leaveAlone(session)
            } else {
                tracker.countAttempt(room, on: session)
            }
        } catch {
            tracker.countAttempt(room, on: session)
            log("\(room.name): not reconnected (\(progress)): \(error)")
        }
    }

    /// Leaves out speakers on the Mac's own network, where a request would bring up a second macOS
    /// permission prompt.
    private func checkable(_ open: Set<AirPlaySession>) -> Set<AirPlaySession> {
        open.filter { session in
            guard Connections.isOnOwnNetwork(session.address) else { return true }
            if skippedAddresses.insert(session.address).inserted {
                log("\(session.address): on this Mac's own network, not checked")
            }
            return false
        }
    }

    private func read(_ sessions: [AirPlaySession]) async -> [(AirPlaySession, RoomReading?)] {
        let sonos = sonos
        let known = rooms
        var readings: [(AirPlaySession, RoomReading?)] = []
        await withTaskGroup(of: (AirPlaySession, RoomReading?).self) { group in
            for session in sessions {
                group.addTask {
                    var room = known[session]
                    if room == nil { room = await sonos.room(at: session.address) }
                    guard let room, let state = await sonos.state(at: session.address) else { return (session, nil) }
                    return (session, RoomReading(room: room, state: state))
                }
            }
            for await reading in group { readings.append(reading) }
        }
        for case (let session, let reading?) in readings { rooms[session] = reading.room }
        return readings.sorted { $0.0.localPort < $1.0.localPort }
    }

    private func reportPermission(_ airfoil: Airfoil) async {
        switch await airfoil.requestPermission() {
        case .allowed, .airfoilQuit: break
        case .denied:
            log("macOS does not allow this helper to control Airfoil, so stuck rooms are only logged; "
                + "turn it on in System Settings > Privacy & Security > Automation")
        case .unknown(let status): log("could not check the permission to control Airfoil (error \(status))")
        }
    }

    private func report(_ event: RoomTracker.Event, _ room: Room) {
        switch event {
        case .playing(let after?): log("\(room.name): playing, \(seconds(after)) after it connected")
        case .playing(nil): log("\(room.name): playing")
        case .gaveUp(let attempts):
            log("\(room.name): gave up after \(attempts) failed attempts, until it plays or Airfoil restarts")
        case .stoppedAfterStarting: log("\(room.name): stopped after it had started, leaving it alone")
        case .followsAnotherRoom: log("\(room.name): follows another room, leaving it alone")
        case .stuck: break
        }
    }

    private func report(_ outcome: Reconnector.Outcome, _ room: Room, _ progress: String) {
        func because(_ problem: String?) -> String { problem.map { ": \($0)" } ?? "" }
        switch outcome {
        case .reconnected: log("\(room.name): reconnected (\(progress))")
        case .alreadyDisconnected: log("\(room.name): turned off in the meantime, leaving it alone")
        case .notTried(let problem): log("\(room.name): not reconnected (\(progress)): \(problem)")
        case .noNewSession(let problem):
            log("\(room.name): Airfoil shows it as connected but made no new connection "
                + "(\(progress))\(because(problem))")
        case .leftDisconnected(let problem):
            log("\(room.name): Airfoil did not connect it again, check whether it is on "
                + "(\(progress))\(because(problem))")
        case .airfoilQuit: log("\(room.name): Airfoil quit during the reconnect")
        }
    }

    private func uptime() -> TimeInterval {
        ProcessInfo.processInfo.systemUptime
    }

    /// Prints one line per AirPlay session. Needs no permission to control Airfoil.
    static func printStatus() async {
        guard let airfoil = Airfoil.running(), let open = Connections.airPlaySessions(of: airfoil.pid) else {
            print("Airfoil is not running")
            return
        }
        if open.isEmpty { print("Airfoil has no AirPlay speaker connected") }
        let sonos = SonosClient()
        for session in open.sorted(by: { $0.localPort < $1.localPort }) {
            var line = "\(session.address) (local port \(session.localPort)): "
            if Connections.isOnOwnNetwork(session.address) {
                line += "on this Mac's own network, not checked"
            } else if let room = await sonos.room(at: session.address) {
                line += "\(room.name): "
                switch await sonos.state(at: session.address) {
                case .playing: line += "PLAYING"
                case .stopped(let source): line += "STOPPED, source: \(source.isEmpty ? "none" : source)"
                case .other(let state): line += state
                case nil: line += "state unreadable"
                }
            } else {
                line += "not a Sonos speaker or not reachable"
            }
            print(line)
        }
    }
}
