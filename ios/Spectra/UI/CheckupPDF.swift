import CoreText
import UIKit

/// Lays a report out on A4 pages: what stays together, where a page ends, and drawing the lines. The text stays text.
/// Colours and sizes are in step with CheckupPdf.kt.
nonisolated struct CheckupPDF {
    static let page = CGSize(width: 595.2, height: 841.8)
    static let margin: CGFloat = 48
    /// Kept free for the foot of the page.
    private static let footHeight: CGFloat = 24
    private static let textWidth = page.width - 2 * margin

    private let report: CheckupReport
    private let pages: [[Placed]]
    /// This edition's own. Without it the report is made all the same.
    private let icon: CGImage?

    var pageCount: Int { pages.count }

    init(_ report: CheckupReport, icon: CGImage? = UIImage(named: "ReportIcon")?.cgImage) {
        self.report = report
        self.icon = icon
        pages = Self.paginate(report.sections.reduce(into: []) { blocks, section in
            let own = Self.blocks(section, verdict: report.verdict)
            guard section.kind == .footer, var last = blocks.popLast() else { return blocks += own }
            // The last words are never alone on a page, not even after a block that is torn.
            last += own.joined()
            for index in last.indices.suffix(own.joined().count + 1).dropLast() { last[index].keepsNext = true }
            blocks.append(last)
        })
    }

    func data() -> Data {
        let format = UIGraphicsPDFRendererFormat()
        // Nothing about whose phone it is.
        format.documentInfo = [kCGPDFContextTitle as String: report.title, kCGPDFContextCreator as String: "Spectra"]
        let bounds = CGRect(origin: .zero, size: Self.page)
        return UIGraphicsPDFRenderer(bounds: bounds, format: format).pdfData { context in
            for (index, lines) in pages.enumerated() {
                context.beginPage()
                drawHead(isFirst: index == 0, in: context.cgContext)
                Self.drawCard(under: lines, in: context.cgContext)
                for placed in lines {
                    Self.draw(placed.line.text, x: Self.margin + placed.line.indent, baseline: placed.baseline, in: context.cgContext)
                    if placed.line.isUnderlined { Self.drawRule(y: placed.bottom - Self.underRule - Self.rule, in: context.cgContext) }
                }
                drawFoot(number: index + 1, in: context.cgContext)
            }
        }
    }

    // MARK: Head, foot and card

    /// What stands above the text of a page.
    private struct Head {
        var icon: CGFloat
        var name: Style
        var toLine: CGFloat
        var toText: CGFloat

        static let first = Head(icon: 30, name: Style(size: 15, weight: .semibold), toLine: 12, toText: 18)
        static let next = Head(icon: 14, name: Style(size: 10, weight: .semibold), toLine: 8, toText: 14)

        /// Between the icon and the name.
        static let gap: CGFloat = 9
        static let line: CGFloat = 1.5
        /// Where the text begins.
        var bottom: CGFloat { margin + icon + toLine + Head.line + toText }
    }

    /// The line under a heading and over the foot.
    private static let rule: CGFloat = 0.6
    private static let ruleColor = color(0xD5D8DE)
    private static let underRule: CGFloat = 3
    /// From the line over the foot to its baseline.
    private static let footGap: CGFloat = 15

    private func drawHead(isFirst: Bool, in context: CGContext) {
        let head: Head = isFirst ? .first : .next, box = CGRect(x: Self.margin, y: Self.margin, width: head.icon, height: head.icon)
        var x = box.minX
        if let icon {
            context.saveGState()
            let radius = head.icon * 0.225
            context.addPath(CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.clip()
            // Images are drawn from the bottom up. The same one every time, so the file has it once.
            context.translateBy(x: box.minX, y: box.maxY)
            context.scaleBy(x: 1, y: -1)
            context.draw(icon, in: CGRect(origin: .zero, size: box.size))
            context.restoreGState()
            x = box.maxX + Head.gap
        }
        let font = Self.font(head.name), baseline = box.midY + font.capHeight / 2
        Self.draw(Self.line("Spectra", head.name), x: x, baseline: baseline, in: context)
        if !isFirst {
            let title = Self.line(report.title, .running)
            Self.draw(title, x: Self.page.width - Self.margin - Self.size(title).width, baseline: baseline, in: context)
        }

        let line = CGRect(x: Self.margin, y: box.maxY + head.toLine, width: Self.textWidth, height: Head.line)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let gradient = CGGradient(colorsSpace: space, colors: [Self.color(0x5B3FD6), Self.color(0x1FA3C4)] as CFArray, locations: nil) else { return }
        context.saveGState()
        context.clip(to: line)
        context.drawLinearGradient(gradient, start: line.origin, end: CGPoint(x: line.maxX, y: line.minY), options: [])
        context.restoreGState()
    }

    private func drawFoot(number: Int, in context: CGContext) {
        let baseline = Self.page.height - Self.margin
        Self.drawRule(y: baseline - Self.footGap, in: context)
        Self.draw(Self.line(report.day, .foot), x: Self.margin, baseline: baseline, in: context)
        let site = Self.line("veilixlab.com", .foot), page = Self.line(String(localized: "Page \(number) of \(pages.count)"), .foot)
        Self.draw(site, x: (Self.page.width - Self.size(site).width) / 2, baseline: baseline, in: context)
        Self.draw(page, x: Self.page.width - Self.margin - Self.size(page).width, baseline: baseline, in: context)
    }

    private static func drawRule(y: CGFloat, in context: CGContext) {
        context.setFillColor(ruleColor)
        context.fill(CGRect(x: margin, y: y, width: textWidth, height: rule))
    }

    /// What the verdict stands on. The colour only repeats its words, and none of them is green: nothing here promises safety.
    struct Card {
        var bar: CGColor
        var background: CGColor

        fileprivate static let barWidth: CGFloat = 3
        fileprivate static let side: CGFloat = 14
        fileprivate static let edge: CGFloat = 10
        fileprivate static let radius: CGFloat = 6

        init(_ verdict: CheckupVerdict) {
            let (bar, background) = switch verdict {
            case .act: (0xBF1A1A, 0xFBF1F0)
            case .improve: (0x945900, 0xFBF5EA)
            case .incomplete: (0x5C5C66, 0xF3F4F6)
            case .clear: (0x0C6B84, 0xEEF7FA)
            }
            (self.bar, self.background) = (color(bar), color(background))
        }
    }

    private static func drawCard(under lines: [Placed], in context: CGContext) {
        let inside = lines.filter { $0.line.card != nil }
        guard let card = inside.first?.line.card, let top = inside.first?.top, let bottom = inside.last?.bottom else { return }
        let box = CGRect(x: margin, y: top, width: textWidth, height: bottom - top)
        let path = CGMutablePath()
        path.move(to: box.origin)
        path.addArc(tangent1End: CGPoint(x: box.maxX, y: box.minY), tangent2End: CGPoint(x: box.maxX, y: box.maxY), radius: Card.radius)
        path.addArc(tangent1End: CGPoint(x: box.maxX, y: box.maxY), tangent2End: CGPoint(x: box.minX, y: box.maxY), radius: Card.radius)
        path.addLine(to: CGPoint(x: box.minX, y: box.maxY))
        path.closeSubpath()
        context.setFillColor(card.background)
        context.addPath(path)
        context.fillPath()
        context.setFillColor(card.bar)
        context.fill(CGRect(x: box.minX, y: box.minY, width: Card.barWidth, height: box.height))
    }

    private static func color(_ hex: Int) -> CGColor {
        func part(_ shift: Int) -> CGFloat { CGFloat(hex >> shift & 0xFF) / 255 }
        return CGColor(srgbRed: part(16), green: part(8), blue: part(0), alpha: 1)
    }

    // MARK: Lines

    /// One line as it is drawn: a paragraph is already broken into them.
    private struct Line {
        var text: CTLine
        var indent: CGFloat = 0
        var spaceBefore: CGFloat
        var ascent: CGFloat
        var height: CGFloat
        /// Not to be the last on its page.
        var keepsNext: Bool
        /// Free room above and below, on the card or for the line under a heading. Unlike `spaceBefore` it stays at the top of a page.
        var above: CGFloat = 0
        var below: CGFloat = 0
        var card: Card?
        var isUnderlined = false

        var fullHeight: CGFloat { above + height + below }
    }

    private struct Placed {
        var line: Line
        var top: CGFloat

        var baseline: CGFloat { top + line.above + line.ascent }
        var bottom: CGFloat { top + line.fullHeight }
    }

    private struct Style {
        var size: CGFloat
        var weight = UIFont.Weight.regular
        /// Always on white, whatever the phone's appearance.
        var color = Style.ink
        var spaceBefore: CGFloat = 0
        var keepsNext = false

        private static let ink = CGColor(srgbRed: 0.1, green: 0.1, blue: 0.12, alpha: 1)
        private static let grey = CGColor(srgbRed: 0.36, green: 0.36, blue: 0.4, alpha: 1)

        static let title = Style(size: 22, weight: .bold, keepsNext: true)
        static let heading = Style(size: 15, weight: .bold, spaceBefore: 20, keepsNext: true)
        static let about = Style(size: 10.5, color: grey, spaceBefore: 2)
        static let verdict = Style(size: 15, weight: .semibold, spaceBefore: 18, keepsNext: true)
        static let action = Style(size: 12, weight: .semibold, keepsNext: true)
        static let label = Style(size: 10, weight: .semibold, color: grey, spaceBefore: 6, keepsNext: true)
        static let text = Style(size: 10.5, spaceBefore: 3)
        static let note = Style(size: 9.5, color: grey, spaceBefore: 1)
        static let last = Style(size: 9.5, color: grey, spaceBefore: 20)
        static let foot = Style(size: 9, color: grey)
        static let running = Style(size: 9.5, color: grey)

        /// The word says it too: the report may be printed without colour.
        static func urgency(_ weight: CheckupWeight) -> Style {
            let color = switch weight {
            case .now: CGColor(srgbRed: 0.75, green: 0.1, blue: 0.1, alpha: 1)
            case .soon: CGColor(srgbRed: 0.58, green: 0.35, blue: 0, alpha: 1)
            case .tip: grey
            }
            return Style(size: 10, weight: .bold, color: color, spaceBefore: 14, keepsNext: true)
        }
    }

    /// The report is written from the left even where a line begins with a name that is not.
    private static let leftToRight: CTParagraphStyle = {
        var direction = CTWritingDirection.leftToRight
        return withUnsafePointer(to: &direction) { pointer in
            var setting = CTParagraphStyleSetting(spec: .baseWritingDirection, valueSize: MemoryLayout<CTWritingDirection>.size, value: pointer)
            return CTParagraphStyleCreate(&setting, 1)
        }
    }()

    private static func attributed(_ text: String, _ style: Style) -> CFAttributedString {
        NSAttributedString(string: text, attributes: [
            .init(kCTFontAttributeName as String): font(style),
            .init(kCTForegroundColorAttributeName as String): style.color,
            .init(kCTParagraphStyleAttributeName as String): leftToRight,
        ])
    }

    private static func font(_ style: Style) -> UIFont { .monospacedDigitSystemFont(ofSize: style.size, weight: style.weight) }

    private static func line(_ text: String, _ style: Style) -> CTLine { CTLineCreateWithAttributedString(attributed(text, style)) }

    private static func size(_ line: CTLine) -> (width: CGFloat, ascent: CGFloat, height: CGFloat) {
        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        let width = CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
        return (CGFloat(width), ascent, ascent + descent + max(leading, 2))
    }

    /// Broken to the width of the page or of `card`; a word longer than that is broken inside. `mark` is a number or a dot in front:
    /// drawn as one with the first line, so that it is copied with it, and the other lines start under the text. A line
    /// `under` a mark starts there too.
    private static func paragraph(_ text: String, _ style: Style, mark: String = "", under: String = "", card: Card? = nil) -> [Line] {
        let string = attributed(mark + text, style), length = CFAttributedStringGetLength(string)
        let typesetter = CTTypesetterCreateWithAttributedString(string)
        let hanging = mark.isEmpty && under.isEmpty ? 0 : size(line(mark + under, style)).width
        let left = card == nil ? 0 : Card.barWidth + Card.side, right = card == nil ? 0 : Card.side
        var lines: [Line] = [], start = 0
        while start < length {
            let indent = start == 0 && !mark.isEmpty ? 0 : hanging
            let count = max(1, CTTypesetterSuggestLineBreak(typesetter, start, Double(textWidth - left - right - indent)))
            let line = CTTypesetterCreateLine(typesetter, CFRange(location: start, length: count))
            let size = size(line)
            lines.append(Line(text: line, indent: left + indent, spaceBefore: start == 0 ? style.spaceBefore : 0, ascent: size.ascent,
                              height: size.height, keepsNext: style.keepsNext, card: card))
            start += count
        }
        return lines
    }

    /// With a line across the page under its last words.
    private static func heading(_ text: String) -> [Line] {
        var lines = paragraph(text, .heading)
        guard let last = lines.indices.last else { return [] }
        lines[last].isUnderlined = true
        lines[last].below = 2 + rule + underRule
        return lines
    }

    private static func title(_ text: String) -> [Line] {
        var lines = paragraph(text, .title)
        if let last = lines.indices.last { lines[last].below = 3 }
        return lines
    }

    /// All of it on one card, so on one page.
    private static func onCard(_ lines: [Line]) -> [Line] {
        guard let last = lines.indices.last else { return [] }
        var lines = lines
        lines[0].above = Card.edge
        // The space under a line of text is there already.
        lines[last].below = Card.edge - 2
        for index in lines.indices.dropLast() { lines[index].keepsNext = true }
        return lines
    }

    private static func draw(_ line: CTLine, x: CGFloat, baseline: CGFloat, in context: CGContext) {
        // The page is measured from its top, and glyphs from the bottom up.
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        context.textPosition = CGPoint(x: x, y: baseline)
        CTLineDraw(line, context)
    }

    // MARK: Pages

    /// What should not be torn apart: an action whole, a list item with its note, a heading with what comes first under it.
    private static func blocks(_ section: CheckupReport.Section, verdict: CheckupVerdict) -> [[Line]] {
        if section.kind == .verdict {
            let card = Card(verdict)
            let texts = section.lines.compactMap { if case .text(let text) = $0 { text } else { nil } }
            return [onCard(texts.enumerated().flatMap { paragraph($1, $0 == 0 ? .verdict : .text, card: card) })]
        }
        var blocks: [[Line]] = [], start = section.heading.map { section.kind == .header ? title($0) : heading($0) } ?? []
        var isAction = false
        for line in section.lines {
            let lines: [Line]
            var joins = isAction
            switch line {
            case .action(let weight, let word, let title):
                lines = paragraph(word, .urgency(weight)) + paragraph(title, .action)
                (isAction, joins) = (true, false)
            case .text(let text):
                let style: Style = switch section.kind {
                case .header: .about
                case .hidden, .footer: .last
                default: .text
                }
                lines = paragraph(text, style)
            case .label(let text): lines = paragraph(text, .label)
            case .step(let number, let text): lines = paragraph(text, .text, mark: "\(number).  ")
            case .item(let text): lines = paragraph(text, .text, mark: "•  ")
            case .note(let text):
                lines = paragraph(text, .note, under: "•  ")
                joins = true
            }
            if joins || blocks.last?.last?.keepsNext == true, !blocks.isEmpty {
                blocks[blocks.count - 1] += lines
            } else {
                blocks.append(start + lines)
                start = []
            }
        }
        return blocks
    }

    private static func paginate(_ blocks: [[Line]]) -> [[Placed]] {
        let bottom = page.height - margin - footHeight
        var pages: [[Placed]] = [[]], y = Head.first.bottom

        func height(_ lines: ArraySlice<Line>, atTop: Bool) -> CGFloat {
            lines.reduce(0) { $0 + $1.fullHeight + $1.spaceBefore } - (atTop ? lines.first?.spaceBefore ?? 0 : 0)
        }
        func isTop() -> Bool { pages[pages.count - 1].isEmpty }
        func place(_ lines: ArraySlice<Line>) {
            for line in lines {
                if !isTop() { y += line.spaceBefore }
                pages[pages.count - 1].append(Placed(line: line, top: y))
                y += line.fullHeight
            }
        }
        /// Tells whether they were placed: whole, here or on the next page.
        func fit(_ lines: ArraySlice<Line>) -> Bool {
            if y + height(lines, atTop: isTop()) > bottom {
                guard Head.next.bottom + height(lines, atTop: true) <= bottom else { return false }
                pages.append([])
                y = Head.next.bottom
            }
            place(lines)
            return true
        }

        for block in blocks where !fit(block[...]) {
            // Longer than a page: torn between lines, but never right after one that introduces the next.
            var rest = block[...]
            while !rest.isEmpty {
                let end = rest.firstIndex { !$0.keepsNext }.map { $0 + 1 } ?? rest.endIndex
                let head = rest[..<end]
                if !fit(head) { for index in head.indices { _ = fit(head[index...index]) } }
                rest = rest[end...]
            }
        }
        return pages
    }
}

/// The file made for the share sheet. Only one at a time: it goes when the next one is made or a checkup is deleted. Each
/// has a folder of its own with a new name: an app that was given one without names must not find the next one, with
/// names, in the same place.
nonisolated struct CheckupReportFile: Sendable {
    var folder = FileManager.default.temporaryDirectory.appending(path: "checkup-report")

    func write(_ data: Data, name: String) throws -> URL {
        delete()
        do {
            let own = folder.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
            let url = own.appending(path: name)
            // Whole or not at all: without space for it this fails.
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            delete()
            throw error
        }
    }

    func delete() { try? FileManager.default.removeItem(at: folder) }
}
