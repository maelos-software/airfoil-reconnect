import Foundation

/// Reads a Sonos speaker's identity and playback state over its local HTTP interface.
struct SonosClient: Sendable {
    enum Answer: Equatable, Sendable {
        case reading(RoomReading)
        /// The device is there but has no Sonos interface.
        case notSonos
        case none
    }

    private let http: URLSession

    init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 2
        configuration.timeoutIntervalForResource = 3
        configuration.connectionProxyDictionary = [:]
        http = URLSession(configuration: configuration)
    }

    /// Asks the speaker at `address` what it is doing. Pass its room once that is known.
    func ask(_ address: String, room known: Room?) async -> Answer {
        var room = known
        if room == nil, let url = URL(string: "http://\(address):1400/status/zp") {
            do {
                room = SonosReply.room(fromStatus: try await body(of: URLRequest(url: url)))
            } catch let error as URLError where error.code == .cannotConnectToHost {
                return .notSonos
            } catch {}
        }
        guard let room, let state = await state(at: address) else { return .none }
        return .reading(RoomReading(room: room, state: state))
    }

    private func state(at address: String) async -> RoomReading.State? {
        guard let transport = await call("GetTransportInfo", at: address),
              let state = SonosReply.text(of: "CurrentTransportState", in: transport), !state.isEmpty
        else { return nil }
        guard state == "PLAYING" || state == "STOPPED" else { return .other(state) }
        guard let media = await call("GetMediaInfo", at: address),
              let source = SonosReply.text(of: "CurrentURI", in: media)
        else { return nil }
        return state == "PLAYING" ? .playing(source: source) : .stopped(source: source)
    }

    private func call(_ action: String, at address: String) async -> Data? {
        guard let url = URL(string: "http://\(address):1400/MediaRenderer/AVTransport/Control") else { return nil }
        let service = "urn:schemas-upnp-org:service:AVTransport:1"
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("text/xml; charset=\"utf-8\"", forHTTPHeaderField: "Content-Type")
        request.setValue("\"\(service)#\(action)\"", forHTTPHeaderField: "SOAPACTION")
        request.httpBody = Data("""
            <?xml version="1.0"?>\
            <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" \
            s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/"><s:Body>\
            <u:\(action) xmlns:u="\(service)"><InstanceID>0</InstanceID></u:\(action)>\
            </s:Body></s:Envelope>
            """.utf8)
        return try? await body(of: request)
    }

    private func body(of request: URLRequest) async throws -> Data {
        let (data, response) = try await http.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }
}

enum SonosReply {
    /// The text of the first element called `name`, nil when there is none or the XML is broken.
    static func text(of name: String, in xml: Data) -> String? {
        guard let document = try? XMLDocument(data: xml, options: .nodeLoadExternalEntitiesNever) else { return nil }
        return try? document.nodes(forXPath: "//*[local-name()='\(name)']").first?.stringValue
    }

    static func room(fromStatus xml: Data) -> Room? {
        guard let address = text(of: "MACAddress", in: xml), let name = text(of: "ZoneName", in: xml) else { return nil }
        let mac = address.replacingOccurrences(of: ":", with: "").uppercased()
        guard mac.count == 12, mac.allSatisfy(\.isHexDigit) else { return nil }
        return Room(mac: mac, name: name)
    }
}
