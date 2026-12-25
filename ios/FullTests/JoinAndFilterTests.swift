import Foundation
import NetworkExtension
import Testing
@testable import Spectra

@MainActor
struct JoinErrorTests {
    private func error(_ code: NEHotspotConfigurationError) -> NSError {
        NSError(domain: NEHotspotConfigurationErrorDomain, code: code.rawValue)
    }

    /// These end the attempt; after the others iOS may still join, so the phone's network is watched.
    @Test func onlyCertainRefusalsAreFinal() {
        for code in [NEHotspotConfigurationError.userDenied, .invalidWPAPassphrase, .invalidSSID] {
            #expect(WiFiJoiner.isFinal(error(code)))
        }
        for code in [NEHotspotConfigurationError.internal, .unknown, .pending, .alreadyAssociated] {
            #expect(!WiFiJoiner.isFinal(error(code)))
        }
        #expect(!WiFiJoiner.isFinal(NSError(domain: NSURLErrorDomain, code: 7)))
    }
}

struct TrafficFilterTests {
    private func exchange(_ method: String, _ path: String, status: Int?) -> HttpExchange {
        HttpExchange(method: method, path: path, query: [], requestHeaders: [], parameters: [], status: status, responseHeaders: [])
    }

    private func flow(_ proto: String, port: Int, tls: Bool = false, closed: Bool = true, _ exchanges: [HttpExchange] = []) -> TrafficFlow {
        TrafficFlow(id: 1, proto: proto, source: "10.0.0.1", sourcePort: 5000, destination: "1.1.1.1", destinationPort: port,
                    host: "api.example.com", tls: tls, startedAt: 0, lastAt: 0, closed: closed, exchanges: exchanges)
    }

    @Test func methodsStatusAndTextNarrowTheRequests() {
        let get = exchange("GET", "/users", status: 200), post = exchange("post", "/login", status: 401)
        let both = flow("TCP", port: 443, tls: true, [get, post])
        var filter = RequestFilter()
        #expect(filter.passes(get, of: both) && filter.passes(post, of: both) && !filter.isNarrowing)
        filter.methods = ["POST"]
        #expect(!filter.passes(get, of: both) && filter.passes(post, of: both))
        filter = RequestFilter(failedOnly: true)
        #expect(!filter.passes(get, of: both) && filter.passes(post, of: both))
        filter = RequestFilter(query: "USERS")
        #expect(filter.passes(get, of: both) && !filter.passes(post, of: both))
    }

    @Test func aRequestStillOnItsWayHasNotFailed() {
        let waiting = exchange("GET", "/", status: nil)
        #expect(!RequestFilter.failed(waiting, of: flow("TCP", port: 443, closed: false, [waiting])))
        #expect(RequestFilter.failed(waiting, of: flow("TCP", port: 443, closed: true, [waiting])))
    }

    @Test func commonMethodsAlwaysHaveAChip() {
        #expect(RequestFilter.methods(in: []) == RequestFilter.commonMethods)
        let options = flow("TCP", port: 443, [exchange("OPTIONS", "/", status: 204), exchange("GET", "/", status: 200)])
        #expect(RequestFilter.methods(in: [options]) == RequestFilter.commonMethods + ["OPTIONS"])
    }

    /// Almost all TCP is TLS or HTTP, and almost all UDP is DNS: the transport filters used to leave those out and
    /// show nothing.
    @Test func transportFiltersTakeInWhatRunsOverThem() {
        let web = flow("TCP", port: 443, tls: true), read = flow("TCP", port: 443, tls: true, [exchange("GET", "/", status: 200)])
        let dns = flow("UDP", port: 53), raw = flow("TCP", port: 5222)
        #expect([web, read, dns, raw].filter(ConnectionFilter.tcp.passes).count == 3)
        #expect([web, read, dns, raw].filter(ConnectionFilter.udp.passes) == [dns])
        #expect([web, read, dns, raw].filter(ConnectionFilter.tls.passes) == [web])
        #expect([web, read, dns, raw].filter(ConnectionFilter.http.passes) == [read])
        #expect([web, read, dns, raw].filter { ConnectionFilter.passes(nil, $0) } == [web, read, raw])
    }
}
