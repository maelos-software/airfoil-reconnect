import Foundation

/// What the menu says about the app and the rooms.
struct Overview: Equatable {
    struct RoomLine: Equatable {
        let name: String
        let state: String
    }

    struct Fix: Equatable {
        let room: String
        let date: Date
    }

    enum Permission: Equatable {
        case automation
        case localNetwork
    }

    var airfoilIsRunning = false
    /// Nil until the user has answered macOS's prompt.
    var mayControlAirfoil: Bool?
    var isOn = true
    var retriesForever = true
    var reconnecting: Room?
    var rooms: [RoomLine] = []
    /// Connected speakers that have never answered. Airfoil's other AirPlay devices don't count.
    var silentSpeakers = 0
    var lastFix: Fix?

    /// The permission that is missing, as far as the app can tell.
    var missingPermission: Permission? {
        guard airfoilIsRunning else { return nil }
        if mayControlAirfoil == false { return .automation }
        return rooms.isEmpty && silentSpeakers > 0 ? .localNetwork : nil
    }

    /// A hidden icon comes back while a permission is missing, since the app can't do its job then.
    func showsIcon(isHidden: Bool) -> Bool {
        !isHidden || missingPermission != nil
    }

    var headline: String {
        guard airfoilIsRunning else { return "Airfoil isn’t running" }
        guard mayControlAirfoil != nil else { return "Waiting for your permission" }
        switch missingPermission {
        case .automation: return "Not allowed to control Airfoil"
        case .localNetwork: return "Can’t reach the speakers"
        case nil: break
        }
        if let reconnecting { return "Reconnecting \(reconnecting.name)…" }
        if !isOn { return "Reconnecting is off" }
        switch rooms.count {
        case 0: return "No Sonos rooms connected"
        case 1: return "Watching 1 room"
        default: return "Watching \(rooms.count) rooms"
        }
    }

    func fixText(now: Date) -> String? {
        guard let lastFix else { return nil }
        let isToday = Calendar.current.isDate(lastFix.date, inSameDayAs: now)
        let time = lastFix.date.formatted(date: .omitted, time: .shortened)
        let day = lastFix.date.formatted(.dateTime.month(.abbreviated).day())
        return "Fixed \(lastFix.room) " + (isToday ? "at \(time)" : "on \(day) at \(time)")
    }

    /// How far the app has come with a stuck room.
    enum Rescue: Equatable {
        case reconnecting
        case betweenTries
        case gaveUp
    }

    static func text(for state: RoomReading.State, rescue: Rescue?) -> String {
        if rescue == .reconnecting { return "Reconnecting" }
        switch state {
        case .playing(let source): return source.contains("airplay:") ? "Playing" : "Playing something else"
        case .stopped(let source) where source.contains("airplay:"): return "Stopped"
        case .stopped(let source) where source.hasPrefix("x-rincon:"): return "Grouped"
        case .stopped:
            switch rescue {
            case .betweenTries: return "Retrying"
            case .gaveUp: return "Gave up"
            default: return "Not playing"
            }
        case .other("PAUSED_PLAYBACK"): return "Paused"
        case .other("TRANSITIONING"): return "Starting"
        case .other: return "Not playing"
        }
    }
}
