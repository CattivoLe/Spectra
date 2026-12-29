import CoreGraphics
import Foundation

/// Where each network's hump stands in the picture of the air, and which one a finger is on.
nonisolated struct AirSpectrumLayout: Equatable {
    struct Network: Equatable, Identifiable {
        var id: BSSID
        var name: String
        var rssi: Int
        var channel: Int
        /// The channels its signal covers.
        var span: ClosedRange<Double>
        /// The phone is on this access point.
        var isCurrent = false
    }

    struct Hump: Equatable, Identifiable {
        var network: Network
        var x: CGFloat
        /// Half the width the signal covers.
        var half: CGFloat
        var height: CGFloat
        var id: BSSID { network.id }

        /// The outline reaches past the covered channels, where it is all but on the floor.
        static let reach: CGFloat = 1.6

        /// Height of the outline over `position`, for a hump `height` tall: flat on top, steep at the sides.
        static func outline(_ distance: CGFloat, half: CGFloat, height: CGFloat) -> CGFloat {
            height * exp(-pow(abs(distance) / (half * 0.875), 3.4))
        }
    }

    struct Tick: Equatable {
        var channel: Int
        var x: CGFloat
    }

    /// A stretch of channels drawn without a gap.
    private struct Stretch: Equatable {
        var channels: ClosedRange<Double>
        var start: CGFloat
    }

    /// Below this nothing is heard.
    static let floor = -96
    static let tickSpacing: CGFloat = 26
    /// The channels of 2.4 GHz stand closer: two digits and a gap.
    static let closeTickSpacing: CGFloat = 18

    /// Quiet ones first, so that the loudest is drawn on top.
    private(set) var humps: [Hump] = []
    private(set) var ticks: [Tick] = []
    /// The network this phone is on, or the loudest.
    private(set) var leader: BSSID?

    private var stretches: [Stretch] = []
    private var unit: CGFloat = 1

    init(networks: [Network], band: Band, width: CGFloat, height: CGFloat) {
        let ranges = Self.ranges(for: networks, band: band)
        let units = ranges.reduce(0) { $0 + $1.upperBound - $1.lowerBound }
        guard units > 0, width > 0 else { return }
        unit = width / units
        var start: CGFloat = 0
        for range in ranges {
            stretches.append(Stretch(channels: range, start: start))
            start += (range.upperBound - range.lowerBound) * unit
        }

        // The scale moves only for a network louder than usual, so the picture keeps still between scans.
        let top = max(-50, networks.map(\.rssi).max() ?? -50)
        let sorted = networks.sorted { ($0.rssi, $1.id.description) < ($1.rssi, $0.id.description) }
        humps = sorted.map { network in
            let centre = (network.span.lowerBound + network.span.upperBound) / 2
            let share = CGFloat(network.rssi - Self.floor) / CGFloat(top - Self.floor)
            return Hump(
                network: network,
                x: x(of: centre, channel: network.channel),
                half: (network.span.upperBound - network.span.lowerBound) / 2 * unit,
                height: max(share, 0.04) * height
            )
        }
        leader = (sorted.last(where: \.isCurrent) ?? sorted.last)?.id
        ticks = band == .fiveGHz ? fiveGHzTicks(networks) : twoGHzTicks(own: humps.first { $0.id == leader }?.network.channel)
    }

    /// A long name cut at a word, so that the picture has room for it: "Keenetic-4120" is "Keenetic".
    static func shortName(_ name: String, limit: Int = 12) -> String {
        guard name.count > limit else { return name }
        let head = name.prefix(limit + 1)
        if let cut = head.lastIndex(where: { " -_".contains($0) }), head.distance(from: head.startIndex, to: cut) >= 4 {
            return String(head[..<cut])
        }
        return name.prefix(limit - 1) + "…"
    }

    /// The network whose outline is the first one above the finger; nil over empty air.
    func network(at x: CGFloat, height: CGFloat) -> BSSID? {
        humps.compactMap { hump -> (id: BSSID, gap: CGFloat)? in
            // A few points to spare: a quiet network is only that tall.
            let gap = Hump.outline(x - hump.x, half: hump.half, height: hump.height) + 6 - height
            return gap >= 0 && abs(x - hump.x) < hump.half * Hump.reach ? (hump.id, gap) : nil
        }.min { $0.gap < $1.gap }?.id
    }

    /// 2.4 GHz is shown whole. 5 GHz runs from 36 to 165 with holes in it, so only the parts in use are drawn.
    private static func ranges(for networks: [Network], band: Band) -> [ClosedRange<Double>] {
        guard band == .fiveGHz else { return [-2.2 ... 16.2] }
        let parts: [ClosedRange<Double>] = [30...70, 94...150, 143...max(171, (networks.map(\.span.upperBound).max() ?? 0) + 4)]
        let used = Set(networks.map { part(of: $0.channel) })
        return used.isEmpty ? [parts[0]] : used.sorted().map { parts[$0] }
    }

    private static func part(of channel: Int) -> Int { channel <= 68 ? 0 : channel <= 144 ? 1 : 2 }

    private func x(of position: Double, channel: Int) -> CGFloat {
        let own = stretches.first { $0.channels.contains(Double(channel)) } ?? stretches[0]
        return own.start + (position - own.channels.lowerBound) * unit
    }

    /// All thirteen; in a narrow column the phone's own channel, the three that do not overlap, and what fits between.
    private func twoGHzTicks(own: Int?) -> [Tick] {
        fitting([own].compactMap { $0 }.filter { (1...13).contains($0) } + [1, 6, 11] + Array(1...13), spacing: Self.closeTickSpacing)
    }

    /// The channels in use, loudest first, then the band's landmarks where there is room.
    private func fiveGHzTicks(_ networks: [Network]) -> [Tick] {
        let landmarks = [36, 48, 64, 100, 116, 132, 144, 149, 157, 165]
            .filter { mark in stretches.contains { $0.channels.lowerBound + 4 < Double(mark) && Double(mark) < $0.channels.upperBound - 4 } }
        return fitting(networks.sorted(by: { $0.rssi > $1.rssi }).map(\.channel) + landmarks, spacing: Self.tickSpacing)
    }

    /// The first of these channels, each far enough from the ones before it.
    private func fitting(_ channels: [Int], spacing: CGFloat) -> [Tick] {
        var placed: [Tick] = []
        for channel in channels {
            let tick = Tick(channel: channel, x: x(of: Double(channel), channel: channel))
            if !placed.contains(where: { abs($0.x - tick.x) < spacing }) { placed.append(tick) }
        }
        return placed.sorted { $0.x < $1.x }
    }
}
