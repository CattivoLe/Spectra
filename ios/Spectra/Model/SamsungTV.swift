import Foundation
import Network
import Security

/// Turning on a Samsung TV (2017 and later) that is on standby. Mirrors SamsungTv.kt.
///
/// On standby such a TV stays on the network and ignores the Wake-on-LAN packet: that one is for a TV whose network
/// card alone is awake. What it does take is the power key of a remote control, over a WebSocket. The TV asks its owner
/// once, on its screen, and then knows the app by a token.
nonisolated enum SamsungTV {
    /// The name in the TV's question and in its list of devices.
    static let appName = "Spectra"

    static let infoPort: UInt16 = 8001
    static let remotePort: UInt16 = 8002

    enum Power: Equatable, Sendable {
        case on, standby
        /// Older ones do not say. The power key would turn off one that is on, so it is not sent.
        case untold
    }

    struct Info: Equatable, Sendable {
        /// Stays the same whatever address the TV gets.
        var id: String
        var power: Power
    }

    /// The TV's answer to a connection.
    enum Reply: Equatable, Sendable {
        /// The token comes only when the TV gives out a new one.
        case connected(token: String?)
        case refused
        case other
    }

    static let infoRequest = "GET /api/v2/ HTTP/1.0\r\nHost: tv\r\nConnection: close\r\n\r\n"

    /// The TV's description of itself, from an HTTP answer. Nil for anything that is not a Samsung TV.
    static func info(from answer: Data) -> Info? {
        guard let start = answer.firstIndex(of: UInt8(ascii: "{")),
              let object = try? JSONSerialization.jsonObject(with: answer[start...]) as? [String: Any],
              let device = object["device"] as? [String: Any],
              let type = (device["type"] ?? object["type"]) as? String, type.contains("Samsung"),
              let id = (device["id"] ?? device["duid"] ?? object["id"]) as? String, !id.isEmpty
        else { return nil }
        let power: Power = switch device["PowerState"] as? String {
        case "on": .on
        case .some: .standby
        case nil: .untold
        }
        return Info(id: id, power: power)
    }

    static func remoteURL(ip: String, token: String?) -> URL? {
        var parts = URLComponents()
        parts.scheme = "wss"
        parts.host = ip
        parts.port = Int(remotePort)
        parts.path = "/api/v2/channels/samsung.remote.control"
        // The name goes with its "==" as it is, the way other remote control apps send it.
        parts.percentEncodedQueryItems = [URLQueryItem(name: "name", value: Data(appName.utf8).base64EncodedString())]
            + (token.map { [URLQueryItem(name: "token", value: $0.addingPercentEncoding(withAllowedCharacters: .alphanumerics))] } ?? [])
        return parts.url
    }

    static func reply(from message: Data) -> Reply {
        guard let object = try? JSONSerialization.jsonObject(with: message) as? [String: Any] else { return .other }
        switch object["event"] as? String {
        case "ms.channel.connect":
            let token = (object["data"] as? [String: Any])?["token"]
            return .connected(token: (token as? String) ?? (token as? NSNumber)?.stringValue)
        // Nobody answered the question on the screen, or the answer was no.
        case "ms.channel.unauthorized", "ms.channel.timeOut": return .refused
        default: return .other
        }
    }

    static let powerKey = Data(#"{"method":"ms.remote.control","params":{"Cmd":"Click","DataOfCmd":"KEY_POWER","Option":"false","TypeOfRemote":"SendRemoteKey"}}"#.utf8)

    // MARK: Talking to the TV

    /// What the TV says about itself; nil when it does not answer.
    static func ask(_ ip: String) async -> Info? {
        let connection = NWConnection(host: NWEndpoint.Host(ip), port: NWEndpoint.Port(rawValue: infoPort)!, using: local(.tcp))
        let answer: Data? = await within(.seconds(3), connection) {
            try await ready(connection)
            try await send(connection, Data(infoRequest.utf8), .defaultMessage)
            var all = Data()
            while all.count < 64 * 1024 {
                let (part, ended) = try await receive(connection)
                all.append(part)
                if ended { break }
            }
            return all
        }
        return answer.flatMap(info(from:))
    }

    /// Connects as a remote control and, with `pressingPower`, presses the power key. Nil when the TV did not take the
    /// connection. Without a token the TV asks its owner first, which takes a while.
    static func connect(_ ip: String, token: String?, pressingPower: Bool, wait: Duration) async -> Reply? {
        guard let url = remoteURL(ip: ip, token: token) else { return nil }
        let tls = NWProtocolTLS.Options()
        // Every Samsung TV shows the same certificate of Samsung's own, made for no address: there is nothing to check.
        sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, _, complete in complete(true) }, .global(qos: .userInitiated))
        let parameters = local(NWParameters(tls: tls))
        let websocket = NWProtocolWebSocket.Options()
        websocket.autoReplyPing = true
        parameters.defaultProtocolStack.applicationProtocols.insert(websocket, at: 0)
        let connection = NWConnection(to: .url(url), using: parameters)
        return await within(wait, connection) {
            try await ready(connection)
            while true {
                let (message, _) = try await receiveMessage(connection)
                let answer = reply(from: message)
                if answer == .other { continue }
                if case .connected = answer, pressingPower {
                    // Right after its greeting the TV may still miss a key.
                    try await Task.sleep(for: .milliseconds(250))
                    let text = NWConnection.ContentContext(identifier: "key", metadata: [NWProtocolWebSocket.Metadata(opcode: .text)])
                    try await send(connection, powerKey, text)
                    // Closing at once would drop the key.
                    try await Task.sleep(for: .milliseconds(500))
                }
                return answer
            }
        }
    }

    // MARK: Plumbing

    private static func local(_ parameters: NWParameters) -> NWParameters {
        parameters.prohibitedInterfaceTypes = [.cellular]
        return parameters
    }

    /// Runs `body` and closes the connection after it, or after `limit`: that ends whatever `body` waits for.
    private static func within<T: Sendable>(_ limit: Duration, _ connection: NWConnection, _ body: @Sendable () async throws -> T) async -> T? {
        let timer = Task {
            try await Task.sleep(for: limit)
            connection.cancel()
        }
        defer {
            timer.cancel()
            connection.cancel()
        }
        return await withTaskCancellationHandler {
            try? await body()
        } onCancel: {
            connection.cancel()
        }
    }

    private static func ready(_ connection: NWConnection) async throws {
        let states = AsyncStream<NWConnection.State> { stream in
            connection.stateUpdateHandler = { stream.yield($0) }
        }
        connection.start(queue: .global(qos: .userInitiated))
        for await state in states {
            switch state {
            case .ready: return
            case .failed(let error), .waiting(let error): throw error
            case .cancelled: throw CancellationError()
            default: continue
            }
        }
        throw CancellationError()
    }

    private static func send(_ connection: NWConnection, _ data: Data, _ context: NWConnection.ContentContext) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: data, contentContext: context, isComplete: true, completion: .contentProcessed { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            })
        }
    }

    private static func receive(_ connection: NWConnection) async throws -> (Data, ended: Bool) {
        try await withCheckedThrowingContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { data, _, ended, error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume(returning: (data ?? Data(), ended)) }
            }
        }
    }

    private static func receiveMessage(_ connection: NWConnection) async throws -> (Data, closed: Bool) {
        try await withCheckedThrowingContinuation { continuation in
            connection.receiveMessage { data, context, _, error in
                let metadata = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata
                if let error {
                    continuation.resume(throwing: error)
                } else if data == nil || metadata?.opcode == .close {
                    continuation.resume(throwing: CancellationError())
                } else {
                    continuation.resume(returning: (data ?? Data(), false))
                }
            }
        }
    }
}

/// The tokens Samsung TVs gave the app, by the TV's id. One is enough to use the TV as its remote control would, so they
/// are in the Keychain, on this phone only.
nonisolated protocol TVTokens: Sendable {
    func token(for id: String) -> String?
    func keep(_ token: String, for id: String)
    func forget(_ id: String)
}

nonisolated struct KeychainTVTokens: TVTokens {
    var service = "Spectra.tv-tokens"

    private func query(_ id: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: id,
            kSecAttrSynchronizable as String: false,
        ]
    }

    func token(for id: String) -> String? {
        var find = query(id)
        find[kSecReturnData as String] = true
        find[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(find as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func keep(_ token: String, for id: String) {
        forget(id)
        var add = query(id)
        add[kSecValueData as String] = Data(token.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }

    func forget(_ id: String) { SecItemDelete(query(id) as CFDictionary) }
}

/// Decides what a Samsung TV needs and does it. The TV itself is behind closures, so that tests can stand in for it.
nonisolated struct SamsungTVWaker: Sendable {
    var tokens: TVTokens = KeychainTVTokens()
    var ask: @Sendable (String) async -> SamsungTV.Info? = { await SamsungTV.ask($0) }
    var connect: @Sendable (_ ip: String, _ token: String?, _ pressingPower: Bool, _ wait: Duration) async -> SamsungTV.Reply? = {
        await SamsungTV.connect($0, token: $1, pressingPower: $2, wait: $3)
    }
    var pause: @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) }

    /// The TV gives its owner about half a minute to answer.
    private static let ownerWait: Duration = .seconds(35)

    /// Nil when this is not such a TV, or it does not answer: then the Wake-on-LAN packet is what is left.
    /// `asking` is called when the TV is about to put its question on the screen.
    func wake(_ ip: String, asking: @Sendable () async -> Void) async -> WakeOnLAN.Outcome? {
        guard let info = await ask(ip), info.power != .untold else { return nil }
        let token = tokens.token(for: info.id)
        if info.power == .on {
            // The power key would turn it off. A TV that is on can be asked for permission, though.
            guard token == nil else { return .tvIsOn }
            await asking()
            guard case .connected(let new) = await connect(ip, nil, false, Self.ownerWait) else { return .tvRefused }
            guard let new else { return .tvRefused }
            tokens.keep(new, for: info.id)
            return .tvAllowed
        }
        guard let token else { return .tvNeedsPermission }
        switch await connect(ip, token, true, .seconds(8)) {
        case .connected(let new):
            if let new { tokens.keep(new, for: info.id) }
        case .refused:
            // Its owner took the permission back.
            tokens.forget(info.id)
            return .tvNeedsPermission
        case .other, nil: return nil
        }
        for _ in 0..<8 {
            await pause(.seconds(1))
            if await ask(ip)?.power == .on { return .tvTurnedOn }
        }
        return .tvStaysOff
    }
}

extension LANDevice {
    /// Worth asking whether it is a Samsung TV: only the TV's own answer says so for certain.
    var mayBeSamsungTV: Bool {
        openPorts.contains { $0.number == Int(SamsungTV.infoPort) } && (art == .tv || art == .box || art == .unknown)
    }
}
