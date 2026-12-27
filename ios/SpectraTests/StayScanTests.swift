import Foundation
import Testing
@testable import Spectra

/// Whom the hotel check asks and about what. The network is made up; nothing goes out. The same cases are in StayScanTest.kt.
@MainActor
struct StayScanTests {
    // MARK: Addresses

    @Test func subnetUpTo22IsTriedWhole() {
        let small = StayScope(ip: "192.0.2.77", netmask: "255.255.255.0")
        #expect(small.addresses.count == 254)
        #expect(small.addresses.first == "192.0.2.1")
        #expect(small.addresses.last == "192.0.2.254")
        #expect(small.total == 254)
        let large = StayScope(ip: "198.51.101.9", netmask: "255.255.252.0")
        #expect(large.addresses.count == 1022)
        #expect(large.addresses.first == "198.51.100.1")
        #expect(large.addresses.last == "198.51.103.254")
        #expect(large.total == 1022)
    }

    @Test func widerSubnetIsTriedAroundThePhone() {
        let wide = StayScope(ip: "198.51.101.9", netmask: "255.255.248.0")
        #expect(wide.addresses.count == 1022)
        #expect(wide.addresses.first == "198.51.100.1")
        #expect(wide.total == 2046)
        let widest = StayScope(ip: "198.51.101.9", netmask: "255.255.0.0")
        #expect(widest.addresses.count == 1022)
        #expect(widest.addresses.contains("198.51.101.9"))
        #expect(widest.addresses.last == "198.51.103.254")
        #expect(widest.total == 65_534)
    }

    @Test func subnetWithoutNeighbours() {
        for mask in ["255.255.255.254", "255.255.255.255"] {
            let scope = StayScope(ip: "192.0.2.4", netmask: mask)
            #expect(scope.addresses.isEmpty)
            #expect(scope.total == 0)
        }
        #expect(StayScope(ip: "192.0.2.5", netmask: "255.255.255.252").addresses == ["192.0.2.5", "192.0.2.6"])
    }

    // MARK: Ports

    @Test func portsAreThoseOfTheContract() {
        #expect(StayPorts.sweep == [80, 443, 554, 7000, 8000, 8080, 8554, 62078])
        #expect(StayPorts.rtsp == [554, 8554])
        #expect(StayPorts.web == [80, 443, 8000, 8080])
        #expect(StayPorts.closed.isDisjoint(with: StayPorts.sweep.map(Int.init)))
        #expect(StayPorts.closed.isSuperset(of: [23, 137, 445, 5555]))
    }

    /// Of RTSP only the question what it can do: no `DESCRIBE`, `SETUP` or `PLAY`, no page, no password.
    @Test func requestsAskForNothingMore() {
        #expect(String(decoding: LANIdentity.rtspOptions(), as: UTF8.self).hasPrefix("OPTIONS "))
        for method in ["HEAD", "GET"] {
            let request = String(decoding: LANIdentity.httpRequest(host: "192.0.2.20", method: method), as: UTF8.self)
            #expect(request.hasPrefix("\(method) / HTTP/"))
            #expect(!request.lowercased().contains("authorization"))
        }
    }

    // MARK: The scan

    private final class Net {
        /// Open ports by address; an empty list refuses everything.
        var devices: [String: [UInt16]] = [:]
        /// Answers only the second time.
        var sleepy: Set<String> = []
        /// This port of it does.
        var slow: [String: UInt16] = [:]
        var names: [String: [String]] = [:]
        var streams: Set<String> = []
        var services: [String: [ServiceAdvertisement]] = [:]
        /// What each answer to the UPnP search comes with: the address of the description and the type.
        var replies: [String: [(location: String?, type: String?)]] = [:]
        /// By the address.
        var descriptions: [String: UPnPIdentity] = [:]
        /// For a device with one answer.
        var upnp: [String: UPnPIdentity] = [:] {
            didSet {
                for (ip, identity) in upnp {
                    replies[ip] = [("http://\(ip)/d.xml", nil)]
                    descriptions["http://\(ip)/d.xml"] = identity
                }
            }
        }
        var pages: [String: HTTPBanner] = [:]
        var subnet: SubnetInfo? = SubnetInfo(localIP: "192.0.2.5", netmask: "255.255.255.0", gateway: "192.0.2.1")
        var onTCP: (() -> Void)?
        var onRTSP: (() -> Void)?
        var onDescription: (() -> Void)?
        /// The phone has just been asked where it is, and has answered.
        var onLook: (() -> Void)?
        /// The Wi‑Fi has been away since the scan began.
        var wasAway = false

        private(set) var tried: [(ip: String, port: UInt16)] = []
        private(set) var asked: [String] = []

        var probes: StayProbes {
            StayProbes(
                tcp: { targets, _ in
                    let before = Set(self.tried.map(\.ip))
                    self.tried += targets
                    self.onTCP?()
                    return targets.map { target in
                        guard let open = self.devices[target.ip], !self.sleepy.contains(target.ip) || before.contains(target.ip),
                              self.slow[target.ip] != target.port || before.contains(target.ip) else { return .silent }
                        return open.contains(target.port) ? .open : .refused
                    }
                },
                bonjour: { BonjourFindings(names: self.names, services: self.services) },
                rtsp: { ip, port in
                    self.asked.append("rtsp \(ip):\(port)")
                    self.onRTSP?()
                    return self.streams.contains(ip) ? RTSPService(port: port) : nil
                },
                search: { ip in
                    self.asked.append("upnp \(ip)")
                    return (self.replies[ip] ?? []).map { ($0.location, nil, $0.type) }
                },
                description: { ip, location in
                    self.asked.append("description \(location)")
                    self.onDescription?()
                    return self.descriptions[location]
                },
                page: { ip, port in
                    self.asked.append("page \(ip):\(port)")
                    return self.pages[ip]
                },
                subnet: {
                    defer { self.onLook?() }
                    return self.subnet
                },
                watch: { { self.wasAway } })
        }

        func scan(_ found: @escaping (StayNeighbours) -> Void = { _ in }) async -> StayNeighbours {
            await StayScan(subnet: SubnetInfo(localIP: "192.0.2.5", netmask: mask, gateway: "192.0.2.1", gatewayIsGuess: isGuess), probes: probes).run(found: found)
        }
        var isGuess = false
        var mask = "255.255.255.0" {
            didSet { subnet = SubnetInfo(localIP: "192.0.2.5", netmask: mask, gateway: "192.0.2.1") }
        }
    }

    @Test func onlyPortsOfTheContractAreTriedAndSilentOnesTwice() async {
        let net = Net()
        net.devices = ["192.0.2.1": [80], "192.0.2.20": []]
        let found = await net.scan()
        #expect(Set(net.tried.map(\.port)) == Set(StayPorts.sweep))
        #expect(!net.tried.contains { StayPorts.closed.contains(Int($0.port)) })
        #expect(!net.tried.contains { $0.ip == "192.0.2.5" })
        let times = Dictionary(grouping: net.tried, by: \.ip).mapValues(\.count)
        #expect(times["192.0.2.1"] == 8)
        #expect(times["192.0.2.20"] == 8)
        #expect(times["192.0.2.33"] == 16)
        #expect(found.swept == 254)
        #expect(found.total == 254)
        #expect(found.isSwept)
        #expect(found.trouble == nil)
        // The router is not a neighbour; a refusal is an answer.
        #expect(found.seen == 1)
        #expect(!found.answersForAll)
    }

    @Test func eachOpenPortIsAskedOnlyWhatIsItsOwn() async {
        let net = Net()
        net.devices = ["192.0.2.20": [80, 554, 7000, 8554, 62078], "192.0.2.21": [443, 8000, 8080]]
        net.streams = ["192.0.2.20"]
        let found = await net.scan()
        #expect(Set(net.asked) == [
            "rtsp 192.0.2.20:554", "rtsp 192.0.2.20:8554", "upnp 192.0.2.20", "page 192.0.2.20:80",
            "upnp 192.0.2.21", "page 192.0.2.21:443", "page 192.0.2.21:8000", "page 192.0.2.21:8080",
        ])
        #expect(net.asked.first == "rtsp 192.0.2.20:554")
        #expect(found.hosts.first { $0.ip == "192.0.2.20" }?.hasRTSP == true)
    }

    /// A router may open the port for anyone.
    @Test func openVideoPortWithoutAnAnswerIsNoSign() async {
        let net = Net()
        net.devices = ["192.0.2.20": [554]]
        let found = await net.scan()
        #expect(StayRules.findings(StayFacts(hosts: found.hosts)).isEmpty)
        #expect(found.seen == 1)
    }

    @Test func sleepyDeviceAnswersTheSecondTime() async {
        let net = Net()
        net.devices = ["192.0.2.20": [80]]
        net.sleepy = ["192.0.2.20"]
        #expect(await net.scan().seen == 1)
    }

    /// The first connection may be lost on any port, and that port may be the camera's.
    @Test func slowPortOfADeviceThatHasAnsweredIsTriedAgain() async {
        let net = Net()
        net.devices = ["192.0.2.20": [80, 554]]
        net.slow = ["192.0.2.20": 554]
        net.streams = ["192.0.2.20"]
        let found = await net.scan()
        #expect(net.tried.filter { $0.ip == "192.0.2.20" }.map(\.port) == StayPorts.sweep + [554])
        #expect(found.hosts.map(\.ip) == ["192.0.2.20"])
        #expect(StayRules.findings(StayFacts(hosts: found.hosts)).map(\.signs) == [["rtsp"]])
    }

    @Test func announcementAloneMakesANeighbour() async {
        let net = Net()
        net.names = ["192.0.2.40": ["Webcam"], "203.0.113.9": ["Elsewhere"]]
        let found = await net.scan()
        #expect(found.hosts.map(\.ip) == ["192.0.2.40"])
        #expect(StayRules.findings(StayFacts(hosts: found.hosts)).map(\.signs) == [["cameraName"]])
    }

    @Test func wordsAreLookedForEverywhere() async {
        func signs(_ change: (Net) -> Void) async -> [[String]] {
            let net = Net()
            net.devices = ["192.0.2.20": [80]]
            change(net)
            return StayRules.findings(StayFacts(hosts: await net.scan().hosts)).map(\.signs)
        }
        func page(_ title: String? = nil, _ realm: String? = nil) -> HTTPBanner { HTTPBanner(port: 80, secure: false, title: title, realm: realm) }
        #expect(await signs { $0.names = ["192.0.2.20": ["ipcam"]] } == [["cameraName"]])
        #expect(await signs { $0.upnp = ["192.0.2.20": UPnPIdentity(friendlyName: "Hall Camera")] } == [["cameraName"]])
        #expect(await signs { $0.upnp = ["192.0.2.20": UPnPIdentity(model: "NVR 4")] } == [["cameraName"]])
        #expect(await signs { $0.upnp = ["192.0.2.20": UPnPIdentity(manufacturer: "Reolink")] } == [["cameraName"]])
        #expect(await signs { $0.upnp = ["192.0.2.20": UPnPIdentity(deviceType: "DigitalSecurityCamera")] } == [["upnpCamera"]])
        #expect(await signs { $0.pages = ["192.0.2.20": page("Webcam login")] } == [["cameraName"]])
        #expect(await signs { $0.pages = ["192.0.2.20": page(nil, "IP Camera")] } == [["cameraName"]])
        #expect(await signs { $0.pages = ["192.0.2.20": page("Welcome")] } == [])
    }

    @Test func kindIsToldWithoutTheSignsOfACamera() async throws {
        let net = Net()
        net.devices = ["192.0.2.20": [554], "192.0.2.30": [554], "192.0.2.31": [554], "192.0.2.32": [62078, 554]]
        net.streams = Set(net.devices.keys)
        net.names = ["192.0.2.20": ["CCTV 3"], "192.0.2.30": ["Living Room TV"]]
        net.upnp = ["192.0.2.31": UPnPIdentity(friendlyName: "Hall", deviceType: "DigitalSecurityCamera")]
        let hosts = await net.scan().hosts
        func kind(_ ip: String) throws -> DeviceArt { try #require(hosts.first { $0.ip == ip }).kind }
        // "CCTV" has a TV in it.
        #expect(try kind("192.0.2.20") == .unknown)
        #expect(try kind("192.0.2.30") == .tv)
        #expect(try kind("192.0.2.31") == .unknown)
        #expect(try kind("192.0.2.32") == .phone)
        #expect(StayRules.findings(StayFacts(hosts: hosts)).map(\.weight) == ["look", "look", "check", "check"])
    }

    @Test(arguments: ["CCTV", "CCTV1", "CCTV-Room3", "TVT camera", "IPCamera TV", "Intelbras TV", "Reolink TV"])
    func nameOfACameraDoesNotTellTheKind(name: String) async {
        let net = Net()
        net.devices = ["192.0.2.20": [554]]
        net.streams = ["192.0.2.20"]
        net.names = ["192.0.2.20": [name]]
        let findings = StayRules.findings(StayFacts(hosts: await net.scan().hosts))
        #expect(findings.map(\.weight) == ["look"])
        #expect(findings.map(\.signs) == [["rtsp", "cameraName"]])
        #expect(findings.map(\.kind) == ["camera"])
        #expect(findings.map(\.name) == [name])
    }

    /// Only what speaks for a camera is left out: a home gadget stays one.
    @Test func gadgetWithTheNameOfACameraStaysAGadget() async {
        let net = Net()
        net.devices = ["192.0.2.20": [80]]
        net.upnp = ["192.0.2.20": UPnPIdentity(friendlyName: "Hall camera", deviceType: "urn:schemas-upnp-org:device:BinaryLight:1")]
        #expect(await net.scan().hosts.map(\.kind) == [.hub])
    }

    /// Only the field with the word in it is left out: the type of the service and the other field still count.
    @Test func wordOfACameraHidesNothingButItself() async throws {
        func kind(_ service: ServiceAdvertisement) async throws -> DeviceArt {
            let net = Net()
            net.devices = ["192.0.2.20": [80]]
            net.services = ["192.0.2.20": [service]]
            let host = try #require(await net.scan().hosts.first)
            #expect(StayRules.signs(of: host) == [.cameraName])
            return host.kind
        }
        #expect(try await kind(ServiceAdvertisement(type: "_companion-link._tcp", name: "Camera room", model: nil)) == .laptop)
        #expect(try await kind(ServiceAdvertisement(type: "_apple-mobdev2._tcp", name: "Hall", model: "Webcam 2")) == .phone)
        #expect(try await kind(ServiceAdvertisement(type: "_example._tcp", name: "Webcam", model: "AppleTV11,1")) == .box)
        #expect(try await kind(ServiceAdvertisement(type: "_example._tcp", name: "Hall iPad", model: "CCTV")) == .tablet)
        #expect(try await kind(ServiceAdvertisement(type: "_example._tcp", name: "CCTV", model: "TVT")) == .unknown)
    }

    /// By what the device calls itself; of a page only by the words that make it a finding.
    @Test func nameOfAFinding() async {
        func name(ip: String = "192.0.2.20", _ change: (Net) -> Void) async -> [String?] {
            let net = Net()
            net.devices = [ip: [80, 554]]
            net.streams = [ip]
            change(net)
            return StayRules.findings(StayFacts(hosts: await net.scan().hosts)).map(\.name)
        }
        func page(_ title: String?, _ realm: String?) -> [String: HTTPBanner] {
            ["192.0.2.20": HTTPBanner(port: 80, secure: false, title: title, realm: realm), "192.0.2.1": HTTPBanner(port: 80, secure: false, title: title, realm: realm)]
        }
        #expect(await name { $0.names = ["192.0.2.20": ["Hall"]]; $0.pages = page("Webcam", nil) } == ["Hall"])
        #expect(await name { $0.upnp = ["192.0.2.20": UPnPIdentity(friendlyName: "Porch")]; $0.pages = page("Webcam", nil) } == ["Porch"])
        #expect(await name { $0.pages = page("Webcam login", nil) } == ["Webcam login"])
        #expect(await name { $0.pages = page("Welcome", "IP Camera") } == ["IP Camera"])
        #expect(await name { $0.pages = page("Welcome", "Sign in") } == [nil])
        #expect(await name { _ in } == [nil])
        // The page of a router is no sign.
        #expect(await name(ip: "192.0.2.1") { $0.pages = page("Webcam login", nil) } == [nil])
    }

    /// One device may answer as several, each with a description of its own.
    @Test func cameraAmongTheDescriptions() async {
        func check(_ types: [String?], _ replies: [(location: String?, type: String?)]? = nil) async -> (asked: [String], host: StayHost?) {
            let net = Net()
            net.devices = ["192.0.2.20": [80]]
            for (index, type) in types.enumerated() {
                net.descriptions["http://192.0.2.20/\(index).xml"] = UPnPIdentity(friendlyName: "Example \(index)", deviceType: type)
            }
            net.replies["192.0.2.20"] = replies ?? types.indices.flatMap { index in
                // A device repeats itself for each of its services.
                [("http://192.0.2.20/\(index).xml", nil), ("http://192.0.2.20/\(index).xml", nil)]
            }
            let host = await net.scan().hosts.first
            return (net.asked.filter { $0.hasPrefix("description") }.map { String($0.dropFirst(12)) }, host)
        }
        func address(_ index: Int) -> String { "http://192.0.2.20/\(index).xml" }
        let camera = "DigitalSecurityCamera"

        let third = await check(["Basic", nil, camera, "Basic"])
        #expect(third.asked == (0...2).map(address))
        #expect(third.host?.upnpType == camera)
        #expect(third.host?.name == "Example 2")
        // Four at most, and without a camera the first counts.
        let fifth = await check(["Basic", "Basic", "Basic", "Basic", camera])
        #expect(fifth.asked == (0...3).map(address))
        #expect(fifth.host?.upnpType == "Basic")
        #expect(fifth.host?.name == "Example 0")
        // One that cannot be read does not stand in the way.
        #expect(await check([], [(address(7), nil), (nil, nil)]).host?.upnpType == nil)
        // Nor does one elsewhere or on a closed port, and it is not read.
        let foreign = await check([camera], [
            ("http://192.0.2.21/0.xml", nil), ("http://192.0.2.20:23/0.xml", nil), ("http://192.0.2.20:70000/0.xml", nil), (address(0), nil),
        ])
        #expect(foreign.asked == [address(0)])
        #expect(foreign.host?.upnpType == camera)

        // Without a description by what it answered as.
        let type = "urn:schemas-upnp-org:device:DigitalSecurityCamera:1", basic = "urn:schemas-upnp-org:device:Basic:1"
        #expect(await check([], [(nil, "upnp:rootdevice"), (nil, basic), (nil, type)]).host?.upnpType == camera)
        #expect(await check([], [(address(7), type)]).host?.upnpType == camera)
        #expect(await check([], [(nil, "upnp:rootdevice"), (nil, "uuid:example"), (nil, "urn:schemas-upnp-org:service:Example:1")]).host?.upnpType == nil)
        #expect(await check([], [(nil, basic)]).host?.upnpType == "Basic")
        // Any other type only without a description.
        #expect(await check(["Basic"], [(address(0), "urn:schemas-upnp-org:device:Example:1")]).host?.upnpType == "Basic")
        #expect(await check([nil], [(address(0), basic)]).host?.upnpType == nil)
    }

    /// The description tells of the device around the camera, and the camera only answers the search.
    @Test func cameraInsideAnotherDevice() async throws {
        func host(_ type: String, _ target: String) async throws -> StayHost {
            let net = Net()
            net.devices = ["192.0.2.20": [80]]
            net.upnp = ["192.0.2.20": UPnPIdentity(friendlyName: "Hall", deviceType: type)]
            net.replies["192.0.2.20"] = [("http://192.0.2.20/d.xml", "upnp:rootdevice"), ("http://192.0.2.20/d.xml", target)]
            return try #require(await net.scan().hosts.first)
        }
        let camera = "urn:schemas-upnp-org:device:DigitalSecurityCamera:1"
        let basic = try await host("Basic", camera)
        #expect(StayRules.signs(of: basic) == [.upnpCamera])
        #expect(StayRules.findings(StayFacts(hosts: [basic])).map(\.weight) == ["look"])
        #expect(basic.name == "Hall")
        // What it is besides is still told by the description.
        #expect(try await host("BinaryLight", camera).kind == .hub)
        // A service or a name of its own is no type of a device.
        for target in ["urn:schemas-upnp-org:service:DigitalSecurityCamera:1", "uuid:camera", "upnp:rootdevice"] {
            #expect(StayRules.signs(of: try await host("Basic", target)).isEmpty, "\(target)")
        }
    }

    @Test func networkIsLookedAtBeforeEachDescription() async {
        let net = Net()
        net.devices = ["192.0.2.20": [80]]
        net.replies = ["192.0.2.20": [("http://192.0.2.20/0.xml", nil), ("http://192.0.2.20/1.xml", nil)]]
        net.onDescription = { net.wasAway = true }
        #expect(await net.scan().trouble == .noAnswer)
        #expect(net.asked == ["upnp 192.0.2.20", "description http://192.0.2.20/0.xml"])
    }

    @Test func networkThatAnswersForEverybody() async {
        let net = Net()
        for last in 1...200 { net.devices["192.0.2.\(last)"] = [] }
        let found = await net.scan()
        #expect(found.answersForAll)
        #expect(found.isSwept)
        // Hundreds of made-up devices are not asked who they are.
        #expect(net.asked.isEmpty)
    }

    /// A camera is still found there: by what it says of itself, or by a video port that is not open everywhere.
    @Test func videoIsAskedAboutWhereTheNetworkAnswersForEverybody() async {
        func crowd(_ streams: Int) async -> (net: Net, found: StayNeighbours) {
            let net = Net()
            for last in 1...200 { net.devices["192.0.2.\(last)"] = [80] }
            for last in 0..<streams { net.devices["192.0.2.\(100 + last)"] = last.isMultiple(of: 2) ? [80, 554] : [80, 8554] }
            net.streams = ["192.0.2.100"]
            net.names = ["192.0.2.30": ["Webcam"]]
            return (net, await net.scan())
        }
        let few = await crowd(16)
        #expect(few.found.answersForAll)
        #expect(few.net.asked.filter { $0.hasPrefix("rtsp") }.count == 16)
        #expect(Set(few.net.asked.filter { !$0.hasPrefix("rtsp") }) == ["upnp 192.0.2.30", "page 192.0.2.30:80"])
        #expect(StayRules.findings(StayFacts(hosts: few.found.hosts)).map(\.signs) == [["rtsp"], ["cameraName"]])
        let many = await crowd(17)
        #expect(Set(many.net.asked) == ["upnp 192.0.2.30", "page 192.0.2.30:80"])
    }

    /// Of fewer than 64 addresses all but one have to answer. The phone counts neither way.
    @Test func smallNetworkThatAnswersForEverybody() async {
        func found(_ answering: ClosedRange<Int>) async -> StayNeighbours {
            let net = Net()
            net.mask = "255.255.255.240"
            for last in answering where last != 5 { net.devices["192.0.2.\(last)"] = [] }
            return await net.scan()
        }
        // Thirteen besides the phone.
        #expect(await found(1...14).answersForAll)
        #expect(await found(1...13).answersForAll)
        #expect(await !found(1...12).answersForAll)
        // Whether there are neighbours comes first.
        let pair = Net()
        pair.mask = "255.255.255.252"
        pair.devices = ["192.0.2.6": [80]]
        let other = await pair.scan()
        #expect(other.seen == 0)
        #expect(!other.answersForAll)
    }

    /// The router may answer under a second address, at an end of the subnet.
    @Test func onlyNeighbourAtAnEndIsTheRouter() async {
        let net = Net()
        net.devices = ["192.0.2.1": [80], "192.0.2.254": [80]]
        #expect(await net.scan().seen == 0)
        net.devices["192.0.2.30"] = []
        #expect(await net.scan().seen == 2)
        // Something speaks for a camera.
        net.devices = ["192.0.2.1": [80], "192.0.2.254": [554]]
        net.streams = ["192.0.2.254"]
        #expect(await net.scan().seen == 1)
        net.devices = ["192.0.2.1": [80], "192.0.2.253": [80]]
        #expect(await net.scan().seen == 1)
    }

    /// iOS did not name the router, and nobody is at the usual address: the only one there is most likely it.
    @Test func oneAnswerWithoutAKnownRouterIsTheRouter() async {
        let net = Net()
        net.isGuess = true
        net.devices = ["192.0.2.100": [80]]
        #expect(await net.scan().seen == 0)
        net.devices = ["192.0.2.100": [80], "192.0.2.30": []]
        #expect(await net.scan().seen == 2)
        net.devices = ["192.0.2.1": [80], "192.0.2.30": []]
        #expect(await net.scan().seen == 1)
    }

    @Test func nothingMoreIsSentOnAnotherNetwork() async {
        let net = Net()
        net.devices = ["192.0.2.1": [80], "192.0.2.20": [554]]
        net.streams = ["192.0.2.20"]
        net.onTCP = { if net.tried.count >= 1_024 { net.subnet = SubnetInfo(localIP: "198.51.100.7", netmask: "255.255.255.0") } }
        let found = await net.scan()
        #expect(found.trouble == .networkChanged)
        #expect(net.tried.count == 1_024)
        #expect(net.asked.isEmpty)
        #expect(!found.isSwept)
        #expect(found.swept < 254)

        // The same range, and the phone has another address in it.
        let twin = Net()
        twin.onTCP = { twin.subnet = SubnetInfo(localIP: "192.0.2.77", netmask: "255.255.255.0") }
        #expect(await twin.scan().trouble == .noAnswer)
        #expect(twin.tried.count == 512)

        // Gone for a moment is not another one.
        let gone = Net()
        gone.subnet = nil
        #expect(await gone.scan().trouble == .noAnswer)
        #expect(gone.tried.isEmpty)
    }

    /// Even when it is the same network again: those asked meanwhile could not answer, and it might have been another one.
    @Test func wifiThatWentAwayAndCameBackEndsTheScan() async {
        let net = Net()
        net.devices = ["192.0.2.20": [80, 554], "192.0.2.21": [554]]
        net.streams = ["192.0.2.20", "192.0.2.21"]
        net.onTCP = { if net.tried.count >= 1_024 { net.wasAway = true } }
        let early = await net.scan()
        #expect(early.trouble == .noAnswer)
        #expect(net.tried.count == 1_024)
        #expect(net.asked.isEmpty)

        // Among the last questions: what was found stays.
        let late = Net()
        late.devices = ["192.0.2.20": [554]]
        late.streams = ["192.0.2.20"]
        late.onRTSP = { late.wasAway = true }
        var told = StayNeighbours()
        let found = await late.scan { told = $0 }
        #expect(found.trouble == .noAnswer)
        #expect(found.isSwept)
        #expect(told.hosts.map(\.ip) == ["192.0.2.20"])
        #expect(StayRules.findings(StayFacts(hosts: found.hosts)).map(\.signs) == [["rtsp"]])
    }

    /// Not one more question to the device that is being asked either, even if the phone comes back at once.
    @Test func networkIsLookedAtBeforeEachQuestion() async {
        func asked(_ away: SubnetInfo?) async -> (net: Net, trouble: StayReason?) {
            let net = Net(), home = net.subnet
            net.devices = ["192.0.2.20": [80, 554, 8554]]
            net.streams = ["192.0.2.20"]
            net.onRTSP = {
                net.subnet = away
                net.onLook = { net.subnet = home }
            }
            let found = await net.scan()
            #expect(found.hosts.map(\.hasRTSP) == [true])
            return (net, found.trouble)
        }
        for (away, trouble) in [(nil, StayReason.noAnswer), (SubnetInfo(localIP: "198.51.100.7", netmask: "255.255.255.0"), .networkChanged)] {
            let left = await asked(away)
            #expect(left.net.asked == ["rtsp 192.0.2.20:554"])
            #expect(left.trouble == trouble)
        }
    }

    @Test func stopIsHeardBetweenTheSteps() async {
        let net = Net()
        net.devices = ["192.0.2.20": [554]]
        var job: Task<StayNeighbours, Never>?
        net.onTCP = { job?.cancel() }
        var told: [Int] = []
        job = Task { await net.scan { told.append($0.swept) } }
        _ = await job?.value
        #expect(net.tried.count == 512)
        #expect(net.asked.isEmpty)
        #expect(told.isEmpty)
    }

    /// Nothing the hotel check meets goes to the list of the LAN tab, to History or to what is known of networks.
    @Test func listOfTheLANTabStaysAsItWas() async throws {
        let suite = "stay-scan-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let known = KnownHosts(defaults: defaults)
        // The same range at home, scanned before.
        known.classify([LANDevice(ipAddress: "192.0.2.9", hostnames: ["Example Printer"])], network: "192.0.2.0/24")
        let lan = LANScanner(knownHosts: known), store = NetworkStore(), ble = BLEScanner(), history = HistoryStore()
        let networks = known.networks, kept = defaults.data(forKey: KnownHosts.storageKey), entries = history.entries.map(\.id)
        #expect(networks.count == 1)

        // The scan itself, over a made-up network.
        let net = Net(), time = FakeTime()
        net.devices = ["192.0.2.1": [80], "192.0.2.9": [80], "192.0.2.20": [554]]
        net.streams = ["192.0.2.20"]
        net.names = ["192.0.2.9": ["Example Printer"]]
        let link = SensorLink(store: store, history: history)
        var checks = StayChecks.app(.app(lan: lan, ble: ble, networks: store, sensor: link, defaults: defaults), lan: lan, ble: ble, networks: store, sensor: link)
        checks.scan = { _, _, found in await net.scan(found) }
        checks.listen = {}
        checks.listeningTrouble = { nil }
        checks.isBluetoothAsked = { true }
        let stays = StayStore(file: FileManager.default.temporaryDirectory.appending(path: "\(suite).json"))
        let runner = StayRunner(store: stays, checks: checks, clock: time.clock)
        await runner.prepare()
        runner.start(withNetwork: true, inSamePlace: false)
        await time.pass { !runner.isRunning }

        let stay = try #require(stays.latest)
        #expect(stay.isDone(.network))
        #expect(stay.seen == 2)
        #expect(lan.devices.isEmpty)
        #expect(lan.state == .idle)
        #expect(lan.scanCount == 0)
        #expect(lan.lastFinish == nil)
        #expect(lan.lastVerdict == nil)
        #expect(known.networks == networks)
        #expect(defaults.data(forKey: KnownHosts.storageKey) == kept)
        #expect(history.entries.map(\.id) == entries)
    }
}
