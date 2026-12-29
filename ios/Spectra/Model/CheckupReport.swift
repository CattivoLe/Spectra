import Foundation

/// A checkup to hand to someone else, section by section and line by line: CheckupPDF only lays it out on pages. The
/// names of devices and of the network, and every address, are replaced before any text is made from them, never looked
/// for in a finished one. In step with CheckupReport.kt.
nonisolated struct CheckupReport: Equatable, Sendable {
    struct Section: Equatable, Sendable {
        enum Kind: Equatable, Sendable { case header, verdict, fixes, fixed, comparison, checked, unchecked, hidden, footer }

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
    /// The day of the checkup, for the foot of every page.
    var day: String
    var fileName: String
    /// Only for the colour of its card: the words are among the lines.
    var verdict: CheckupVerdict
}

extension CheckupReport {
    /// `comparison` is the one the screen shows. `system` is "iOS 26.3", `version` is the app's.
    init(_ checkup: Checkup, comparison: CheckupComparison?, showsNames: Bool, system: String, version: String,
         locale: Locale = .autoupdatingCurrent, timeZone: TimeZone = .autoupdatingCurrent) {
        let changed = comparison.map { $0.fixed + $0.new + $0.gone } ?? []
        var names = CheckupReportNames(showsNames: showsNames, of: (CheckupRules.visible(checkup) + (checkup.fixed ?? []).map(\.action)).flatMap(\.subjects) + changed.compactMap(\.subject))
        let date = Date.FormatStyle(locale: locale, calendar: locale.calendar, timeZone: timeZone).day().month(.wide).year()
        title = String(localized: "Network and phone checkup")
        day = checkup.finished.formatted(date)
        fileName = Self.fileName(checkup, timeZone: timeZone)
        verdict = CheckupRules.verdict(checkup)

        let header = Section(kind: .header, heading: title, lines: [
            .text(checkup.finished.formatted(date.hour().minute())), names.network(checkup).map(Line.text), .text("\(system) · Spectra \(version)"),
        ].compactMap(\.self))
        let verdict = Section(kind: .verdict, lines: [
            .text(CheckupTexts.verdict(self.verdict)),
            .text(String(localized: "Checked \(checkup.checkedCount) of \(CheckupBlock.allCases.count)")),
        ])
        let fixes = Section(kind: .fixes, heading: String(localized: "What to fix"),
                            lines: CheckupRules.visible(checkup).flatMap { Self.lines($0, place: checkup.knownPlace, &names) })
        let fixed = Section(kind: .fixed, heading: String(localized: "Fixed after the checkup"), lines: (checkup.fixed ?? []).map { fix in
            var action = fix.action
            action.subjects = names.shown(fix.subjects)
            return .item(CheckupTexts.title(action))
        })
        let changes = Section(kind: .comparison, heading: String(localized: "Since the last checkup"),
                              lines: comparison.map { Self.lines($0, &names) { $0.formatted(date) } } ?? [])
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
        sections = [header, verdict, fixes, fixed, changes, checked, unchecked, hidden, footer].filter { !$0.lines.isEmpty }
    }

    private static func lines(_ action: CheckupAction, place: CheckupPlace, _ names: inout CheckupReportNames) -> [Line] {
        guard let rule = action.knownRule, let weight = action.knownWeight else { return [] }
        var shown = action
        shown.subjects = names.shown(action.subjects)
        var lines: [Line] = [.action(weight, word: CheckupTexts.weight(weight), title: CheckupTexts.title(shown))]
        // The title names two devices at most. A tag has nothing more to say.
        if rule.block != .trackers, !shown.subjects.isEmpty, names.showsNames || shown.subjects.count > 2 {
            let devices = shown.subjects.map { CheckupReportNames.withAddress($0) }
            lines.append(.text(String(localized: "Devices: \(devices.joined(separator: ", "))")))
        }
        lines += [.label(String(localized: "Why it matters")), .text(CheckupTexts.why(shown)), .label(String(localized: "How to fix"))]
        return lines + CheckupTexts.steps(shown, place: place).enumerated().map { .step($0.offset + 1, $0.element) }
    }

    /// Empty when there is nothing to compare with.
    private static func lines(_ comparison: CheckupComparison, _ names: inout CheckupReportNames, day: (Date) -> String) -> [Line] {
        guard comparison.isWorthShowing else { return [] }
        let lists = [
            (String(localized: "Fixed"), comparison.fixed, true),
            (String(localized: "checkup.compare.new", defaultValue: "New"), comparison.new, false),
            // The report is of its day, even of the last checkup.
            (CheckupTexts.gone(isCurrent: false), comparison.gone, true),
        ].filter { !$0.1.isEmpty }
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

        /// Behind a Wi‑Fi repeater several devices have one hardware address: another name and another IP address tell them apart.
        func hasHardware(of subject: CheckupSubject) -> Bool {
            compare("mac:", subject) == .same && !(compare("name:", subject) == .other && compare("ip:", subject) == .other)
        }

        /// The maker's name alone may be the neighbour's: the address has to be the same too.
        func hasNameAndAddress(of subject: CheckupSubject) -> Bool {
            compare("mac:", subject) != .other && prints.contains { prints in
                CheckupRules.isSameDevice(subject.prints, prints) && subject.prints.contains { !CheckupRules.isStrong($0) && prints.contains($0) }
            }
        }

        private enum Match { case same, other, unknown }

        /// `unknown` when one of the two has no print of this sort.
        private func compare(_ sort: String, _ subject: CheckupSubject) -> Match {
            let own = Set(prints.joined().filter { $0.hasPrefix(sort) }), theirs = subject.prints.filter { $0.hasPrefix(sort) }
            if own.isEmpty || theirs.isEmpty { return .unknown }
            return own.isDisjoint(with: theirs) ? .other : .same
        }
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
        for (index, subject) in subjects.enumerated() where !isTag[index] {
            known[index] = devices.indices.first { !known.contains($0) && devices[$0].prints.contains(subject.prints) }
        }
        /// Only when they are the only ones for each other: one number too many is better than the name of another device.
        func find(_ isSame: (Device, CheckupSubject) -> Bool) {
            let free = devices.indices.filter { !known.contains($0) }
            let found = subjects.indices.map { index -> Int? in
                guard !isTag[index], known[index] == nil else { return nil }
                let same = free.filter { isSame(devices[$0], subjects[index]) }
                return same.count == 1 ? same[0] : nil
            }
            for (index, device) in found.enumerated() where device != nil && found.count(where: { $0 == device }) == 1 { known[index] = device }
        }
        if ofThen {
            find { $0.hasHardware(of: $1) }
            find { $0.hasNameAndAddress(of: $1) }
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

    /// Nil when there is no name to show and whose network it is comes from a later version.
    func network(_ checkup: Checkup) -> String? {
        var shown = checkup
        shown.network = showsNames ? Self.allowed(checkup.network?.ssid).map { CheckupNetwork(ssid: $0) } : nil
        return shown.network == nil && CheckupPlace(rawValue: checkup.place) == nil ? nil : CheckupTexts.network(shown)
    }

    /// "Example NAS (192.0.2.30)" of a device that is already shown. A name written from the right is closed in signs that
    /// are not seen, or the addresses of a list would go to other names.
    static func withAddress(_ shown: CheckupSubject) -> String {
        let name = shown.name ?? ""
        guard let ip = shown.ip else { return name }
        let isFromTheRight = name.range(of: "[\\p{Bidi_Class=R}\\p{Bidi_Class=AL}]", options: .regularExpression) != nil
        return "\(isFromTheRight ? "\u{2068}\(name)\u{2069}" : name) (\(ip))"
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
        // Sign by sign: a space with an accent over it is a space too.
        let line = text.split(separator: " ").map { String($0) }.joined(separator: " ")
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
