import SwiftUI

/// Which hosts stand around the router and where. The list below the scene has every host; the scene has room for seven.
nonisolated struct LANSceneLayout: Equatable {
    struct Host: Equatable {
        var ip: String
        var art: DeviceArt
        var risk: RiskLevel?
        var isLocal = false
        var isNew = false
    }

    struct Place: Equatable, Identifiable {
        var host: Host
        var slot: Slot
        var id: String { host.ip }
        var needsAttention: Bool { (host.risk ?? .info) >= .medium }
    }

    /// A spot on the floor: the point a device stands on and its size.
    struct Slot: Equatable {
        var x: CGFloat
        var y: CGFloat
        var scale: CGFloat

        init(angle: Double, radius: CGFloat, scale: CGFloat) {
            x = LANSceneLayout.center.x + radius * cos(angle * .pi / 180)
            y = LANSceneLayout.center.y + radius * LANSceneLayout.tilt * sin(angle * .pi / 180)
            self.scale = scale
        }
    }

    /// The scene is laid out in this space and scaled to the width it gets.
    static let size = CGSize(width: 390, height: 200)
    static let center = CGPoint(x: 195, y: 96)
    /// How flat the floor is seen.
    static let tilt: CGFloat = 0.36
    static let capacity = 7

    /// Either side of the router first: that is where a problem is seen best.
    private static let slots = [
        Slot(angle: -8, radius: 146, scale: 1.06),
        Slot(angle: 178, radius: 150, scale: 0.98),
        Slot(angle: 57, radius: 170, scale: 0.92),
        Slot(angle: -62, radius: 150, scale: 0.8),
        Slot(angle: -128, radius: 166, scale: 0.86),
        Slot(angle: 101, radius: 204, scale: 0.7),
    ]
    /// This phone always stands in the same place, nearest to the person holding it.
    private static let localSlot = Slot(angle: 126, radius: 158, scale: 1)

    var places: [Place]
    /// Hosts that did not fit, the router not counted.
    var left: Int

    /// `hosts` without the router, in list order. Riskier hosts come first, then new ones, then those recognised.
    init(hosts: [Host]) {
        let local = hosts.first(where: \.isLocal)
        let ranked = hosts.filter { $0.ip != local?.ip }.enumerated().sorted { a, b in
            let (left, right) = (Self.rank(a.element), Self.rank(b.element))
            return left == right ? a.offset < b.offset : left > right
        }.map(\.element)
        var free = Self.slots
        if local == nil { free.append(Self.localSlot) }
        var places = zip(ranked, free).map { Place(host: $0, slot: $1) }
        if let local { places.append(Place(host: local, slot: Self.localSlot)) }
        self.places = places
        left = hosts.count - places.count
    }

    private static func rank(_ host: Host) -> Int {
        if let risk = host.risk, risk >= .medium { return 10 + risk.rawValue }
        if host.isNew { return 5 }
        return host.art == .unknown ? 0 : 1
    }
}

extension LANSceneLayout.Host {
    @MainActor init(_ device: LANDevice) {
        self.init(ip: device.ipAddress, art: device.art, risk: device.riskLevel, isLocal: device.isLocalDevice, isNew: device.isNew)
    }
}

/// The network as a small lit stage: the router in the middle, the hosts around it, a red line to each that needs attention.
struct LANSceneView: View {
    var devices: [LANDevice]
    var scanning: Bool
    var open: (String) -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let router = devices.first(where: \.isGateway)
        let layout = LANSceneLayout(hosts: devices.filter { $0.ipAddress != router?.ipAddress }.map(LANSceneLayout.Host.init))
        let risky = devices.count(where: \.needsAttention)
        let size = LANSceneLayout.size
        GeometryReader { proxy in
            let scale = proxy.size.width / size.width
            ZStack(alignment: .topLeading) {
                if scanning, !reduceMotion {
                    TimelineView(.animation) { time in
                        Canvas { context, _ in
                            context.scaleBy(x: scale, y: scale)
                            sweep(at: time.date.timeIntervalSinceReferenceDate, in: context)
                        }
                    }
                }
                Canvas { context, _ in
                    context.scaleBy(x: scale, y: scale)
                    draw(layout.places, routerAtRisk: router?.needsAttention == true, in: context)
                }
                // Far ones first, so a nearer device wins where two overlap.
                ForEach(layout.places.sorted { $0.slot.y < $1.slot.y }) { place in
                    target(place.host.ip, x: place.slot.x, y: place.slot.y, scale: place.slot.scale, unit: scale)
                }
                if let router {
                    target(router.ipAddress, x: LANSceneLayout.center.x, y: LANSceneLayout.center.y + 8, scale: 1.14, unit: scale)
                }
            }
        }
        .aspectRatio(size.width / size.height, contentMode: .fit)
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity)
        // The list below reads out the same devices one by one.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Devices around the router"))
        .accessibilityValue(risky == 0 ? Text("\(devices.count) devices") : Text("\(risky) devices need attention"))
    }

    private func target(_ ip: String, x: CGFloat, y: CGFloat, scale: CGFloat, unit: CGFloat) -> some View {
        let side = max(44, 54 * scale * unit)
        return Button { open(ip) } label: {
            Color.clear.frame(width: side, height: side).contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .position(x: x * unit, y: (y - 26 * scale) * unit)
    }

    // MARK: Drawing

    private var dark: Bool { scheme == .dark }
    private var ringColor: Color { Color(hex: dark ? 0xB4C6DA : 0x5C7C96) }

    private func ellipse(_ center: CGPoint, _ rx: CGFloat, _ ry: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: center.x - rx, y: center.y - ry, width: rx * 2, height: ry * 2))
    }

    private func ring(_ radius: CGFloat, opacity: Double, in context: GraphicsContext) {
        context.stroke(ellipse(LANSceneLayout.center, radius, radius * LANSceneLayout.tilt), with: .color(ringColor.opacity(opacity)), lineWidth: 1)
    }

    /// A ring that runs outwards from the router while the scan is on.
    private func sweep(at time: TimeInterval, in context: GraphicsContext) {
        for shift in [0.0, 0.5] {
            let phase = (time / 2.6 + shift).truncatingRemainder(dividingBy: 1)
            ring(40 + 150 * phase, opacity: 0.6 * (1 - phase), in: context)
        }
    }

    private func glow(_ center: CGPoint, _ rx: CGFloat, _ ry: CGFloat, _ color: Color, in context: GraphicsContext) {
        var flat = context
        flat.translateBy(x: center.x, y: center.y)
        flat.scaleBy(x: 1, y: ry / rx)
        flat.fill(ellipse(.zero, rx, rx), with: .radialGradient(
            Gradient(colors: [color, color.opacity(0)]), center: .zero, startRadius: 0, endRadius: rx
        ))
    }

    private func draw(_ places: [LANSceneLayout.Place], routerAtRisk: Bool, in context: GraphicsContext) {
        let center = LANSceneLayout.center
        glow(center, 190, 72, Color(hex: 0xA9B8D8).opacity(0.13), in: context)
        for (radius, opacity) in [(62.0, 0.34), (112, 0.22), (166, 0.14)] { ring(radius, opacity: opacity, in: context) }

        let red = Color(hex: dark ? 0xFF6A70 : 0xE0303A)
        for place in places where place.needsAttention {
            var line = Path()
            line.move(to: center)
            line.addLine(to: CGPoint(x: place.slot.x, y: place.slot.y))
            let high = place.host.risk == .high
            if high {
                var halo = context
                halo.addFilter(.blur(radius: 3))
                halo.stroke(line, with: .color(red.opacity(0.28)), lineWidth: 4)
            }
            context.stroke(line, with: .color(red.opacity(high ? 0.9 : 0.5)), style: StrokeStyle(lineWidth: high ? 1.3 : 1, lineCap: .round))
        }

        let warm = Color(hex: 0xFF4A52).opacity(0.34), blue = Color(hex: 0x7FCDE4).opacity(0.2)
        var figures = places.map { place in
            (art: place.host.art, x: place.slot.x, y: place.slot.y, scale: place.slot.scale,
             glow: place.needsAttention ? warm : place.host.isLocal ? blue : nil)
        }
        figures.append((.router, center.x, center.y + 8, 1.14, routerAtRisk ? warm : blue))
        for figure in figures.sorted(by: { $0.y < $1.y }) {
            stand(figure.art, at: CGPoint(x: figure.x, y: figure.y), scale: figure.scale, glow: figure.glow, in: context)
        }
    }

    /// A device on the floor: light around it, a contact shadow, a fading reflection, then the device.
    private func stand(_ art: DeviceArt, at point: CGPoint, scale s: CGFloat, glow light: Color?, in context: GraphicsContext) {
        if let light { glow(point, 46 * s, 17 * s, light, in: context) }
        var shadow = context
        shadow.addFilter(.blur(radius: 3))
        shadow.fill(ellipse(CGPoint(x: point.x, y: point.y + 1), 22 * s, 4 * s), with: .color(.black.opacity(dark ? 0.5 : 0.28)))

        let half = DeviceArt.side / 2 * s, reach = 36 * s
        context.drawLayer { layer in
            // Wider than the device on every side: an edge that crosses it would show as a thin line.
            let area = CGRect(x: point.x - 60, y: point.y - 10, width: 120, height: reach + 60)
            var mirror = layer
            mirror.translateBy(x: point.x - half, y: point.y + DeviceArt.floor * s)
            mirror.scaleBy(x: s, y: -s)
            art.draw(in: mirror)
            layer.blendMode = .destinationIn
            layer.fill(Path(area), with: .linearGradient(
                Gradient(colors: [.white.opacity(0.24), .white.opacity(0)]),
                startPoint: point, endPoint: CGPoint(x: point.x, y: point.y + reach)
            ))
        }

        var body = context
        body.translateBy(x: point.x - half, y: point.y - DeviceArt.floor * s)
        body.scaleBy(x: s, y: s)
        art.draw(in: body)
    }
}
