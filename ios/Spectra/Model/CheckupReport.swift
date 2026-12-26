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
        let changed = comparison.map { $0.fixed + $0.new + $0.gone } ?? []
        var names = CheckupReportNames(showsNames: showsNames, of: CheckupRules.visible(checkup).flatMap(\.subjects) + changed.compactMap(\.subject))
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
        shown.subjects = names.shown(action.subjects)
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
            (String(localized: "Fixed"), comparison.fixed, true),
            (String(localized: "checkup.compare.new", defaultValue: "New"), comparison.new, false),
            // The report is of its day, even of the last checkup.
            (CheckupTexts.gone(isCurrent: false), comparison.gone, true),
        ].filter { !$0.1.isEmpty }
        guard comparison.since != nil || !lists.isEmpty else { return [] }
        var lines: [Line] = [.text(CheckupTexts.comparison(comparison, day: day))]
        for (label, changes, ofThen) in lists {
            lines.append(.label(label))
            // Those of one rule together, as in its action: two devices of it are two.
            for rule in CheckupRule.allCases {
                let same = changes.filter { $0.rule == rule }
                lines += same.filter { $0.subject == nil }.map { .item(CheckupTexts.title($0)) }
                lines += names.shown(same.compactMap(\.subject), ofThen: ofThen).map { .item(CheckupTexts.title(CheckupChange(rule: rule, subject: $0))) }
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

/// What the devices and the network are called in one report. A device keeps its number and its name all through it:
/// "Camera 1".
struct CheckupReportNames {
    let showsNames: Bool

    private struct Device {
        /// Every set it was met with: an older checkup may know it by another name or address.
        var prints: [[String]]
        var name: String

        var hardware: Set<String> { Set(prints.joined().filter(Self.isHardware)) }

        nonisolated static func isHardware(_ print: String) -> Bool { print.hasPrefix("mac:") }
    }

    private var devices: [Device] = []
    private var counts: [Kind: Int] = [:]
    /// Names that are shown, in lower case: "Camera 1" may be one, and then it is no number of another device.
    private let used: Set<String>

    /// `subjects` are all the devices the report is about.
    init(showsNames: Bool, of subjects: [CheckupSubject] = []) {
        self.showsNames = showsNames
        used = showsNames ? Set(subjects.filter { !$0.prints.contains(where: CheckupRules.isTag) }.compactMap { Self.allowed($0.name).map(Self.key) }) : []
    }

    /// The same devices, made anew with nothing but what the report may say about them. They are all of one action, so no
    /// two of them are one device, even if the maker gave both the same name. In one checkup a device has one set of
    /// prints; `ofThen` are those of the checkup before, where it may have had another one. Every step is for all of them,
    /// the surest first, or one would take the number and the name of the next.
    mutating func shown(_ subjects: [CheckupSubject], ofThen: Bool = false) -> [CheckupSubject] {
        let isTag = subjects.map { $0.prints.contains(where: CheckupRules.isTag) }
        var known: [Int?] = Array(repeating: nil, count: subjects.count)
        func find(_ isSame: (Device, CheckupSubject) -> Bool) {
            for (index, subject) in subjects.enumerated() where !isTag[index] && known[index] == nil {
                known[index] = devices.indices.first { !known.contains($0) && isSame(devices[$0], subject) }
            }
        }
        find { $0.prints.contains($1.prints) }
        if ofThen {
            find { !$0.hardware.isDisjoint(with: $1.prints) }
            let free = devices.indices.filter { !known.contains($0) }
            let likely = subjects.indices.map { !isTag[$0] && known[$0] == nil ? likely(subjects[$0], among: free) : nil }
            // When two look like one device, neither can be told to be it.
            for (index, device) in likely.enumerated() where device != nil && likely.count(where: { $0 == device }) == 1 { known[index] = device }
        }
        for (index, subject) in subjects.enumerated() where !isTag[index] && known[index] == nil { known[index] = add(subject) }
        return zip(subjects, known).map { subject, index in
            var shown = CheckupSubject(kind: subject.kind, ports: subject.ports, prints: [], weight: subject.weight)
            guard let index else {
                // A kind of tag, not anyone's name for it.
                shown.name = subject.prints.first(where: CheckupRules.isTag).flatMap { CheckupTexts.tag($0) } ?? String(localized: "Tag")
                return shown
            }
            if !devices[index].prints.contains(subject.prints) { devices[index].prints.append(subject.prints) }
            shown.name = devices[index].name
            // Only IPv4: an IPv6 address may have the hardware one in it.
            if showsNames, let ip = subject.ip, parseIP(ip) != nil { shown.ip = ip }
            return shown
        }
    }

    func network(_ checkup: Checkup) -> String {
        var shown = checkup
        shown.network = showsNames ? Self.allowed(checkup.network?.ssid).map { CheckupNetwork(ssid: $0) } : nil
        return CheckupTexts.network(shown)
    }

    /// The only one that `CheckupRules.index` could take for this device, unless their hardware addresses tell them apart:
    /// one number too many is better than the name of another device.
    private func likely(_ subject: CheckupSubject, among free: [Int]) -> Int? {
        let strong = Set(subject.prints.filter(CheckupRules.isStrong))
        let byName = free.filter { devices[$0].prints.contains { !strong.isDisjoint(with: $0) } }
        let same = byName.isEmpty ? free.filter { devices[$0].prints.contains { CheckupRules.isSameDevice(subject.prints, $0) } } : byName
        guard same.count == 1, devices[same[0]].hardware.isEmpty || !subject.prints.contains(where: Device.isHardware) else { return nil }
        return same[0]
    }

    private mutating func add(_ subject: CheckupSubject) -> Int {
        // Counted even when it has a name, so both kinds of report number it the same.
        let kind = Kind(subject.kind)
        var number = counts[kind, default: 0] + 1
        while used.contains(Self.key(kind.label(number))) { number += 1 }
        counts[kind] = number
        devices.append(Device(prints: [subject.prints], name: (showsNames ? Self.allowed(subject.name) : nil) ?? kind.label(number)))
        return devices.count - 1
    }

    // MARK: What a name may be

    /// In one line and without signs that are not seen. Nil when nothing is left, or a hardware address is in it.
    static func allowed(_ name: String?) -> String? {
        guard let name else { return nil }
        let scalars = Array(name.unicodeScalars)
        var text = String.UnicodeScalarView()
        for (index, scalar) in scalars.enumerated() {
            switch scalar.properties.generalCategory {
            case .format: if joinsEmoji(scalars, at: index) { text.append(scalar) }
            case .control, .spaceSeparator, .lineSeparator, .paragraphSeparator: text.append(" ")
            default: text.append(scalar)
            }
        }
        let line = String(text).split(separator: " ").joined(separator: " ")
        return line.isEmpty || hasHardwareAddress(line) ? nil : line
    }

    /// The same for names that look the same.
    private nonisolated static func key(_ name: String) -> String { name.precomposedStringWithCompatibilityMapping.lowercased() }

    private static func joinsEmoji(_ scalars: [Unicode.Scalar], at index: Int) -> Bool {
        func isEmoji(_ scalar: Unicode.Scalar?) -> Bool { scalar.map { $0.properties.isEmoji && !$0.isASCII } ?? false }
        guard scalars[index] == "\u{200D}", index > 0, index + 1 < scalars.count else { return false }
        // A sign for "in colour" may stand between.
        return isEmoji(scalars[..<index].last { $0 != "\u{FE0F}" }) && isEmoji(scalars[index + 1])
    }

    /// Twelve hexadecimal digits, one after another or with any signs between them, or six groups of one or two with the
    /// same signs between them. A digit of any script is a digit, and two letters that look like a colon are signs.
    private static func hasHardwareAddress(_ line: String) -> Bool {
        var plain = ""
        for scalar in line.precomposedStringWithCompatibilityMapping.unicodeScalars {
            if scalar.properties.generalCategory == .decimalNumber, let digit = scalar.properties.numericValue {
                plain += String(Int(digit))
            } else {
                plain.unicodeScalars.append(scalar == "\u{A78F}" || scalar == "\u{02D0}" ? ":" : scalar)
            }
        }
        let digit = "[0-9A-Fa-f]", sign = "[^\\p{L}\\p{N}]"
        return ["\(digit)(?:\(sign)*\(digit)){11}", "\(digit){1,2}(\(sign)+)\(digit){1,2}(?:\\1\(digit){1,2}){4}"]
            .contains { plain.range(of: $0, options: .regularExpression) != nil }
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
