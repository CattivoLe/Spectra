import Foundation
import Testing
@testable import Spectra

/// Mirrors SamsungTvTest.kt. The answers have the shape a 2025 TV gives.
struct SamsungTVTests {
    private func answer(_ power: String?, type: String = "Samsung SmartTV") -> Data {
        let state = power.map { "\"PowerState\":\"\($0)\"," } ?? ""
        let body = "{\"device\":{\"OS\":\"Tizen\",\(state)\"id\":\"uuid:1\",\"type\":\"\(type)\"},\"id\":\"uuid:1\",\"type\":\"\(type)\"}"
        return Data("HTTP/1.0 200 OK\r\ncontent-type: application/json\r\n\r\n\(body)".utf8)
    }

    @Test func readsWhatTheTVSaysOfItself() {
        #expect(SamsungTV.info(from: answer("on")) == .init(id: "uuid:1", power: .on))
        #expect(SamsungTV.info(from: answer("standby")) == .init(id: "uuid:1", power: .standby))
        #expect(SamsungTV.info(from: answer(nil)) == .init(id: "uuid:1", power: .untold))
        #expect(SamsungTV.info(from: answer("on", type: "Printer")) == nil)
        #expect(SamsungTV.info(from: Data("HTTP/1.0 401 Unauthorized\r\n\r\n".utf8)) == nil)
    }

    @Test func connectsAsARemoteControl() {
        #expect(SamsungTV.remoteURL(ip: "192.168.1.70", token: nil)?.absoluteString
            == "wss://192.168.1.70:8002/api/v2/channels/samsung.remote.control?name=U3BlY3RyYQ==")
        #expect(SamsungTV.remoteURL(ip: "192.168.1.70", token: "12345678")?.query()?.hasSuffix("&token=12345678") == true)
    }

    @Test func readsTheAnswerToAConnection() {
        func reply(_ text: String) -> SamsungTV.Reply { SamsungTV.reply(from: Data(text.utf8)) }
        #expect(reply(#"{"event":"ms.channel.connect","data":{"token":"123","clients":[]}}"#) == .connected(token: "123"))
        #expect(reply(#"{"event":"ms.channel.connect","data":{"token":123}}"#) == .connected(token: "123"))
        #expect(reply(#"{"event":"ms.channel.connect","data":{}}"#) == .connected(token: nil))
        #expect(reply(#"{"event":"ms.channel.unauthorized"}"#) == .refused)
        #expect(reply(#"{"event":"ms.channel.timeOut"}"#) == .refused)
        #expect(reply(#"{"event":"ms.channel.clientConnect"}"#) == .other)
        #expect(reply("nonsense") == .other)
    }

    /// Stands in for the TV and the Keychain.
    private final class Stage: TVTokens, @unchecked Sendable {
        var power: SamsungTV.Power?
        var reply: SamsungTV.Reply?
        var tokens: [String: String] = [:]
        var obeys = true
        var presses = 0
        var questions = 0

        init(_ power: SamsungTV.Power?, reply: SamsungTV.Reply? = nil, token: String? = nil) {
            self.power = power
            self.reply = reply
            tokens["uuid:1"] = token
        }

        func token(for id: String) -> String? { tokens[id] }
        func keep(_ token: String, for id: String) { tokens[id] = token }
        func forget(_ id: String) { tokens[id] = nil }

        func wake() async -> WakeOnLAN.Outcome? {
            await SamsungTVWaker(
                tokens: self,
                ask: { _ in self.power.map { .init(id: "uuid:1", power: $0) } },
                connect: { _, _, pressing, _ in
                    if pressing, case .connected = self.reply {
                        self.presses += 1
                        if self.obeys { self.power = .on }
                    }
                    return self.reply
                },
                pause: { _ in }
            ).wake("192.168.1.70") { self.questions += 1 }
        }
    }

    @Test func thePowerKeyTurnsOnATVOnStandby() async {
        let tv = Stage(.standby, reply: .connected(token: nil), token: "123")
        #expect(await tv.wake() == .tvTurnedOn)
        #expect(tv.presses == 1 && tv.questions == 0 && tv.tokens["uuid:1"] == "123")
        let stubborn = Stage(.standby, reply: .connected(token: "456"), token: "123")
        stubborn.obeys = false
        #expect(await stubborn.wake() == .tvStaysOff)
        #expect(stubborn.tokens["uuid:1"] == "456")
    }

    /// The same key would turn it off.
    @Test func aTVThatIsOnNeverGetsTheKey() async {
        let known = Stage(.on, reply: .connected(token: nil), token: "123")
        #expect(await known.wake() == .tvIsOn)
        let new = Stage(.on, reply: .connected(token: "123"))
        #expect(await new.wake() == .tvAllowed)
        #expect(new.tokens["uuid:1"] == "123" && new.questions == 1)
        let refusing = Stage(.on, reply: .refused)
        #expect(await refusing.wake() == .tvRefused)
        let silent = Stage(.untold, reply: .connected(token: nil), token: "123")
        #expect(await silent.wake() == nil)
        #expect(known.presses + new.presses + refusing.presses + silent.presses == 0)
    }

    @Test func permissionIsNeededFirst() async {
        #expect(await Stage(.standby, reply: .connected(token: "1")).wake() == .tvNeedsPermission)
        let revoked = Stage(.standby, reply: .refused, token: "123")
        #expect(await revoked.wake() == .tvNeedsPermission)
        #expect(revoked.tokens.isEmpty)
    }

    /// Then the Wake-on-LAN packet is what is left.
    @Test func aTVThatDoesNotAnswerIsLeftToThePacket() async {
        #expect(await Stage(nil, token: "123").wake() == nil)
        #expect(await Stage(.standby, reply: nil, token: "123").wake() == nil)
    }
}
