import CoreGraphics
import Testing
@testable import Spectra

struct AirSpectrumTests {
    private typealias Network = AirSpectrumLayout.Network

    private func network(_ last: UInt8, _ rssi: Int, _ channel: Int, wide: Bool = false, current: Bool = false) -> Network {
        let half = wide ? 4.0 : 2.0, centre = Double(channel) + (wide ? 2 : 0)
        return Network(id: BSSID(bytes: [0x50, 0xC7, 0xBF, 0, 0, last]), name: "n\(last)", rssi: rssi, channel: channel,
                       span: (centre - half)...(centre + half), isCurrent: current)
    }

    private func layout(_ networks: [Network], _ band: Band = .twoPointFourGHz) -> AirSpectrumLayout {
        AirSpectrumLayout(networks: networks, band: band, width: 360, height: 140)
    }

    @Test func emptyAirKeepsTheChannels() {
        let air = layout([])
        #expect(air.humps.isEmpty)
        #expect(air.leader == nil)
        #expect(air.ticks.map(\.channel) == Array(1...13))
    }

    @Test func louderIsTallerAndDrawnLater() {
        let air = layout([network(1, -42, 6), network(2, -80, 1), network(3, -61, 11)])
        #expect(air.humps.map(\.network.rssi) == [-80, -61, -42])
        #expect(air.humps.map(\.height) == air.humps.map(\.height).sorted())
        #expect(air.humps.allSatisfy { $0.height > 0 && $0.height <= 140 })
    }

    @Test func aVeryLoudNetworkStillFits() {
        let air = layout([network(1, -12, 6), network(2, -120, 6)])
        #expect(air.humps.allSatisfy { $0.height > 0 && $0.height <= 140 })
    }

    @Test func theNetworkInUseLeadsOverALouderOne() {
        #expect(layout([network(1, -42, 6), network(2, -60, 1, current: true)]).leader?.bytes.last == 2)
        #expect(layout([network(1, -42, 6), network(2, -60, 1)]).leader?.bytes.last == 1)
    }

    @Test func aWideNetworkStandsBetweenItsChannels() {
        let air = layout([network(1, -50, 1, wide: true)])
        #expect(abs(air.humps[0].x - air.ticks[2].x) < 0.01)
        #expect(air.humps[0].half > layout([network(1, -50, 1)]).humps[0].half)
    }

    @Test func aTapFindsTheHumpUnderTheFinger() {
        let air = layout([network(1, -50, 6), network(2, -80, 6), network(3, -60, 1)])
        let loud = air.humps[2], quiet = air.humps[0]
        #expect(air.network(at: loud.x, height: loud.height - 5) == loud.id)
        #expect(air.network(at: quiet.x, height: quiet.height - 5) == quiet.id)
        #expect(air.network(at: loud.x, height: loud.height + 30) == nil)
        #expect(air.network(at: air.ticks[11].x, height: 40) == nil)
    }

    @Test func longNamesAreCutAtAWord() {
        #expect(AirSpectrumLayout.shortName("Home-Guest") == "Home-Guest")
        #expect(AirSpectrumLayout.shortName("Keenetic-4120") == "Keenetic")
        #expect(AirSpectrumLayout.shortName("TP-Link_2.4GHz_7F21") == "TP-Link")
        #expect(AirSpectrumLayout.shortName("My-verylongnetworkname") == "My-verylong…")
    }

    @Test func fiveGHzSkipsThePartsNobodyUses() {
        let near = layout([network(1, -55, 36), network(2, -66, 44)], .fiveGHz)
        let both = layout([network(1, -55, 36), network(2, -66, 149)], .fiveGHz)
        #expect(near.ticks.allSatisfy { $0.channel <= 64 })
        #expect(both.ticks.contains { $0.channel == 149 } && !both.ticks.contains { $0.channel == 100 })
        #expect(both.humps.allSatisfy { (0...360).contains($0.x) })
        // Side by side, not 113 channels apart.
        #expect(both.humps[0].x > both.humps[1].x)
    }

    /// The list column of an open iPhone Duo held upright.
    @Test(arguments: [1, 4, 6, 9, 12]) func twoGHzNumbersNeverTouchInANarrowColumn(own: Int) {
        let air = AirSpectrumLayout(networks: [network(1, -50, own, current: true)], band: .twoPointFourGHz, width: 294, height: 140)
        for (a, b) in zip(air.ticks, air.ticks.dropFirst()) { #expect(b.x - a.x >= AirSpectrumLayout.closeTickSpacing) }
        #expect(air.ticks.contains { $0.channel == own })
        #expect(air.ticks.count >= 5)
    }

    @Test func aNarrowColumnKeepsTheChannelsThatDoNotOverlap() {
        let air = AirSpectrumLayout(networks: [], band: .twoPointFourGHz, width: 294, height: 140)
        #expect(Set(air.ticks.map(\.channel)).isSuperset(of: [1, 6, 11]))
    }

    @Test func fiveGHzNumbersNeverTouch() {
        let channels = [36, 40, 44, 48, 52, 100, 104, 149, 153, 157, 161, 165, 177]
        let air = layout(channels.enumerated().map { network(UInt8($0.offset), -50 - $0.offset, $0.element) }, .fiveGHz)
        for (a, b) in zip(air.ticks, air.ticks.dropFirst()) { #expect(b.x - a.x >= AirSpectrumLayout.tickSpacing) }
        #expect(air.humps.allSatisfy { (0...360).contains($0.x) })
    }
}
