import SwiftUI

/// What a host is drawn as. The drawings stand in for the system symbols on the LAN tab: one per kind of device.
nonisolated enum DeviceArt: String, CaseIterable, Sendable {
    case router, phone, tablet, watch, laptop, desktop, tv, box, camera, speaker, storage, printer, console, board, plug, hub, unknown
    /// The internet, on the Internet tab only.
    case globe
    /// On the Bluetooth tab only.
    case earbuds, headphones, tag, band, keyboard, mouse, gamepad, bulb
}

extension LANDevice {
    /// Follows `deviceIcon`, and tells apart what one symbol covers: storage by its name, a smart plug from other
    /// home gadgets, and a computer from a host nothing is known about.
    var art: DeviceArt {
        if isGateway { return .router }
        let names = ([displayName] + hostnames + [identity.manufacturer, identity.model, manufacturer].compactMap { $0 })
            .joined(separator: " ").lowercased()
        if !isLocalDevice, ["synology", "diskstation", "qnap", "truenas", "readynas"].contains(where: names.contains) { return .storage }
        switch deviceIcon {
        case "wifi.router": return .router
        case "iphone", "smartphone", "apple.logo": return .phone
        case "ipad": return .tablet
        case "applewatch": return .watch
        case "laptopcomputer": return .laptop
        case "tv": return .tv
        case "appletv": return .box
        case "video": return .camera
        case "homepod", "hifispeaker": return .speaker
        case "externaldrive": return .storage
        case "printer": return .printer
        case "gamecontroller": return .console
        case "cpu": return .board
        case "sensor":
            // Speakers and plugs come from the same makers as other home gadgets.
            if ["sonos", "echo", "alexa", "homepod", "speaker"].contains(where: names.contains) { return .speaker }
            return ["plug", "socket", "outlet", "shelly"].contains(where: names.contains) ? .plug : .hub
        default:
            let isComputer = identity.operatingSystem == "Windows" || profile.windows != nil
                || ["intel", "dell", "lenovo", "hewlett", "desktop", "-pc"].contains(where: names.contains)
            return isComputer ? .desktop : .unknown
        }
    }
}

/// One drawn device with its contact shadow, sized for a list row.
struct DeviceArtView: View {
    var art: DeviceArt
    var size: CGFloat = 44

    var body: some View {
        Canvas { context, canvas in
            context.scaleBy(x: canvas.width / DeviceArt.side, y: canvas.width / DeviceArt.side)
            context.translateBy(x: 0, y: -art.lift)
            var shadow = context
            shadow.addFilter(.blur(radius: 1.2))
            shadow.fill(Path(ellipseIn: CGRect(x: 12, y: 56.6, width: 40, height: 5)), with: .color(.black.opacity(0.4)))
            art.draw(in: context)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: - Drawing

extension DeviceArt {
    /// Every device is drawn in a square of this side and stands on `floor`.
    static let side: CGFloat = 64
    static let floor: CGFloat = 58

    /// How far a flat device is raised in a list row, to sit level with the text instead of at its foot.
    var lift: CGFloat {
        switch self {
        case .box, .hub: 15
        case .board: 13
        case .keyboard, .mouse: 16
        case .gamepad: 10
        default: 0
        }
    }

    func draw(in context: GraphicsContext) {
        let pen = ArtPen(context: context)
        switch self {
        case .router:
            for (x, y) in [(11.0, 20.0), (24, 15), (37.6, 15), (51, 20)] {
                pen.box(x, y, 2.4, 48 - y, 1.2, .graphite, rim: true)
            }
            pen.shape([(8, 46), (56, 46), (60, 52), (4, 52)], .flat(0x767D8C))
            pen.box(4, 51.4, 56, 6.6, 2, .graphite, rim: true)
            pen.dot(10, 54.8, 0.9, .light)
            pen.dot(13.5, 54.8, 0.9, .flat(0x7E8696))
        case .phone:
            pen.box(20, 6, 25, 52, 5.4, .aluminium)
            pen.box(21, 7, 23, 50, 4.6, .flat(0x06070A))
            pen.screen(22, 8, 21, 48, 3.8)
            pen.box(29, 10, 7, 2, 1, .flat(0x000000))
        case .tablet:
            pen.box(12, 8, 40, 50, 4, .aluminium)
            pen.box(13, 9, 38, 48, 3.2, .flat(0x06070A))
            pen.screen(15, 11, 34, 44, 1.6)
        case .watch:
            pen.box(24, 7, 16, 51, 4, .graphite, rim: true)
            pen.box(18, 19, 28, 28, 8, .aluminium)
            pen.box(19, 20, 26, 26, 7, .flat(0x06070A))
            pen.screen(20.5, 21.5, 23, 23, 5.8)
            pen.box(46, 28, 2, 6, 0.8, .aluminium)
        case .laptop:
            pen.box(10, 16, 44, 31, 2, .flat(0x0A0B0F), edge: 0x8D94A3)
            pen.screen(11.6, 17.6, 40.8, 27.4, 0.8)
            pen.shape([(10, 47), (54, 47), (61, 55.6), (3, 55.6)], .aluminium)
            pen.box(3, 55.4, 58, 2.4, 1, .flat(0x737A89))
            pen.shape([(15, 48.6), (49, 48.6), (51.2, 51.6), (12.8, 51.6)], .flat(0x4A505D))
        case .desktop:
            pen.box(5, 11, 54, 35, 2, .flat(0x08090C), edge: 0x8D94A3)
            pen.screen(6.8, 12.8, 50.4, 31.4, 0.8)
            pen.shape([(28.5, 46), (35.5, 46), (37, 56), (27, 56)], .aluminium)
            pen.oval(32, 56.2, 11, 1.8, .graphite, rim: true)
        case .tv:
            pen.box(1, 11, 62, 38, 1.2, .flat(0x08090C), edge: 0x7C8392)
            pen.screen(2.4, 12.4, 59.2, 35, 0.5)
            pen.line((13, 49), (10, 57.4), 1.6, .flat(0x8D94A3))
            pen.line((51, 49), (54, 57.4), 1.6, .flat(0x8D94A3))
        case .box:
            pen.box(12, 38, 40, 20, 4.5, .graphite, rim: true)
            pen.box(12.6, 38.6, 38.8, 4, 3.6, .flat(0x767D8C))
            pen.dot(32, 53, 0.9, .light)
        case .camera:
            pen.box(30.5, 44, 3, 12, 1, .aluminium)
            pen.oval(32, 56, 11, 2.2, .graphite, rim: true)
            pen.box(16, 16, 32, 30, 7, .pale)
            pen.box(18.5, 18.5, 27, 25, 5, .flat(0x0D0F14), edge: 0x565D6C)
            pen.dot(32, 31, 7.5, .flat(0x1A1E28), edge: 0x4A5160)
            pen.dot(32, 31, 4.2, .lens)
            pen.dot(30.7, 29.6, 0.9, .flat(0xD8DEE8))
            pen.dot(42, 22, 0.9, .flat(0xFF5A60))
        case .speaker:
            pen.box(19, 12, 26, 46, 6, .fabric)
            pen.oval(32, 14, 13, 4, .flat(0x555B69), rim: true)
            pen.oval(32, 14, 9, 2.4, .flat(0x2A2D36))
        case .storage:
            pen.box(14, 13, 36, 45, 2.6, .graphite, rim: true)
            for x in [18.0, 32.6] {
                pen.box(x, 17, 13.4, 32, 1.2, .flat(0x0F1116), rim: true)
                pen.box(x + 4, 45, 5.4, 1, 0.5, .flat(0x6A7080))
            }
            pen.dot(19.5, 53.5, 0.9, .light)
            pen.dot(43.8, 53.5, 1.2, .flat(0x5B6272))
        case .printer:
            pen.shape([(18, 14), (46, 14), (48, 32), (16, 32)], .pale)
            pen.box(7, 30, 50, 25, 4, .graphite, rim: true)
            pen.box(13, 44, 38, 3, 1.2, .flat(0x0D0F14))
            pen.shape([(16, 46), (48, 46), (51, 57.6), (13, 57.6)], .pale)
            pen.dot(50.5, 36, 0.9, .light)
        case .console:
            pen.box(21, 8, 22, 50, 3, .graphite, rim: true)
            pen.box(24, 13, 1.6, 30, 0.8, .flat(0x0F1116))
            pen.dot(38, 14, 1.2, .light)
            pen.box(28, 48, 11, 1.4, 0.7, .flat(0x0F1116))
        case .board:
            pen.shape([(12, 34), (52, 34), (60, 54), (4, 54)], .flat(0x3D4A52))
            pen.box(4, 54, 56, 4, 1, .flat(0x232B30), rim: true)
            pen.shape([(25, 39), (39, 39), (41.5, 48), (22.5, 48)], .flat(0x14171C))
            pen.box(9, 49, 11, 7, 1, .aluminium)
            pen.box(44, 49, 11, 7, 1, .aluminium)
            pen.dot(47, 38.5, 0.9, .light)
        case .plug:
            pen.box(14, 18, 36, 40, 6, .pale)
            pen.dot(32, 38, 12.5, .flat(0x8F96A4))
            pen.dot(32, 38, 11.7, .flat(0xC3C8D2))
            pen.dot(27.2, 38, 1.7, .flat(0x2A2D36))
            pen.dot(36.8, 38, 1.7, .flat(0x2A2D36))
            pen.dot(32, 22.3, 0.9, .flat(0x3E95AE))
        case .hub:
            pen.box(12, 44, 40, 14, 6, .pale)
            pen.oval(32, 45.5, 20, 6.5, .flat(0xD3D7DF), rim: true)
            pen.oval(32, 45.5, 6, 2, .flat(0x9DA4B1))
            pen.dot(32, 54, 0.9, .flat(0x3E95AE))
        case .globe:
            pen.oval(32, 32, 26, 26, .globe, rim: true)
            for width in [9.0, 19] { pen.ring(32, 32, width, 26) }
            for (y, half) in [(20.0, 23.0), (32, 26), (44, 23)] { pen.arc(32, y, half, sag: 4) }
        case .earbuds:
            for (x, stem) in [(16.0, 21.4), (35, 37.2)] {
                pen.box(stem, 28, 5.4, 30, 2.7, .pale)
                pen.oval(x + 6.5, 27, 8.5, 9.5, .pale, rim: true)
                pen.oval(x + 6.5, 26, 2.6, 4, .flat(0x2A2D36))
            }
        case .headphones:
            pen.band(32, 34, 21, 24, 3.4, .aluminium)
            pen.box(6, 32, 13, 26, 6, .graphite, rim: true)
            pen.box(45, 32, 13, 26, 6, .graphite, rim: true)
            pen.box(17, 34, 4, 22, 2, .fabric)
            pen.box(43, 34, 4, 22, 2, .fabric)
        case .tag:
            pen.oval(32, 40, 18, 18, .aluminium)
            pen.oval(32, 40, 16.4, 16.4, .pale, rim: true)
            pen.oval(32, 40, 10, 10, .flat(0xC3C8D2), edge: 0x9DA4B1)
        case .band:
            pen.box(25, 6, 14, 52, 5, .graphite, rim: true)
            pen.box(22.5, 16, 19, 32, 8, .aluminium)
            pen.box(23.5, 17, 17, 30, 7, .flat(0x06070A))
            pen.screen(25, 18.5, 14, 27, 5.6)
        case .keyboard:
            pen.shape([(8, 40), (56, 40), (62, 55), (2, 55)], .aluminium)
            pen.box(2, 54.6, 60, 3.4, 1.4, .flat(0x656C7A))
            for (row, y) in [42.0, 46, 50].enumerated() {
                let inset = 10 - Double(row) * 1.7, step = (64 - inset * 2) / 9
                for key in 0..<9 { pen.box(inset + Double(key) * step + 0.4, y, step - 0.9, 2.9, 0.7, .flat(0x2A2D36)) }
            }
        case .mouse:
            pen.box(17, 34, 30, 24, 12, .graphite, rim: true)
            pen.line((32, 35), (32, 45), 0.8, .flat(0x14161C))
            pen.box(30.6, 37, 2.8, 6, 1.4, .aluminium)
        case .gamepad:
            pen.oval(15, 47, 11, 11, .graphite, rim: true)
            pen.oval(49, 47, 11, 11, .graphite, rim: true)
            pen.box(10, 30, 44, 20, 9, .graphite)
            pen.box(16, 38.8, 9, 2.6, 0.8, .flat(0x0F1116))
            pen.box(19.2, 35.6, 2.6, 9, 0.8, .flat(0x0F1116))
            for (x, y) in [(44.0, 36.0), (48, 40), (44, 44), (40, 40)] { pen.dot(x, y, 1.6, .aluminium) }
            pen.dot(32, 36, 1.2, .light)
        case .bulb:
            pen.oval(32, 25, 16, 16, .pale, rim: true)
            pen.shape([(22, 36), (42, 36), (38.5, 46), (25.5, 46)], .flat(0xB9BEC9))
            pen.box(25.5, 45, 13, 11, 2, .aluminium)
            for y in [48.0, 51.5] { pen.box(25, y, 14, 1.2, 0.6, .flat(0x565D6C)) }
            pen.box(29, 55.6, 6, 2.4, 1, .flat(0x2A2D36))
        case .unknown:
            pen.shape([(32, 20), (54, 28.5), (32, 37), (10, 28.5)], .flat(0x7A8090))
            pen.shape([(10, 28.5), (32, 37), (32, 58), (10, 49.5)], .flat(0x434854))
            pen.shape([(54, 28.5), (32, 37), (32, 58), (54, 49.5)], .flat(0x2A2D36))
            pen.line((10, 28.5), (32, 37), 0.7, .flat(0x9AA0AE))
            pen.line((54, 28.5), (32, 37), 0.7, .flat(0x9AA0AE))
        }
    }
}

/// The few materials every drawing is made of.
private enum ArtMaterial {
    case graphite, aluminium, pale, fabric, lens, globe, light
    case flat(UInt32)

    func shading(in r: CGRect) -> GraphicsContext.Shading {
        switch self {
        case .graphite: ramp([(0, 0x7A8090), (0.3, 0x434854), (1, 0x1D1F26)], r.origin, CGPoint(x: r.minX + r.width * 0.4, y: r.maxY))
        case .aluminium: ramp([(0, 0xD3D7DF), (0.5, 0x9DA4B1), (1, 0x656C7A)], r.origin, CGPoint(x: r.minX, y: r.maxY))
        case .pale: ramp([(0, 0xE8EAEF), (0.5, 0xB9BEC9), (1, 0x767D8B)], r.origin, CGPoint(x: r.midX, y: r.maxY))
        case .fabric: ramp([(0, 0x262932), (0.28, 0x5C6170), (0.6, 0x333641), (1, 0x15161B)], r.origin, CGPoint(x: r.maxX, y: r.minY))
        case .lens:
            .radialGradient(
                Self.gradient([(0, 0x5B6FA8), (0.35, 0x1B2136), (1, 0x05060A)]),
                center: CGPoint(x: r.minX + r.width * 0.4, y: r.minY + r.height * 0.35), startRadius: 0, endRadius: r.width * 0.7
            )
        case .globe:
            .radialGradient(
                Self.gradient([(0, 0x8A94A8), (0.4, 0x3A4152), (1, 0x12141B)]),
                center: CGPoint(x: r.minX + r.width * 0.36, y: r.minY + r.height * 0.26), startRadius: 0, endRadius: r.width * 0.85
            )
        case .light: .color(Color(hex: 0xBFEFFA))
        case .flat(let hex): .color(Color(hex: hex))
        }
    }

    static func gradient(_ stops: [(CGFloat, UInt32)]) -> Gradient {
        Gradient(stops: stops.map { Gradient.Stop(color: Color(hex: $0.1), location: $0.0) })
    }

    private func ramp(_ stops: [(CGFloat, UInt32)], _ from: CGPoint, _ to: CGPoint) -> GraphicsContext.Shading {
        .linearGradient(Self.gradient(stops), startPoint: from, endPoint: to)
    }
}

private struct ArtPen {
    var context: GraphicsContext

    func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ radius: CGFloat, _ material: ArtMaterial, rim: Bool = false, edge: UInt32? = nil) {
        let rect = CGRect(x: x, y: y, width: w, height: h)
        paint(Path(roundedRect: rect, cornerRadius: min(radius, min(w, h) / 2)), rect, material, rim: rim, edge: edge)
    }

    func oval(_ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat, _ material: ArtMaterial, rim: Bool = false, edge: UInt32? = nil) {
        let rect = CGRect(x: x - rx, y: y - ry, width: rx * 2, height: ry * 2)
        paint(Path(ellipseIn: rect), rect, material, rim: rim, edge: edge)
    }

    func dot(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ material: ArtMaterial, edge: UInt32? = nil) {
        oval(x, y, radius, radius, material, edge: edge)
    }

    func shape(_ points: [(CGFloat, CGFloat)], _ material: ArtMaterial) {
        var path = Path()
        path.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
        path.closeSubpath()
        paint(path, path.boundingRect, material)
    }

    func line(_ from: (CGFloat, CGFloat), _ to: (CGFloat, CGFloat), _ width: CGFloat, _ material: ArtMaterial) {
        var path = Path()
        path.move(to: CGPoint(x: from.0, y: from.1))
        path.addLine(to: CGPoint(x: to.0, y: to.1))
        context.stroke(path, with: material.shading(in: path.boundingRect), style: StrokeStyle(lineWidth: width, lineCap: .round))
    }

    /// Half an oval standing on its ends, like a headband.
    func band(_ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat, _ width: CGFloat, _ material: ArtMaterial) {
        var path = Path()
        for step in 0...32 {
            let angle = Double.pi * (1 + Double(step) / 32)
            let point = CGPoint(x: x + rx * cos(angle), y: y + ry * sin(angle))
            if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        context.stroke(path, with: material.shading(in: path.boundingRect), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
    }

    /// The lines of a globe: a meridian and a parallel.
    func ring(_ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat) {
        context.stroke(Path(ellipseIn: CGRect(x: x - rx, y: y - ry, width: rx * 2, height: ry * 2)), with: .color(Self.grid), lineWidth: 0.7)
    }

    func arc(_ x: CGFloat, _ y: CGFloat, _ half: CGFloat, sag: CGFloat) {
        var path = Path()
        path.move(to: CGPoint(x: x - half, y: y))
        path.addQuadCurve(to: CGPoint(x: x + half, y: y), control: CGPoint(x: x, y: y + sag))
        context.stroke(path, with: .color(Self.grid), lineWidth: 0.7)
    }

    private static let grid = Color(hex: 0xB4C6DA).opacity(0.42)

    /// Dark glass, switched off, with one slanted reflection.
    func screen(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ radius: CGFloat) {
        let rect = CGRect(x: x, y: y, width: w, height: h)
        let glass = Path(roundedRect: rect, cornerRadius: radius)
        context.fill(glass, with: .linearGradient(
            ArtMaterial.gradient([(0, 0x46506A), (0.45, 0x1C2130), (1, 0x0C0E15)]),
            startPoint: rect.origin, endPoint: CGPoint(x: rect.maxX, y: rect.maxY)
        ))
        var sheen = context
        sheen.clip(to: glass)
        var path = Path()
        path.addLines([
            CGPoint(x: x, y: y), CGPoint(x: x + w * 0.62, y: y),
            CGPoint(x: x + w * 0.28, y: y + h), CGPoint(x: x, y: y + h),
        ])
        path.closeSubpath()
        sheen.fill(path, with: .color(.white.opacity(0.07)))
    }

    private func paint(_ path: Path, _ rect: CGRect, _ material: ArtMaterial, rim: Bool = false, edge: UInt32? = nil) {
        context.fill(path, with: material.shading(in: rect))
        if rim { context.stroke(path, with: .color(.white.opacity(0.28)), lineWidth: 0.8) }
        if let edge { context.stroke(path, with: .color(Color(hex: edge)), lineWidth: 0.8) }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

#Preview {
    LazyVGrid(columns: [GridItem(.adaptive(minimum: 84))], spacing: 20) {
        ForEach(DeviceArt.allCases, id: \.self) { art in
            VStack {
                DeviceArtView(art: art, size: 64)
                Text(art.rawValue).font(.caption)
            }
        }
    }
    .padding()
}
