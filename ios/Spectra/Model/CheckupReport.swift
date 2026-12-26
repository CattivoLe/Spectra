import Foundation

/// A checkup to hand to someone else, section by section and line by line: CheckupPDF only lays it out on pages. The
/// names of devices and of the network, and every address, are replaced before any text is made from them, never looked
/// for in a finished one. In step with CheckupReport.kt.
nonisolated struct CheckupReport: Equatable, Sendable {
    struct Section: Equatable, Sendable {
        enum Kind: Equatable, Sendable { case header, verdict, fixes, comparison, checked, unchecked, hidden, footer }

        var kind: Kind
        var heading: String?
        var lines: [Line]
    }

    enum Line: Equatable, Sendable {
        case text(String)
        case action(CheckupWeight, word: String, title: String)
        /// What the lines under it are.
        case label(String)
        case step(Int, String)
        case item(String)
        /// Belongs to the item above it.
        case note(String)
    }

    var sections: [Section]
    /// Of the document, for its properties: nothing in it depends on what was found.
    var title: String
    /// When the checkup ended, for the foot of every page.
    var date: String
    var fileName: String
}

extension CheckupReport {
    /// `comparison` is the one the screen shows. `system` is "iOS 26.3", `version` is the app's.
    init(_ checkup: Checkup, comparison: CheckupComparison?, showsNames: Bool, system: String, version: String,
         locale: Locale = .autoupdatingCurrent, timeZone: TimeZone = .autoupdatingCurrent) {
        var names = CheckupReportNames(showsNames: showsNames)
        let day = Date.FormatStyle(locale: locale, calendar: locale.calendar, timeZone: timeZone).day().month(.wide).year()
        title = String(localized: "Network and phone checkup")
        date = checkup.finished.formatted(day.hour().minute())
        fileName = Self.fileName(checkup, timeZone: timeZone)

        let header = Section(kind: .header, heading: title, lines: [
            .text(date), .text(names.network(checkup)), .text("\(system) · Spectra \(version)"),
        ])
        let verdict = Section(kind: .verdict, lines: [
            .text(CheckupTexts.verdict(CheckupRules.verdict(checkup))),
            .text(String(localized: "Checked \(checkup.checkedCount) of \(CheckupBlock.allCases.count)")),
        ])
        let fixes = Section(kind: .fixes, heading: String(localized: "What to fix"),
                            lines: CheckupRules.visible(checkup).flatMap { Self.lines($0, place: checkup.knownPlace, &names) })
        let changes = Section(kind: .comparison, heading: String(localized: "Since the last checkup"),
                              lines: comparison.map { Self.lines($0, &names) { $0.formatted(day) } } ?? [])
        let checked = Section(kind: .checked, heading: String(localized: "What was checked"),
                              lines: CheckupBlock.allCases.filter(checkup.isDone).flatMap { block in
            [.item(CheckupTexts.block(block))] + CheckupTexts.notes(block, isDone: true).map(Line.note)
        })
        let unchecked = Section(kind: .unchecked, heading: String(localized: "Not checked"), lines: checkup.unchecked.map { block in
            let reason = checkup.state(block)?.why.map(CheckupTexts.reason)
            return .item([CheckupTexts.block(block), reason].compactMap(\.self).joined(separator: ": "))
        })
        let count = CheckupRules.hidden(checkup).count
        let hidden = Section(kind: .hidden, lines: count > 0 ? [.text(String(localized: "Hidden by you: \(count)"))] : [])
        let footer = Section(kind: .footer, lines: [
            .text(String(localized: "Made by the app on this phone from what it can see. It is not a professional assessment.")),
        ])
        sections = [header, verdict, fixes, changes, checked, unchecked, hidden, footer].filter { !$0.lines.isEmpty }
    }

    private static func lines(_ action: CheckupAction, place: CheckupPlace, _ names: inout CheckupReportNames) -> [Line] {
        guard let rule = action.knownRule, let weight = action.knownWeight else { return [] }
        var shown = action
        shown.subjects = action.subjects.map { names.shown($0) }
        var lines: [Line] = [.action(weight, word: CheckupTexts.weight(weight), title: CheckupTexts.title(shown))]
        // The title names two devices at most. A tag has nothing more to say.
        if rule.block != .trackers, !shown.subjects.isEmpty, names.showsNames || shown.subjects.count > 2 {
            let devices = shown.subjects.map { [$0.name, $0.ip.map { "(\($0))" }].compactMap(\.self).joined(separator: " ") }
            lines.append(.text(String(localized: "Devices: \(devices.joined(separator: ", "))")))
        }
        lines += [.label(String(localized: "Why it matters")), .text(CheckupTexts.why(shown)), .label(String(localized: "How to fix"))]
        return lines + CheckupTexts.steps(shown, place: place).enumerated().map { .step($0.offset + 1, $0.element) }
    }

    /// Empty when there is nothing to compare with.
    private static func lines(_ comparison: CheckupComparison, _ names: inout CheckupReportNames, day: (Date) -> String) -> [Line] {
        let lists = [
            (String(localized: "Fixed"), comparison.fixed),
            (String(localized: "checkup.compare.new", defaultValue: "New"), comparison.new),
            // The report is of its day, even of the last checkup.
            (CheckupTexts.gone(isCurrent: false), comparison.gone),
        ].filter { !$0.1.isEmpty }
        guard comparison.since != nil || !lists.isEmpty else { return [] }
        var lines: [Line] = [.text(CheckupTexts.comparison(comparison, day: day))]
        for (label, changes) in lists {
            lines.append(.label(label))
            for var change in changes {
                change.subject = change.subject.map { names.shown($0) }
                lines.append(.item(CheckupTexts.title(change)))
            }
        }
        return lines
    }

    /// The same in every language: "spectra-checkup-20261220-1906.pdf".
    nonisolated static func fileName(_ checkup: Checkup, timeZone: TimeZone = .autoupdatingCurrent) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let time = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: checkup.finished)
        func digits(_ value: Int?, _ count: Int) -> String {
            let text = String(value ?? 0)
            return String(repeating: "0", count: max(0, count - text.count)) + text
        }
        return "spectra-checkup-\(digits(time.year, 4))\(digits(time.month, 2))\(digits(time.day, 2))-\(digits(time.hour, 2))\(digits(time.minute, 2)).pdf"
    }
}

/// What the devices and the network are called in one report. A device keeps its number all through it: "Camera 1".
struct CheckupReportNames {
    let showsNames: Bool

    private var devices: [(prints: [String], label: String)] = []
    private var counts: [Kind: Int] = [:]

    init(showsNames: Bool) { self.showsNames = showsNames }

    /// The same device with nothing but what the report may say about it: no prints, and without names no address.
    mutating func shown(_ subject: CheckupSubject) -> CheckupSubject {
        var shown = subject
        shown.prints = []
        if let tag = subject.prints.first(where: CheckupRules.isTag) {
            // A kind of tag, not anyone's name for it.
            shown.name = CheckupTexts.tag(tag) ?? String(localized: "Tag")
            shown.ip = nil
            return shown
        }
        // Counted even when it has a name, so both kinds of report number it the same.
        let label = label(subject)
        shown.name = showsNames ? Self.allowed(subject.name) ?? label : label
        shown.ip = showsNames ? subject.ip : nil
        return shown
    }

    func network(_ checkup: Checkup) -> String {
        var shown = checkup
        shown.network = showsNames ? Self.allowed(checkup.network?.ssid).map { CheckupNetwork(ssid: $0) } : nil
        return CheckupTexts.network(shown)
    }

    private mutating func label(_ subject: CheckupSubject) -> String {
        if let index = CheckupRules.index(of: subject.prints, in: devices.map(\.prints)) {
            // What it is told by adds up; the address may be another device's in an older checkup.
            devices[index].prints += subject.prints.filter { CheckupRules.isStrong($0) && !devices[index].prints.contains($0) }
            return devices[index].label
        }
        let kind = Kind(subject.kind)
        counts[kind, default: 0] += 1
        let label = kind.label(counts[kind, default: 1])
        devices.append((subject.prints, label))
        return label
    }

    /// Nil when there is no name, or a hardware address is in it: twelve hexadecimal digits, in pairs that `:`, `-` or
    /// `.` may stand between.
    private static func allowed(_ name: String?) -> String? {
        guard let name, !name.allSatisfy(\.isWhitespace) else { return nil }
        let address = "[0-9A-Fa-f]{2}(?:[:.\\-]?[0-9A-Fa-f]{2}){5}"
        return name.range(of: address, options: .regularExpression) == nil ? name : nil
    }

    private enum Kind {
        case camera, router, tv, storage, printer, console, computer, phone, device

        /// `code` is the name of a `DeviceArt`.
        init(_ code: String?) {
            self = switch code {
            case "camera": .camera
            case "router": .router
            case "tv": .tv
            case "storage": .storage
            case "printer": .printer
            case "console": .console
            case "laptop", "desktop": .computer
            case "phone", "tablet": .phone
            default: .device
            }
        }

        func label(_ number: Int) -> String {
            switch self {
            case .camera: String(localized: "Camera \(number)")
            case .router: String(localized: "Router \(number)")
            case .tv: String(localized: "TV \(number)")
            case .storage: String(localized: "Storage \(number)")
            case .printer: String(localized: "Printer \(number)")
            case .console: String(localized: "Game console \(number)")
            case .computer: String(localized: "Computer \(number)")
            case .phone: String(localized: "Phone or tablet \(number)")
            case .device: String(localized: "Device \(number)")
            }
        }
    }
}
