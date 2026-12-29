import SwiftUI
import UIKit

/// The phone, the router and the internet on one lit floor, joined by a line that is amber where the way is cut.
struct InternetPathView: View {
    var path: InternetPath
    var routerName: String?

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The scene is laid out in this space and scaled to the width it gets.
    private static let size = CGSize(width: 390, height: 176)
    private static let floorY: CGFloat = 104

    private struct Stop {
        var art: DeviceArt
        var x: CGFloat
        var scale: CGFloat
        var name: String
        var note: String
        var point: CGPoint { CGPoint(x: x, y: InternetPathView.floorY) }
    }

    private var stops: [Stop] {
        let pad = UIDevice.current.userInterfaceIdiom == .pad
        let phone = Stop(art: pad ? .tablet : .phone, x: path.hasRouter ? 58 : 88, scale: 1.12, name: pad ? "iPad" : "iPhone", note: path.route.title)
        let globe = Stop(art: .globe, x: path.hasRouter ? 318 : 288, scale: 1.5, name: linkText("Internet"), note: farNote)
        guard path.hasRouter else { return [phone, globe] }
        let router = Stop(art: .router, x: 182, scale: 1.22, name: routerName ?? linkText("Router"),
                          note: path.near == .broken ? linkText("No reply") : path.routerMillis.map(millis) ?? "")
        return [phone, router, globe]
    }

    private var farNote: String {
        switch path.far {
        case .broken: linkText("No reply")
        case .running: linkText("Checking…")
        default: path.webMillis.map(millis) ?? ""
        }
    }

    var body: some View {
        let stops = stops
        GeometryReader { proxy in
            let unit = proxy.size.width / Self.size.width
            ZStack(alignment: .topLeading) {
                Canvas { context, _ in
                    context.scaleBy(x: unit, y: unit)
                    draw(stops, in: context)
                }
                if path.near == .running || path.far == .running, !reduceMotion {
                    TimelineView(.animation) { time in
                        Canvas { context, _ in
                            context.scaleBy(x: unit, y: unit)
                            pulse(from: stops[0].x + 30, to: stops[stops.count - 1].x - 44, at: time.date.timeIntervalSinceReferenceDate, in: context)
                        }
                    }
                }
                ForEach(stops, id: \.x) { stop in
                    VStack(spacing: 1) {
                        Text(stop.name)
                            .font(.footnote.weight(.semibold))
                        Text(stop.note)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(SpectraStyle.secondaryText)
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(width: 118 * unit)
                    .position(x: stop.x * unit, y: (Self.floorY + 50) * unit)
                }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .aspectRatio(Self.size.width / Self.size.height, contentMode: .fit)
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("The way to the internet"))
        .accessibilityValue(Text(spoken))
    }

    private var spoken: LocalizedStringKey {
        if path.near == .running || path.far == .running { return "Checking…" }
        if path.near == .broken { return "Cut before the router" }
        switch path.far {
        case .works: return "Works"
        case .partial: return "Some services blocked"
        case .broken: return path.hasRouter ? "Cut after the router" : "No access"
        case .idle, .running: return "Not checked yet"
        }
    }

    // MARK: Drawing

    private var dark: Bool { scheme == .dark }
    private var line: Color { Color(hex: dark ? 0x9ADDF0 : 0x1E8FBA) }
    /// No internet is a breakdown, not a danger: red is kept for that.
    private var amber: Color { StageFloor(dark: dark).ink(.soon) ?? .clear }

    private func draw(_ stops: [Stop], in context: GraphicsContext) {
        let floor = StageFloor(dark: dark)
        floor.glow(CGPoint(x: 195, y: Self.floorY + 6), 195, 46, StageFloor.white, in: context)
        for stop in stops {
            context.stroke(floor.ellipse(CGPoint(x: stop.x, y: Self.floorY + 2), 46 * stop.scale, 13 * stop.scale),
                           with: .color(Color(hex: dark ? 0xB4C6DA : 0x5C7C96).opacity(0.24)), lineWidth: 1)
        }
        for (index, pair) in zip(stops, stops.dropFirst()).enumerated() {
            stretch(index == 0 ? path.near : path.far, from: pair.0, to: pair.1, in: context)
        }
        for (index, stop) in stops.enumerated() {
            // The light turns amber under what cannot be reached.
            let reached = index == 0 ? nil : (index == 1 ? path.near : path.far)
            floor.stand(stop.art, at: stop.point, scale: stop.scale, glow: reached == .broken ? StageFloor.amber : StageFloor.cool, in: context)
        }
    }

    private func stretch(_ state: InternetPath.Stretch, from: Stop, to: Stop, in context: GraphicsContext) {
        var path = Path()
        path.move(to: from.point)
        path.addLine(to: to.point)
        switch state {
        case .idle, .running:
            context.stroke(path, with: .color(.secondary.opacity(0.45)), style: StrokeStyle(lineWidth: 1, lineCap: .round, dash: [2, 5]))
        case .works:
            glowing(path, line, in: context)
        case .partial:
            context.stroke(path, with: .color(amber.opacity(0.85)), style: StrokeStyle(lineWidth: 1.3, lineCap: .round, dash: [7, 5]))
        case .broken:
            // Halfway between the drawings, not between their feet: the globe is wide.
            let left = from.x + 27 * from.scale, right = to.x - (to.art == .globe ? 26 : 28) * to.scale
            let middle = CGPoint(x: (left + right) / 2, y: Self.floorY)
            var ends = Path()
            ends.move(to: from.point)
            ends.addLine(to: CGPoint(x: middle.x - 9, y: middle.y))
            ends.move(to: CGPoint(x: middle.x + 9, y: middle.y))
            ends.addLine(to: to.point)
            context.stroke(ends, with: .color(amber.opacity(0.55)), style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
            var cross = Path()
            for side in [CGFloat(1), -1] {
                cross.move(to: CGPoint(x: middle.x - 4, y: middle.y - 4 * side))
                cross.addLine(to: CGPoint(x: middle.x + 4, y: middle.y + 4 * side))
            }
            context.stroke(cross, with: .color(amber), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
        }
    }

    private func glowing(_ path: Path, _ color: Color, in context: GraphicsContext) {
        var halo = context
        halo.addFilter(.blur(radius: 3))
        halo.stroke(path, with: .color(color.opacity(0.4)), lineWidth: 4)
        context.stroke(path, with: .color(color.opacity(0.9)), lineWidth: 1.3)
    }

    /// A spark that runs from the phone outwards while the check is on.
    private func pulse(from: CGFloat, to: CGFloat, at time: TimeInterval, in context: GraphicsContext) {
        let phase = (time / 1.6).truncatingRemainder(dividingBy: 1)
        let head = from + (to - from) * phase
        var spark = Path()
        spark.move(to: CGPoint(x: max(from, head - 34), y: Self.floorY))
        spark.addLine(to: CGPoint(x: head, y: Self.floorY))
        var faded = context
        faded.opacity = sin(phase * .pi)
        glowing(spark, line, in: faded)
    }
}

extension ProbeRoute {
    var title: String {
        switch self {
        case .wifi: linkText("Wi-Fi")
        case .cellular: linkText("Cellular")
        case .vpn: linkText("VPN")
        }
    }
}
