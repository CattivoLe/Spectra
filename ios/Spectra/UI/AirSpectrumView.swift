import SwiftUI

/// Colours of the air: a cool one per stretch of channels, so that neighbours on one channel look alike.
enum AirTint {
    static func color(channel: Int, dark: Bool) -> Color {
        let hex: UInt32 = switch channel {
        case ...2: 0x8E98C4
        case 3...4: 0x879FC8
        case 5...7: 0x7CC6EA
        case 8...9: 0x7DB0C4
        case 10...11: 0x7DB8B8
        case 12...14: 0x93AEA4
        case ...48: 0x8E98C4
        case ...68: 0x879FC8
        case ...144: 0x7CC6EA
        default: 0x7DB8B8
        }
        guard !dark else { return Color(hex: hex) }
        // The same colour, deep enough for a white page.
        let part = { (shift: UInt32) in Double((hex >> shift) & 0xFF) / 255 * 0.76 }
        return Color(red: part(16), green: part(8), blue: part(0))
    }
}

extension AirSpectrumLayout.Hump {
    /// The outline over a floor at `floor`, closed for the fill or left open for the line.
    func path(floor: CGFloat, height: CGFloat, closed: Bool) -> Path {
        var path = Path()
        let reach = half * Self.reach, steps = 48
        for step in 0...steps {
            let distance = reach * (CGFloat(step) / CGFloat(steps) * 2 - 1)
            let point = CGPoint(x: x + distance, y: floor - Self.outline(distance, half: half, height: height))
            if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        if closed { path.closeSubpath() }
        return path
    }
}

/// The air of one band: every network a hump over the channels it covers, as tall as it is loud. A tap opens it.
struct AirSpectrumView: View {
    var networks: [AirSpectrumLayout.Network]
    var band: Band
    var quietest: Int
    var open: (BSSID) -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Heights the humps move from after a scan; a network that has just appeared rises from the floor.
    @State private var from: [BSSID: CGFloat] = [:]
    @State private var movedAt: Date?

    private static let height: CGFloat = 216
    /// The line the humps stand on, and the room over the tallest for its name.
    private static let floor: CGFloat = 164
    private static let headroom: CGFloat = 26
    private static let duration = 0.7

    var body: some View {
        GeometryReader { proxy in
            let layout = AirSpectrumLayout(networks: networks, band: band, width: proxy.size.width, height: Self.floor - Self.headroom)
            TimelineView(.animation(paused: movedAt == nil)) { time in
                Canvas { context, _ in draw(layout, at: time.date, in: context) }
            }
            .contentShape(Rectangle())
            .gesture(SpatialTapGesture().onEnded { tap in
                if let id = layout.network(at: tap.location.x, height: Self.floor - tap.location.y) { open(id) }
            })
            .onChange(of: layout) { old, new in
                guard !reduceMotion else { return }
                let now = Date.now
                from = Dictionary(uniqueKeysWithValues: old.humps.map { ($0.id, height(of: $0, at: now)) })
                movedAt = now
            }
            .task(id: movedAt) {
                guard movedAt != nil else { return }
                try? await Task.sleep(for: .seconds(Self.duration + 0.1))
                if !Task.isCancelled { movedAt = nil }
            }
        }
        .frame(height: Self.height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Networks on the air, \(Units.gigahertz(band.gigahertz))"))
        .accessibilityValue(spoken)
    }

    private var spoken: Text {
        guard let loudest = networks.max(by: { $0.rssi < $1.rssi }) else { return Text(verbatim: "") }
        return Text("Loudest: \(loudest.name), channel \(loudest.channel). Quietest channel: \(quietest).")
    }

    private func height(of hump: AirSpectrumLayout.Hump, at now: Date) -> CGFloat {
        guard let movedAt else { return hump.height }
        let share = min(max(now.timeIntervalSince(movedAt) / Self.duration, 0), 1)
        let eased = 1 - pow(1 - share, 3)
        let start = from[hump.id] ?? 0
        return start + (hump.height - start) * eased
    }

    // MARK: Drawing

    private var dark: Bool { scheme == .dark }

    private func draw(_ layout: AirSpectrumLayout, at now: Date, in context: GraphicsContext) {
        let heights = Dictionary(uniqueKeysWithValues: layout.humps.map { ($0.id, height(of: $0, at: now)) })

        // The reflection first: the humps and the channel numbers go over it.
        context.drawLayer { layer in
            var mirror = layer
            mirror.translateBy(x: 0, y: Self.floor * 2)
            mirror.scaleBy(x: 1, y: -1)
            drawHumps(layout, heights: heights, in: mirror)
            layer.blendMode = .destinationIn
            let area = CGRect(x: -400, y: -400, width: 3000, height: 1200)
            layer.fill(Path(area), with: .linearGradient(
                Gradient(stops: [
                    .init(color: .clear, location: 0), .init(color: .white.opacity(0.26), location: 0.001), .init(color: .clear, location: 1),
                ]),
                startPoint: CGPoint(x: 0, y: Self.floor), endPoint: CGPoint(x: 0, y: Self.height)
            ))
        }
        drawHumps(layout, heights: heights, in: context)
        drawTicks(layout, in: context)
        drawNames(layout, heights: heights, in: context)
    }

    private func drawHumps(_ layout: AirSpectrumLayout, heights: [BSSID: CGFloat], in context: GraphicsContext) {
        // The leader last: its bright line must not be crossed out by a louder neighbour.
        let ordered = layout.humps.filter { $0.id != layout.leader } + layout.humps.filter { $0.id == layout.leader }
        for hump in ordered {
            let isLeader = hump.id == layout.leader
            let height = heights[hump.id] ?? hump.height
            let tint = AirTint.color(channel: hump.network.channel, dark: dark)
            var fill = context
            fill.blendMode = dark ? .screen : .multiply
            fill.fill(hump.path(floor: Self.floor, height: height, closed: true), with: .linearGradient(
                Gradient(colors: [tint.opacity(isLeader ? 0.6 : 0.26), tint.opacity(0.04)]),
                startPoint: CGPoint(x: 0, y: Self.floor - height), endPoint: CGPoint(x: 0, y: Self.floor)
            ))
            let line = hump.path(floor: Self.floor, height: height, closed: false)
            if isLeader {
                var halo = context
                halo.addFilter(.blur(radius: 5))
                halo.stroke(line, with: .color(tint.opacity(0.35)), lineWidth: 4)
            }
            let ink = isLeader ? Color(hex: dark ? 0xD6F3FF : 0x0E7FA8) : tint.opacity(0.75)
            context.stroke(line, with: .color(ink), style: StrokeStyle(lineWidth: isLeader ? 1.6 : 1, lineJoin: .round))
        }
    }

    private func drawTicks(_ layout: AirSpectrumLayout, in context: GraphicsContext) {
        let own = layout.humps.first { $0.id == layout.leader }?.network.channel
        for tick in layout.ticks {
            let text = Text(verbatim: "\(tick.channel)")
                .font(.system(size: 12, weight: tick.channel == own ? .bold : .medium).monospacedDigit())
                .foregroundStyle(tick.channel == quietest ? SpectraStyle.accentText : tick.channel == own ? Color.primary : SpectraStyle.secondaryText)
            context.draw(text, at: CGPoint(x: tick.x, y: Self.floor + 14))
        }
    }

    /// Names over the humps, the leader's first; one that would land on another is left out.
    private func drawNames(_ layout: AirSpectrumLayout, heights: [BSSID: CGFloat], in context: GraphicsContext) {
        var placed: [CGRect] = []
        let leaders = layout.humps.filter { $0.id == layout.leader }
        for hump in leaders + layout.humps.reversed().filter({ $0.id != layout.leader }) where placed.count < 6 {
            let isLeader = hump.id == layout.leader
            let text = context.resolve(label(hump.network, isLeader: isLeader))
            let size = text.measure(in: CGSize(width: 400, height: 40))
            let half = size.width / 2 + 4
            let x = min(max(hump.x, half), max(context.clipBoundingRect.width - half, half))
            let frame = CGRect(x: x - half, y: Self.floor - (heights[hump.id] ?? hump.height) - 6 - size.height, width: half * 2, height: size.height)
            // Not over another name, nor inside the leader's bright hump.
            let covered = !isLeader && leaders.contains { leader in
                let height = heights[leader.id] ?? leader.height
                return [frame.minX, frame.midX, frame.maxX].contains {
                    AirSpectrumLayout.Hump.outline($0 - leader.x, half: leader.half, height: height) > Self.floor - frame.midY
                }
            }
            guard !covered, !placed.contains(where: { $0.insetBy(dx: 0, dy: -6).intersects(frame) }) else { continue }
            placed.append(frame)
            context.draw(text, in: frame.insetBy(dx: 4, dy: 0))
        }
    }

    private func label(_ network: AirSpectrumLayout.Network, isLeader: Bool) -> Text {
        let name = AirSpectrumLayout.shortName(network.name, limit: isLeader ? 20 : 12)
        return isLeader
            ? Text(verbatim: "\(name) \(network.rssi)").font(.system(size: 15, weight: .bold).monospacedDigit())
            : Text(verbatim: name).font(.system(size: 12, weight: .medium)).foregroundStyle(SpectraStyle.secondaryText)
    }
}

/// One network's hump in a list row: as tall as the signal, in the colour it has in the picture above.
struct SignalHump: View {
    var rssi: Int
    var channel: Int
    var inRange = true

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Canvas { context, size in
            let floor = size.height - 3
            let share = min(max(CGFloat(rssi - AirSpectrumLayout.floor) / 54, 0.08), 1)
            let network = AirSpectrumLayout.Network(id: BSSID(bytes: []), name: "", rssi: rssi, channel: channel, span: 0...1)
            let hump = AirSpectrumLayout.Hump(network: network, x: size.width / 2, half: size.width / 2 / AirSpectrumLayout.Hump.reach, height: share * (floor - 3))
            let tint = inRange ? AirTint.color(channel: channel, dark: scheme == .dark) : .gray
            context.fill(hump.path(floor: floor, height: hump.height, closed: true), with: .linearGradient(
                Gradient(colors: [tint.opacity(0.55), tint.opacity(0.05)]),
                startPoint: CGPoint(x: 0, y: floor - hump.height), endPoint: CGPoint(x: 0, y: floor)
            ))
            context.stroke(hump.path(floor: floor, height: hump.height, closed: false), with: .color(tint), style: StrokeStyle(lineWidth: 1.3, lineCap: .round, lineJoin: .round))
        }
        .frame(width: 40, height: 40)
        .accessibilityHidden(true)
    }
}
