import AppKit
import CoreServices

/// Controls one running Airfoil process through Apple events. Events are addressed to the process id
/// because one addressed to the app by name would launch Airfoil after it has quit.
struct Airfoil: SpeakerControl {
    struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    enum Permission: Sendable {
        case allowed
        case denied
        case airfoilQuit
        case unknown(OSStatus)
    }

    static let bundleIdentifier = "com.rogueamoeba.Airfoil"
    private static let replyTimeout: TimeInterval = 5

    let pid: pid_t

    static func running() -> Airfoil? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
            .first { !$0.isTerminated }
            .map { Airfoil(pid: $0.processIdentifier) }
    }

    var isRunning: Bool { kill(pid, 0) == 0 }

    /// Whether macOS lets this helper control Airfoil. If the user hasn't decided yet, macOS shows its
    /// prompt and this returns once they have answered.
    func requestPermission() async -> Permission {
        let pid = pid
        return await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                let target = NSAppleEventDescriptor(processIdentifier: pid)
                let status = AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, true)
                switch status {
                case noErr: continuation.resume(returning: .allowed)
                case OSStatus(errAEEventNotPermitted), OSStatus(errAEEventWouldRequireUserConsent):
                    continuation.resume(returning: .denied)
                case OSStatus(procNotFound): continuation.resume(returning: .airfoilQuit)
                default: continuation.resume(returning: .unknown(status))
                }
            }
        }
    }

    /// The id of the one speaker that belongs to `room`. Airfoil's ids start with the speaker's MAC.
    func speaker(for room: Room) throws -> String {
        let every = NSAppleEventDescriptor(
            descriptorType: code("abso"),
            data: withUnsafeBytes(of: code("all ")) { Data($0) }
        )
        guard let every else { throw Failure(description: "could not build the speaker query") }
        let speakers = specifier(kind: "AFSp", form: "indx", selecting: every)
        let ids = try value(of: "ID  ", in: speakers)
        let all = (0..<ids.numberOfItems).compactMap { ids.atIndex($0 + 1)?.stringValue }
        let matches = all.filter { $0.uppercased().hasPrefix(room.mac + "@") }
        guard matches.count == 1 else {
            throw Failure(description: "Airfoil lists \(matches.count) speakers with the id \(room.mac)")
        }
        return matches[0]
    }

    func isConnected(_ speaker: String) throws -> Bool {
        let connected = try value(of: "Conn", in: specifier(speaker: speaker))
        guard connected.descriptorType == typeTrue || connected.descriptorType == typeFalse
                || connected.descriptorType == typeBoolean
        else { throw Failure(description: "Airfoil did not say whether the speaker is connected") }
        return connected.booleanValue
    }

    func connect(_ speaker: String) throws {
        _ = try send("RAAF", "Conn", specifier(speaker: speaker))
    }

    func disconnect(_ speaker: String) throws {
        _ = try send("RAAF", "Disc", specifier(speaker: speaker))
    }

    private func value(of property: String, in object: NSAppleEventDescriptor) throws -> NSAppleEventDescriptor {
        let name = NSAppleEventDescriptor(typeCode: code(property))
        let reply = try send("core", "getd", specifier(kind: "prop", form: "prop", selecting: name, from: object))
        guard let value = reply.paramDescriptor(forKeyword: keyDirectObject) else {
            throw Failure(description: "Airfoil sent an empty reply")
        }
        return value
    }

    private func send(
        _ eventClass: String, _ eventID: String, _ object: NSAppleEventDescriptor
    ) throws -> NSAppleEventDescriptor {
        let event = NSAppleEventDescriptor(
            eventClass: code(eventClass),
            eventID: code(eventID),
            targetDescriptor: NSAppleEventDescriptor(processIdentifier: pid),
            returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID)
        )
        event.setParam(object, forKeyword: keyDirectObject)
        let reply: NSAppleEventDescriptor
        do {
            reply = try event.sendEvent(options: [.waitForReply, .neverInteract], timeout: Self.replyTimeout)
        } catch {
            throw Failure(description: "Airfoil did not accept the request (error \((error as NSError).code))")
        }
        if let status = reply.paramDescriptor(forKeyword: keyErrorNumber)?.int32Value, status != 0 {
            let text = reply.paramDescriptor(forKeyword: keyErrorString)?.stringValue
            throw Failure(description: "Airfoil answered with error \(status)" + (text.map { ": \($0)" } ?? ""))
        }
        return reply
    }

    private func specifier(speaker: String) -> NSAppleEventDescriptor {
        specifier(kind: "AFSp", form: "ID  ", selecting: NSAppleEventDescriptor(string: speaker))
    }

    private func specifier(
        kind: String, form: String, selecting: NSAppleEventDescriptor, from container: NSAppleEventDescriptor = .null()
    ) -> NSAppleEventDescriptor {
        let record = NSAppleEventDescriptor.record()
        record.setDescriptor(NSAppleEventDescriptor(typeCode: code(kind)), forKeyword: AEKeyword(keyAEDesiredClass))
        record.setDescriptor(NSAppleEventDescriptor(enumCode: code(form)), forKeyword: AEKeyword(keyAEKeyForm))
        record.setDescriptor(selecting, forKeyword: AEKeyword(keyAEKeyData))
        record.setDescriptor(container, forKeyword: AEKeyword(keyAEContainer))
        return record.coerce(toDescriptorType: typeObjectSpecifier) ?? record
    }

    private func code(_ text: String) -> FourCharCode {
        text.utf8.reduce(0) { $0 << 8 | FourCharCode($1) }
    }
}
