import Foundation
import Synchronization
import Testing
@testable import Spectra

/// A device on this machine: real sockets, made-up answers. It remembers what has reached it.
nonisolated private final class LoopbackDevice: Sendable {
    let port: UInt16
    private let sock: Int32
    private let heard = Mutex<[String]>([])

    /// One entry for each connection or packet: what was asked.
    var requests: [String] { heard.withLock { $0 } }

    /// Takes the first of `ports` that is free; 0 is any.
    private init(_ type: Int32, ports: [UInt16]) throws {
        for wanted in ports {
            let sock = socket(AF_INET, type, 0)
            var address = sockaddr_in()
            address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            address.sin_family = sa_family_t(AF_INET)
            address.sin_port = wanted.bigEndian
            address.sin_addr.s_addr = inet_addr("127.0.0.1")
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            let isBound = withUnsafeMutablePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { plain in
                    bind(sock, plain, length) == 0 && (type == SOCK_DGRAM || listen(sock, 16) == 0) && getsockname(sock, plain, &length) == 0
                }
            }
            if isBound {
                (self.sock, port) = (sock, UInt16(bigEndian: address.sin_port))
                return
            }
            close(sock)
        }
        throw CocoaError(.fileWriteUnknown)
    }

    /// `answer` gets the connection after the request has come; it is closed when that returns.
    static func tcp(_ ports: [UInt16] = [0], readsFirst: Bool = true, _ answer: @escaping @Sendable (Int32) -> Void) throws -> LoopbackDevice {
        let device = try LoopbackDevice(SOCK_STREAM, ports: ports), sock = device.sock
        Thread.detachNewThread { [weak device] in
            while true {
                let peer = accept(sock, nil, nil)
                guard peer >= 0 else { return }
                // Refused when the other side has already hung up: then there is nobody to answer.
                var on: Int32 = 1
                let isLive = setsockopt(peer, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size)) == 0
                Thread.detachNewThread { [weak device] in
                    var buffer = [UInt8](repeating: 0, count: 2048)
                    let count = readsFirst ? read(peer, &buffer, buffer.count) : 0
                    device?.heard.withLock { $0.append(String(decoding: buffer.prefix(max(count, 0)), as: UTF8.self)) }
                    if isLive { answer(peer) }
                    close(peer)
                }
            }
        }
        return device
    }

    static func udp(_ answer: String) throws -> LoopbackDevice {
        let device = try LoopbackDevice(SOCK_DGRAM, ports: [0]), sock = device.sock
        Thread.detachNewThread { [weak device] in
            var buffer = [UInt8](repeating: 0, count: 2048)
            while true {
                var from = sockaddr(), length = socklen_t(MemoryLayout<sockaddr>.size)
                let count = recvfrom(sock, &buffer, buffer.count, 0, &from, &length)
                guard count > 0 else { return }
                device?.heard.withLock { $0.append(String(decoding: buffer.prefix(count), as: UTF8.self)) }
                _ = Array(answer.utf8).withUnsafeBytes { sendto(sock, $0.baseAddress, $0.count, 0, &from, length) }
            }
        }
        return device
    }

    deinit {
        shutdown(sock, SHUT_RDWR)
        close(sock)
    }
}

nonisolated private func say(_ text: String, to peer: Int32) { _ = Array(text.utf8).withUnsafeBytes { write(peer, $0.baseAddress, $0.count) } }

/// Until the other side hangs up.
nonisolated private func waitForEnd(_ peer: Int32) {
    var byte: UInt8 = 0
    while read(peer, &byte, 1) > 0 {}
}

/// What goes out and what comes back, over real sockets of this machine.
struct LANProbesTests {
    private let here = LANRoute(interface: "lo0", address: "127.0.0.1")
    private let ip = "127.0.0.1"

    // MARK: The way out

    @Test func routeKeepsSocketsToItsInterface() {
        let sock = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(sock) }
        #expect(here.isThere())
        #expect(here.holds(sock))
        var index: UInt32 = 0, length = socklen_t(MemoryLayout<UInt32>.size)
        getsockopt(sock, IPPROTO_IP, IP_BOUND_IF, &index, &length)
        #expect(index != 0 && index == if_nametoindex("lo0"))
        #expect(!LANRoute(interface: "none0", address: ip).holds(sock))
        #expect(!LANRoute(interface: "none0", address: ip).isThere())
        #expect(!LANRoute(interface: "lo0", address: "127.0.0.2").isThere())
        #expect(LANRoute(address: ip).interface == "en0")
        #expect(!here.hasFailed)
    }

    /// The phone is on another network, or the interface is gone: not one packet, whatever the system would offer.
    @Test @MainActor func nothingIsSentPastTheRoute() async throws {
        let web = Array(LANProbes.plainWeb).filter { $0 > 1024 }.map(UInt16.init)
        let camera = try LoopbackDevice.tcp { say("RTSP/1.0 200 OK\r\nPublic: OPTIONS\r\n\r\n", to: $0) }
        let page = try LoopbackDevice.tcp(web) { say("HTTP/1.0 200 OK\r\n\r\n<title>Example</title>", to: $0) }
        let speaker = try LoopbackDevice.udp("HTTP/1.1 200 OK\r\nSERVER: Example\r\nST: urn:x:device:Example:1\r\n\r\n")

        for route in [LANRoute(interface: "lo0", address: "127.0.0.2"), LANRoute(interface: "none0", address: ip)] {
            let probes = StayProbes.live(route)
            #expect(await probes.tcp([(ip, camera.port), (ip, page.port)], { _ in }) == [.silent, .silent])
            #expect(await probes.rtsp(ip, Int(camera.port)) == nil)
            #expect(await probes.page(ip, Int(page.port)) == nil)
            #expect(await runInBackground { LANProbes.searchUPnP(ip, port: speaker.port, through: route) }.isEmpty)
            #expect(await probes.description(ip, "http://127.0.0.1:\(page.port)/d.xml") == nil)
            // Whoever was not asked has not kept silent.
            #expect(route.hasFailed)
            #expect(probes.watch()())
        }
        #expect(camera.requests.isEmpty)
        #expect(page.requests.isEmpty)
        #expect(speaker.requests.isEmpty)

        let probes = StayProbes.live(here)
        #expect(await probes.tcp([(ip, camera.port)], { _ in }) == [.open])
        #expect(await probes.rtsp(ip, Int(camera.port))?.methods == "OPTIONS")
        #expect(await probes.page(ip, Int(page.port))?.title == "Example")
        #expect(await runInBackground { LANProbes.searchUPnP(ip, port: speaker.port, through: here) }.map(\.server) == ["Example"])
        #expect(await probes.description(ip, "http://127.0.0.1:\(page.port)/d.xml") != nil)
        // A silence and a refusal are answers of the other side.
        #expect(await probes.tcp([(ip, 1)], { _ in }) == [.refused])
        #expect(!here.hasFailed)
        // The usual scan of the LAN tab names no route.
        #expect(await probeTCP([(ip, camera.port)], timeout: .seconds(2)) == [.open])
        #expect(await runInBackground { LANProbes.httpBanners(ip, ports: [Int(page.port)]).first }?.title == "Example")
    }

    /// One question of many that could not be sent is enough.
    @Test func whatWasNotSentIsRemembered() {
        let route = LANRoute(interface: "lo0", address: ip)
        #expect(route.isThere())
        #expect(!route.hasFailed)
        #expect(!route.holds(-1))
        #expect(route.hasFailed)
        #expect(route.isThere())
        #expect(route.hasFailed)
    }

    // MARK: RTSP

    /// Four seconds to speak; after the blank line nothing more is waited for, though the camera does not hang up.
    @Test func cameraMayBeSlowAndNeverHangUp() throws {
        let slow = try LoopbackDevice.tcp { peer in
            Thread.sleep(forTimeInterval: 2.5)
            say("RTSP/1.0 401 Unauthorized\r\nServer: Example\r\n", to: peer)
            Thread.sleep(forTimeInterval: 0.2)
            say("CSeq: 1\r\n\r\n", to: peer)
            waitForEnd(peer)
        }
        let start = ContinuousClock.now
        #expect(LANProbes.rtspService(ip, port: Int(slow.port), through: here)?.server == "Example")
        #expect(ContinuousClock.now - start < .seconds(3.9))
        #expect(slow.requests.map { $0.hasPrefix("OPTIONS ") } == [true])

        // Without the blank line, what has come in time counts.
        let unfinished = try LoopbackDevice.tcp { peer in
            say("RTSP/1.0 200 OK\r\nServer: Example\r\n", to: peer)
            waitForEnd(peer)
        }
        #expect(LANProbes.rtspService(ip, port: Int(unfinished.port), through: here)?.server == "Example")
    }

    // MARK: What a device may answer

    private func description(at port: String) -> String {
        "HTTP/1.1 200 OK\r\nLOCATION: http://127.0.0.1\(port)/d.xml\r\nSERVER: Example\r\nST: urn:x:device:Example:1\r\n\r\n"
    }

    @Test func descriptionIsReadFromTheDeviceItself() throws {
        let page = try LoopbackDevice.tcp { say("HTTP/1.0 200 OK\r\n\r\n<root><friendlyName>Example Speaker</friendlyName></root>", to: $0) }
        let speaker = try LoopbackDevice.udp(description(at: ":\(page.port)"))
        #expect(LANProbes.describeUPnP("http://127.0.0.2:\(page.port)/d.xml", ip: ip, through: here) == nil)
        #expect(page.requests.isEmpty)
        let location = try #require(LANProbes.searchUPnP(ip, port: speaker.port, through: here).first?.location)
        #expect(LANProbes.describeUPnP(location, ip: ip, through: here)?.friendlyName == "Example Speaker")
        #expect(page.requests.count == 1)
        // The usual scan does both at once.
        #expect(LANProbes.discoverUPnP(ip, port: speaker.port)?.friendlyName == "Example Speaker")
    }

    @Test func descriptionIsNotReadFromAClosedPort() {
        func mayRead(_ location: String) -> Bool { StayPorts.mayRead(location, of: "192.0.2.20") }
        #expect(mayRead("http://192.0.2.20/d.xml"))
        #expect(mayRead("http://192.0.2.20:49152/d.xml"))
        for wrong in [":23", ":137", ":445", ":5555", ":0", ":70000", ":99999999999999999999"] { #expect(!mayRead("http://192.0.2.20\(wrong)/d.xml"), "\(wrong)") }
        #expect(!mayRead("http://192.0.2.21/d.xml"))
        #expect(!mayRead("ftp://192.0.2.20/d.xml"))
    }

    @Test(arguments: [":70000", ":0", ":65536", ":99999999999999999999"])
    func impossiblePortInTheAddressOfTheDescription(port: String) throws {
        let speaker = try LoopbackDevice.udp(description(at: port))
        let found = LANProbes.discoverUPnP(ip, port: speaker.port)
        #expect(found?.server == "Example")
        #expect(found?.friendlyName == nil)
        #expect(LANProbes.describeUPnP("http://127.0.0.1\(port)/d.xml", ip: ip, through: here) == nil)
    }

    @Test func portOfAnAddress() throws {
        func port(_ text: String) throws -> UInt16? { LANIdentity.port(of: try #require(URL(string: text))) }
        #expect(try port("http://192.0.2.20/d.xml") == 80)
        #expect(try port("https://192.0.2.20/d.xml") == 443)
        #expect(try port("http://192.0.2.20:/d.xml") == 80)
        #expect(try port("http://192.0.2.20/d:70000") == 80)
        #expect(try port("http://192.0.2.20:1/d.xml") == 1)
        #expect(try port("http://192.0.2.20:65535") == 65_535)
        for wrong in ["0", "65536", "70000", "4294967376", "99999999999999999999"] {
            #expect(try port("http://192.0.2.20:\(wrong)/d.xml") == nil, "\(wrong)")
            #expect(try port("http://192.0.2.20:\(wrong)") == nil, "\(wrong)")
        }
    }

    /// Writing to a connection that is gone must not end the app.
    @Test func deviceThatHangsUpWhileItIsAsked() throws {
        let rude = try LoopbackDevice.tcp(readsFirst: false) { peer in
            // A reset instead of a goodbye.
            var linger = linger(l_onoff: 1, l_linger: 0)
            setsockopt(peer, SOL_SOCKET, SO_LINGER, &linger, socklen_t(MemoryLayout<Darwin.linger>.size))
        }
        let much = Data(repeating: 65, count: 8_000_000)
        for _ in 0..<5 { #expect(LANProbes.exchangeTCP(ip: ip, port: rude.port, payload: much, timeout: .seconds(2)) == nil) }
        #expect(!rude.requests.isEmpty)
    }
}
