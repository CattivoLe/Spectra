import CoreText
import UIKit

/// Lays a report out on A4 pages: what stays together, where a page ends, and drawing the lines. The text stays text.
nonisolated struct CheckupPDF {
    static let page = CGSize(width: 595.2, height: 841.8)
    static let margin: CGFloat = 48
    /// Kept free for the foot of the page.
    private static let footHeight: CGFloat = 24

    private let report: CheckupReport
    private let pages: [[Placed]]

    var pageCount: Int { pages.count }

    init(_ report: CheckupReport) {
        self.report = report
        pages = Self.paginate(report.sections.reduce(into: []) { blocks, section in
            let own = Self.blocks(section)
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
                for placed in lines {
                    Self.draw(placed.line.text, x: Self.margin + placed.line.indent, baseline: placed.baseline, in: context.cgContext)
                }
                let foot = Self.page.height - Self.margin
                Self.draw(Self.line(report.date, .foot), x: Self.margin, baseline: foot, in: context.cgContext)
                let number = Self.line(String(localized: "Page \(index + 1) of \(pages.count)"), .foot)
                Self.draw(number, x: Self.page.width - Self.margin - Self.size(number).width, baseline: foot, in: context.cgContext)
            }
        }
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
    }

    private struct Placed {
        var line: Line
        var baseline: CGFloat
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
            .init(kCTFontAttributeName as String): UIFont.monospacedDigitSystemFont(ofSize: style.size, weight: style.weight),
            .init(kCTForegroundColorAttributeName as String): style.color,
            .init(kCTParagraphStyleAttributeName as String): leftToRight,
        ])
    }

    private static func line(_ text: String, _ style: Style) -> CTLine { CTLineCreateWithAttributedString(attributed(text, style)) }

    private static func size(_ line: CTLine) -> (width: CGFloat, ascent: CGFloat, height: CGFloat) {
        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        let width = CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
        return (CGFloat(width), ascent, ascent + descent + max(leading, 2))
    }

    /// Broken to the width of the page; a word longer than that is broken inside. `mark` is a number or a dot in front:
    /// drawn as one with the first line, so that it is copied with it, and the other lines start under the text. A line
    /// `under` a mark starts there too.
    private static func paragraph(_ text: String, _ style: Style, mark: String = "", under: String = "") -> [Line] {
        let string = attributed(mark + text, style), length = CFAttributedStringGetLength(string)
        let typesetter = CTTypesetterCreateWithAttributedString(string)
        let hanging = mark.isEmpty && under.isEmpty ? 0 : size(line(mark + under, style)).width
        var lines: [Line] = [], start = 0
        while start < length {
            let indent = start == 0 && !mark.isEmpty ? 0 : hanging
            let count = max(1, CTTypesetterSuggestLineBreak(typesetter, start, Double(page.width - 2 * margin - indent)))
            let line = CTTypesetterCreateLine(typesetter, CFRange(location: start, length: count))
            let size = size(line)
            lines.append(Line(text: line, indent: indent, spaceBefore: start == 0 ? style.spaceBefore : 0, ascent: size.ascent,
                              height: size.height, keepsNext: style.keepsNext))
            start += count
        }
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
    private static func blocks(_ section: CheckupReport.Section) -> [[Line]] {
        var blocks: [[Line]] = [], start = section.heading.map { paragraph($0, section.kind == .header ? .title : .heading) } ?? []
        var isAction = false
        for (index, line) in section.lines.enumerated() {
            let lines: [Line]
            var joins = isAction
            switch line {
            case .action(let weight, let word, let title):
                lines = paragraph(word, .urgency(weight)) + paragraph(title, .action)
                (isAction, joins) = (true, false)
            case .text(let text):
                let style: Style = switch section.kind {
                case .header: .about
                case .verdict where index == 0: .verdict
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
        var pages: [[Placed]] = [[]], y = margin

        func height(_ lines: ArraySlice<Line>, atTop: Bool) -> CGFloat {
            lines.reduce(0) { $0 + $1.height + $1.spaceBefore } - (atTop ? lines.first?.spaceBefore ?? 0 : 0)
        }
        func isTop() -> Bool { pages[pages.count - 1].isEmpty }
        func place(_ lines: ArraySlice<Line>) {
            for line in lines {
                if !isTop() { y += line.spaceBefore }
                pages[pages.count - 1].append(Placed(line: line, baseline: y + line.ascent))
                y += line.height
            }
        }
        /// Tells whether they were placed: whole, here or on the next page.
        func fit(_ lines: ArraySlice<Line>) -> Bool {
            if y + height(lines, atTop: isTop()) > bottom {
                guard margin + height(lines, atTop: true) <= bottom else { return false }
                pages.append([])
                y = margin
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
