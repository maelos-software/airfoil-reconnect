import Foundation

private let kitchen = Room(mac: "02005EAB12CD", name: "Kitchen")
private let office = Room(mac: "02005EAB34EF", name: "Office")
private let start: TimeInterval = 1000
private let airPlaying = RoomReading.State.playing(source: "x-sonos-vli:RINCON_02005EAB12CD01400:1,airplay:0123456789ab")
private let radio = RoomReading.State.playing(source: "x-rincon-mp3radio://radio.example/stream")

private func session(_ port: UInt16, _ address: String = "10.0.0.1") -> AirPlaySession {
    AirPlaySession(localPort: port, address: address)
}

private func isStuck(_ event: RoomTracker.Event?) -> Bool {
    if case .stuck? = event { return true }
    return false
}

private extension RoomTracker {
    /// Tracks `keys` from `start` on, as sessions that opened while the helper was watching.
    static func watching(_ keys: AirPlaySession..., retriesForever: Bool = true) -> RoomTracker {
        var tracker = RoomTracker(retriesForever: retriesForever, airfoilWasRunning: false)
        tracker.update(open: Set(keys), now: start)
        return tracker
    }

    mutating func read(
        _ state: RoomReading.State?, _ key: AirPlaySession, _ room: Room = kitchen, at offset: TimeInterval
    ) -> Event? {
        record(state.map { RoomReading(room: room, state: $0) }, for: key, now: start + offset)
    }

    /// Opens `key` as the only session at `offset` and returns the event of its third stopped
    /// reading, taken once the grace period is over.
    mutating func openAndStop(_ key: AirPlaySession, _ room: Room = kitchen, at offset: TimeInterval) -> Event? {
        update(open: [key], now: start + offset)
        _ = read(.stopped(source: ""), key, room, at: offset + 8)
        _ = read(.stopped(source: ""), key, room, at: offset + 9)
        return read(.stopped(source: ""), key, room, at: offset + 10)
    }

    mutating func countAttempts(
        _ count: Int, on key: AirPlaySession, opening last: AirPlaySession? = nil, at offset: TimeInterval
    ) {
        for number in 1...count {
            countAttempt(kitchen, on: key, opened: number == count ? last : nil, now: start + offset)
        }
    }

    /// Spends 20 attempts of the kitchen on sessions that never play, the last one opening `last`.
    /// Ends before offset 300.
    mutating func useUpAttempts(opening last: AirPlaySession? = nil) {
        for number in 0..<20 {
            let key = session(60000 + UInt16(number))
            let offset = Double(number) * 14
            _ = openAndStop(key, at: offset)
            countAttempt(kitchen, on: key, opened: number == 19 ? last : session(60001 + UInt16(number)),
                         now: start + offset + 11)
        }
    }
}

func testRoomTracker(_ t: inout Runner) {
    let a = session(50001)
    let b = session(50002)
    let empty = RoomReading.State.stopped(source: "")

    // MARK: when a session is stuck

    do {
        var tracker = RoomTracker.watching(a)
        t.equal(tracker.read(empty, a, at: 6), nil, "stuck: not on the first stopped reading")
        t.equal(tracker.read(empty, a, at: 7), nil, "stuck: not on the second stopped reading")
        t.equal(tracker.read(empty, a, at: 7.5), nil, "stuck: not before the grace period, even after 3 readings")
        t.equal(tracker.read(empty, a, at: 8), .stuck(watchedFor: 8, attempt: 1), "stuck: at the grace period")
        t.equal(tracker.read(empty, a, at: 9), .stuck(watchedFor: 9, attempt: 1),
                "stuck: repeated with the same attempt number until the caller acts")
    }
    do {
        var tracker = RoomTracker.watching(a)
        t.equal(tracker.read(empty, a, at: 20), nil, "stuck: one stopped reading after the grace period is not enough")
        t.equal(tracker.read(empty, a, at: 21), nil, "stuck: two stopped readings after the grace period are not enough")
        t.check(isStuck(tracker.read(empty, a, at: 22)), "stuck: third stopped reading after the grace period")
    }
    for (state, name) in [
        (nil, "unreadable"), (.other("TRANSITIONING"), "TRANSITIONING"), (.other("PAUSED_PLAYBACK"), "PAUSED_PLAYBACK"),
        (radio, "playing radio"), (.playing(source: "x-rincon-queue:RINCON_02005EAB12CD01400#0"), "playing its queue"),
        (.playing(source: ""), "playing without a source"),
    ] as [(RoomReading.State?, String)] {
        var tracker = RoomTracker.watching(a)
        _ = tracker.read(empty, a, at: 10)
        _ = tracker.read(empty, a, at: 11)
        t.equal(tracker.read(state, a, at: 12), nil, "\(name): is not stuck")
        t.equal(tracker.read(empty, a, at: 13), nil, "\(name): breaks the run (first reading after it)")
        t.equal(tracker.read(empty, a, at: 14), nil, "\(name): breaks the run (second reading after it)")
        t.check(isStuck(tracker.read(empty, a, at: 15)), "\(name): three stopped readings after it are stuck")
    }
    do {
        var tracker = RoomTracker.watching(a)
        for offset in 8..<20 {
            t.equal(tracker.read(.other("TRANSITIONING"), a, at: Double(offset)), nil,
                    "TRANSITIONING: never stuck, however long it lasts")
        }
    }

    // MARK: sources of a stopped room

    for (source, event) in [
        ("x-sonos-vli:RINCON_02005EAB34EF01400:1,airplay:0123456789ab", .stoppedAfterStarting),
        ("x-rincon:RINCON_02005EAB34EF01400", .followsAnotherRoom),
    ] as [(String, RoomTracker.Event)] {
        var tracker = RoomTracker.watching(a)
        let events = (8..<14).map { tracker.read(.stopped(source: source), a, at: Double($0)) }
        t.equal(events.compactMap { $0 }, [event], "source \(source): reported once and never stuck")
        t.equal([tracker.read(empty, a, at: 30), tracker.read(empty, a, at: 45), tracker.read(empty, a, at: 60)],
                [nil, nil, nil], "source \(source): still left alone when the source empties")
    }
    do {
        var tracker = RoomTracker.watching(a)
        let own = RoomReading.State.stopped(source: "x-rincon-queue:RINCON_02005EAB34EF01400#0")
        _ = tracker.read(own, a, at: 8)
        _ = tracker.read(own, a, at: 9)
        t.equal(tracker.read(own, a, at: 10), .stuck(watchedFor: 10, attempt: 1), "source: the room's own queue is stuck")
    }

    // MARK: sessions that played

    do {
        var tracker = RoomTracker.watching(a)
        t.equal(tracker.read(airPlaying, a, at: 4), .playing(after: 4, wasFixed: false), "played: reported with the seconds it took")
        t.equal(tracker.read(airPlaying, a, at: 5), nil, "played: reported only once")
        t.equal((10..<14).map { tracker.read(empty, a, at: Double($0)) }, [nil, nil, nil, nil],
                "played: never stuck afterwards")
        t.equal(tracker.sessionsToRead(now: start + 500), [], "played: never due again")
        t.equal(tracker.delayUntilNextPoll(now: start + 5), 2, "played: not under close watch")
    }

    // MARK: rooms that never answer

    do {
        var tracker = RoomTracker.watching(a)
        t.equal([tracker.read(nil, a, at: 1), tracker.read(nil, a, at: 59.5)], [nil, nil],
                "unreadable: not reported during the close watch")
        t.equal(tracker.read(nil, a, at: 60), .unreadable, "unreadable: reported at the end of the close watch")
        t.equal([tracker.read(nil, a, at: 75), tracker.read(nil, a, at: 90)], [nil, nil], "unreadable: reported once")
        t.equal([tracker.read(empty, a, at: 105), tracker.read(empty, a, at: 120)], [nil, nil],
                "unreadable: a room that answers later needs the usual run")
        t.equal(tracker.read(empty, a, at: 135), .stuck(watchedFor: 135, attempt: 1),
                "unreadable: a room that answers later can be stuck")
    }
    do {
        var tracker = RoomTracker.watching(a)
        _ = tracker.read(nil, a, at: 60)
        t.equal(tracker.read(airPlaying, a, at: 75), .playing(after: 75, wasFixed: false),
                "unreadable: a room that answers later can turn out to play")
    }
    do {
        var tracker = RoomTracker.watching(a)
        _ = tracker.read(.other("TRANSITIONING"), a, at: 1)
        t.equal([2, 60, 75, 90].map { tracker.read(nil, a, at: $0) }, [nil, nil, nil, nil],
                "unreadable: not reported for a room that answered once")
    }

    // MARK: rooms fixed by an attempt

    do {
        var tracker = RoomTracker.watching(a)
        tracker.countAttempt(kitchen, on: a, opened: b, now: start + 15)
        tracker.update(open: [b], now: start + 100)
        t.equal(tracker.read(airPlaying, b, at: 104), .playing(after: 4, wasFixed: true),
                "fixed: when the session an attempt opened plays")
        tracker.update(open: [a], now: start + 200)
        t.equal(tracker.read(airPlaying, a, at: 204), .playing(after: 4, wasFixed: false),
                "fixed: not the next time the room starts")
    }
    do {
        var tracker = RoomTracker.watching(a)
        tracker.countAttempt(kitchen, on: a, opened: nil, now: start + 14)
        t.equal(tracker.read(airPlaying, a, at: 20), .playing(after: 20, wasFixed: false),
                "fixed: not when the attempt opened nothing")
    }
    do {
        var tracker = RoomTracker.watching(a)
        tracker.countAttempt(kitchen, on: a, opened: nil, now: start + 14)
        tracker.countAttempt(kitchen, on: a, opened: b, now: start + 15)
        tracker.update(open: [b], now: start + 100)
        t.equal(tracker.read(airPlaying, b, at: 104), .playing(after: 4, wasFixed: true),
                "fixed: when a later attempt opened the session")
    }
    for wasSeen in [true, false] {
        for (byHand, name) in [(session(50003), "another port"), (b, "the same port")] where wasSeen || byHand != b {
            var tracker = RoomTracker.watching(a)
            tracker.countAttempt(kitchen, on: a, opened: b, now: start + 15)
            if wasSeen {
                tracker.update(open: [b], now: start + 50)
                tracker.update(open: [], now: start + 60)
            }
            tracker.update(open: [byHand], now: start + 100)
            t.equal(tracker.read(airPlaying, byHand, at: 104), .playing(after: 4, wasFixed: false),
                    "fixed: not when the user connected the room again on \(name), opened session seen: \(wasSeen)")
        }
    }
    do {
        let other = session(50003)
        var tracker = RoomTracker.watching(a)
        tracker.countAttempt(kitchen, on: a, opened: b, now: start + 15)
        tracker.update(open: [b, other], now: start + 100)
        t.equal(tracker.read(airPlaying, other, at: 104), .playing(after: 4, wasFixed: false),
                "fixed: not when another session of the room plays")
    }
    do {
        var tracker = RoomTracker.watching(a)
        tracker.countAttempt(kitchen, on: a, opened: b, now: start + 15)
        tracker.update(open: [b], now: start + 100)
        let stopped = RoomReading.State.stopped(source: "x-sonos-vli:RINCON_02005EAB12CD01400:1,airplay:01")
        t.equal((108...110).map { tracker.read(stopped, b, at: Double($0)) }, [nil, nil, .stoppedAfterStarting],
                "fixed: a room can start and stop between two readings")
        tracker.update(open: [a], now: start + 200)
        t.equal(tracker.read(airPlaying, a, at: 201), .playing(after: 1, wasFixed: false),
                "fixed: its next start is a normal one")
    }

    // MARK: attempts

    do {
        var tracker = RoomTracker.watching(retriesForever: false)
        tracker.useUpAttempts()
        tracker.update(open: [a], now: start + 300)
        t.equal(tracker.read(radio, a, at: 305), nil, "attempts: playing radio is not reported as a start")
        t.equal(tracker.openAndStop(b, at: 400), .gaveUp(attempts: 20), "attempts: playing radio gives nothing back")
    }
    do {
        var tracker = RoomTracker.watching(a, retriesForever: false)
        for number in 1...20 {
            let key = session(50100 + UInt16(number))
            let opened = number == 2 ? session(50103) : nil
            t.equal(tracker.openAndStop(key, at: Double(number) * 100), .stuck(watchedFor: 10, attempt: number),
                    "attempts: a new session carries attempt \(number), whether or not the last one opened it")
            tracker.countAttempt(kitchen, on: key, opened: opened, now: start + Double(number) * 100 + 15)
        }
        t.equal(tracker.openAndStop(a, at: 2100), .gaveUp(attempts: 20), "attempts: gives up after 20")
        t.equal([tracker.read(empty, a, at: 2111), tracker.read(empty, a, at: 2126)], [nil, nil],
                "attempts: gives up once per session")
        t.equal(tracker.openAndStop(b, at: 2200), .gaveUp(attempts: 20), "attempts: gives up on later sessions as well")
        t.equal(tracker.read(empty, b, at: 2211), nil, "attempts: gives up once on a later session")
    }
    do {
        var tracker = RoomTracker.watching()
        for number in 1...70 {
            let key = session(50100 + UInt16(number))
            let opened = Double(number) * 100
            tracker.update(open: [key], now: start + opened)
            let events = [58, 59, 60].map { tracker.read(empty, key, at: opened + $0) }
            t.equal(events, [nil, nil, .stuck(watchedFor: 60, attempt: number)], "forever: attempt \(number) is reported")
            tracker.countAttempt(kitchen, on: key, opened: session(50101 + UInt16(number)), now: start + opened + 70)
        }
    }

    // MARK: changing whether to retry forever

    do {
        var tracker = RoomTracker.watching(retriesForever: false)
        tracker.useUpAttempts()
        _ = tracker.openAndStop(a, at: 300)
        tracker.retriesForever = true
        t.equal(tracker.read(empty, a, at: 325), .stuck(watchedFor: 25, attempt: 21),
                "turned on: a session given up on is stuck at its next stopped reading")
        tracker.countAttempt(kitchen, on: a, opened: b, now: start + 340)
        tracker.update(open: [b], now: start + 341)
        t.equal([389, 390, 391].map { tracker.read(empty, b, at: $0) }, [nil, nil, .stuck(watchedFor: 50, attempt: 22)],
                "turned on: goes on counting")
    }
    do {
        var tracker = RoomTracker.watching(retriesForever: false)
        tracker.useUpAttempts(opening: a)
        tracker.update(open: [a], now: start + 300)
        t.equal([303, 304, 305].map { tracker.read(empty, a, at: $0) }, [nil, nil, .gaveUp(attempts: 20)],
                "turned on: gave up on a session an attempt opened, without the longer patience of attempt 21")
        tracker.retriesForever = true
        t.equal(tracker.read(empty, a, at: 306), .stuck(watchedFor: 6, attempt: 21),
                "turned on: a session an attempt opened is stuck at its next stopped reading too")
    }
    for (count, event) in [
        (19, .stuck(watchedFor: 11, attempt: 20)), (20, .gaveUp(attempts: 20)), (30, .gaveUp(attempts: 30)),
    ] as [(Int, RoomTracker.Event)] {
        var tracker = RoomTracker.watching(a)
        tracker.countAttempts(count, on: a, at: 50)
        t.equal(tracker.openAndStop(b, at: 100), .stuck(watchedFor: 10, attempt: count + 1),
                "turned off: still stuck before, after \(count) attempts")
        tracker.retriesForever = false
        t.equal(tracker.read(empty, b, at: 111), event, "turned off: decides by the \(count) attempts so far")
    }

    // MARK: how long a session may stay silent

    for (count, patience) in [(1, 3), (4, 3), (5, 5), (19, 5), (20, 50)] as [(Int, TimeInterval)] {
        let early = [patience - 2, patience - 1, patience - 0.5]

        var opened = RoomTracker.watching(a)
        opened.countAttempts(count, on: a, opening: b, at: 100)
        opened.update(open: [b], now: start + 110)
        t.equal(early.map { opened.read(empty, b, at: 110 + $0) }, [nil, nil, nil],
                "patience: opened by attempt \(count), not stuck before \(patience) s")
        t.equal(opened.read(empty, b, at: 110 + patience), .stuck(watchedFor: patience, attempt: count + 1),
                "patience: opened by attempt \(count), stuck after \(patience) s")

        var survived = RoomTracker.watching(a)
        survived.countAttempts(count, on: a, at: 100)
        t.equal(early.map { survived.read(empty, a, at: 100 + $0) }, [nil, nil, nil],
                "patience: survived attempt \(count), not stuck before \(patience) s")
        t.equal(survived.read(empty, a, at: 100 + patience), .stuck(watchedFor: 100 + patience, attempt: count + 1),
                "patience: survived attempt \(count), stuck \(patience) s after it")

        var byHand = RoomTracker.watching(a)
        byHand.countAttempts(count, on: a, at: 100)
        byHand.update(open: [b], now: start + 110)
        t.equal([6, 7, 7.5].map { byHand.read(empty, b, at: 110 + $0) }, [nil, nil, nil],
                "patience: opened by hand after \(count) attempts, not stuck before 8 s")
        t.equal(byHand.read(empty, b, at: 118), .stuck(watchedFor: 8, attempt: count + 1),
                "patience: opened by hand after \(count) attempts, stuck after 8 s")
    }
    do {
        var tracker = RoomTracker.watching(a)
        tracker.countAttempts(1, on: a, opening: b, at: 100)
        tracker.update(open: [b], now: start + 101)
        t.equal([120, 121].map { tracker.read(empty, b, at: $0) }, [nil, nil],
                "patience: two stopped readings are not enough for a session an attempt opened")
        t.check(isStuck(tracker.read(empty, b, at: 122)), "patience: three stopped readings are enough")
    }

    // MARK: rooms that started or follow another one, seen before a long patience is over

    for (source, event) in [
        ("x-sonos-vli:RINCON_02005EAB12CD01400:1,airplay:0123456789ab", .stoppedAfterStarting),
        ("x-rincon:RINCON_02005EAB34EF01400", .followsAnotherRoom),
    ] as [(String, RoomTracker.Event)] {
        let stopped = RoomReading.State.stopped(source: source)
        for (count, silence) in [(1, 3), (5, 5), (20, 8), (100, 8)] as [(Int, TimeInterval)] {
            for wasOpened in [true, false] {
                let name = "\(event), \(wasOpened ? "opened by" : "survived") attempt \(count)"
                let key = wasOpened ? b : a
                var tracker = RoomTracker.watching(a)
                tracker.countAttempts(count, on: a, opening: wasOpened ? b : nil, at: 100)
                tracker.update(open: [key], now: start + 100)
                t.equal([2, 1, 0.5].map { tracker.read(stopped, key, at: 100 + silence - $0) }, [nil, nil, nil],
                        "\(name): not recognized before \(silence) s")
                t.equal(tracker.read(stopped, key, at: 100 + silence), event, "\(name): recognized after \(silence) s")
                t.equal([120, 135, 150, 165].map { tracker.read(empty, key, at: $0) }, [nil, nil, nil, nil],
                        "\(name): left alone after its source is gone")
            }
        }

        var tracker = RoomTracker.watching(a)
        tracker.countAttempts(20, on: a, opening: b, at: 100)
        tracker.update(open: [b], now: start + 100)
        t.equal([110, 111, 112].map { tracker.read(stopped, b, at: $0) }, [nil, nil, event],
                "\(event): needs three stopped readings")
    }
    do {
        var tracker = RoomTracker.watching(a)
        tracker.countAttempts(20, on: a, opening: b, at: 100)
        tracker.update(open: [b], now: start + 100)
        t.equal((107...149).map { tracker.read(empty, b, at: Double($0)) }.compactMap { $0 }, [],
                "patience: a room without a source gets all 50 s")
        t.equal(tracker.read(empty, b, at: 150), .stuck(watchedFor: 50, attempt: 21),
                "patience: a room without a source is stuck after 50 s")
    }

    // MARK: attempts(for:)

    do {
        var tracker = RoomTracker.watching(a)
        t.equal(tracker.attempts(for: kitchen), 0, "attempts so far: none at first")
        tracker.countAttempts(2, on: a, at: 10)
        t.equal(tracker.attempts(for: kitchen), 2, "attempts so far: every counted one")
        t.equal(tracker.attempts(for: office), 0, "attempts so far: other rooms are unaffected")
        _ = tracker.read(radio, a, at: 20)
        t.equal(tracker.attempts(for: kitchen), 2, "attempts so far: playing radio doesn't reset them")
        _ = tracker.read(airPlaying, a, at: 21)
        t.equal(tracker.attempts(for: kitchen), 0, "attempts so far: playing Airfoil's stream resets them")
    }

    // MARK: isRetrying

    do {
        var tracker = RoomTracker.watching(a)
        t.check(!tracker.isRetrying(kitchen, on: a), "retrying: not without attempts")
        tracker.countAttempts(1, on: a, opening: b, at: 10)
        tracker.update(open: [b], now: start + 11)
        t.check(tracker.isRetrying(kitchen, on: b), "retrying: after an attempt")
        t.check(!tracker.isRetrying(office, on: b), "retrying: not for another room")
        t.check(!tracker.isRetrying(kitchen, on: a), "retrying: not on a closed session")
        t.check(!tracker.isRetrying(kitchen, on: session(50003)), "retrying: not on an unknown session")
        var leftAlone = tracker
        leftAlone.leaveAlone(b)
        t.check(!leftAlone.isRetrying(kitchen, on: b), "retrying: not when left alone")
        _ = tracker.read(airPlaying, b, at: 12)
        t.check(!tracker.isRetrying(kitchen, on: b), "retrying: not after the room played")
    }
    for source in ["x-sonos-vli:RINCON_02005EAB12CD01400:1,airplay:01", "x-rincon:RINCON_02005EAB34EF01400"] {
        var tracker = RoomTracker.watching(a)
        tracker.countAttempts(1, on: a, at: 10)
        for offset in [20.0, 21, 22] { _ = tracker.read(.stopped(source: source), a, at: offset) }
        t.check(!tracker.isRetrying(kitchen, on: a), "retrying: not once recognized by the source \(source)")
        for offset in [37.0, 52, 67] { _ = tracker.read(empty, a, at: offset) }
        t.check(!tracker.isRetrying(kitchen, on: a), "retrying: not when the source \(source) is gone later")
    }
    do {
        var tracker = RoomTracker.watching(a, retriesForever: false)
        tracker.countAttempts(19, on: a, at: 10)
        t.check(tracker.isRetrying(kitchen, on: a), "retrying: before the last attempt")
        tracker.countAttempts(1, on: a, at: 20)
        t.check(!tracker.isRetrying(kitchen, on: a), "retrying: not after the last attempt, while its patience still runs")
        for offset in [70.0, 71, 72] { _ = tracker.read(empty, a, at: offset) }
        t.check(!tracker.isRetrying(kitchen, on: a), "retrying: not after giving up")
        tracker.retriesForever = true
        t.check(isStuck(tracker.read(empty, a, at: 87)), "retrying: stuck again once retrying forever is on")
        t.check(tracker.isRetrying(kitchen, on: a), "retrying: again once retrying forever is on")
    }

    // MARK: what gives attempts back

    do {
        var tracker = RoomTracker.watching(retriesForever: false)
        tracker.useUpAttempts()
        let renamed = Room(mac: kitchen.mac, name: "Dining")
        let moved = session(50001, "10.0.0.9")
        t.equal(tracker.openAndStop(moved, renamed, at: 300), .gaveUp(attempts: 20),
                "attempts: belong to the MAC, not to the name or address")
    }
    do {
        var tracker = RoomTracker.watching(retriesForever: false)
        tracker.useUpAttempts()
        t.equal(tracker.openAndStop(a, office, at: 300), .stuck(watchedFor: 10, attempt: 1),
                "attempts: other rooms are unaffected")
        _ = tracker.read(airPlaying, a, office, at: 311)
        t.equal(tracker.openAndStop(b, at: 400), .gaveUp(attempts: 20),
                "attempts: another room playing gives nothing back")
    }
    do {
        var tracker = RoomTracker.watching(retriesForever: false)
        tracker.useUpAttempts(opening: a)
        tracker.update(open: [a], now: start + 300)
        t.equal(tracker.read(airPlaying, a, at: 305), .playing(after: 5, wasFixed: true),
                "attempts: the last one can still fix the room")
        t.equal(tracker.openAndStop(b, at: 400), .stuck(watchedFor: 10, attempt: 1),
                "attempts: playing gives all of them back")
    }
    do {
        var tracker = RoomTracker.watching(a)
        for offset in 8...10 { _ = tracker.read(empty, a, at: Double(offset)) }
        tracker.countAttempt(kitchen, on: a, opened: nil, now: start + 14)
        t.equal([tracker.read(empty, a, at: 40), tracker.read(empty, a, at: 41)], [nil, nil],
                "attempts: a session that survives one needs a new run")
        t.equal(tracker.read(empty, a, at: 42), .stuck(watchedFor: 42, attempt: 2),
                "attempts: a surviving session is stuck again after three readings")
    }

    // MARK: sessions left alone

    do {
        var tracker = RoomTracker.watching(retriesForever: false)
        tracker.useUpAttempts(opening: a)
        tracker.update(open: [a], now: start + 300)
        for offset in [348.0, 349, 350] { _ = tracker.read(empty, a, at: offset) }
        t.equal(tracker.sessionsToRead(now: start + 364.5), [], "left alone: not due before 15 s")
        t.equal(tracker.sessionsToRead(now: start + 365), [a], "left alone: due after 15 s")
        t.equal(tracker.delayUntilNextPoll(now: start + 351), 2, "left alone: not under close watch")
        t.equal(tracker.read(airPlaying, a, at: 365), .playing(after: 65, wasFixed: false),
                "left alone: playing after giving up is noticed, but not as fixed")
        t.equal(tracker.openAndStop(b, at: 400), .stuck(watchedFor: 10, attempt: 1),
                "left alone: playing gives the attempts back")
    }
    do {
        var tracker = RoomTracker.watching(a)
        for offset in 8...10 { _ = tracker.read(empty, a, at: Double(offset)) }
        tracker.leaveAlone(a)
        t.equal((11...14).map { tracker.read(empty, a, at: Double($0)) }, [nil, nil, nil, nil],
                "left alone by the caller: no longer stuck")
        t.equal(tracker.openAndStop(b, at: 100), .stuck(watchedFor: 10, attempt: 1),
                "left alone by the caller: a new session is judged afresh and no attempt was counted")
    }

    // MARK: poll timing

    do {
        var tracker = RoomTracker.watching(a)
        t.equal(tracker.sessionsToRead(now: start), [a], "timing: a new session is due at once")
        _ = tracker.read(.other("TRANSITIONING"), a, at: 58)
        t.equal(tracker.sessionsToRead(now: start + 59), [a], "timing: a young session is due on every poll")
        t.equal(tracker.delayUntilNextPoll(now: start + 59), 1, "timing: 1 s between polls of a young session")
        _ = tracker.read(nil, a, at: 59)
        t.equal(tracker.delayUntilNextPoll(now: start + 60), 2, "timing: 2 s between polls from 60 s on")
        t.equal(tracker.sessionsToRead(now: start + 73.5), [], "timing: an older session is not due before 15 s")
        t.equal(tracker.sessionsToRead(now: start + 74), [a], "timing: an older session is due after 15 s")
    }
    do {
        var tracker = RoomTracker.watching(a, b)
        _ = tracker.read(airPlaying, a, at: 1)
        t.equal(tracker.sessionsToRead(now: start + 2), [b], "timing: only the undecided session is due")
        t.equal(tracker.delayUntilNextPoll(now: start + 2), 1, "timing: one undecided young session keeps polls close")
        tracker.update(open: [], now: start + 3)
        t.equal(tracker.delayUntilNextPoll(now: start + 3), 2, "timing: 2 s with no session open")
    }

    // MARK: sessions that were open before tracking began

    do {
        var tracker = RoomTracker(airfoilWasRunning: true)
        tracker.update(open: [a], now: start)
        tracker.update(open: [a, b], now: start + 2)
        t.equal(tracker.read(airPlaying, a, at: 5), .playing(after: nil, wasFixed: false), "open before: time to play is unknown")
        t.equal(tracker.read(airPlaying, b, at: 5), .playing(after: 3, wasFixed: false), "open before: applies to the first update only")
    }
    do {
        var tracker = RoomTracker(airfoilWasRunning: true)
        tracker.update(open: [], now: start)
        tracker.update(open: [a], now: start + 2)
        t.equal(tracker.read(airPlaying, a, at: 5), .playing(after: 3, wasFixed: false), "open before: an empty first update counts as the first")
    }
    do {
        var tracker = RoomTracker(airfoilWasRunning: true)
        tracker.update(open: [a], now: start)
        t.equal([tracker.read(empty, a, at: 5), tracker.read(empty, a, at: 6), tracker.read(empty, a, at: 7)],
                [nil, nil, nil], "open before: still has to be watched for the grace period")
        t.equal(tracker.read(empty, a, at: 8), .stuck(watchedFor: 8, attempt: 1), "open before: can be stuck")
    }

    // MARK: closed and unknown sessions

    do {
        var tracker = RoomTracker.watching(a)
        _ = tracker.read(airPlaying, a, at: 1)
        tracker.update(open: [], now: start + 2)
        t.equal(tracker.sessionsToRead(now: start + 2), [], "closed: not read")
        t.equal(tracker.read(airPlaying, a, at: 3), nil, "closed: a late reading is ignored")
        tracker.update(open: [a], now: start + 100)
        t.equal(tracker.read(airPlaying, a, at: 106), .playing(after: 6, wasFixed: false), "closed: a reused port is a new session")
    }
    do {
        var tracker = RoomTracker.watching(a)
        let sameAddress = b
        let samePort = session(a.localPort, "10.0.0.2")
        for other in [sameAddress, samePort] {
            t.equal((8...11).map { tracker.read(empty, other, at: Double($0)) }, [nil, nil, nil, nil],
                    "unknown: readings are ignored")
        }
        t.equal(tracker.sessionsToRead(now: start + 12), [a], "unknown: readings don't add a session")
    }
}
