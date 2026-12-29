import Foundation
import Testing
@testable import Spectra

/// The one line a network's card starts with. The same cases as NetworkVerdictTest.kt.
struct NetworkVerdictTests {
    private func verdict(_ auth: UInt8, own: Bool = false, wps: Bool = false, group: Cipher = .ccmp) -> NetworkVerdict {
        NetworkVerdict(AccessPointReading(
            bssid: BSSID(bytes: [0xAA, 0xBB, 0xCC, 0, 0, 1]), rssi: -50, channel: 6, secondaryChannel: .none,
            auth: AuthMode(rawValue: auth), pairwiseCipher: .ccmp, groupCipher: group,
            capabilities: wps ? .wps : [], countryCode: nil, ssidBytes: Data("Example Home".utf8)
        ), isOwn: own)
    }

    @Test func withoutAPassword() {
        #expect(verdict(0, own: true).kind == .open)
        #expect(verdict(0, own: true).weight == DangerScale.wifi(.open, isOwn: true))
        #expect(verdict(0).weight == DangerScale.wifi(.open, isOwn: false))
        #expect(verdict(0, own: true).advice != verdict(0).advice)
        // The missing password matters more than a setting.
        #expect(verdict(0, wps: true).kind == .open)
    }

    @Test func oldProtectionIsNamed() {
        for auth: UInt8 in [1, 2] {
            #expect(verdict(auth).kind == .weak)
            #expect(verdict(auth, own: true).weight == DangerScale.wifi(AuthMode(rawValue: auth), isOwn: true))
            #expect(verdict(auth).title.contains(AuthMode(rawValue: auth).name))
        }
        #expect(verdict(2, own: true).advice != verdict(2).advice)
    }

    @Test func aSettingWeakensAGoodPassword() {
        #expect(verdict(3, wps: true).kind == .settings)
        #expect(verdict(3, group: .tkip).kind == .settings)
        #expect(verdict(6, wps: true).sign == .soon)
        #expect(verdict(9, wps: true).kind == .settings)
        #expect(verdict(3, own: true, wps: true).advice != verdict(3, wps: true).advice)
    }

    @Test func nothingWrongIsATickAndAsksForNothing() {
        for auth: UInt8 in [3, 4, 5, 6, 7, 8, 10, 11, 12, 13, 14, 15] {
            #expect(verdict(auth).kind == .fine)
            #expect(verdict(auth).sign == .fine)
            #expect(verdict(auth).weight == nil)
            #expect(verdict(auth).advice == nil)
        }
        #expect(verdict(9).kind == .encryptedOpen)
        #expect(verdict(9).sign == .fine)
    }

    /// Neither good nor bad: a tick would promise what nobody looked at.
    @Test func whatIsNotKnownIsNotJudged() {
        #expect(verdict(16, wps: true).kind == .unknown)
        #expect(verdict(200).sign == .unknown)
        #expect(verdict(200).weight == nil)
    }
}
