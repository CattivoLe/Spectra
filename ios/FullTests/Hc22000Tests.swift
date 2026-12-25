import Foundation
import Testing
@testable import Spectra

/// The handshake export for hashcat, over the capture frames `PcapTests` builds.
extension PcapTests {
    @Test func exportsHc22000HandshakeAndPmkid() throws {
        let ap: [UInt8] = [0xA0, 0xB1, 0xC2, 0xD3, 0xE4, 0xF5]
        let sta: [UInt8] = [0x11, 0x22, 0x33, 0x44, 0x55, 0x66]
        let anonce = [UInt8](repeating: 0xAA, count: 32)
        let snonce = [UInt8](repeating: 0x55, count: 32)
        let mic = [UInt8](repeating: 0xCD, count: 16)
        let pmkid = [UInt8](repeating: 0x9A, count: 16)
        let pmkidKDE: [UInt8] = [0xDD, 0x14, 0x00, 0x0F, 0xAC, 0x04] + pmkid

        let beacon = beaconFrame(bssid: ap, ssid: Array("spectra".utf8))
        let m1 = eapolKeyFrame(ap: ap, sta: sta, fromAP: true, keyInfo: keyInfoM1, replay: 7, nonce: anonce, mic: [UInt8](repeating: 0, count: 16), keyData: pmkidKDE)
        let m2 = eapolKeyFrame(ap: ap, sta: sta, fromAP: false, keyInfo: keyInfoM2, replay: 7, nonce: snonce, mic: mic)

        let analysis = try PcapAnalyzer.analyze(pcapFile([beacon, m1, m2], network: 105))
        #expect(analysis.handshakeExport.count == 2)

        let pmkidLine = try #require(analysis.handshakeExport.first { $0.hasPrefix("WPA*01") })
        #expect(pmkidLine == "WPA*01*9a9a9a9a9a9a9a9a9a9a9a9a9a9a9a9a*a0b1c2d3e4f5*112233445566*73706563747261***")

        let eapol = try #require(analysis.handshakeExport.first { $0.hasPrefix("WPA*02") })
        let fields = eapol.components(separatedBy: "*")
        #expect(fields.count == 9)
        #expect(fields[2] == "cdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcd")                                   // MIC
        #expect(fields[3] == "a0b1c2d3e4f5")                                                       // AP
        #expect(fields[4] == "112233445566")                                                       // STA
        #expect(fields[5] == "73706563747261")                                                     // ESSID "spectra"
        #expect(fields[6] == "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa")   // ANonce (M1)
        #expect(fields[8] == "00")                                                                 // M1+M2, replay matched
        // The EAPOL blob carries the SNonce and has its own MIC field zeroed.
        #expect(fields[7].contains("5555555555555555555555555555555555555555555555555555555555555555"))
        #expect(!fields[7].contains("cdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcd"))
    }
}
