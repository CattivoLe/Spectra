import Foundation
import Network

/// How a check of a trap goes: the phone knocks at it as a guest would, and the sensor has to tell.
enum TrapCheck: Equatable {
    case knocking
    /// The trap answered over the network; now it is the sensor's turn, over Bluetooth.
    case waiting
    case passed(notices: Bool)
    /// Nothing came back over the network.
    case noAnswer
    case notTold

    var isRunning: Bool { self == .knocking || self == .waiting }

    /// The web page of every mask, on the first of its ports that is open.
    static func port(of status: TrapStatus) -> UInt16? { [80, 8080, 5000].first(where: status.ports.contains) }

    static func newPath() -> String { "/spectra-check-" + String(format: "%08x", UInt32.random(in: 0 ... .max)) }
}

/// One request to a trap's web page. The page is not read further than that it came.
nonisolated enum TrapKnock {
    static func knock(_ ip: String, port: UInt16, path: String, limit: Duration = .seconds(5)) async -> Bool {
        guard let port = NWEndpoint.Port(rawValue: port) else { return false }
        let parameters = NWParameters.tcp
        parameters.prohibitedInterfaceTypes = [.cellular]
        let connection = NWConnection(host: NWEndpoint.Host(ip), port: port, using: parameters)
        let request = Data("GET \(path) HTTP/1.1\r\nHost: \(ip)\r\nUser-Agent: Spectra\r\nConnection: close\r\n\r\n".utf8)
        let answers = AsyncStream<Bool> { stream in
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    connection.send(content: request, completion: .contentProcessed { error in
                        if error != nil { stream.yield(false) }
                    })
                    connection.receive(minimumIncompleteLength: 1, maximumLength: 1024) { data, _, _, _ in
                        stream.yield(data?.isEmpty == false)
                    }
                case .failed, .cancelled:
                    stream.yield(false)
                default:
                    // Waiting too: right after the question about the local network it goes on by itself.
                    break
                }
            }
        }
        let timer = Task {
            try await Task.sleep(for: limit)
            connection.cancel()
        }
        connection.start(queue: .global(qos: .userInitiated))
        defer {
            timer.cancel()
            connection.cancel()
        }
        for await answer in answers { return answer }
        return false
    }
}
