import XCTest
@testable import ST2110Kit

/// Synthetische NMOS-Antworten (nach AMWA IS-04 v1.3 aufgebaut, NICHT von
/// echter Blackmagic-Hardware mitgeschnitten).
struct FixtureFetcher: HTTPFetching {
    let files: [String: String]   // Pfadende -> Dateiname
    func get(_ url: URL) async throws -> (Data, Int) {
        for (suffix, file) in files where url.absoluteString.hasSuffix(suffix) {
            let u = Bundle.module.url(forResource: file, withExtension: nil, subdirectory: "Fixtures")!
            return (try Data(contentsOf: u), 200)
        }
        if url.absoluteString.hasSuffix("/x-nmos/node/") { return (Data("[\"v1.2/\",\"v1.3/\"]".utf8), 200) }
        return (Data(), 404)
    }
    func send(_ url: URL, method: String, body: Data) async throws -> (Data, Int) { (Data("{}".utf8), 200) }
}

final class ST2110KitTests: XCTestCase {
    let fetcher = FixtureFetcher(files: [
        "v1.3/self": "node_self.json", "v1.3/devices": "devices.json", "v1.3/flows": "flows.json",
        "v1.3/senders": "senders.json", "v1.sdp": "v1.sdp",
    ])

    func testResolveAndInventoryAndGrouping() async throws {
        let client = NMOSClient(http: fetcher)
        let base = try await client.resolveBase("192.168.10.21")
        XCTAssertEqual(base.absoluteString, "http://192.168.10.21/x-nmos/node/v1.3/")
        let inv = try await client.inventory(base: base, isRegistry: false)
        XCTAssertEqual(inv.senders.count, 5)
        let groups = SourceGrouping.group(inv)
        // Kamera 1 (Grouphint) + SDI 2 (Nummer im Label); Zusatzdaten gehören zur Gruppe
        XCTAssertEqual(groups.count, 2)
        let cam1 = try XCTUnwrap(groups.first { $0.title == "Kamera 1" })
        XCTAssertEqual(cam1.video?.id, "snd-v1")
        XCTAssertEqual(cam1.audio.map(\.id), ["snd-a1"])
        XCTAssertEqual(cam1.data?.id, "snd-d1")
        XCTAssertTrue(cam1.pairingCertain)
        XCTAssertEqual(cam1.formatSummary, "1920×1080p25, 10 Bit")
        XCTAssertEqual(cam1.connectionAPI?.absoluteString, "http://192.168.10.21/x-nmos/connection/v1.1/")
        let sdi2 = try XCTUnwrap(groups.first { $0.video?.id == "snd-v2" })
        XCTAssertEqual(sdi2.audio.map(\.id), ["snd-a2"])
        XCTAssertNil(sdi2.data)
        XCTAssertEqual(sdi2.formatSummary, "1920×1080i50, 10 Bit")
        XCTAssertFalse(sdi2.pairingCertain)
        XCTAssertTrue(sdi2.videoFlow?.isInterlaced ?? false)
        let sdp = try await client.sdp(for: cam1.video!, connectionAPI: nil)
        XCTAssertTrue(sdp.contains("m=video"))
        do {
            _ = try await client.sdp(for: sdi2.video!, connectionAPI: nil)
            XCTFail("SDP ohne manifest_href darf nicht gelingen")
        } catch {}
    }

    func testAddressRanges() {
        XCTAssertEqual(AddressRange.parse("192.168.10.1-254")?.count, 254)
        XCTAssertEqual(AddressRange.parse("10.0.0.0/24")?.count, 256)
        XCTAssertEqual(AddressRange.parse("239.1.1.1")?.count, 1)
        XCTAssertNil(AddressRange.parse("300.1.1.1"))
        let list = AddressRange.parseList("239.0.0.0/8, 192.168.1.10-192.168.1.20")!
        XCTAssertEqual(list.count, 2)
        XCTAssertTrue(list[0].contains(IPv4("239.21.1.1")!))
        XCTAssertFalse(list[0].contains(IPv4("238.1.1.1")!))
        XCTAssertTrue(IPv4("239.1.2.3")!.isMulticast)
        XCTAssertEqual(PortList.parse("80, 8080"), [80, 8080])
        XCTAssertNil(PortList.parse("80, 99999"))
    }

    func testSDPSplitting() {
        let combined = """
        v=0\r\no=- 1 1 IN IP4 10.0.0.1\r\ns=Kombi\r\nt=0 0\r\na=group:DUP a b\r\n\
        m=video 5004 RTP/AVP 96\r\nc=IN IP4 239.1.1.1/64\r\na=rtpmap:96 raw/90000\r\n\
        m=audio 5004 RTP/AVP 97\r\nc=IN IP4 239.1.1.2/64\r\na=rtpmap:97 L24/48000/8\r\n\
        m=video 5004 RTP/AVP 100\r\nc=IN IP4 239.1.1.3/64\r\na=rtpmap:100 smpte291/90000\r\n
        """
        let s = SDPText.sections(combined)
        XCTAssertEqual(s.map(\.kind), [.video, .audio, .data])
        XCTAssertTrue(s[1].text.hasPrefix("v=0"))
        XCTAssertTrue(s[1].text.contains("L24/48000/8"))
        XCTAssertFalse(s[1].text.contains("m=video"))
        XCTAssertFalse(s[0].text.contains("a=group"))
    }

    func testStreamComparison() throws {
        func parse(_ s: String) throws -> StreamComparison { try JSONDecoder().decode(StreamComparison.self, from: Data(s.utf8)) }
        let same = try parse(#"{"kind":"video","ambiguous":false,"repeating":false,"unrelated":false,"pairs":50,"identical":50,"broken":0,"missing":0,"frame_offset":2,"rtp_constant":true,"same_size":true,"frame_ms":40,"delay_min_ms":80,"delay_avg_ms":80.1,"delay_max_ms":80.2,"rtp_delta_ms":0,"luma_diff_percent":0,"luma_diff_max_percent":0,"luma_shift_percent":0,"chroma_diff_percent":0,"lost_a":0,"lost_b":0,"series":{"delay_ms":{"t":[0,0.04],"v":[80,80.2]},"diff_percent":{"t":[0,0.04],"v":[0,0]}}}"#)
        XCTAssertEqual(same.worstLevel, 0)
        XCTAssertEqual(same.identicalPercent, 100)
        XCTAssertTrue(same.findings.contains { $0.text == "Alle 50 Bilder sind bitgenau gleich." })
        let other = try parse(#"{"kind":"audio","ambiguous":false,"silent":false,"unrelated":true,"samples":100000,"identical":99999,"delay_avg_ms":-20,"rtp_delta_ms":null,"correlation":0.1,"level_diff_db":null,"lost_a":3,"lost_b":0}"#)
        XCTAssertEqual(other.worstLevel, 2)
        XCTAssertEqual(other.findings.count, 1)
        XCTAssertLessThan(other.identicalPercent, 100)
        let swapped = try parse(#"{"kind":"audio","ambiguous":false,"silent":false,"unrelated":false,"samples":100000,"identical":100000,"delay_avg_ms":-20,"rtp_delta_ms":-20,"correlation":1,"level_diff_db":0,"lost_a":3,"lost_b":0}"#)
        XCTAssertEqual(swapped.worstLevel, 1)
        XCTAssertTrue(swapped.findings.contains { $0.text.contains("vertauscht") })
        XCTAssertTrue(swapped.findings.contains { $0.text == "In A fehlen 3 Pakete." })
    }

    func testOldSourcesWithoutDataSDP() throws {
        var s = SavedSource(name: "Alt", origin: .sdp, videoSDP: "v=0")
        s.dataSDP = "v=0"
        var o = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(s)) as? [String: Any])
        o["dataSDP"] = nil
        let old = try JSONDecoder().decode(SavedSource.self, from: JSONSerialization.data(withJSONObject: o))
        XCTAssertNil(old.dataSDP)
        XCTAssertEqual(old.videoSDP, "v=0")
    }

    func testInterfaceChoiceAndDiagnosis() {
        let wifi = InterfaceSnapshot(name: "en0", displayName: "WLAN", ipv4: "192.168.178.20", netmask: "255.255.255.0", isUp: true, isWireless: true, linkSpeedBps: 1_000_000_000)
        let tb = InterfaceSnapshot(name: "en7", displayName: "Thunderbolt Ethernet", ipv4: "192.168.10.50", netmask: "255.255.255.0", isUp: true, isWireless: false, linkSpeedBps: 10_000_000_000)
        let usb = InterfaceSnapshot(name: "en5", displayName: "USB LAN", ipv4: "10.1.1.2", netmask: "255.255.0.0", isUp: true, isWireless: false, linkSpeedBps: 1_000_000_000)
        XCTAssertEqual(InterfaceChoice.preferred([wifi, usb, tb], senderAddresses: ["10.1.5.5"])?.name, "en5")
        XCTAssertEqual(InterfaceChoice.preferred([wifi, usb, tb], senderAddresses: [])?.name, "en7")
        var d = DiagnosisInput(state: .waiting)
        d.secondsInState = 5
        d.expectsVideo = true
        d.interface = wifi
        d.otherInterfaces = [wifi, tb]
        d.senderAddress = "192.168.10.21"
        let h = Diagnosis.hints(d)
        XCTAssertTrue(h.contains { $0.id == "no-packets" && $0.certainty == .measured })
        let subnet = h.first { $0.id == "if-subnet" }
        XCTAssertEqual(subnet?.certainty, .suspected)
        XCTAssertTrue(subnet?.detail.contains("Thunderbolt Ethernet") ?? false)
        XCTAssertTrue(h.contains { $0.id == "if-wifi" })
        XCTAssertTrue(h.contains { $0.id == "mc-causes" && $0.certainty == .suspected })
    }
}

final class NodeResourceTests: XCTestCase {
    func testNodeResourcesAreConsistent() throws {
        let ids = NMOSNodeResources.Identity.make()
        let r = NMOSNodeResources(ids: ids, label: "2110 Studio", hostname: "mac.local", hostIP: "192.168.10.50", port: 8123,
                                  interfaceName: "en7",
                                  video: .init(width: 1920, height: 1080, fpsNum: 25, fpsDen: 1, destination: "239.50.0.1", port: 5004),
                                  audio: .init(channels: 2, destination: "239.50.0.2", port: 5004), active: true)
        // Die eigenen Ressourcen müssen sich mit dem eigenen IS-04-Client lesen lassen
        let node = try JSONDecoder().decode(NMOSNode.self, from: NMOSNodeResources.json(r.node))
        XCTAssertEqual(node.api?.endpoints?.first?.port, 8123)
        let dev = try JSONDecoder().decode(NMOSDevice.self, from: NMOSNodeResources.json(r.device))
        XCTAssertEqual(dev.connectionAPI?.absoluteString, "http://192.168.10.50:8123/x-nmos/connection/v1.1/")
        let flows = try JSONDecoder().decode([NMOSFlow].self, from: NMOSNodeResources.json(r.flows))
        let senders = try JSONDecoder().decode([NMOSSender].self, from: NMOSNodeResources.json(r.senders))
        var inv = NMOSInventory(baseURL: URL(string: "http://192.168.10.50:8123/x-nmos/node/v1.3/")!, isRegistry: false)
        inv.nodes = [node]; inv.devices = [dev]; inv.flows = flows; inv.senders = senders
        let groups = SourceGrouping.group(inv)
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups.first?.formatSummary, "1920×1080p25, 10 Bit")
        XCTAssertTrue(groups.first?.pairingCertain ?? false)
        XCTAssertEqual(groups.first?.audio.count, 1)
    }

    func testDestinationsGrouping() throws {
        let recs = """
        [{"id":"r1","label":"SDI Out 1 Video","format":"urn:x-nmos:format:video","transport":"urn:x-nmos:transport:rtp.mcast","device_id":"d"},
         {"id":"r2","label":"SDI Out 1 Audio","format":"urn:x-nmos:format:audio","transport":"urn:x-nmos:transport:rtp.mcast","device_id":"d","subscription":{"sender_id":"s9","active":true}},
         {"id":"r3","label":"SDI Out 2 Video","format":"urn:x-nmos:format:video","transport":"urn:x-nmos:transport:rtp.mcast","device_id":"d"}]
        """
        var inv = NMOSInventory(baseURL: URL(string: "http://x/x-nmos/node/v1.3/")!, isRegistry: false)
        inv.receivers = try JSONDecoder().decode([NMOSReceiver].self, from: Data(recs.utf8))
        let d = SourceGrouping.destinations(inv)
        XCTAssertEqual(d.count, 2)
        XCTAssertEqual(d.first?.title, "SDI Out 1")
        XCTAssertEqual(d.first?.audio.first?.id, "r2")
        XCTAssertEqual(d.first?.connectedSenderIDs, ["s9"])
    }

    func testStreamBandwidth() {
        // 1080p25 10 Bit 4:2:2 ≈ 1,09 Gbit/s, 1080p60 ≈ 2,6 Gbit/s
        let p25 = StreamBandwidth.videoMbps(width: 1920, height: 1080, fps: 25, depth: 10, sampling: "YCbCr-4:2:2")
        let p60 = StreamBandwidth.videoMbps(width: 1920, height: 1080, fps: 60, depth: 10, sampling: "YCbCr-4:2:2")
        XCTAssertEqual(p25, 1088.6, accuracy: 5)
        XCTAssertEqual(p60, 2612.7, accuracy: 10)
        let a16 = StreamBandwidth.audioMbps(channels: 16, bitsPerSample: 24, sampleRate: 48000, ptimeMs: 0.125)
        XCTAssertGreaterThan(a16, 18)
        XCTAssertLessThan(a16, 24)
    }

    func testSlowLinkHintUsesExpectedRate() {
        func input(expected: Double, link: UInt64) -> DiagnosisInput {
            var d = DiagnosisInput(state: .receiving)
            d.expectsVideo = true
            d.expectedMbps = expected
            d.interface = InterfaceSnapshot(name: "en14", displayName: "USB LAN", ipv4: "192.168.88.2", netmask: "255.255.255.0",
                                            isUp: true, isWireless: false, linkSpeedBps: link)
            return d
        }
        // 1080p25 über 2,5 Gbit/s: kein Hinweis
        XCTAssertFalse(Diagnosis.hints(input(expected: 1110, link: 2_500_000_000)).contains { $0.id == "if-slow" })
        // 1080p60 über 2,5 Gbit/s: Hinweis
        XCTAssertTrue(Diagnosis.hints(input(expected: 2630, link: 2_500_000_000)).contains { $0.id == "if-slow" })
        // 1080p25 über 1 Gbit/s: Hinweis
        XCTAssertTrue(Diagnosis.hints(input(expected: 1110, link: 1_000_000_000)).contains { $0.id == "if-slow" })
    }
}
