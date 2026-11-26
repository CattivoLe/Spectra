import Foundation
import Network

/// One request over plain HTTP, written and read by the app itself. iOS refuses cleartext to `URLSession` and
/// Android to `HttpURLConnection`, and the app does not ask for an exception: only the Repeat screen needs it,
/// for a request the user already saw go out unencrypted. So the request goes over a connection of the app's
/// own, and `HttpAssembler`, which reads recorded traffic, reads the answer: lengths, chunks and
/// Content-Encoding work as they do in a recording.
///
/// Feed it what the server sends until `done` or `over`, then call `closed()` unless it is done: an answer
/// without a length ends there, which is also how an endless one (a camera's picture stream) is cut at the cap.
/// Port of the Android `core/PlainHttp.kt`.
nonisolated final class PlainHttpCall {
    let host: String
    let port: Int
    let wire: [UInt8]

    private final class Body { var bytes: [UInt8] = [] }
    private let body = Body()
    private let assembler: HttpAssembler
    private var received = 0

    /// The body cap of a recording, and room for the header block.
    static let limit = HttpAssembler.responseCap + 64 * 1024

    /// Headers this call writes itself.
    private static let own: Set<String> = ["host", "connection", "content-length", "transfer-encoding"]

    /// Nil when the address is not an `http://` one.
    init?(_ request: RepeatRequest) {
        guard let parts = URLComponents(string: request.url.trimmingCharacters(in: .whitespacesAndNewlines)),
              parts.scheme?.lowercased() == "http",
              let named = parts.host, !named.isEmpty else { return nil }
        let bare = named.hasPrefix("[") && named.hasSuffix("]") ? String(named.dropFirst().dropLast()) : named
        let port = parts.port ?? 80
        guard !bare.isEmpty, (1...65535).contains(port) else { return nil }
        let path = parts.percentEncodedPath.isEmpty ? "/" : parts.percentEncodedPath
        let target = path + (parts.percentEncodedQuery.map { "?\($0)" } ?? "")
        let sendsBody = request.method != "GET" && request.method != "HEAD"
        let payload = request.body.flatMap { sendsBody && !$0.isEmpty ? [UInt8]($0) : nil }

        var head = "\(request.method) \(target) HTTP/1.1\r\n"
        // An IPv6 address goes in brackets in Host, and without them to the connection.
        head += "Host: \(bare.contains(":") ? "[\(bare)]" : bare)\(port == 80 ? "" : ":\(port)")\r\n"
        for field in request.headers where !Self.own.contains(field.name.lowercased()) {
            let value = field.value.replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: " ")
            head += "\(field.name): \(value)\r\n"
        }
        if payload != nil || (sendsBody && request.method != "DELETE" && request.method != "OPTIONS") {
            head += "Content-Length: \(payload?.count ?? 0)\r\n"
        }
        head += "Connection: close\r\n\r\n"

        self.host = bare
        self.port = port
        self.wire = [UInt8](head.data(using: .isoLatin1) ?? Data(head.utf8)) + (payload ?? [])
        let body = body
        assembler = HttpAssembler(sink: { _, request, bytes in
            if !request { body.bytes = bytes }
            return !request
        })
        assembler.client(wire)
    }

    /// The whole answer has arrived.
    var done: Bool { assembler.exchanges().first?.endedAt != nil }

    /// More came than an answer may take; stop reading.
    var over: Bool { received > Self.limit }

    func feed(_ data: [UInt8]) {
        received += data.count
        assembler.server(data)
    }

    /// The server closed the connection, or reading stopped: an answer without a length ends here.
    func closed() { assembler.serverClosed() }

    /// Nil when no whole answer came.
    func result(durationMs: Int64) -> RepeatResult? {
        guard let exchange = assembler.exchanges().first, exchange.endedAt != nil else { return nil }
        return RepeatResult(status: exchange.status, headers: exchange.responseHeaders, body: body.bytes,
                            cut: exchange.responseCut, durationMs: durationMs, error: nil)
    }
}

/// Carries one `PlainHttpCall` over a TCP connection. Everything runs on its own queue; the answer, or why there
/// is none, comes back once.
nonisolated final class PlainHttpTransport: @unchecked Sendable {
    private let call: PlainHttpCall
    private let connection: NWConnection
    private let started: Date
    private let queue = DispatchQueue(label: "spectra.repeat.plain")
    private var finish: ((RepeatResult) -> Void)?

    /// The longest an answer is read for, however slowly it keeps coming.
    static let deadline: TimeInterval = 60

    init(_ call: PlainHttpCall, started: Date) {
        self.call = call
        self.started = started
        connection = NWConnection(host: NWEndpoint.Host(call.host),
                                  port: NWEndpoint.Port(rawValue: UInt16(call.port)) ?? .http, using: .tcp)
    }

    func run() async -> RepeatResult {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                finish = { continuation.resume(returning: $0) }
                connection.stateUpdateHandler = { [self] state in
                    switch state {
                    case .ready:
                        connection.send(content: Data(call.wire), completion: .contentProcessed { [self] error in
                            if let error { end(error.localizedDescription) }
                        })
                        receive()
                    // A one-off request does not wait for the network to come back or the port to open.
                    case .waiting(let error), .failed(let error):
                        end(error.localizedDescription)
                    default:
                        break
                    }
                }
                connection.start(queue: queue)
                queue.asyncAfter(deadline: .now() + Self.deadline) { [self] in end(nil) }
            }
        }
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [self] data, _, complete, error in
            guard finish != nil else { return }
            if let data, !data.isEmpty { call.feed([UInt8](data)) }
            if call.done || call.over || complete || error != nil {
                end(error?.localizedDescription)
            } else {
                receive()
            }
        }
    }

    /// Answers once: with what came when it is a whole answer, otherwise with `reason` or the plain fact.
    private func end(_ reason: String?) {
        guard let finish else { return }
        self.finish = nil
        connection.stateUpdateHandler = nil
        connection.cancel()
        if !call.done { call.closed() }
        let elapsed = Int64(Date().timeIntervalSince(started) * 1000)
        finish(call.result(durationMs: elapsed) ?? RepeatResult(
            status: nil, headers: [], body: [], cut: false, durationMs: elapsed,
            error: reason ?? String(localized: "The server did not send a whole answer")))
    }
}
