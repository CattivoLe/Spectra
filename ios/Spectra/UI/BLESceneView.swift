import SwiftUI

/// Who stands around this phone on the Bluetooth tab, and where: the louder a device, the nearer it stands.
/// Where a ring is full, the next one out takes the rest. Devices nothing is known about are dots on the floor;
/// the list below the scene has every one.
nonisolated struct BLESceneLayout: Equatable {
    struct Device: Equatable {
        var id: UUID
        var art: DeviceArt
        var rssi: Int
        var hasName = false
        /// How urgent it is, for a tag.
        var tracker: CheckupWeight?

        /// Which devices get a drawing first, or nil for one that stays a dot.
        var rank: Int? {
            if let tracker, tracker > .tip { return tracker == .now ? 12 : 11 }
            if art != .unknown { return hasName ? 3 : 2 }
            return hasName ? 1 : nil
        }
    }

    struct Place: Equatable, Identifiable {
        var device: Device
        var x: CGFloat
        var y: CGFloat
        var scale: CGFloat
        var id: UUID { device.id }
    }

    struct Dot: Equatable {
        var x: CGFloat
        var y: CGFloat
    }

    /// The scene is laid out in this space and scaled to the width it gets.
    static let size = CGSize(width: 390, height: 206)
    static let center = CGPoint(x: 195, y: 100)
    static let radii: [CGFloat] = [84, 126, 172]

    private static let angles: [[Double]] = [[10, 170], [64, 116, -66, -114], [-24, 204, 22, 158]]

    var places: [Place]
    var dots: [Dot]

    init(devices: [Device]) {
        var free = Self.angles.map { Array($0.indices) }
        var places: [Place] = []
        var dots: [Dot] = []
        // The identifier settles ties, so a few dB of noise does not make devices trade places.
        let ordered = devices.sorted { a, b in
            let (left, right) = (a.rank ?? 0, b.rank ?? 0)
            if left != right { return left > right }
            // Near ones first: a device pushed out by them goes no nearer than a louder one.
            let (near, far) = (Self.ring(rssi: a.rssi), Self.ring(rssi: b.rssi))
            return near == far ? a.id.uuidString < b.id.uuidString : near < far
        }
        for device in ordered {
            if device.rank != nil, let ring = (Self.ring(rssi: device.rssi)..<free.count).first(where: { !free[$0].isEmpty }) {
                let slot = free[ring].remove(at: Self.seed(device.id) % free[ring].count)
                let point = Self.point(angle: Self.angles[ring][slot], radius: Self.radii[ring])
                // Farther back on the floor is smaller.
                let depth = (point.y - Self.center.y) / Self.size.height
                places.append(Place(device: device, x: point.x, y: point.y, scale: [0.86, 0.8, 0.68][ring] + depth * 0.5))
            } else if dots.count < 40 {
                let share = min(max(CGFloat(-45 - device.rssi) / 50, 0), 1)
                let point = Self.point(angle: Double(Self.seed(device.id) % 360), radius: 60 + share * 122)
                dots.append(Dot(x: point.x, y: point.y))
            }
        }
        self.places = places
        self.dots = dots
    }

    static func ring(rssi: Int) -> Int {
        rssi >= -60 ? 0 : rssi >= -75 ? 1 : 2
    }

    private static func point(angle: Double, radius: CGFloat) -> CGPoint {
        CGPoint(x: center.x + radius * cos(angle * .pi / 180), y: center.y + radius * StageFloor.tilt * sin(angle * .pi / 180))
    }

    /// The same number for the same device every time, unlike `hashValue`.
    private static func seed(_ id: UUID) -> Int {
        withUnsafeBytes(of: id.uuid) { $0.reduce(0) { ($0 * 31 + Int($1)) % 1_000_003 } }
    }
}

extension BLEDevice {
    /// A tag for anything that behaves like one, then what the name says, then what `systemImage` knows, then the services and the maker.
    var art: DeviceArt {
        if TrackerDetector.assess(self, now: lastSeen) != nil { return .tag }
        if isSpectraSensor { return .board }
        for name in [localName, peripheralName].compactMap({ $0 }) {
            if let art = BLEKind.art(name: name) { return art }
        }
        let known = artOfSystemImage
        if known != .unknown { return known }
        return BLEKind.art(services: services.map { BLENumbers.canonical($0.uuid) })
            ?? (companyID == BLEKind.microsoft ? BLEKind.art(microsoftBeacon: manufacturerPayload) : nil)
            ?? companyName.flatMap(BLEKind.art(company:))
            ?? .unknown
    }

    private var artOfSystemImage: DeviceArt {
        switch systemImage {
        case "airpods", "airpodspro": .earbuds
        case "airpodsmax", "headphones": .headphones
        case "iphone": .phone
        case "ipad": .tablet
        case "applewatch": .watch
        case "laptopcomputer": .laptop
        case "homepod": .speaker
        case "homekit": .hub
        case "appletv": .box
        case "printer": .printer
        default: .unknown
        }
    }
}

/// The Bluetooth devices around this phone as a small lit stage.
struct BLESceneView: View {
    var devices: [BLESceneLayout.Device]
    var scanning: Bool
    var open: (UUID) -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let layout = BLESceneLayout(devices: devices)
        let size = BLESceneLayout.size, floor = StageFloor(dark: scheme == .dark)
        GeometryReader { proxy in
            let unit = proxy.size.width / size.width
            ZStack(alignment: .topLeading) {
                if scanning, !reduceMotion {
                    TimelineView(.animation) { time in
                        Canvas { context, _ in
                            context.scaleBy(x: unit, y: unit)
                            floor.sweep(BLESceneLayout.center, from: 40, to: 190, at: time.date.timeIntervalSinceReferenceDate, in: context)
                        }
                    }
                }
                Canvas { context, _ in
                    context.scaleBy(x: unit, y: unit)
                    draw(layout, floor: floor, in: context)
                }
                // Far ones first, so a nearer device wins where two overlap.
                ForEach(layout.places.sorted { $0.y < $1.y }) { place in
                    let side = max(44, 54 * place.scale * unit)
                    Button { open(place.id) } label: {
                        Color.clear.frame(width: side, height: side).contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .position(x: place.x * unit, y: (place.y - 26 * place.scale) * unit)
                }
            }
        }
        .aspectRatio(size.width / size.height, contentMode: .fit)
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity)
        // The list below reads out the same devices one by one.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Bluetooth devices around this phone"))
        .accessibilityValue(Text("\(devices.count) nearby"))
    }

    private func draw(_ layout: BLESceneLayout, floor: StageFloor, in context: GraphicsContext) {
        let center = BLESceneLayout.center
        floor.glow(center, 190, 72, StageFloor.white, in: context)
        for (radius, opacity) in zip(BLESceneLayout.radii, [0.34, 0.22, 0.14]) {
            floor.ring(center, radius, opacity: opacity, in: context)
        }
        for dot in layout.dots {
            let ink = Color(hex: floor.dark ? 0xB4C6DA : 0x5C7C96)
            context.fill(floor.ellipse(CGPoint(x: dot.x, y: dot.y), 2.6, 1.5), with: .color(ink.opacity(0.6)))
        }

        for place in layout.places {
            guard let ink = floor.ink(place.device.tracker) else { continue }
            var line = Path()
            line.move(to: center)
            line.addLine(to: CGPoint(x: place.x, y: place.y))
            context.stroke(line, with: .color(ink.opacity(0.9)), style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
        }

        var figures = layout.places.map { place in
            (art: place.device.art, x: place.x, y: place.y, scale: place.scale, glow: StageFloor.light(place.device.tracker))
        }
        figures.append((.phone, center.x, center.y + 6, 1.1, StageFloor.cool))
        for figure in figures.sorted(by: { $0.y < $1.y }) {
            floor.stand(figure.art, at: CGPoint(x: figure.x, y: figure.y), scale: figure.scale, glow: figure.glow, in: context)
        }
    }
}
