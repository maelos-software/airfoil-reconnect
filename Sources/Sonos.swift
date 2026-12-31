import Foundation

/// Reads a Sonos speaker's identity and playback state over its local HTTP interface.
struct SonosClient: Sendable {
    private let http: URLSession

    init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 2
        configuration.timeoutIntervalForResource = 3
        configuration.connectionProxyDictionary = [:]
        http = URLSession(configuration: configuration)
    }

    /// The room at `address`, or nil when it isn't a Sonos speaker or doesn't answer.
    func room(at address: String) async -> Room? {
        guard let url = URL(string: "http://\(address):1400/status/zp"),
              let body = await body(of: URLRequest(url: url))
        else { return nil }
        return SonosReply.room(fromStatus: body)
    }

    func state(at address: String) async -> RoomReading.State? {
        guard let body = await call("GetTransportInfo", at: address) else { return nil }
        switch SonosReply.text(of: "CurrentTransportState", in: body) {
        case nil, "": return nil
        case "PLAYING": return .playing
        case "STOPPED":
            guard let media = await call("GetMediaInfo", at: address),
                  let source = SonosReply.text(of: "CurrentURI", in: media)
            else { return nil }
            return .stopped(source: source)
        case let other?: return .other(other)
        }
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
        return await body(of: request)
    }

    private func body(of request: URLRequest) async -> Data? {
        guard let (data, response) = try? await http.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200
        else { return nil }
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
