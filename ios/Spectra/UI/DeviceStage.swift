import SwiftUI

/// The lit floor the drawn devices stand on, shared by the LAN scene and the device screen.
struct StageFloor {
    /// How flat the floor is seen.
    nonisolated static let tilt: CGFloat = 0.36
    static let warm = Color(hex: 0xFF4A52).opacity(0.34)
    static let amber = Color(hex: 0xF0A83A).opacity(0.3)
    static let cool = Color(hex: 0x7FCDE4).opacity(0.2)
    static let white = Color(hex: 0xA9B8D8).opacity(0.13)

    var dark: Bool

    /// A line to what needs attention; nil where nothing does.
    func ink(_ weight: CheckupWeight?) -> Color? {
        switch weight {
        case .now: Color(hex: dark ? 0xFF6A70 : 0xE0303A)
        case .soon: Color(hex: dark ? 0xE0B45C : 0xB87A00)
        case .tip, nil: nil
        }
    }

    /// The light under it.
    static func light(_ weight: CheckupWeight?) -> Color? {
        switch weight {
        case .now: warm
        case .soon: amber
        case .tip, nil: nil
        }
    }

    func ellipse(_ center: CGPoint, _ rx: CGFloat, _ ry: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: center.x - rx, y: center.y - ry, width: rx * 2, height: ry * 2))
    }

    func ring(_ center: CGPoint, _ radius: CGFloat, opacity: Double, in context: GraphicsContext) {
        context.stroke(
            ellipse(center, radius, radius * Self.tilt),
            with: .color(Color(hex: dark ? 0xB4C6DA : 0x5C7C96).opacity(opacity)), lineWidth: 1
        )
    }

    /// Two rings that run outwards while a scan is on.
    func sweep(_ center: CGPoint, from: CGFloat, to: CGFloat, at time: TimeInterval, in context: GraphicsContext) {
        for shift in [0.0, 0.5] {
            let phase = (time / 2.6 + shift).truncatingRemainder(dividingBy: 1)
            ring(center, from + (to - from) * phase, opacity: 0.6 * (1 - phase), in: context)
        }
    }

    func glow(_ center: CGPoint, _ rx: CGFloat, _ ry: CGFloat, _ color: Color, in context: GraphicsContext) {
        var flat = context
        flat.translateBy(x: center.x, y: center.y)
        flat.scaleBy(x: 1, y: ry / rx)
        flat.fill(ellipse(.zero, rx, rx), with: .radialGradient(
            Gradient(colors: [color, color.opacity(0)]), center: .zero, startRadius: 0, endRadius: rx
        ))
    }

    /// A device on the floor: light around it, a contact shadow, a fading reflection, then the device.
    func stand(_ art: DeviceArt, at point: CGPoint, scale s: CGFloat, glow light: Color?, in context: GraphicsContext) {
        if let light { glow(point, 46 * s, 17 * s, light, in: context) }
        var shadow = context
        shadow.addFilter(.blur(radius: 3))
        shadow.fill(ellipse(CGPoint(x: point.x, y: point.y + 1), 22 * s, 4 * s), with: .color(.black.opacity(dark ? 0.5 : 0.28)))

        let half = DeviceArt.side / 2 * s, reach = 36 * s
        context.drawLayer { layer in
            var mirror = layer
            mirror.translateBy(x: point.x - half, y: point.y + DeviceArt.floor * s)
            mirror.scaleBy(x: s, y: -s)
            art.draw(in: mirror)
            layer.blendMode = .destinationIn
            // Wider than the device on every side: an edge that crosses it would show as a thin line.
            let area = CGRect(x: point.x - half - 20, y: point.y - 10, width: half * 2 + 40, height: DeviceArt.side * s + 30)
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

/// One device in the light, at the top of its own screen.
struct DeviceStage: View {
    var art: DeviceArt
    /// How urgent the worst about it is.
    var weight: CheckupWeight?
    var scanning: Bool

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let size = CGSize(width: 390, height: 190)
    private static let foot = CGPoint(x: 195, y: 118)

    var body: some View {
        let floor = StageFloor(dark: scheme == .dark)
        GeometryReader { proxy in
            let unit = proxy.size.width / Self.size.width
            ZStack {
                if scanning, !reduceMotion {
                    TimelineView(.animation) { time in
                        Canvas { context, _ in
                            context.scaleBy(x: unit, y: unit)
                            floor.sweep(Self.foot, from: 50, to: 190, at: time.date.timeIntervalSinceReferenceDate, in: context)
                        }
                    }
                }
                Canvas { context, _ in
                    context.scaleBy(x: unit, y: unit)
                    floor.glow(Self.foot, 180, 62, StageFloor.white, in: context)
                    for (radius, opacity) in [(84.0, 0.3), (132, 0.18), (182, 0.1)] {
                        floor.ring(Self.foot, radius, opacity: opacity, in: context)
                    }
                    // Flat devices are shown nearer, so that none looks lost on the stage.
                    let scale: CGFloat = art.lift > 0 ? 2.5 : 2
                    floor.stand(art, at: Self.foot, scale: scale, glow: StageFloor.light(weight) ?? StageFloor.cool, in: context)
                }
            }
        }
        .aspectRatio(Self.size.width / Self.size.height, contentMode: .fit)
        .frame(maxWidth: 460)
        .frame(maxWidth: .infinity)
        .accessibilityHidden(true)
    }
}

/// Words in thin capsules under the name on a stage, in the color of their urgency when they have one.
struct StageMarks: View {
    var words: [(Text, CheckupWeight?)]

    var body: some View {
        if !words.isEmpty {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) { marks }
                VStack(spacing: 6) { marks }
            }
            .padding(.top, 10)
        }
    }

    private var marks: some View {
        ForEach(Array(words.enumerated()), id: \.offset) { _, word in
            let ink = word.1?.color ?? SpectraStyle.accentText
            word.0
                .font(.caption.weight(.semibold))
                .foregroundStyle(ink)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .overlay { Capsule().strokeBorder(ink.opacity(word.1 == nil ? 0.35 : 0.5)) }
                .accessibilityLabel(word.1.map { Text("\($0.label): \(word.0)") } ?? word.0)
        }
    }
}

/// One of the things most often wanted, under a stage: a sign over a word, or beside it when the text is very large.
struct StageAction: View {
    var title: LocalizedStringKey
    var symbol: String
    var run: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize
    /// Signs differ in height, and buttons side by side should not.
    @ScaledMetric(relativeTo: .title3) private var signHeight = 26.0

    var body: some View {
        let inside = typeSize.isAccessibilitySize ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 5))
        Button(action: run) {
            inside {
                Image(systemName: symbol)
                    .font(.title3)
                    .foregroundStyle(SpectraStyle.accentText)
                    .frame(height: signHeight)
                Text(title)
                    .font(.footnote.weight(.semibold))
                    // Not .primary: a borderless button paints that in the accent.
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 62)
            .background(SpectraStyle.card, in: .rect(cornerRadius: 20))
            .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(.primary.opacity(0.08)) }
            .contentShape(.rect(cornerRadius: 20))
        }
        .buttonStyle(.borderless)
    }
}
