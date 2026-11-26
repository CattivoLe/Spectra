import Foundation
import Testing
@testable import Spectra

struct PlainHttpTests {
    private func request(_ method: String, _ url: String, _ headers: [HttpField] = [], body: String? = nil) -> RepeatRequest {
        RepeatRequest(method: method, url: url, headers: headers, body: body.map { Data($0.utf8) })
    }

    private func wire(_ call: PlainHttpCall) -> String { String(decoding: call.wire, as: UTF8.self) }

    private func bytes(_ text: String) -> [UInt8] { [UInt8](text.utf8) }

    @Test func onlyPlainHttpAddressesAreTaken() {
        #expect(PlainHttpCall(request("GET", "https://example.com/")) == nil)
        #expect(PlainHttpCall(request("GET", "ftp://example.com/")) == nil)
        #expect(PlainHttpCall(request("GET", "not a url")) == nil)
        #expect(PlainHttpCall(request("GET", "http:///nohost")) == nil)
        #expect(PlainHttpCall(request("GET", "HTTP://example.com")) != nil)
    }

    @Test func theRequestIsWrittenAsSentByABrowser() throws {
        let call = try #require(PlainHttpCall(request("GET", "http://192.168.1.20:8080/cgi/status?id=7&name=a%20b", [
            HttpField(name: "Accept", value: "*/*"), HttpField(name: "Host", value: "other"),
            HttpField(name: "Connection", value: "keep-alive"), HttpField(name: "Cookie", value: "a=1"),
        ])))
        #expect(call.host == "192.168.1.20")
        #expect(call.port == 8080)
        #expect(wire(call) == "GET /cgi/status?id=7&name=a%20b HTTP/1.1\r\nHost: 192.168.1.20:8080\r\nAccept: */*\r\nCookie: a=1\r\nConnection: close\r\n\r\n")
        // No path is "/", port 80 is not named, and an IPv6 address keeps its brackets in Host only.
        let head = try #require(PlainHttpCall(request("HEAD", "http://example.com")))
        #expect(wire(head).hasPrefix("HEAD / HTTP/1.1\r\nHost: example.com\r\n"))
        let six = try #require(PlainHttpCall(request("GET", "http://[fe80::1]:81/x")))
        #expect(six.host == "fe80::1")
        #expect(wire(six).contains("Host: [fe80::1]:81\r\n"))
    }

    @Test func aBodyGoesWithItsLength() throws {
        let post = wire(try #require(PlainHttpCall(request("POST", "http://h/login", [HttpField(name: "Content-Length", value: "999")], body: "user=a&pass=b"))))
        #expect(post.contains("\r\nContent-Length: 13\r\n"))
        #expect(!post.contains("999"))
        #expect(post.hasSuffix("\r\n\r\nuser=a&pass=b"))
        // A POST without a body says so; a GET never carries one.
        #expect(wire(try #require(PlainHttpCall(request("POST", "http://h/ping")))).contains("\r\nContent-Length: 0\r\n"))
        let get = wire(try #require(PlainHttpCall(request("GET", "http://h/", body: "ignored"))))
        #expect(!get.contains("Content-Length"))
        #expect(get.hasSuffix("\r\n\r\n"))
    }

    @Test func aHeaderValueCannotStartANewLine() throws {
        let text = wire(try #require(PlainHttpCall(request("GET", "http://h/", [HttpField(name: "X-Note", value: "a\r\nInjected: yes")]))))
        #expect(text.contains("X-Note: a Injected: yes\r\n"))
        #expect(!text.contains("\r\nInjected:"))
    }

    @Test func anAnswerWithALengthEndsWithoutTheServerClosing() throws {
        let call = try #require(PlainHttpCall(request("GET", "http://h/")))
        call.feed(bytes("HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Le"))
        #expect(!call.done)
        call.feed(bytes("ngth: 5\r\n\r\nhel"))
        #expect(!call.done)
        call.feed(bytes("lo"))
        #expect(call.done)
        let result = try #require(call.result(durationMs: 12))
        #expect(result.status == 200)
        #expect(String(decoding: result.body, as: UTF8.self) == "hello")
        #expect(result.headers.first { $0.name == "Content-Type" }?.value == "text/plain")
        #expect(!result.cut)
        #expect(result.durationMs == 12)
    }

    @Test func chunksAndGzipAreUndone() throws {
        // gzip of {"ok":true}
        let packed: [UInt8] = [0x1f, 0x8b, 0x08, 0x00, 0x00, 0x00, 0x00, 0x00, 0x02, 0xff, 0xab, 0x56, 0xca, 0xcf, 0x56, 0xb2,
                               0x2a, 0x29, 0x2a, 0x4d, 0xad, 0x05, 0x00, 0x90, 0x5f, 0xd4, 0xa7, 0x0b, 0x00, 0x00, 0x00]
        let half = packed.count / 2
        var answer = bytes("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nContent-Encoding: gzip\r\n\r\n")
        answer += bytes(String(half, radix: 16) + "\r\n") + packed[..<half] + bytes("\r\n")
        answer += bytes(String(packed.count - half, radix: 16) + "\r\n") + packed[half...] + bytes("\r\n")
        answer += bytes("0\r\n\r\n")
        let call = try #require(PlainHttpCall(request("GET", "http://h/")))
        call.feed(answer)
        #expect(call.done)
        #expect(String(decoding: try #require(call.result(durationMs: 1)).body, as: UTF8.self) == #"{"ok":true}"#)
    }

    @Test func anAnswerWithoutALengthEndsWhenTheServerCloses() throws {
        let call = try #require(PlainHttpCall(request("GET", "http://h/")))
        call.feed(bytes("HTTP/1.0 404 Not Found\r\n\r\ngone"))
        #expect(!call.done)
        #expect(call.result(durationMs: 1) == nil)
        call.closed()
        #expect(call.done)
        let result = try #require(call.result(durationMs: 1))
        #expect(result.status == 404)
        #expect(String(decoding: result.body, as: UTF8.self) == "gone")
    }

    @Test func headAndRedirectsHaveNoBodyToWaitFor() throws {
        let head = try #require(PlainHttpCall(request("HEAD", "http://h/")))
        head.feed(bytes("HTTP/1.1 200 OK\r\nContent-Length: 4096\r\n\r\n"))
        #expect(head.done)
        let moved = try #require(PlainHttpCall(request("GET", "http://h/")))
        moved.feed(bytes("HTTP/1.1 301 Moved Permanently\r\nLocation: https://h/\r\nContent-Length: 0\r\n\r\n"))
        #expect(moved.done)
        #expect(moved.result(durationMs: 1)?.headers.first { $0.name == "Location" }?.value == "https://h/")
    }

    @Test func aBrokenOffAnswerIsNoAnswer() throws {
        let call = try #require(PlainHttpCall(request("GET", "http://h/")))
        call.feed(bytes("HTTP/1.1 200 OK\r\nContent-Length: 100\r\n\r\nshort"))
        call.closed()
        #expect(call.result(durationMs: 1) == nil)
        let silent = try #require(PlainHttpCall(request("GET", "http://h/")))
        silent.closed()
        #expect(silent.result(durationMs: 1) == nil)
    }

    @Test func anEndlessAnswerIsCutAtTheCap() throws {
        let call = try #require(PlainHttpCall(request("GET", "http://camera/stream")))
        call.feed(bytes("HTTP/1.1 200 OK\r\nContent-Type: multipart/x-mixed-replace\r\n\r\n"))
        let block = [UInt8](repeating: 7, count: 256 * 1024)
        var blocks = 0
        while !call.over && blocks < 100 {
            call.feed(block)
            blocks += 1
        }
        #expect(call.over)
        #expect(blocks < 100)
        call.closed()
        let result = try #require(call.result(durationMs: 1))
        #expect(result.status == 200)
        #expect(result.cut)
    }

    /// A socket server on this machine that takes one connection.
    private final class LocalServer: @unchecked Sendable {
        let port: Int
        private let listener: Int32

        init() throws {
            let listener = socket(AF_INET, SOCK_STREAM, 0)
            self.listener = listener
            var address = sockaddr_in()
            address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            address.sin_family = sa_family_t(AF_INET)
            address.sin_addr.s_addr = inet_addr("127.0.0.1")
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            let bound = withUnsafeMutablePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { plain in
                    bind(listener, plain, length) == 0 && listen(listener, 1) == 0 && getsockname(listener, plain, &length) == 0
                }
            }
            guard listener >= 0, bound else { throw CocoaError(.fileWriteUnknown) }
            port = Int(UInt16(bigEndian: address.sin_port))
        }

        /// Serves the one connection on a thread of its own, then closes everything.
        func serve(_ handle: @escaping @Sendable (Int32) -> Void) {
            let listener = listener
            Thread.detachNewThread {
                let peer = accept(listener, nil, nil)
                if peer >= 0 {
                    handle(peer)
                    close(peer)
                }
                close(listener)
            }
        }
    }

    private final class Seen: @unchecked Sendable {
        private let lock = NSLock()
        private var value = ""
        var text: String {
            get { lock.withLock { value } }
            set { lock.withLock { value = newValue } }
        }
    }

    /// The whole way: a socket server on this machine, and the repeater that iOS would refuse `http://` to.
    @Test func theRepeaterSendsPlainHttpThroughItsOwnConnection() async throws {
        let server = try LocalServer()
        let seen = Seen()
        server.serve { peer in
            var got: [UInt8] = []
            var buffer = [UInt8](repeating: 0, count: 4096)
            while !String(decoding: got, as: UTF8.self).hasSuffix("\r\n\r\nping") {
                let count = read(peer, &buffer, buffer.count)
                if count <= 0 { break }
                got += buffer[..<count]
            }
            seen.text = String(decoding: got, as: UTF8.self)
            let answer = [UInt8]("HTTP/1.1 201 Created\r\nContent-Length: 4\r\nX-Served: yes\r\n\r\npong".utf8)
            _ = write(peer, answer, answer.count)
            // The connection is left open on purpose: the length alone must end the answer.
            Thread.sleep(forTimeInterval: 0.3)
        }
        let result = await RequestRepeater.send(request("POST", "http://127.0.0.1:\(server.port)/echo?x=1", [HttpField(name: "X-Test", value: "1")], body: "ping"))
        #expect(result.error == nil)
        #expect(result.status == 201)
        #expect(String(decoding: result.body, as: UTF8.self) == "pong")
        #expect(result.headers.first { $0.name == "X-Served" }?.value == "yes")
        #expect(seen.text.hasPrefix("POST /echo?x=1 HTTP/1.1\r\nHost: 127.0.0.1:\(server.port)\r\nX-Test: 1\r\nContent-Length: 4\r\nConnection: close\r\n\r\nping"))
    }

    @Test func aServerThatHangsUpGivesAnErrorNotAnAnswer() async throws {
        let server = try LocalServer()
        server.serve { _ in }
        let result = await RequestRepeater.send(request("GET", "http://127.0.0.1:\(server.port)/"))
        #expect(result.status == nil)
        #expect(result.error != nil)
    }
}
