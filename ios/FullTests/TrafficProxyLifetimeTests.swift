import Foundation
import Testing
@testable import Spectra

/// The recording stops while Network still owes answers: the proxy may be gone by the time they come. A link reads
/// its proxy `unowned`, so such a late answer used to bring the whole process down.
@Suite(.serialized)
struct TrafficProxyLifetimeTests {
    private static let phone: [UInt8] = [198, 18, 0, 1]
    private static let here: [UInt8] = [127, 0, 0, 1]

    private func makeProxy() -> TrafficProxy {
        TrafficProxy(writer: { _, _ in }, decryptTLS: { false }, certificate: { nil }, onFlows: { _ in })
    }

    private func flow(_ proto: String, port: Int) -> TrafficProxy.LiveFlow {
        TrafficProxy.LiveFlow(id: 1, proto: proto, source: IPCodec.text(Self.phone), sourcePort: 50000,
                              destination: IPCodec.text(Self.here), destinationPort: port, host: nil,
                              startedAt: TrafficProxyNow())
    }

    private func wait(until done: () -> Bool) {
        let deadline = Date().addingTimeInterval(5)
        while !done(), Date() < deadline { Thread.sleep(forTimeInterval: 0.01) }
    }

    /// The answers wait in the suspended queue until the proxy is gone, and only then reach the link: the send that
    /// failed with the cancelled connection, and the connection's own states.
    @Test func aSendFinishesAfterTheProxyIsGone() throws {
        var proxy: TrafficProxy? = makeProxy()
        weak var gone = proxy
        let queue = try #require(proxy).ioQueue
        queue.suspend()
        let link = UDPLink(proxy: try #require(proxy), key: "udp", flow: flow("UDP", port: 9),
                           src: Self.phone, dst: Self.here, srcPort: 50000, dstPort: 9)
        try proxy?.loop.submit {
            link.start()
            link.onPacket([1, 2, 3])
            link.close()
        }.wait()
        proxy?.stop()
        proxy = nil
        wait { gone == nil }
        #expect(gone == nil)

        queue.resume()
        Thread.sleep(forTimeInterval: 0.3)
        queue.sync {}
        #expect(link.flow.closed)
    }

    /// The answer came in time, but its work was still queued on the loop when the last reference went away. The work
    /// has to keep the proxy until it is done, and let it go after that.
    @Test func queuedWorkKeepsTheProxyUntilItIsDone() throws {
        var proxy: TrafficProxy? = makeProxy()
        weak var gone = proxy
        let loop = try #require(proxy).loop
        let gate = DispatchSemaphore(value: 0)
        loop.execute { gate.wait() }
        // Nothing listens on port 1: refused at once, and the link answers the phone with a reset through its proxy.
        // `stop()` is not called: its own work on the loop would hold the proxy too.
        let link = TCPLink(proxy: try #require(proxy), key: "tcp", flow: flow("TCP", port: 1),
                           src: Self.phone, dst: Self.here, srcPort: 50000, dstPort: 1, v6: false)
        link.start()
        Thread.sleep(forTimeInterval: 0.5)
        proxy = nil
        gate.signal()
        try loop.submit {}.wait()
        wait { gone == nil }
        #expect(gone == nil)
        withExtendedLifetime(link) {}
    }
}
