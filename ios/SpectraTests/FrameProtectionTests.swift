import Foundation
import Testing
@testable import Spectra

/// Protected management frames (802.11w): what the security type says, what the Wi‑Fi card makes of it and how a
/// deauthentication finding changes. The same cases as FrameProtectionTest.kt.
struct FrameProtectionTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func theSecurityTypeSaysHowFarFramesAreProtected() {
        func of(_ raw: UInt8) -> FrameProtection { FrameProtection(auth: AuthMode(rawValue: raw)) }
        // WPA3 in all its forms, OWE and DPP cannot be used without it.
        for raw: UInt8 in [6, 9, 10, 11, 13, 14] { #expect(of(raw) == .required) }
        // The mixes offer it and let old devices in without it.
        for raw: UInt8 in [7, 12, 15] { #expect(of(raw) == .optional) }
        // Open, WEP and WPA have no such thing.
        for raw: UInt8 in [0, 1, 2] { #expect(of(raw) == FrameProtection.none) }
        // WPA2 may run with it or without, and the scan does not say.
        for raw: UInt8 in [3, 4, 5, 8, 99] { #expect(of(raw) == .unknown) }
    }

    private func network(_ security: String, _ protection: FrameProtection, current: Bool = false) -> AssistantSnapshot.Wifi {
        AssistantSnapshot.Wifi(name: "Home", bssid: "52:FF:20:11:22:31", rssi: -48, channel: 36, band: "5", security: security,
                               isCurrent: current, frameProtection: protection)
    }

    private func card(_ ap: AssistantSnapshot.Wifi, deauth: Bool = false) -> CardFacts {
        var s = AssistantSnapshot()
        s.wifi = [ap]
        s.sensorConnected = true
        if deauth {
            s.findings = [.init(severity: "critical", title: "Devices are being forced off Wi‑Fi", detail: "8 frames", bssids: [ap.bssid.lowercased()], kind: "deauthAttack")]
        }
        return AssistantCards.wifi(s, bssid: ap.bssid, now: now)
    }

    private let protected = String(localized: "Management frames are protected (802.11w): forged “disconnect” frames do not work on this network.")
    private let optional = String(localized: "Protected management frames (802.11w) are optional here: a device that joined the old way (WPA2) can still be knocked off by forged frames.")
    private let cannot = String(localized: "This kind of security cannot protect management frames (802.11w), so forged “disconnect” frames work on the network.")
    private let nothingShows = String(localized: "Nothing shows that this network protects its management frames (802.11w); without that, forged “disconnect” frames work. WPA3, or PMF turned on in the router, stops them.")
    private let cannotTell = String(localized: "The app cannot tell whether your network protects management frames (802.11w). Without it anyone nearby can knock devices off; the router's Wi‑Fi settings have the switch (PMF or WPA3).")

    @Test func theWifiCardSaysWhatIsKnown() {
        let wpa3 = card(network("WPA3", .required))
        #expect(wpa3.findings.contains(CardFinding(risk: .ok, text: protected)))
        #expect(wpa3.data.contains("Protected management frames (802.11w, PMF) on this network: required"))
        #expect(wpa3.data.contains("PMF required"))
        #expect(card(network("WPA2/WPA3", .optional)).findings.contains(CardFinding(risk: .info, text: optional)))
    }

    @Test func anUnknownNetworkIsLeftAloneUnlessItIsYoursOrUnderAttack() {
        let texts = [protected, optional, cannot, nothingShows, cannotTell]
        // Somebody's WPA2 network, nothing going on: not a word.
        #expect(!card(network("WPA2", .unknown)).findings.contains { texts.contains($0.text) })
        // The same for an open one: its trouble is said by the encryption finding.
        #expect(!card(network("Open", .none)).findings.contains { texts.contains($0.text) })
        // Your own: worth knowing that it is not known, and where the switch is.
        #expect(card(network("WPA2", .unknown, current: true)).findings.contains(CardFinding(risk: .info, text: cannotTell)))
        #expect(card(network("WPA2", .unknown, current: true)).data.contains("on this network: not known"))
    }

    @Test func underDeauthenticationTheCardSaysWhetherItWorks() {
        #expect(card(network("WPA2", .unknown), deauth: true).findings.contains(CardFinding(risk: .warning, text: nothingShows)))
        #expect(card(network("WPA", .none), deauth: true).findings.contains(CardFinding(risk: .warning, text: cannot)))
        #expect(card(network("WPA2/WPA3", .optional), deauth: true).findings.contains(CardFinding(risk: .warning, text: optional)))
        #expect(card(network("WPA3", .required), deauth: true).findings.contains(CardFinding(risk: .ok, text: protected)))
    }

    @Test func deauthAgainstAProtectedNetworkIsAWarningThatSaysSo() {
        func tracked(_ auth: AuthMode) -> TrackedNetwork {
            let reading = AccessPointReading(bssid: BSSID(bytes: [1, 2, 3, 4, 5, 6]), rssi: -50, channel: 6, secondaryChannel: .none,
                                             auth: auth, pairwiseCipher: .ccmp, groupCipher: .ccmp, capabilities: [.n],
                                             countryCode: nil, ssidBytes: Data("Home".utf8))
            return TrackedNetwork(latest: reading, firstSeen: .distantPast, lastSeen: .distantPast, samples: [])
        }
        let event = DeauthEvent(source: BSSID(bytes: [1, 2, 3, 4, 5, 6]), target: BSSID(bytes: [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF]),
                                bssid: BSSID(bytes: [1, 2, 3, 4, 5, 6]), reason: 7, rssi: -40, channel: 6, count: 8)
        let note = String(localized: "The network is protected from such commands (802.11w), so its devices ignore them.")
        let plain = Threats.assess(networks: [tracked(.wpa2PSK)], deauths: [event])
        #expect(plain.first?.severity == .critical)
        #expect(plain.first?.detail.contains(note) == false)
        let shielded = Threats.assess(networks: [tracked(.wpa3PSK)], deauths: [event])
        #expect(shielded.first?.kind == .deauthAttack)
        #expect(shielded.first?.severity == .warning)
        #expect(shielded.first?.detail.hasSuffix(note) == true)
    }
}
