import SwiftUI
import UIKit

/// What the checkup's scene shows, apart from the drawing: which things stand where and what each line says. Pure, for
/// tests; the same points and scales as in CheckupScene.kt.
nonisolated struct CheckupSceneLayout: Equatable, Sendable {
    /// The scene is laid out in this space and scaled to the width it gets.
    static let size = CGSize(width: 390, height: 200)
    static let floor = CGPoint(x: 195, y: 104)
    static let phone = CGPoint(x: 195, y: 112)
    static let phoneScale: CGFloat = 1.2

    enum Line: Equatable, Sendable {
        /// Fix it now, fix it soon.
        case now, soon
        case running
        /// Not checked, or not all of it.
        case unchecked
        /// Checked, and nothing to fix.
        case clean
    }

    struct Thing: Equatable, Sendable {
        var art: DeviceArt
        var x: CGFloat
        var y: CGFloat
        var scale: CGFloat
        var blocks: [CheckupBlock]
        var point: CGPoint { CGPoint(x: x, y: y) }
    }

    static let things: [Thing] = [
        Thing(art: .router, x: 64, y: 84, scale: 0.95, blocks: [.wifi, .forwarding]),
        Thing(art: .globe, x: 326, y: 84, scale: 1.1, blocks: [.connection, .dns]),
        Thing(art: .laptop, x: 96, y: 150, scale: 0.95, blocks: [.devices]),
        Thing(art: .tag, x: 294, y: 150, scale: 0.95, blocks: [.trackers]),
    ]

    /// One for each of `things`.
    var lines: [Line]
    /// Something about the phone itself asks for a fix.
    /// How urgent the worst about the phone itself is.
    var phone: CheckupWeight?
    var phoneNeedsAttention: Bool { phone.map { $0 > .tip } ?? false }

    /// Hidden actions leave no trace here. `running` is the run so far, which has no state for what is still ahead.
    init(_ checkup: Checkup?, running: Bool) {
        let actions = checkup.map(CheckupRules.visible) ?? []
        func worst(_ blocks: [CheckupBlock]) -> CheckupWeight? {
            actions.filter { action in action.knownRule.map { blocks.contains($0.block) } ?? false }.compactMap(\.knownWeight).max()
        }
        lines = Self.things.map { thing in
            switch worst(thing.blocks) {
            case .now: return .now
            case .soon: return .soon
            default: break
            }
            guard let checkup else { return running ? .running : .unchecked }
            if running, thing.blocks.contains(where: { checkup.state($0) == nil }) { return .running }
            return thing.blocks.allSatisfy(checkup.isDone) ? .clean : .unchecked
        }
        phone = worst([.phone])
    }
}

/// The phone in the middle, and around it what the checkup looks at: the router, the internet, the devices, the tags.
struct CheckupSceneView: View {
    var layout: CheckupSceneLayout
    var running: Bool

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let size = CheckupSceneLayout.size
        GeometryReader { proxy in
            let unit = proxy.size.width / size.width
            ZStack(alignment: .topLeading) {
                if running, !reduceMotion {
                    TimelineView(.animation) { time in
                        Canvas { context, _ in
                            context.scaleBy(x: unit, y: unit)
                            floor.sweep(CheckupSceneLayout.floor, from: 40, to: 190, at: time.date.timeIntervalSinceReferenceDate, in: context)
                        }
                    }
                }
                Canvas { context, _ in
                    context.scaleBy(x: unit, y: unit)
                    draw(in: context)
                }
            }
        }
        .aspectRatio(size.width / size.height, contentMode: .fit)
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity)
    }

    // MARK: Drawing

    private var dark: Bool { scheme == .dark }
    private var floor: StageFloor { StageFloor(dark: dark) }
    private var blue: Color { Color(hex: dark ? 0x9ADDF0 : 0x1E8FBA) }

    private func draw(in context: GraphicsContext) {
        let center = CheckupSceneLayout.floor
        floor.glow(center, 190, 72, StageFloor.white, in: context)
        for (radius, opacity) in [(62.0, 0.34), (112, 0.22), (166, 0.14)] { floor.ring(center, radius, opacity: opacity, in: context) }

        let things = Array(zip(CheckupSceneLayout.things, layout.lines))
        for (thing, line) in things {
            var path = Path()
            path.move(to: CheckupSceneLayout.phone)
            path.addLine(to: thing.point)
            draw(path, line, in: context)
        }

        let phone = UIDevice.current.userInterfaceIdiom == .pad ? DeviceArt.tablet : .phone
        var figures = things.map { thing, line in (art: thing.art, point: thing.point, scale: thing.scale, glow: light(line)) }
        figures.append((phone, CheckupSceneLayout.phone, CheckupSceneLayout.phoneScale, StageFloor.light(layout.phone) ?? StageFloor.cool))
        // Far ones first, so a nearer thing covers them.
        for figure in figures.sorted(by: { $0.point.y < $1.point.y }) {
            floor.stand(figure.art, at: figure.point, scale: figure.scale, glow: figure.glow, in: context)
        }
    }

    private func light(_ line: CheckupSceneLayout.Line) -> Color? {
        switch line {
        case .now: StageFloor.light(.now)
        case .soon: StageFloor.light(.soon)
        case .running, .clean: StageFloor.cool
        case .unchecked: nil
        }
    }

    private func draw(_ path: Path, _ line: CheckupSceneLayout.Line, in context: GraphicsContext) {
        func halo(_ color: Color) {
            var soft = context
            soft.addFilter(.blur(radius: 3))
            soft.stroke(path, with: .color(color), lineWidth: 4)
        }
        switch line {
        case .now:
            let red = floor.ink(.now) ?? .clear
            halo(red.opacity(0.28))
            context.stroke(path, with: .color(red.opacity(0.9)), style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
        case .soon:
            context.stroke(path, with: .color((floor.ink(.soon) ?? .clear).opacity(0.75)), style: StrokeStyle(lineWidth: 1, lineCap: .round))
        case .running, .unchecked:
            context.stroke(path, with: .color(.secondary.opacity(0.45)), style: StrokeStyle(lineWidth: 1, lineCap: .round, dash: [2, 5]))
        case .clean:
            halo(blue.opacity(0.4))
            context.stroke(path, with: .color(blue.opacity(0.9)), lineWidth: 1.3)
        }
    }
}
