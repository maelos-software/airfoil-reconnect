import AppKit

/// Watches Airfoil's AirPlay sessions and reconnects the rooms that never start playing.
@MainActor
final class Watcher {
    private static let isOnKey = "reconnectsStuckRooms"
    private static let retriesForeverKey = "retriesForever"

    private(set) var overview = Overview() {
        didSet { if overview != oldValue { onChange() } }
    }
    var onChange: () -> Void = {}
    /// Called once the reconnect in progress is over. Quitting before that would leave the room off.
    var afterReconnect: (() -> Void)?

    private let dryRun: Bool
    private let sonos = SonosClient()
    private var airfoil: Airfoil?
    private var tracker = RoomTracker(airfoilWasRunning: false)
    private var open: Set<AirPlaySession> = []
    private var answers: [AirPlaySession: SonosClient.Answer] = [:]
    private var rooms: [AirPlaySession: Room] = [:]
    private var gaveUp: Set<AirPlaySession> = []
    /// Stuck sessions that were only logged, so that each is logged once.
    private var onlyLogged: Set<AirPlaySession> = []

    init(dryRun: Bool) {
        self.dryRun = dryRun
        UserDefaults.standard.register(defaults: [Self.isOnKey: true, Self.retriesForeverKey: true])
        overview.isOn = dryRun || UserDefaults.standard.bool(forKey: Self.isOnKey)
        overview.retriesForever = UserDefaults.standard.bool(forKey: Self.retriesForeverKey)
    }

    func setOn(_ isOn: Bool) {
        UserDefaults.standard.set(isOn, forKey: Self.isOnKey)
        overview.isOn = isOn
        onlyLogged = []
        showRooms()
        log("reconnecting turned \(isOn ? "on" : "off")")
    }

    func setRetriesForever(_ isOn: Bool) {
        UserDefaults.standard.set(isOn, forKey: Self.retriesForeverKey)
        overview.retriesForever = isOn
        tracker.retriesForever = isOn
        showRooms()
        log("retrying forever turned \(isOn ? "on" : "off")")
    }

    /// Reads every connected room, for a menu that is being looked at. Rooms that have played are not
    /// read otherwise.
    func refresh() async {
        guard let airfoil else { return }
        if overview.mayControlAirfoil == false { await requestPermission(airfoil) }
        for (session, answer) in await read(Array(open)) { record(answer, for: session) }
        showRooms()
    }

    func run() async {
        Connections.requestLocalNetworkAccess()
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
                tracker = RoomTracker(retriesForever: overview.retriesForever, airfoilWasRunning: isFirst)
                self.airfoil = airfoil
                overview.airfoilIsRunning = true
                await requestPermission(airfoil)
                await watch(airfoil)
                log("Airfoil quit")
                self.airfoil = nil
                open = []
                forgetClosed()
                overview.airfoilIsRunning = false
                showRooms()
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
    private func watch(_ airfoil: Airfoil) async {
        // App Nap would stretch the polls and the pause within a reconnect, since the app has no window.
        let activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep, reason: "Watching the speakers Airfoil plays to"
        )
        defer { ProcessInfo.processInfo.endActivity(activity) }

        while airfoil.isRunning {
            if let sessions = Connections.airPlaySessions(of: airfoil.pid) {
                open = sessions
                forgetClosed()
                tracker.update(open: sessions, now: uptime())
            }
            var stuck: [AirPlaySession] = []
            for (session, answer) in await read(tracker.sessionsToRead(now: uptime())) {
                if case .stuck = record(answer, for: session) { stuck.append(session) }
            }
            showRooms()
            // One room at a time, starting with the one that has had the fewest tries. The others are
            // read again before their turn.
            if let first = stuck.min(by: { attempts(for: $0) < attempts(for: $1) }) {
                await requestPermission(airfoil)
                if let reason = reasonToOnlyLog {
                    for session in stuck { logOnly(session, reason) }
                } else {
                    await reconnect(first, airfoil)
                }
            }
            try? await Task.sleep(for: .seconds(tracker.delayUntilNextPoll(now: uptime())))
        }
    }

    private func attempts(for session: AirPlaySession) -> Int {
        rooms[session].map { tracker.attempts(for: $0) } ?? 0
    }

    private var reasonToOnlyLog: String? {
        if dryRun { return "dry run" }
        if !overview.isOn { return "reconnecting is turned off" }
        return overview.mayControlAirfoil == false ? "macOS does not allow this app to control Airfoil" : nil
    }

    private func logOnly(_ session: AirPlaySession, _ reason: String) {
        guard let room = rooms[session], onlyLogged.insert(session).inserted else { return }
        log("\(room.name): stuck, connected but not playing; not reconnected, \(reason)")
    }

    private func reconnect(_ session: AirPlaySession, _ airfoil: Airfoil) async {
        // Reading the other rooms or answering the permission prompt takes time, in which this room may
        // have started or the user may have turned reconnecting off.
        guard let answer = await read([session]).first?.1,
              case .stuck(let watchedFor, let attempt) = record(answer, for: session),
              case .reading(let reading) = answer,
              reasonToOnlyLog == nil,
              // Without the list of open sessions a new one can't be told from an old one, so wait for
              // the next poll. After that, a failed scan counts as no change.
              let earlier = Connections.airPlaySessions(of: airfoil.pid)
        else { return }
        let room = reading.room
        let progress = "attempt \(attempt)" + (overview.retriesForever ? "" : " of \(RetryStep.limit)")
        let isLogged = RetryStep.isLogged(attempt: attempt)
        if isLogged { log("\(room.name): stuck, connected but not playing after \(seconds(watchedFor))") }
        if attempt == RetryStep.limit + 1 {
            log("\(room.name): still stuck after \(attempt - 1) attempts, trying once a minute from now on "
                + "and logging one attempt an hour")
        }
        var opened: AirPlaySession?
        do {
            let speaker = try airfoil.speaker(for: room)
            overview.reconnecting = room
            showRooms()
            let reconnector = Reconnector(
                airfoil: airfoil,
                openSessions: { Connections.airPlaySessions(of: airfoil.pid) ?? (airfoil.isRunning ? earlier : nil) },
                uptime: uptime,
                sleep: { try? await Task.sleep(for: .seconds($0)) },
                isInHurry: { self.afterReconnect != nil || !self.overview.isOn }
            )
            let outcome = await reconnector.reconnect(
                speaker, session: session, pause: RetryStep(attempt: attempt).pause
            )
            overview.reconnecting = nil
            switch outcome {
            case .reconnected, .noNewSession, .notTried: if isLogged { report(outcome, room, progress) }
            // These end the attempts, so the log always says so.
            default: report(outcome, room, progress)
            }
            afterReconnect?()
            if case .reconnected(let new) = outcome { opened = new }
            if outcome == .alreadyDisconnected {
                tracker.leaveAlone(session)
                showRooms()
                return
            }
        } catch {
            if isLogged { log("\(room.name): not reconnected (\(progress)): \(error)") }
        }
        tracker.countAttempt(room, on: session, opened: opened, now: uptime())
        showRooms()
    }

    /// Passes an answer to the tracker, then logs and keeps what it means.
    @discardableResult
    private func record(_ answer: SonosClient.Answer, for session: AirPlaySession) -> RoomTracker.Event? {
        var reading: RoomReading?
        if case .reading(let read) = answer { reading = read }
        guard let event = tracker.record(reading, for: session, now: uptime()) else { return nil }
        let name = reading?.room.name ?? session.address
        switch event {
        case .playing(let after, let wasFixed):
            gaveUp.remove(session)
            log("\(name): playing" + (after.map { ", \(seconds($0)) after it connected" } ?? ""))
            if wasFixed { overview.lastFix = .init(room: name, date: Date()) }
        case .gaveUp(let attempts):
            gaveUp.insert(session)
            log("\(name): gave up after \(attempts) failed attempts, until it plays or Airfoil restarts")
        case .stoppedAfterStarting: log("\(name): stopped after it had started, leaving it alone")
        case .followsAnotherRoom: log("\(name): follows another room, leaving it alone")
        case .unreadable where answer == .none:
            log("\(name): no answer, check whether this app is allowed under "
                + "System Settings > Privacy & Security > Local Network")
        case .unreadable: break
        case .stuck: gaveUp.remove(session)
        }
        return event
    }

    private func report(_ outcome: Reconnector.Outcome, _ room: Room, _ progress: String) {
        func because(_ problem: String?) -> String { problem.map { ": \($0)" } ?? "" }
        switch outcome {
        case .reconnected: log("\(room.name): reconnected (\(progress))")
        case .connectedByHand: log("\(room.name): turned on again before the app did it")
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

    private func requestPermission(_ airfoil: Airfoil) async {
        // A dry run never controls Airfoil, so it doesn't bother the user with the prompt.
        if dryRun { return }
        var permission = await airfoil.requestPermission()
        // Airfoil is listed as running before it can answer.
        for _ in 0..<30 {
            guard case .airfoilQuit = permission, airfoil.isRunning else { break }
            try? await Task.sleep(for: .seconds(1))
            permission = await airfoil.requestPermission()
        }
        let before = overview.mayControlAirfoil
        switch permission {
        case .allowed: overview.mayControlAirfoil = true
        case .denied:
            overview.mayControlAirfoil = false
            if before != false {
                log("macOS does not allow this app to control Airfoil, so stuck rooms are only logged; "
                    + "turn it on in System Settings > Privacy & Security > Automation")
            }
        case .airfoilQuit where !airfoil.isRunning: break
        case .airfoilQuit:
            overview.mayControlAirfoil = before ?? true
            log("could not check the permission to control Airfoil (Airfoil does not answer)")
        case .unknown(let status):
            overview.mayControlAirfoil = before ?? true
            log("could not check the permission to control Airfoil (error \(status))")
        }
    }

    private func read(_ sessions: [AirPlaySession]) async -> [(AirPlaySession, SonosClient.Answer)] {
        let sonos = sonos
        let known = rooms
        var result: [(AirPlaySession, SonosClient.Answer)] = []
        await withTaskGroup(of: (AirPlaySession, SonosClient.Answer).self) { group in
            for session in sessions {
                group.addTask { (session, await sonos.ask(session.address, room: known[session])) }
            }
            for await answer in group { result.append(answer) }
        }
        for (session, answer) in result where open.contains(session) {
            answers[session] = answer
            if case .reading(let reading) = answer { rooms[session] = reading.room }
        }
        return result.sorted { $0.0.localPort < $1.0.localPort }
    }

    private func forgetClosed() {
        answers = answers.filter { open.contains($0.key) }
        rooms = rooms.filter { open.contains($0.key) }
        gaveUp.formIntersection(open)
        onlyLogged.formIntersection(open)
    }

    private func showRooms() {
        var lines = rooms.map { session, room in
            var state = "No answer"
            if case .reading(let reading) = answers[session] {
                let isRetrying = reasonToOnlyLog == nil && tracker.isRetrying(room, on: session)
                var rescue: Overview.Rescue? = isRetrying ? .betweenTries : nil
                if gaveUp.contains(session) { rescue = .gaveUp }
                if overview.reconnecting == room { rescue = .reconnecting }
                state = Overview.text(for: reading.state, rescue: rescue)
            }
            return Overview.RoomLine(name: room.name, state: state)
        }
        // Between the disconnect and the new connection the room has no session.
        if let room = overview.reconnecting, !lines.contains(where: { $0.name == room.name }) {
            lines.append(.init(name: room.name, state: "Reconnecting"))
        }
        overview.rooms = lines.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        overview.silentSpeakers = answers.count { $0.value == .none && rooms[$0.key] == nil }
    }

    private func seconds(_ interval: TimeInterval) -> String {
        "\(Int(interval.rounded())) s"
    }

    private func uptime() -> TimeInterval {
        ProcessInfo.processInfo.systemUptime
    }

    /// Prints one line per AirPlay session. Needs no permission to control Airfoil.
    static func printStatus() async {
        guard let airfoil = Airfoil.running() else {
            print("Airfoil is not running")
            return
        }
        guard let open = Connections.airPlaySessions(of: airfoil.pid) else {
            print("Airfoil's connections could not be read")
            return
        }
        if open.isEmpty { print("Airfoil has no AirPlay speaker connected") }
        let sonos = SonosClient()
        for session in open.sorted(by: { $0.localPort < $1.localPort }) {
            let text = switch await sonos.ask(session.address, room: nil) {
            case .reading(let reading): "\(reading.room.name), \(reading.state)"
            case .notSonos: "not a Sonos speaker"
            case .none: "no answer"
            }
            print("\(session.address) (local port \(session.localPort)): \(text)")
        }
    }
}
