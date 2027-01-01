import Foundation

private let kitchen = Room(mac: "02005EAB12CD", name: "Kitchen")
private let kitchenLine = Overview.RoomLine(name: "Kitchen", state: "Playing")
private let officeLine = Overview.RoomLine(name: "Office", state: "Playing")

func testOverview(_ t: inout Runner) {
    // MARK: headline

    var overview = Overview()
    overview.isOn = false
    overview.reconnecting = kitchen
    overview.silentSpeakers = 1
    t.equal(overview.headline, "Airfoil isn’t running", "headline: Airfoil not running comes first")
    overview.airfoilIsRunning = true
    t.equal(overview.headline, "Waiting for your permission", "headline: then the unanswered permission")
    overview.mayControlAirfoil = false
    t.equal(overview.headline, "Not allowed to control Airfoil", "headline: then the denied permission")
    overview.mayControlAirfoil = true
    t.equal(overview.headline, "Can’t reach the speakers", "headline: then unreachable speakers")
    overview.silentSpeakers = 0
    t.equal(overview.headline, "Reconnecting Kitchen…", "headline: then the room being reconnected")
    overview.reconnecting = nil
    t.equal(overview.headline, "Reconnecting is off", "headline: then reconnecting turned off")
    overview.isOn = true
    t.equal(overview.headline, "No Sonos rooms connected", "headline: no rooms")
    overview.rooms = [kitchenLine]
    t.equal(overview.headline, "Watching 1 room", "headline: one room")
    overview.rooms = [kitchenLine, officeLine]
    t.equal(overview.headline, "Watching 2 rooms", "headline: several rooms")

    // MARK: missingPermission

    for (isRunning, mayControl, rooms, silent, expected, name) in [
        (false, false, [], 1, nil, "none while Airfoil isn't running"),
        (true, false, [kitchenLine], 0, .automation, "Automation when control was denied"),
        (true, false, [], 2, .automation, "Automation when speakers are silent too"),
        (true, true, [], 1, .localNetwork, "Local Network when the only speaker is silent"),
        (true, true, [kitchenLine], 2, nil, "none when one room is readable"),
        (true, true, [], 0, nil, "none without any speaker"),
    ] as [(Bool, Bool?, [Overview.RoomLine], Int, Overview.Permission?, String)] {
        var overview = Overview()
        overview.airfoilIsRunning = isRunning
        overview.mayControlAirfoil = mayControl
        overview.rooms = rooms
        overview.silentSpeakers = silent
        t.equal(overview.missingPermission, expected, "missing permission: \(name)")
        t.equal(overview.showsIcon(isHidden: true), expected != nil, "hidden icon: \(name)")
        t.check(overview.showsIcon(isHidden: false), "visible icon: \(name)")
    }

    // MARK: fixText

    let midnight = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_700_000_000))
    let now = midnight.addingTimeInterval(600)
    t.equal(Overview().fixText(now: now), nil, "fix: nothing without a fix")
    for (date, isToday, name) in [
        (midnight, true, "today"),
        (midnight.addingTimeInterval(-600), false, "20 minutes ago but yesterday"),
    ] {
        var overview = Overview()
        overview.lastFix = Overview.Fix(room: "Kitchen", date: date)
        let time = date.formatted(date: .omitted, time: .shortened)
        let text = overview.fixText(now: now) ?? ""
        t.check(text.hasSuffix("at \(time)"), "fix \(name): ends with the time")
        t.check(text.contains("Kitchen"), "fix \(name): names the room")
        t.equal(text.contains(" on "), !isToday, "fix \(name): names the day only when it isn't today")
    }

    // MARK: text for a room

    let airPlay = "x-sonos-vli:RINCON_02005EAB12CD01400:1,airplay:0123456789ab"
    let group = "x-rincon:RINCON_02005EAB34EF01400"
    let queue = "x-rincon-queue:RINCON_02005EAB12CD01400#0"
    for (state, expected) in [
        (.playing(source: airPlay), "Playing"),
        (.playing(source: queue), "Playing something else"),
        (.playing(source: ""), "Playing something else"),
        (.stopped(source: airPlay), "Stopped"),
        (.stopped(source: group), "Grouped"),
        (.other("PAUSED_PLAYBACK"), "Paused"),
        (.other("TRANSITIONING"), "Starting"),
    ] as [(RoomReading.State, String)] {
        for rescue in [nil, .betweenTries, .gaveUp] as [Overview.Rescue?] {
            t.equal(Overview.text(for: state, rescue: rescue), expected,
                    "room text: \(state), rescue: \(String(describing: rescue))")
        }
        t.equal(Overview.text(for: state, rescue: .reconnecting), "Reconnecting",
                "room text: reconnecting wins over \(state)")
    }
    for source in ["", queue] {
        for (rescue, expected) in [
            (nil, "Not playing"), (.betweenTries, "Retrying"), (.gaveUp, "Gave up"), (.reconnecting, "Reconnecting"),
        ] as [(Overview.Rescue?, String)] {
            t.equal(Overview.text(for: .stopped(source: source), rescue: rescue), expected,
                    "room text: stopped with the source '\(source)', rescue: \(String(describing: rescue))")
        }
    }
    let unknown = Overview.text(for: .other("MADE_UP_STATE"), rescue: nil)
    t.check(!unknown.isEmpty && !unknown.contains("_") && unknown != unknown.uppercased(),
            "room text: an unknown state is never a raw code")
}
