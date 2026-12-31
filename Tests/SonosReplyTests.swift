import Foundation

private func status(_ elements: String) -> Data {
    Data("""
        <?xml-stylesheet type="text/xsl" href="/xml/review.xsl"?><ZPSupportInfo><ZPInfo>\(elements)\
        </ZPInfo><!-- SDT: 22 ms --></ZPSupportInfo>
        """.utf8)
}

private func envelope(_ action: String, _ elements: String) -> Data {
    Data("""
        <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" \
        s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/"><s:Body>\
        <u:\(action)Response xmlns:u="urn:schemas-upnp-org:service:AVTransport:1">\(elements)\
        </u:\(action)Response></s:Body></s:Envelope>
        """.utf8)
}

func testSonosReply(_ t: inout Runner) {
    let name = "<ZoneName>Living Room (R)</ZoneName>"
    let mac = "<MACAddress>02:00:5E:AB:12:CD</MACAddress>"

    // MARK: room

    t.equal(SonosReply.room(fromStatus: status(name + "<SerialNumber>1</SerialNumber>" + mac)),
            Room(mac: "02005EAB12CD", name: "Living Room (R)"), "room: MAC without colons, and the name")
    t.equal(SonosReply.room(fromStatus: status(name + "<MACAddress>02:00:5e:ab:12:cd</MACAddress>"))?.mac,
            "02005EAB12CD", "room: MAC in uppercase")
    t.equal(SonosReply.room(fromStatus: status("<ZoneName>Tom &amp; Zoë&#39;s &lt;Den&gt;</ZoneName>" + mac))?.name,
            "Tom & Zoë's <Den>", "room: escaped characters in the name are decoded")
    for bad in ["02:00:5E:AB:12", "02:00:5E:AB:12:CD:00", "02:00:5E:AB:12:CG", ""] {
        t.equal(SonosReply.room(fromStatus: status(name + "<MACAddress>\(bad)</MACAddress>")), nil,
                "room: none with the MAC '\(bad)'")
    }
    t.equal(SonosReply.room(fromStatus: status(name)), nil, "room: none without a MAC")
    t.equal(SonosReply.room(fromStatus: status(mac)), nil, "room: none without a name")
    t.equal(SonosReply.room(fromStatus: status(name + mac).dropLast(20)), nil, "room: none from a truncated reply")
    t.equal(SonosReply.room(fromStatus: Data()), nil, "room: none from an empty reply")

    // MARK: text

    let transport = envelope("GetTransportInfo", """
        <CurrentTransportState>STOPPED</CurrentTransportState>\
        <CurrentTransportStatus>OK</CurrentTransportStatus><CurrentSpeed>1</CurrentSpeed>
        """)
    t.equal(SonosReply.text(of: "CurrentTransportState", in: transport), "STOPPED", "text: transport state")

    let source = "x-sonos-vli:RINCON_02005EAB34EF01400:1,airplay:0123456789abcdef0123456789abcdef"
    let metadata = "<CurrentURIMetaData>&lt;DIDL-Lite&gt;&lt;CurrentURI&gt;wrong&lt;/CurrentURI&gt;&lt;/DIDL-Lite&gt;"
        + "</CurrentURIMetaData>"
    t.equal(SonosReply.text(of: "CurrentURI", in: envelope("GetMediaInfo", "<CurrentURI>\(source)</CurrentURI>" + metadata)),
            source, "text: source of a room with a stream")
    t.equal(SonosReply.text(of: "CurrentURI", in: envelope("GetMediaInfo", "<CurrentURI></CurrentURI>" + metadata)),
            "", "text: an empty element is an empty string")
    t.equal(SonosReply.text(of: "CurrentURI", in: envelope("GetMediaInfo", "<CurrentURI/>" + metadata)),
            "", "text: a self-closed element is an empty string")
    t.equal(SonosReply.text(of: "CurrentURI", in: envelope("GetMediaInfo", metadata)), nil,
            "text: a missing element is nil, even when escaped metadata mentions it")
    t.equal(SonosReply.text(of: "CurrentURI", in: envelope("GetMediaInfo", "<CurrentURI></CurrentURI>").dropLast(20)), nil,
            "text: a truncated reply is nil, not an empty source")
}
