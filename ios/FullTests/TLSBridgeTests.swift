import Foundation
import Testing
import NIOCore
import NIOEmbedded
import NIOSSL
@testable import Spectra

/// Phase 1 make-or-break proof, ported from the Android `bridgeShowsCleartextHttp`
/// test. A phone (TLS client trusting our CA) talks through the `TLSBridge` to an
/// origin (TLS server with its own CA); the bridge must surface both the request
/// and the response as cleartext, proving on-device TLS MITM works end-to-end.
struct TLSBridgeTests {
    private final class Log {
        var s = ""
        func add(_ t: String) { s += t + " " }
    }

    // Was disabled as "flaky, stalls at the first app write". It was not flaky: `writeApp` used
    // `EmbeddedChannel.writeOutbound`, which blocks on a write NIOSSL holds until the other handshake ends —
    // a deadlock. On the phone it froze the proxy, and the whole phone's network with it, on the first
    // HTTPS request once the CA was trusted.
    @Test(.timeLimit(.minutes(1)))
    func bridgeShowsCleartextHttp() throws {
        let log = Log()
        do {
            try runBridge(log: log)
        } catch {
            log.add("THREW: \(error)")
            Issue.record("bridge threw: \(error)")
        }
    }

    private func runBridge(log: Log) throws {
        func step(_ s: String) { log.add(s) }
        step("start")
        let mitmDir = tempDir(); defer { try? FileManager.default.removeItem(at: mitmDir) }
        let originDir = tempDir(); defer { try? FileManager.default.removeItem(at: originDir) }
        let mitmCA = try LocalCertificateAuthority.open(mitmDir, guard: PlainKeyGuard())
        let originCA = try LocalCertificateAuthority.open(originDir, guard: PlainKeyGuard())
        step("cas")

        // Ciphertext queues between the three TLS endpoints.
        var phoneOut: [[UInt8]] = []
        var originOut: [[UInt8]] = []
        var bridgeToPhone: [[UInt8]] = []
        var bridgeToOrigin: [[UInt8]] = []

        var requestSeenAtBridge = [UInt8]()
        var responseSeenAtBridge = [UInt8]()
        var phoneReceived = [UInt8]()
        var originReceived = [UInt8]()

        let request = Array("GET /search?q=1 HTTP/1.1\r\nHost: example.com\r\n\r\n".utf8)
        let response = Array("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: 11\r\n\r\n{\"ok\":true}".utf8)

        let bridge = try TLSBridge(
            host: "example.com",
            serverContext: try mitmCA.makeServerContext(for: "example.com"),
            clientContext: try LocalCertificateAuthority.makeClientContext(trusting: originCA.certificateDER),
            onClientPlain: { requestSeenAtBridge += $0 },
            onServerPlain: { responseSeenAtBridge += $0 },
            onServerClosed: {},
            toClient: { bridgeToPhone.append($0) },
            toServer: { bridgeToOrigin.append($0) }
        )
        step("bridge")

        let phone = try TLSEndpoint(
            clientTrusting: mitmCA.certificateDER, serverHostname: "example.com"
        )
        phone.onOutbound = { phoneOut.append($0) }
        phone.onData = { phoneReceived += $0 }
        step("phone")

        var sentResponse = false
        let origin = try TLSEndpoint(server: try originCA.makeServerContext(for: "example.com"))
        step("origin")
        origin.onOutbound = { originOut.append($0) }
        origin.onData = { bytes in
            originReceived += bytes
            if !sentResponse, String(decoding: originReceived, as: UTF8.self).contains("GET /search") {
                sentResponse = true
                origin.send(response)
            }
        }

        // Phone buffers the request behind its handshake, then kicks the ClientHello out.
        phone.send(request)
        step("sent")
        step("loopstart")

        var rounds = 0
        for _ in 0..<500 {
            rounds += 1
            if phoneOut.isEmpty && bridgeToOrigin.isEmpty && originOut.isEmpty && bridgeToPhone.isEmpty { break }
            while !phoneOut.isEmpty { bridge.fromClient(phoneOut.removeFirst()) }
            while !bridgeToOrigin.isEmpty { origin.feed(bridgeToOrigin.removeFirst()) }
            while !originOut.isEmpty { bridge.fromServer(originOut.removeFirst()) }
            while !bridgeToPhone.isEmpty { phone.feed(bridgeToPhone.removeFirst()) }
            if String(decoding: phoneReceived, as: UTF8.self).contains("{\"ok\":true}") { break }
        }

        log.add("rounds=\(rounds)")
        log.add("req=[\(String(decoding: requestSeenAtBridge, as: UTF8.self).prefix(40))]")
        log.add("resp=[\(String(decoding: responseSeenAtBridge, as: UTF8.self).prefix(40))]")
        log.add("phone=[\(String(decoding: phoneReceived, as: UTF8.self).prefix(40))]")
        log.add("origin=[\(String(decoding: originReceived, as: UTF8.self).prefix(40))]")
        log.add("sentResponse=\(sentResponse)")

        #expect(String(decoding: requestSeenAtBridge, as: UTF8.self).contains("GET /search?q=1"))
        #expect(String(decoding: responseSeenAtBridge, as: UTF8.self).contains("{\"ok\":true}"))
        #expect(String(decoding: phoneReceived, as: UTF8.self).contains("{\"ok\":true}"))
        #expect(String(decoding: originReceived, as: UTF8.self).contains("GET /search?q=1"))
    }

    /// The phone is answered with the protocol the origin chose, so both legs speak the same HTTP.
    @Test(.timeLimit(.minutes(1)))
    func phoneGetsTheProtocolTheOriginChose() throws {
        #expect(try negotiate(phone: ["h2", "http/1.1"], origin: ["h2", "http/1.1"], offer: ["h2", "http/1.1"]) == ["h2", "h2", "h2"])
        #expect(try negotiate(phone: ["h2", "http/1.1"], origin: ["http/1.1"], offer: ["h2", "http/1.1"]) == ["http/1.1", "http/1.1", "http/1.1"])
        #expect(try negotiate(phone: ["h2", "http/1.1"], origin: ["h2", "http/1.1"], offer: ["http/1.1"]) == ["http/1.1", "http/1.1", "http/1.1"])
        #expect(PlainTap.negotiated("handshakeCompleted(negotiatedProtocol: Optional(\"h2\"))") == "h2")
        #expect(PlainTap.negotiated("handshakeCompleted(negotiatedProtocol: nil)") == nil)
    }

    /// The context for real servers trusts nobody by itself: a bridge made without `checkOrigin` reads nothing.
    @Test(.timeLimit(.minutes(1)))
    func aServerNobodyCheckedIsNotTrusted() throws {
        var failed = 0
        let result = try negotiate(phone: ["http/1.1"], origin: ["http/1.1"], offer: ["http/1.1"], system: true, onOriginFailed: { failed += 1 })
        #expect(result[0] == nil && result[1] == nil)
        #expect(failed == 1)
    }

    /// The check may answer at once, inside the handshake, or later; until it does nothing goes either way.
    @Test(.timeLimit(.minutes(1)), arguments: [true, false], [true, false])
    func theCheckDecidesWhetherTheOriginIsTrusted(trusted: Bool, later: Bool) throws {
        var pending: [() -> Void] = []
        var asked = 0, failed = 0
        let result = try negotiate(
            phone: ["http/1.1"], origin: ["http/1.1"], offer: ["http/1.1"], system: true,
            onOriginFailed: { failed += 1 },
            checkOrigin: { chain, answer in
                asked += 1
                #expect(chain.count == 2)
                if later { pending.append { answer(trusted) } } else { answer(trusted) }
            },
            whenIdle: {
                guard !pending.isEmpty else { return false }
                pending.removeFirst()()
                return true
            }
        )
        #expect(asked == 1)
        #expect(result[1] == (trusted ? "http/1.1" : nil))
        #expect(failed == (trusted ? 0 : 1))
    }

    /// Returns what the phone, the bridge and the origin ended up with. `system`: the context used for real servers;
    /// `whenIdle` runs when nothing is left to carry and says whether it did anything.
    private func negotiate(phone phoneProtocols: [String], origin originProtocols: [String], offer: [String], system: Bool = false,
                           onOriginFailed: @escaping () -> Void = {}, checkOrigin: TLSBridge.OriginCheck? = nil,
                           whenIdle: () -> Bool = { false }) throws -> [String?] {
        let mitmDir = tempDir(); defer { try? FileManager.default.removeItem(at: mitmDir) }
        let originDir = tempDir(); defer { try? FileManager.default.removeItem(at: originDir) }
        let mitmCA = try LocalCertificateAuthority.open(mitmDir, guard: PlainKeyGuard())
        let originCA = try LocalCertificateAuthority.open(originDir, guard: PlainKeyGuard())
        var phoneOut: [[UInt8]] = [], originOut: [[UInt8]] = [], toPhone: [[UInt8]] = [], toOrigin: [[UInt8]] = []
        var seen: [UInt8] = []
        var chosen: String?
        let bridge = try TLSBridge(
            host: "example.com",
            phoneContext: { try mitmCA.makeServerContext(for: "example.com", protocols: [$0]) },
            clientContext: try system ? LocalCertificateAuthority.makeSystemClientContext(protocols: offer)
                : LocalCertificateAuthority.makeClientContext(trusting: originCA.certificateDER, protocols: offer),
            onClientPlain: { seen += $0 }, onServerPlain: { _ in }, onServerClosed: {},
            toClient: { toPhone.append($0) }, toServer: { toOrigin.append($0) },
            onProtocol: { chosen = $0 }, onOriginFailed: onOriginFailed, checkOrigin: checkOrigin
        )
        let phone = try TLSEndpoint(clientTrusting: mitmCA.certificateDER, serverHostname: "example.com", protocols: phoneProtocols)
        phone.onOutbound = { phoneOut.append($0) }
        let origin = try TLSEndpoint(server: try originCA.makeServerContext(for: "example.com", protocols: originProtocols))
        origin.onOutbound = { originOut.append($0) }
        phone.send(Http2Assembler.preface)
        for _ in 0..<200 {
            if phoneOut.isEmpty && toOrigin.isEmpty && originOut.isEmpty && toPhone.isEmpty && !whenIdle() { break }
            while !phoneOut.isEmpty { bridge.fromClient(phoneOut.removeFirst()) }
            while !toOrigin.isEmpty { origin.feed(toOrigin.removeFirst()) }
            while !originOut.isEmpty { bridge.fromServer(originOut.removeFirst()) }
            while !toPhone.isEmpty { phone.feed(toPhone.removeFirst()) }
        }
        #expect(seen == (chosen == nil ? [] : Http2Assembler.preface))
        #expect(bridge.protocolName == chosen)
        return [phone.negotiated, chosen, origin.negotiated]
    }

    private func tempDir() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("spectra-bridge-\(UUID().uuidString)")
    }
}

/// Minimal memory-fed TLS endpoint for the bridge test (phone / origin).
private nonisolated final class TLSEndpoint {
    private let loop = EmbeddedEventLoop()
    private let channel: EmbeddedChannel
    private let tap: Tap
    var onOutbound: ([UInt8]) -> Void = { _ in }
    var onData: ([UInt8]) -> Void = { _ in }

    init(server context: NIOSSLContext) throws {
        channel = EmbeddedChannel(loop: loop)
        tap = Tap()
        try channel.pipeline.syncOperations.addHandler(NIOSSLServerHandler(context: context))
        try channel.pipeline.syncOperations.addHandler(tap)
        channel.connect(to: try SocketAddress(ipAddress: "10.111.222.3", port: 443), promise: nil)
        tap.sink = { [weak self] in self?.onData($0) }
    }

    /// The ALPN protocol agreed in the handshake.
    var negotiated: String? { tap.negotiated }

    init(clientTrusting caDER: [UInt8], serverHostname: String, protocols: [String] = ["http/1.1"]) throws {
        channel = EmbeddedChannel(loop: loop)
        tap = Tap()
        let context = try LocalCertificateAuthority.makeClientContext(trusting: caDER, protocols: protocols)
        try channel.pipeline.syncOperations.addHandler(try NIOSSLClientHandler(context: context, serverHostname: serverHostname))
        try channel.pipeline.syncOperations.addHandler(tap)
        channel.connect(to: try SocketAddress(ipAddress: "10.111.222.4", port: 443), promise: nil)
        tap.sink = { [weak self] in self?.onData($0) }
    }

    func feed(_ cipher: [UInt8]) {
        var buffer = channel.allocator.buffer(capacity: cipher.count)
        buffer.writeBytes(cipher)
        _ = try? channel.writeInbound(buffer)
        drain()
    }

    func send(_ plain: [UInt8]) {
        var buffer = channel.allocator.buffer(capacity: plain.count)
        buffer.writeBytes(plain)
        // Not `writeOutbound`: it waits for a write NIOSSL holds until the handshake is done (see TLSBridge.writeApp).
        channel.writeAndFlush(buffer, promise: nil)
        drain()
    }

    private func drain() {
        var moved = true
        var guardCount = 0
        while moved && guardCount < 1024 {
            guardCount += 1
            moved = false
            loop.run()
            while let out = try? channel.readOutbound(as: ByteBuffer.self) {
                var copy = out
                onOutbound(copy.readBytes(length: copy.readableBytes) ?? [])
                moved = true
            }
        }
    }

    private final class Tap: ChannelInboundHandler {
        typealias InboundIn = ByteBuffer
        var sink: ([UInt8]) -> Void = { _ in }
        var negotiated: String?
        func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
            let text = String(describing: event)
            if text.contains("handshakeCompleted") { negotiated = PlainTap.negotiated(text) }
            context.fireUserInboundEventTriggered(event)
        }
        func channelRead(context: ChannelHandlerContext, data: NIOAny) {
            var buffer = unwrapInboundIn(data)
            if let bytes = buffer.readBytes(length: buffer.readableBytes), !bytes.isEmpty { sink(bytes) }
        }
    }
}
