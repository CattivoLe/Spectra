import Foundation
import Testing
@testable import Spectra

/// The table of rules of the hotel check, row by row. The same cases are in StayRulesTest.kt.
struct StayRulesTests {
    private func host(_ ip: String = "192.0.2.20", _ name: String? = nil, words: [String]? = nil, kind: DeviceArt = .unknown,
                      maker: String? = nil, upnp: String? = nil, rtsp: Bool = false, router: Bool = false, phone: Bool = false) -> StayHost {
        StayHost(ip: ip, name: name, words: words ?? [name].compactMap(\.self), kind: kind, maker: maker, upnpType: upnp,
                 hasRTSP: rtsp, isRouter: router, isPhone: phone)
    }

    private func found(_ hosts: StayHost...) -> [StayFinding] { StayRules.findings(StayFacts(hosts: hosts)) }

    private func judge(_ facts: StayFacts) -> Stay {
        Stay(id: "1", startedAt: 0, finishedAt: 0, rules: 1, blocks: Dictionary(uniqueKeysWithValues: facts.blocks.map { ($0.key.rawValue, $0.value) }),
             swept: facts.swept, total: facts.total, seen: facts.seen, findings: StayRules.findings(facts), room: [:])
    }

    private let allDone: [StayBlock: CheckupBlockState] = [.network: .done, .trackers: .done, .air: .unchecked(stay: .noSensor)]

    // MARK: Rows

    @Test(arguments: [DeviceArt.tv, .box, .console, .phone, .tablet, .laptop, .desktop, .storage, .router])
    func deviceWithAReasonToStreamIsOnlyWorthChecking(kind: DeviceArt) {
        #expect(found(host(kind: kind, rtsp: true)).map(\.weight) == ["check"])
        #expect(found(host(kind: kind, upnp: "DigitalSecurityCamera")).map(\.weight) == ["check"])
    }

    @Test func videoStreamIsLookedAtNow() {
        #expect(found(host(rtsp: true)).map(\.weight) == ["look"])
        #expect(found(host(upnp: "DigitalSecurityCamera")).map(\.signs) == [["upnpCamera"]])
        for type in ["urn:x:device:VideoSurveillance:1", "Doorbell"] { #expect(found(host(upnp: type)).map(\.weight) == ["look"]) }
        for kind in [DeviceArt.unknown, .board, .speaker, .hub, .plug, .printer, .camera] {
            #expect(found(host(kind: kind, rtsp: true)).map(\.weight) == ["look"], "\(kind)")
        }
    }

    @Test func televisionWithRTSPIsNoCamera() throws {
        let finding = try #require(found(host("192.0.2.30", "Living Room TV", kind: .tv, rtsp: true)).first)
        #expect(finding.weight == "check")
        #expect(finding.kind == "tv")
    }

    @Test func nameOrMakerIsWorthChecking() {
        #expect(found(host("192.0.2.20", "IPCAM Example")).map(\.weight) == ["check"])
        #expect(found(host("192.0.2.20", "IPCAM Example")).map(\.kind) == ["camera"])
        #expect(found(host(maker: "Ring LLC")).map(\.signs) == [["cameraMaker"]])
        #expect(found(host(maker: "Ring LLC")).map(\.weight) == ["check"])
        // Any sign of a camera makes an unknown device one.
        #expect(found(host(maker: "Ring LLC")).map(\.kind) == ["camera"])
        #expect(found(host(kind: .plug, maker: "Ring LLC")).map(\.kind) == ["plug"])
        #expect(found(host("192.0.2.20", "Thermostat")).isEmpty)
    }

    @Test func oneFindingWithAllTheSigns() throws {
        let findings = found(host("192.0.2.20", "Hikvision Doorbell", maker: "Hikvision", upnp: "Doorbell", rtsp: true))
        #expect(findings.count == 1)
        #expect(findings.first?.signs == ["rtsp", "upnpCamera", "cameraName", "cameraMaker"])
        #expect(findings.first?.weight == "look")
    }

    @Test func routerCountsOnlyByWhatItAnswers() {
        #expect(found(host("192.0.2.1", "Camera Router", maker: "Dahua", router: true)).isEmpty)
        let streaming = found(host("192.0.2.1", "Camera Router", maker: "Dahua", rtsp: true, router: true))
        #expect(streaming.map(\.signs) == [["rtsp"]])
        #expect(streaming.map(\.weight) == ["check"])
        #expect(streaming.map(\.kind) == ["router"])
    }

    @Test func phoneIsNeverAFinding() {
        #expect(found(host("192.0.2.5", "Webcam", maker: "Ring", upnp: "camera", rtsp: true, phone: true)).isEmpty)
    }

    // MARK: Whole words

    @Test(arguments: ["Camera", "front-door camera", "IPCAM_01", "webcam", "NETCAM (2)", "My NVR", "DVR", "Doorbell", "Ring", "ring.local", "Axis Communications AB", "tapo c200", "камера camera", "CCTV", "CCTV-Room3", "TVT camera", "tvt", "CCTV1", "camera2", "nvr8", "Camera 01", "IPCAM12_hall", "IPCamera", "ipcamera4", "Intelbras"])
    func cameraNames(text: String) { #expect(StayRules.isCameraName(text)) }

    @Test(arguments: ["Cameraman2", "camera2x", "2camera", "8nvr", "1CCTV1", "cameras2", "myipcamera", "Ring2", "tapo1", "Murata Manufacturing", "String", "Springfield", "dvrs", "Axis", "ringö", "", "Printer", "ATVT", "TV"])
    func otherNames(text: String) { #expect(!StayRules.isCameraName(text)) }

    @Test func muratIsNoCameraAndRingIs() {
        func kind(_ maker: String) -> NotableDevice? { NotableDevice.classify(manufacturer: maker, oui: nil, upnpType: nil, hasRTSP: false) }
        #expect(kind("Murata Manufacturing") == nil)
        #expect(kind("Ring") == .camera)
        #expect(kind("Ring LLC") == .camera)
        #expect(kind("Axis Communications AB") == .camera)
        #expect(kind("Espressif Inc.") == .iot)
        // Words of this check alone: the list of makers stays as it was.
        #expect(kind("TVT") == nil)
        #expect(kind("Ring2") == nil)
        #expect(found(host(maker: "Murata Manufacturing")).isEmpty)
    }

    // MARK: The air

    /// Until it is tried on real cameras in a room. Whoever changes this has the measurements written down.
    @Test func streamIsOnlyGoodToKnowUntilCalibrated() {
        #expect(StayRules.streamWeight == .note)
        let near = StayRules.findings(StayFacts(senders: [StaySender(maker: "Hikvision", rate: 40_000, rssi: -40)]))
        #expect(near.map(\.weight) == [StayRules.streamWeight.rawValue])
        // The sensor hears the neighbours too: a maker of cameras changes nothing.
        #expect(near.map(\.signs) == [["stream"]])
        #expect(near.map(\.rate) == [40_000])
        #expect(near.map(\.kind) == [nil])
        #expect(StayRules.row([.stream], rssi: -90)?.weight == .note)
    }

    @Test func lostTagNearbyIsWorthChecking() {
        func weight(_ separated: Bool?, _ rssi: Int) -> [String] {
            StayRules.findings(StayFacts(tags: [StayTag(kind: "tile", name: "Tile", separated: separated, rssi: rssi)])).map(\.weight)
        }
        #expect(weight(true, -72) == ["check"])
        #expect(weight(true, -73) == ["note"])
        #expect(weight(nil, -40) == ["note"])
        // With its owner.
        #expect(weight(false, -40) == [])
    }

    /// Once some are away from their owner, the finding is about those alone.
    @Test func tagsOfAKindAreOneFindingByTheStrongest() {
        let findings = StayRules.findings(StayFacts(tags: [
            StayTag(kind: "findMyDevice", name: "Find My Device tag", separated: nil, rssi: -50),
            StayTag(kind: "findMyDevice", name: "Find My Device tag", separated: true, rssi: -80),
            StayTag(kind: "findMyDevice", name: "Find My Device tag", separated: true, rssi: -75),
            StayTag(kind: "tile", name: "Tile", separated: nil, rssi: -88),
            StayTag(kind: "findMy", name: "Find My", separated: false, rssi: -40),
            StayTag(kind: "tile", name: "Tile", separated: nil, rssi: -60),
            StayTag(kind: "other", name: "Example Tag", separated: nil, rssi: -90),
        ]))
        #expect(findings.map(\.value) == ["tile", "findMyDevice", "other"])
        #expect(findings.map(\.count) == [2, 2, 1])
        #expect(findings.map(\.signs) == [["trackerNearby"], ["trackerLost"], ["trackerNearby"]])
        #expect(findings.map(\.rssi) == [-60, -75, -90])
        #expect(findings.map(\.weight) == ["note", "note", "note"])
        #expect(findings.map(\.kind) == ["tag", "tag", "tag"])
        #expect(findings.map(\.name) == [nil, nil, "Example Tag"])
    }

    /// The list keeps the last samples of a device, and those from before the check do not count.
    @Test func tagIsAsStrongAsItEverWasInThisCheck() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        func tag(_ signals: [(at: Double, rssi: Int)]) -> BLEDevice {
            let device = BLEDevice(id: UUID(), rssi: signals[0].rssi, seen: start.addingTimeInterval(signals[0].at))
            for (at, rssi) in signals {
                device.absorb(BLEAdvertisement.parse(BLEFields(serviceData: ["FEED": Data([0x02, 0x00])])), peripheralName: nil, rssi: rssi,
                              at: start.addingTimeInterval(at))
            }
            return device
        }
        let near = tag([(-20, -40), (5, -60), (10, -85)]), gone = tag([(-30, -40), (-10, -40)])
        let tags = StayChecks.tags(in: [near, gone], since: start, now: start.addingTimeInterval(12))
        #expect(tags.mapValues(\.rssi) == [near.id: -60])
        #expect(tags[near.id]?.kind == "tile")
    }

    @Test func bandIsNamedOnlyWhenItIsKnown() {
        #expect(StayChecks.hearsOnly24(bands: ["2.4"]))
        for bands in [nil, [], ["2.4", "5"]] { #expect(!StayChecks.hearsOnly24(bands: bands)) }
    }

    // MARK: Order

    @Test func order() {
        let facts = StayFacts(
            hosts: [
                host("192.0.2.9", "b camera"), host("192.0.2.40", "A camera"), host("192.0.2.10", "a camera"),
                host("192.0.2.30", "TV", kind: .tv, rtsp: true), host("192.0.2.20", "Example", rtsp: true),
            ],
            senders: [StaySender(rate: 9_000, rssi: -80), StaySender(rate: 9_000, rssi: -55)],
            tags: [StayTag(kind: "tile", name: "Tile", separated: true, rssi: -60), StayTag(kind: "chipolo", name: "Chipolo", separated: nil, rssi: -70)])
        let findings = StayRules.findings(facts)
        #expect(findings.map { $0.ip ?? $0.value ?? "\($0.rssi ?? 0)" }
            == ["192.0.2.20", "192.0.2.30", "192.0.2.10", "192.0.2.40", "192.0.2.9", "tile", "-55", "chipolo", "-80"])
        #expect(findings.map(\.id) == (1...9).map(String.init))
        var turned = facts
        turned.hosts.reverse()
        turned.senders.reverse()
        turned.tags.reverse()
        #expect(StayRules.findings(turned) == findings)
    }

    /// The case of a name does not matter, those without one come last; then the address as a number, the value, the maker.
    @Test func orderOfEqualFindings() {
        let hosts = [
            host("192.0.2.5", rtsp: true), host("192.0.2.100", "beta", rtsp: true), host("192.0.2.20", "Beta", rtsp: true),
            host("192.0.2.30", "alpha", rtsp: true), host("192.0.2.31", "Gamma", rtsp: true), host("192.0.2.4", maker: "Arlo", rtsp: true),
        ]
        for all in [hosts, hosts.reversed()] {
            // A maker does not stand in for a name.
            #expect(StayRules.findings(StayFacts(hosts: all)).map(\.ip) == [30, 20, 100, 31, 4, 5].map { "192.0.2.\($0)" })
        }
        // In one row, of one strength: a tag has a value, a sender only a maker, if that.
        let senders = [StaySender(rate: 1, rssi: -80), StaySender(maker: "Ring", rate: 1, rssi: -80), StaySender(maker: "Arlo", rate: 1, rssi: -80)]
        let tags = [StayTag(kind: "tile", name: "Tile", rssi: -80), StayTag(kind: "chipolo", name: "Chipolo", rssi: -80)]
        for facts in [StayFacts(senders: senders, tags: tags), StayFacts(senders: senders.reversed(), tags: tags.reversed())] {
            #expect(StayRules.findings(facts).map { $0.value ?? $0.maker } == ["chipolo", "tile", "Arlo", "Ring", nil])
        }
    }

    // MARK: Verdict

    @Test func verdicts() {
        var facts = StayFacts(blocks: allDone, swept: 254, total: 254, seen: 3)
        #expect(StayRules.verdict(judge(facts)) == .quiet)
        facts.tags = [StayTag(kind: "tile", name: "Tile", rssi: -50)]
        #expect(StayRules.verdict(judge(facts)) == .quiet)
        facts.hosts = [host("192.0.2.20", "IPCAM Example")]
        #expect(StayRules.verdict(judge(facts)) == .check)
        facts.hosts = [host(rtsp: true)]
        #expect(StayRules.verdict(judge(facts)) == .look)
    }

    @Test func whatWasNotCheckedIsNeverQuiet() {
        for block in [StayBlock.network, .trackers] {
            var facts = StayFacts(blocks: allDone)
            facts.blocks[block] = .unchecked(stay: .noNeighbours)
            #expect(StayRules.verdict(judge(facts)) == .partial)
            facts.blocks[block] = nil
            #expect(StayRules.verdict(judge(facts)) == .partial)
        }
        // At any size of the network; only a large one has a line of its own about it.
        for (swept, total) in [(1022, 2046), (253, 254), (1, 6)] {
            #expect(StayRules.verdict(judge(StayFacts(blocks: allDone, swept: swept, total: total))) == .partial)
        }
        // The sensor is an extra.
        for air in [CheckupBlockState.done, .unchecked(stay: .sensorOld), .unchecked(stay: .noAnswer)] {
            var facts = StayFacts(blocks: allDone)
            facts.blocks[.air] = air
            #expect(StayRules.verdict(judge(facts)) == .quiet)
        }
    }

    @Test func explainedDoesNotCount() {
        var stay = judge(StayFacts(blocks: allDone, hosts: [host(rtsp: true), host("192.0.2.21", "webcam")]))
        #expect(StayRules.verdict(stay) == .look)
        stay.findings[0].explained = true
        #expect(StayRules.verdict(stay) == .check)
        stay.findings[1].explained = true
        #expect(StayRules.verdict(stay) == .quiet)
        #expect(StayRules.visible(stay).count == 2)
    }

    @Test func threeCamerasMayBeTheBuildings() {
        func several(_ count: Int) -> Stay { judge(StayFacts(blocks: allDone, hosts: (0..<count).map { host("192.0.2.\(20 + $0)", rtsp: true) })) }
        #expect(!StayRules.hasSeveralCameras(several(2)))
        #expect(StayRules.hasSeveralCameras(several(3)))
        var stay = several(3)
        stay.findings[0].explained = true
        #expect(!StayRules.hasSeveralCameras(stay))
    }

    @Test func unknownCodesAreSkipped() {
        var stay = judge(StayFacts(blocks: allDone))
        stay.findings = [StayFinding(id: "1", signs: ["onvif"], weight: "later")]
        #expect(StayRules.visible(stay).isEmpty)
        #expect(StayRules.verdict(stay) == .quiet)
    }

    @Test func networkThatAnswersForAll() {
        #expect(!StayRules.answersForAll(tried: 64, answered: 32))
        #expect(StayRules.answersForAll(tried: 64, answered: 33))
        #expect(!StayRules.answersForAll(tried: 253, answered: 126))
        #expect(StayRules.answersForAll(tried: 253, answered: 127))
        // Of a small one more than half may well be devices.
        #expect(!StayRules.answersForAll(tried: 63, answered: 61))
        #expect(StayRules.answersForAll(tried: 63, answered: 62))
        #expect(StayRules.answersForAll(tried: 63, answered: 63))
        #expect(!StayRules.answersForAll(tried: 5, answered: 3))
        #expect(StayRules.answersForAll(tried: 5, answered: 4))
        #expect(!StayRules.answersForAll(tried: 0, answered: 0))
    }

    // MARK: Hardware addresses

    @Test func namesLoseHardwareAddresses() {
        #expect(StayRules.withoutAddress("IPCAM Example") == "IPCAM Example")
        #expect(StayRules.withoutAddress("IPCAM-AABBCC000001") == "IPCAM")
        #expect(StayRules.withoutAddress("camera [aa:bb:cc:00:00:01]") == "camera")
        #expect(StayRules.withoutAddress("AA-BB-CC-00-00-01") == nil)
        #expect(StayRules.withoutAddress("Example 2024") == "Example 2024")
        for address in ["AA:BB:CC:00:00:01", "aa-bb-cc-00-00-01", "AA.BB.CC.00.00.01", "AA_BB_CC_00_00_01", "AA BB CC 00 00 01", "aabb.cc00.0001", "AABBCC000001", "AABBCC-000001", "aabbcc:000001", "AABBCC.000001"] {
            #expect(StayRules.withoutAddress("Hall \(address)") == "Hall", "\(address)")
            #expect(StayRules.withoutAddress(address) == nil, "\(address)")
        }
        // Whatever stands around it, even at the price of a letter of the name.
        #expect(StayRules.withoutAddress("CameraAABBCC000001") == "Camer")
        #expect(StayRules.withoutAddress("SN0AABBCC0000012") == "SN")
        #expect(StayRules.withoutAddress("AABBCC0000012") == nil)
        #expect(StayRules.withoutAddress("Hall AA:BB:CC:00:00:012") == "Hall 2")
        #expect(StayRules.withoutAddress("CamAABBCC000001") == "Cam")
        #expect(StayRules.withoutAddress("Cam_AABBCC000001x") == "Cam_x")
        #expect(StayRules.withoutAddress("КамераAA:BB:CC:00:00:01") == "Камера")
        #expect(StayRules.withoutAddress("AABBCC000001-Camera") == "Camera")
        #expect(StayRules.withoutAddress("IPCAM-AABBCC-000001") == "IPCAM")
        #expect(StayRules.withoutAddress("IPCAM_AABBCC-0000012") == "IPCAM_2")
        for name in ["AABBCC 000001", "AABBCC-00001", "Camera 192.0.2.20", "Camera AABBCC0001", "AABBCC00001", "aabb.cc00.001", "Камера 2"] {
            #expect(StayRules.withoutAddress(name) == name)
        }
        #expect(found(host("192.0.2.20", "IPCAM_AABBCC000001")).map(\.name) == ["IPCAM"])
    }

    @Test func outsideTagIsNeverMoreForStaying() {
        // Ten minutes nearby raise the level of the Bluetooth tab and of the usual checkup, not this.
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        func tags(_ minutes: Double) -> [StayFinding] {
            let device = BLEDevice(id: UUID(), rssi: -60, seen: now.addingTimeInterval(-minutes * 60))
            for step in stride(from: 0, through: minutes * 60, by: 10) {
                device.absorb(BLEAdvertisement.parse(BLEFields(serviceData: ["FEED": Data([0x02, 0x00])])), peripheralName: nil, rssi: -60,
                              at: now.addingTimeInterval(step - minutes * 60))
            }
            let assessment = TrackerDetector.assess(device, now: now)
            #expect(assessment?.level == (minutes >= 10 ? .alert : .watch))
            let tag = assessment.map(CheckupTag.init)
            return StayRules.findings(StayFacts(tags: [StayTag(kind: tag?.kind ?? "", name: "", separated: assessment?.separated, rssi: device.rssi)]))
        }
        #expect(tags(11) == tags(1))
        #expect(tags(11).map(\.weight) == ["note"])
    }
}
