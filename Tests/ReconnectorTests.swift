import Foundation

private let target = "02005EAB12CD@Living Room"
private let bystander = "02005EAB34EF@Office"
private let stuckSession = AirPlaySession(localPort: 50001, address: "10.0.0.1")
private let bystanderSession = AirPlaySession(localPort: 50002, address: "10.0.0.2")
/// The sessions the fake opens to the target, in order.
private let firstOpened = AirPlaySession(localPort: 51001, address: "10.0.0.1")
private let secondOpened = AirPlaySession(localPort: 51002, address: "10.0.0.1")

/// An Airfoil with two connected speakers and its own clock. All times are seconds since the
/// reconnect began. The clock moves only while the reconnector sleeps.
@MainActor
private final class FakeAirfoil: SpeakerControl {
    struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    private struct Speaker {
        let address: String
        var isOn = true
        var sessions: Set<AirPlaySession>
    }

    var disconnectFails = false
    /// Seconds until a disconnect takes effect, nil when it never does.
    var disconnectDelay: TimeInterval? = 0
    var connectsThatFail = 0
    var connectsIgnored = 0
    /// Seconds from a connect until its session opens, nil when none ever does.
    var sessionDelay: TimeInterval? = 0.5
    var isConnectedFails: (TimeInterval) -> Bool = { _ in false }
    var hurryFrom = TimeInterval.infinity

    private(set) var now: TimeInterval = 0
    private(set) var hasQuit = false
    private(set) var disconnectTimes: [TimeInterval] = []
    private(set) var connectTimes: [TimeInterval] = []
    private(set) var addressed: Set<String> = []
    private var speakers = [
        target: Speaker(address: stuckSession.address, sessions: [stuckSession]),
        bystander: Speaker(address: bystanderSession.address, sessions: [bystanderSession]),
    ]
    private var nextPort: UInt16 = 51000
    private var scheduled: [(time: TimeInterval, action: () -> Void)] = []

    var targetIsOn: Bool { speakers[target]!.isOn }
    var bystanderIsUntouched: Bool { speakers[bystander]!.isOn && speakers[bystander]!.sessions.contains(bystanderSession) }

    func reconnect(pause: TimeInterval = 3) async -> Reconnector.Outcome {
        await Reconnector(
            airfoil: self,
            openSessions: { self.hasQuit ? nil : self.speakers.values.reduce(into: []) { $0.formUnion($1.sessions) } },
            uptime: { 5000 + self.now },
            sleep: { self.advance($0) },
            isInHurry: { self.now >= self.hurryFrom }
        ).reconnect(target, session: stuckSession, pause: pause)
    }

    func advance(_ interval: TimeInterval) {
        let end = now + interval
        while let index = scheduled.indices.filter({ scheduled[$0].time <= end })
            .min(by: { scheduled[$0].time < scheduled[$1].time }) {
            let next = scheduled.remove(at: index)
            now = max(now, next.time)
            next.action()
        }
        now = end
    }

    func at(_ time: TimeInterval, _ action: @escaping () -> Void) {
        scheduled.append((time, action))
    }

    func quit() { hasQuit = true }

    func turnOff(_ speaker: String) {
        speakers[speaker]!.isOn = false
        speakers[speaker]!.sessions = []
    }

    func turnOn(_ speaker: String) {
        guard !speakers[speaker]!.isOn else { return }
        speakers[speaker]!.isOn = true
        guard let sessionDelay else { return }
        at(now + sessionDelay) {
            if self.speakers[speaker]!.isOn { self.openSession(speaker) }
        }
    }

    func openSession(_ speaker: String) {
        nextPort += 1
        speakers[speaker]!.sessions.insert(AirPlaySession(localPort: nextPort, address: speakers[speaker]!.address))
    }

    func closeStuckSession() { speakers[target]!.sessions = [] }

    func isConnected(_ speaker: String) throws -> Bool {
        try receive(speaker)
        if isConnectedFails(now) { throw Failure(description: "no answer") }
        return speakers[speaker]!.isOn
    }

    func connect(_ speaker: String) throws {
        try receive(speaker)
        connectTimes.append(now)
        if connectsThatFail > 0 {
            connectsThatFail -= 1
            throw Failure(description: "connect failed")
        }
        if connectsIgnored > 0 {
            connectsIgnored -= 1
            return
        }
        turnOn(speaker)
    }

    func disconnect(_ speaker: String) throws {
        try receive(speaker)
        disconnectTimes.append(now)
        if let disconnectDelay {
            if disconnectDelay == 0 { turnOff(speaker) } else { at(now + disconnectDelay) { self.turnOff(speaker) } }
        }
        if disconnectFails { throw Failure(description: "disconnect failed") }
    }

    private func receive(_ speaker: String) throws {
        addressed.insert(speaker)
        if hasQuit { throw Failure(description: "Airfoil has quit") }
    }
}

private extension Runner {
    /// Whether connects went out `pause` seconds after the disconnect and then about every 10 s until
    /// about 30 s after that.
    mutating func repeatedConnects(
        _ times: [TimeInterval], pause: TimeInterval, _ name: String, line: UInt = #line
    ) {
        let gaps = zip(times.dropFirst(), times).map { $0 - $1 }
        let isRepeated = times.first.map { abs($0 - pause) <= 0.5 } == true
            && times.count >= 3
            && gaps.allSatisfy { (9...11).contains($0) }
            && times.last.map { $0 <= pause + 31 } == true
        if !isRepeated { print("  connects sent at \(times)") }
        check(isRepeated, name, line: line)
    }
}

@MainActor
func testReconnector(_ t: inout Runner) async {
    // MARK: nothing to do

    do {
        let airfoil = FakeAirfoil()
        airfoil.quit()
        t.equal(await airfoil.reconnect(), .airfoilQuit, "untouched: Airfoil has quit")
        t.equal(airfoil.disconnectTimes + airfoil.connectTimes, [], "untouched: no command when Airfoil has quit")
    }
    do {
        let airfoil = FakeAirfoil()
        airfoil.turnOff(target)
        t.equal(await airfoil.reconnect(), .alreadyDisconnected, "untouched: the user turned the speaker off")
        t.equal(airfoil.disconnectTimes + airfoil.connectTimes, [], "untouched: no command for a speaker that is off")
        t.check(!airfoil.targetIsOn, "untouched: a speaker that is off stays off")
    }
    do {
        let airfoil = FakeAirfoil()
        airfoil.closeStuckSession()
        airfoil.openSession(target)
        t.equal(await airfoil.reconnect(), .alreadyDisconnected, "untouched: the session was already replaced")
        t.equal(airfoil.disconnectTimes + airfoil.connectTimes, [], "untouched: no command for a replaced session")
    }
    do {
        let airfoil = FakeAirfoil()
        airfoil.isConnectedFails = { _ in true }
        t.equal(await airfoil.reconnect(), .notTried("no answer"), "untouched: Airfoil can't answer")
        t.equal(airfoil.disconnectTimes + airfoil.connectTimes, [], "untouched: no command when Airfoil can't answer")
    }

    // MARK: normal reconnect

    do {
        let airfoil = FakeAirfoil()
        t.equal(await airfoil.reconnect(), .reconnected(firstOpened), "reconnect: succeeds with a new session")
        t.equal(airfoil.disconnectTimes, [0], "reconnect: one disconnect")
        t.equal(airfoil.connectTimes.count, 1, "reconnect: one connect")
        t.check(airfoil.connectTimes.allSatisfy { (2.5...3.5).contains($0) }, "reconnect: about 3 s apart")
        t.equal(airfoil.addressed, [target], "reconnect: only the given speaker is addressed")
        t.check(airfoil.bystanderIsUntouched, "reconnect: the other speaker keeps its session")
    }
    do {
        let airfoil = FakeAirfoil()
        airfoil.sessionDelay = 14
        t.equal(await airfoil.reconnect(), .reconnected(firstOpened), "reconnect: waits for a slow session")
        t.equal(airfoil.connectTimes.count, 1, "reconnect: no second connect while Airfoil shows it as connected")
    }
    do {
        let airfoil = FakeAirfoil()
        airfoil.sessionDelay = nil
        airfoil.at(5) { airfoil.openSession(bystander) }
        t.equal(await airfoil.reconnect(), .noNewSession(nil),
                "reconnect: neither 'connected' nor a new session of another speaker is success")
        t.check((32...35).contains(airfoil.now), "reconnect: gives up about 30 s after the pause")
    }

    // MARK: length of the pause

    for (hurryFrom, connectAt, name) in [
        (.infinity, 10, "no hurry"), (0, 3, "hurry from the start"), (6, 6, "hurry in the middle"),
    ] as [(TimeInterval, TimeInterval, String)] {
        let airfoil = FakeAirfoil()
        airfoil.hurryFrom = hurryFrom
        t.equal(await airfoil.reconnect(pause: 10), .reconnected(firstOpened), "pause of 10 s, \(name): reconnects")
        t.equal(airfoil.connectTimes.count, 1, "pause of 10 s, \(name): one connect")
        t.check(airfoil.connectTimes.allSatisfy { abs($0 - connectAt) <= 0.5 },
                "pause of 10 s, \(name): connects after about \(connectAt) s")
    }
    do {
        let airfoil = FakeAirfoil()
        airfoil.hurryFrom = 0
        _ = await airfoil.reconnect(pause: 3)
        t.equal(airfoil.connectTimes, [3], "pause of 3 s: a hurry doesn't shorten it")
    }
    do {
        let airfoil = FakeAirfoil()
        airfoil.hurryFrom = 6
        airfoil.connectsIgnored = .max
        t.equal(await airfoil.reconnect(pause: 10), .leftDisconnected(nil), "hurry, connects ignored: says it is disconnected")
        t.check((39...42).contains(airfoil.now), "hurry, connects ignored: last try 30 s after the planned end of the pause")
        t.equal(airfoil.connectTimes.last, airfoil.now, "hurry, connects ignored: one last connect")
    }

    // MARK: user reconnects during the pause

    do {
        let airfoil = FakeAirfoil()
        airfoil.at(4) { airfoil.turnOn(target) }
        t.equal(await airfoil.reconnect(pause: 10), .connectedByHand, "by hand in a long pause: the app opened nothing")
        t.check(airfoil.now <= 5.5, "by hand in a long pause: noticed right away")
        t.equal(airfoil.connectTimes, [], "by hand in a long pause: no connect on top")
    }

    do {
        let airfoil = FakeAirfoil()
        airfoil.at(1) { airfoil.turnOn(target) }
        t.equal(await airfoil.reconnect(), .connectedByHand, "by hand: the app opened nothing")
        t.equal(airfoil.connectTimes, [], "by hand: no connect on top of the user's")
    }
    do {
        let airfoil = FakeAirfoil()
        airfoil.connectsIgnored = 1
        airfoil.at(6) { airfoil.turnOn(target) }
        t.equal(await airfoil.reconnect(), .reconnected(firstOpened),
                "after the app sent a connect: a new session counts as reconnected")
    }

    // MARK: connect fails or has no effect

    do {
        let airfoil = FakeAirfoil()
        airfoil.connectsIgnored = 1
        t.equal(await airfoil.reconnect(), .reconnected(firstOpened), "connect ignored once: the second one works")
        t.equal(airfoil.connectTimes.count, 2, "connect ignored once: sent twice")
        t.check(airfoil.connectTimes.last.map { (12...14).contains($0) } == true,
                "connect ignored once: repeated after about 10 s")
    }
    do {
        let airfoil = FakeAirfoil()
        airfoil.connectsThatFail = 1
        t.equal(await airfoil.reconnect(), .reconnected(firstOpened), "connect failed once: the second one works")
    }
    for pause in [3.0, 10] {
        let airfoil = FakeAirfoil()
        airfoil.connectsIgnored = .max
        t.equal(await airfoil.reconnect(pause: pause), .leftDisconnected(nil),
                "connect always ignored, pause \(pause) s: says it is disconnected")
        t.repeatedConnects(airfoil.connectTimes, pause: pause,
                           "connect always ignored, pause \(pause) s: repeated about every 10 s")
        t.check((pause + 29...pause + 32).contains(airfoil.now),
                "connect always ignored, pause \(pause) s: gives up about 30 s after the pause")
    }
    do {
        let airfoil = FakeAirfoil()
        airfoil.connectsThatFail = .max
        t.equal(await airfoil.reconnect(), .leftDisconnected("connect failed"), "connect always fails: says why")
        t.repeatedConnects(airfoil.connectTimes, pause: 3, "connect always fails: repeated about every 10 s")
    }
    do {
        let airfoil = FakeAirfoil()
        airfoil.isConnectedFails = { $0 > 0 }
        t.equal(await airfoil.reconnect(), .reconnected(firstOpened), "state unknown after the disconnect: connects anyway")
        t.equal(airfoil.connectTimes.count, 1, "state unknown after the disconnect: one connect is enough")
    }

    // MARK: disconnect fails, or is carried out late

    do {
        let airfoil = FakeAirfoil()
        airfoil.disconnectFails = true
        t.equal(await airfoil.reconnect(), .reconnected(firstOpened), "disconnect reported an error but worked: connects again")
    }
    do {
        let airfoil = FakeAirfoil()
        airfoil.disconnectFails = true
        airfoil.disconnectDelay = nil
        t.equal(await airfoil.reconnect(), .noNewSession("disconnect failed"),
                "disconnect refused: says it is still connected, and why")
        t.check(airfoil.targetIsOn, "disconnect refused: the speaker stays on")
    }
    for fails in [false, true] {
        for (pause, hurryFrom) in [(3, .infinity), (10, .infinity), (10, 6)] as [(TimeInterval, TimeInterval)] {
            var leftOff: [TimeInterval] = []
            for delay in stride(from: 0.5, through: pause + 30, by: 0.5) {
                let airfoil = FakeAirfoil()
                airfoil.disconnectFails = fails
                airfoil.disconnectDelay = delay
                airfoil.hurryFrom = hurryFrom
                _ = await airfoil.reconnect(pause: pause)
                airfoil.advance(60)
                if !airfoil.targetIsOn { leftOff.append(delay) }
            }
            t.equal(leftOff, [],
                    "disconnect lands late (error: \(fails), pause \(pause) s, hurry from \(hurryFrom) s): never left off")
        }
    }
    do {
        let airfoil = FakeAirfoil()
        airfoil.disconnectFails = true
        airfoil.disconnectDelay = 4
        airfoil.isConnectedFails = { $0 > 0 && $0 < 4 }
        t.equal(await airfoil.reconnect(), .reconnected(firstOpened),
                "disconnect lands after the first connect: a later connect brings the speaker back")
    }
    do {
        let airfoil = FakeAirfoil()
        airfoil.disconnectFails = true
        airfoil.disconnectDelay = 28
        airfoil.isConnectedFails = { $0 == 24 }
        t.equal(await airfoil.reconnect(), .leftDisconnected("disconnect failed"),
                "disconnect lands near the deadline: says it is disconnected")
        t.equal(airfoil.connectTimes.count, 2, "disconnect lands near the deadline: one last connect")
        t.check(airfoil.connectTimes.last.map { (32...35).contains($0) } == true,
                "disconnect lands near the deadline: the last connect goes out at the deadline, under 10 s after the first")
        airfoil.advance(60)
        t.check(airfoil.targetIsOn, "disconnect lands near the deadline: never left off")
    }
    do {
        let airfoil = FakeAirfoil()
        airfoil.openSession(target)
        airfoil.disconnectFails = true
        airfoil.disconnectDelay = 4
        t.equal(await airfoil.reconnect(), .reconnected(secondOpened),
                "second session open before the disconnect: success names the one opened afterwards")
        airfoil.advance(60)
        t.check(airfoil.targetIsOn,
                "second session open before the disconnect: is not taken for a new one, so never left off")
    }
    do {
        let airfoil = FakeAirfoil()
        airfoil.disconnectFails = true
        airfoil.disconnectDelay = 6
        airfoil.at(2) { airfoil.openSession(target) }
        t.equal(await airfoil.reconnect(), .reconnected(secondOpened),
                "new session beside the old one: waits until the old one is gone")
        airfoil.advance(60)
        t.check(airfoil.targetIsOn, "new session beside the old one: a late disconnect doesn't leave the speaker off")
    }
    do {
        let airfoil = FakeAirfoil()
        airfoil.disconnectDelay = nil
        airfoil.at(2) { airfoil.openSession(target) }
        t.equal(await airfoil.reconnect(), .noNewSession(nil), "new session beside the old one: no success while both are open")
    }

    // MARK: Airfoil quits midway

    for quitsAt in [1.0, 5.0] {
        let airfoil = FakeAirfoil()
        airfoil.connectsIgnored = .max
        airfoil.at(quitsAt) { airfoil.quit() }
        t.equal(await airfoil.reconnect(), .airfoilQuit, "quit at \(quitsAt) s: reported")
        t.check(airfoil.connectTimes.allSatisfy { $0 < quitsAt }, "quit at \(quitsAt) s: no connect afterwards")
        t.check(airfoil.now <= quitsAt + 3, "quit at \(quitsAt) s: noticed soon")
    }
}
