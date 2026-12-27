import Foundation
import PDFKit
import Testing
@testable import Spectra

/// In step with CheckupReportTest.kt.
struct CheckupReportTests {
    private typealias Sample = CheckupSample

    // MARK: What to report about

    private static func device(_ name: String?, _ last: Int, kind: DeviceArt? = nil, ports: [Int]? = nil) -> CheckupSubject {
        let print = name.map { ["name:\($0.lowercased())"] } ?? []
        return CheckupSubject(name: name, ip: "192.0.2.\(last)", kind: kind?.rawValue, ports: ports,
                              prints: [String(format: "mac:AA:BB:CC:00:00:%02X", last)] + print + ["ip:192.0.2.\(last)"], weight: "soon")
    }

    private static func tag(_ print: String, name: String) -> CheckupSubject {
        CheckupSubject(name: name, kind: "tag", prints: [print], weight: "soon")
    }

    static func action(_ rule: CheckupRule, _ subjects: [CheckupSubject] = [], hidden: Bool? = nil, value: String? = nil) -> CheckupAction {
        CheckupAction(rule: rule.rawValue, weight: rule.weight.rawValue, subjects: subjects, hidden: hidden, value: value)
    }

    static func checkup(_ actions: [CheckupAction], except unchecked: [CheckupBlock: CheckupReason] = [:], at time: Int = 1_797_793_500_000,
                                network: CheckupNetwork? = CheckupSample.home, place: CheckupPlace = .own) -> Checkup {
        Checkup(id: "\(time)", startedAt: time, finishedAt: time + 72_000, rules: 1, place: place.rawValue, network: network,
                blocks: Dictionary(uniqueKeysWithValues: Sample.done(except: unchecked).map { ($0.key.rawValue, $0.value) }), actions: actions)
    }

    private static func report(_ checkup: Checkup, after earlier: [Checkup] = [], names: Bool = false, isSeen: ([String]) -> Bool = { _ in true },
                               locale: String = "en_US") -> CheckupReport {
        let comparison = checkup.network?.isRecognisable == true ? CheckupRules.compare(checkup, with: [checkup] + earlier, isSeen: isSeen) : nil
        return CheckupReport(checkup, comparison: comparison, showsNames: names, system: "OS 0", version: "0.0.0",
                             locale: Locale(identifier: locale), timeZone: .gmt)
    }

    private static let camera = device("Porch Example", 20, kind: .camera)
    private static let console = device("Example Console", 40, kind: .console)
    private static let storage = device("Example NAS", 30, kind: .storage, ports: [445])
    private static let laptop = device("Mara's Laptop", 21, kind: .laptop, ports: [445])
    private static let nameless = device(nil, 31, ports: [1883])

    /// Everything a report has a place for, and the checkup before it.
    private static let full = checkup([
        action(.internetDanger, [camera]),
        action(.trackerFollows, [tag("kind:other:mara's keys", name: "Mara's Keys")], value: "14"),
        action(.newDevice, [console]),
        action(.dataServices, [storage, laptop, nameless]),
        action(.telnet, [console], hidden: true),
        action(.trackerNearby, [tag("kind:tile", name: "Mara's Bag"), tag("kind:other:x", name: "Mara's Car")], value: "tile"),
    ], except: [.dns: .timedOut])
    private static let before = checkup([
        action(.adb, [device("Old Porch Name", 20, kind: .camera), device("Example TV", 60, kind: .tv)]),
        action(.ftp, [device("Example Printer", 50, kind: .printer)]),
    ], at: 1_795_201_500_000)

    private nonisolated static func isSeen(_ prints: [String]) -> Bool { !prints.contains("ip:192.0.2.50") }

    /// Every name and address of the checkups, as they are and as they could slip through.
    private static func secrets(_ checkups: [Checkup]) -> [String] {
        var all: Set<String> = []
        for checkup in checkups {
            if let network = checkup.network { all.formUnion([network.ssid, network.gateway, network.subnet].compactMap(\.self)) }
            for subject in checkup.actions.flatMap(\.subjects) + (checkup.unseen ?? []).map({ CheckupSubject(prints: $0, weight: "") }) {
                all.formUnion([subject.name, subject.ip].compactMap(\.self))
                all.formUnion(subject.prints.filter { $0 != "kind:tile" && $0 != "kind:other:x" }.map { String($0.drop { $0 != ":" }.dropFirst()) })
            }
        }
        return Array(all)
    }

    private static func leaks(_ secrets: [String], in texts: [String]) -> [String] {
        func plain(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }
        return secrets.filter { secret in
            texts.contains { $0.localizedCaseInsensitiveContains(secret) || plain($0).contains(plain(secret)) }
        }
    }

    // MARK: Order

    @Test func sectionsGoInOrder() {
        let report = Self.report(Self.full, after: [Self.before], isSeen: Self.isSeen)
        #expect(report.sections.map(\.kind) == [.header, .verdict, .fixes, .comparison, .checked, .unchecked, .hidden, .footer])
        #expect(report.sections.compactMap(\.heading) == [
            String(localized: "Network and phone checkup"), String(localized: "What to fix"), String(localized: "Since the last checkup"),
            String(localized: "What was checked"), String(localized: "Not checked"),
        ])
        // The system puts a narrow space before "PM".
        let date = report.sections[0].lines.first?.text ?? ""
        #expect(date.replacing("\u{202F}", with: " ") == "December 20, 2026 at 7:06 PM")
        // At the foot of a page there is only the day.
        #expect(report.day == "December 20, 2026")
        #expect(report.sections[0].lines == [.text(date), .text(String(localized: "Home network")), .text("OS 0 · Spectra 0.0.0")])
        #expect(report.sections[1].lines == [.text(CheckupTexts.verdict(.act)), .text(String(localized: "Checked \(6) of \(7)"))])
        let titles = report.sections[2].lines.compactMap { if case .action(let weight, _, _) = $0 { weight } else { nil } }
        #expect(titles == [.now, .now, .soon, .soon, .tip])
        let checked = report.sections[4].lines
        #expect(checked.count { if case .item = $0 { true } else { false } } == 6)
        #expect(checked.contains(.note(CheckupTexts.notes(.forwarding, isDone: true)[0])))
        #expect(CheckupTexts.notes(.trackers, isDone: true).allSatisfy { checked.contains(.note($0)) })
        #expect(report.sections[5].lines == [.item("\(CheckupTexts.block(.dns)): \(CheckupTexts.reason(.timedOut))")])
        #expect(report.sections[6].lines == [.text(String(localized: "Hidden by you: \(1)"))])
    }

    @Test func anActionSaysWhatWhyAndHow() {
        let lines = Self.report(Self.checkup([Self.action(.internetDanger, [Self.camera])])).sections[2].lines
        var shown = Self.action(.internetDanger, [Self.camera])
        shown.subjects[0].name = String(localized: "Camera \(1)")
        #expect(lines == [
            .action(.now, word: CheckupTexts.weight(.now), title: CheckupTexts.title(shown)),
            .label(String(localized: "Why it matters")), .text(CheckupTexts.why(shown)), .label(String(localized: "How to fix")),
        ] + CheckupTexts.steps(shown, place: .own).enumerated().map { .step($0.offset + 1, $0.element) })
    }

    @Test func everyActionIsThereNotOnlyFive() {
        let rules: [CheckupRule] = [.internetDanger, .adb, .telnet, .guestShares, .redis, .newDevice, .ftp, .camera, .routerUpnp, .dnsInvents]
        let report = Self.report(Self.checkup(rules.map { Self.action($0, $0.block == .devices ? [Self.camera] : []) }))
        #expect(report.sections[2].lines.count { if case .action = $0 { true } else { false } } == 10)
    }

    @Test func emptySectionsAreLeftOut() {
        let report = Self.report(Self.checkup([]))
        #expect(report.sections.map(\.kind) == [.header, .verdict, .checked, .footer])
        let nothing = Self.report(Self.checkup([], except: Dictionary(uniqueKeysWithValues: CheckupBlock.allCases.map { ($0, .stopped) })))
        #expect(nothing.sections.map(\.kind) == [.header, .verdict, .unchecked, .footer])
    }

    // MARK: Names

    @Test func withoutNamesNothingTellsWhoseItIs() {
        let checkups = [Self.full, Self.before], secrets = Self.secrets(checkups)
        #expect(secrets.count > 25)
        let report = Self.report(Self.full, after: [Self.before], isSeen: Self.isSeen)
        #expect(Self.leaks(secrets, in: report.texts) == [])
        // The check itself finds what is there.
        #expect(Self.leaks(secrets, in: Self.report(Self.full, names: true).texts).contains("Porch Example"))
    }

    @Test func withoutNamesDevicesAreToldByKindAndNumber() {
        let text = Self.report(Self.full, after: [Self.before], isSeen: Self.isSeen).texts.joined(separator: "\n")
        for label in [String(localized: "Camera \(1)"), String(localized: "Game console \(1)"), String(localized: "Storage \(1)"),
                      String(localized: "Computer \(1)"), String(localized: "Device \(1)"), String(localized: "Printer \(1)"), String(localized: "TV \(1)")] {
            #expect(text.contains(label))
        }
        // A camera of the last checkup under another name is the same camera.
        #expect(!text.contains(String(localized: "Camera \(2)")))
    }

    @Test(arguments: [(DeviceArt.camera, "Camera 1"), (.router, "Router 1"), (.tv, "TV 1"), (.storage, "Storage 1"), (.printer, "Printer 1"),
                      (.console, "Game console 1"), (.laptop, "Computer 1"), (.desktop, "Computer 1"), (.phone, "Phone or tablet 1"),
                      (.tablet, "Phone or tablet 1"), (.watch, "Device 1"), (.hub, "Device 1"), (.unknown, "Device 1")])
    func everyKindHasItsWord(kind: DeviceArt, english: String) {
        var names = CheckupReportNames(showsNames: false)
        let key = english.replacing(" 1", with: " %lld")
        #expect(names.shown([Self.device("Example", 20, kind: kind)])[0].name == String(format: Bundle.main.localizedString(forKey: key, value: key, table: nil), 1))
    }

    @Test func oneDeviceKeepsItsNumber() {
        var names = CheckupReportNames(showsNames: false)
        func name(_ subject: CheckupSubject) -> String { names.shown([subject], ofThen: true)[0].name ?? "" }
        let first = Self.device("Example A", 20, kind: .camera), second = Self.device("Example B", 21, kind: .camera)
        #expect([first, second, first].map(name) == [1, 2, 1].map { String(localized: "Camera \($0)") })
        // Another address and kind, one more name, the same hardware address.
        var moved = Self.device("Example C", 20)
        moved.prints.append("name:example a")
        moved.prints[2] = "ip:192.0.2.90"
        #expect(name(moved) == String(localized: "Camera \(1)"))
        // Nothing but an address: it is enough.
        #expect(name(CheckupSubject(ip: "192.0.2.21", prints: ["ip:192.0.2.21"], weight: "tip")) == String(localized: "Camera \(2)"))
        // Known by its other name and address now.
        #expect(name(CheckupSubject(name: "Example C", ip: "192.0.2.90", prints: ["name:example c", "ip:192.0.2.90"], weight: "tip")) == String(localized: "Camera \(1)"))
        #expect(name(Self.device("Example D", 22, kind: .camera)) == String(localized: "Camera \(3)"))
    }

    /// Two of a kind may answer to the name their maker gave them.
    @Test func twoDevicesOfOneActionAreTwo() {
        for showsNames in [false, true] {
            var names = CheckupReportNames(showsNames: showsNames)
            let first = Self.device(nil, 20, kind: .camera), second = Self.device(nil, 21, kind: .camera)
            let twins = [first, second].map { camera in
                var camera = camera
                camera.prints.insert("name:ipcam", at: 1)
                return camera
            }
            let both = [1, 2].map { String(localized: "Camera \($0)") }
            #expect(names.shown(twins).map(\.name) == both)
            #expect(names.shown(twins.reversed()).map(\.name) == both.reversed())
            #expect(names.shown([twins[1]]).map(\.name) == [both[1]])
        }
    }

    /// Both have the maker's name among their prints, and Telnet is open only on the second one: it is not the first.
    @Test(arguments: [false, true], [false, true])
    func aDeviceDoesNotTakeTheNameOfAnother(showsNames: Bool, isReversed: Bool) {
        let cameras = [("Hall camera", 20), ("Yard camera", 21)].map { name, last in
            var camera = Self.device(name, last, kind: .camera)
            camera.prints.insert("name:ipcam", at: 1)
            return camera
        }
        let both = isReversed ? cameras.reversed() : cameras
        let titles = Self.report(Self.checkup([Self.action(.telnet, [cameras[1]]), Self.action(.camera, both)]), names: showsNames)
            .sections[2].lines.compactMap { if case .action(_, _, let title) = $0 { title } else { nil } }
        // The one with Telnet comes first in the report, so it is the first.
        func name(_ camera: CheckupSubject) -> String {
            showsNames ? camera.name! : String(localized: "Camera \(camera == cameras[1] ? 1 : 2)")
        }
        var shown = both.map { CheckupSubject(name: name($0), prints: [], weight: "") }
        #expect(titles.last == CheckupTexts.title(.camera, shown, value: nil))
        shown = [CheckupSubject(name: name(cameras[1]), prints: [], weight: "")]
        #expect(titles.first == CheckupTexts.title(.telnet, shown, value: nil))
    }

    /// The first one has another address now, and the second is known for certain: the first may not take its place.
    @Test(arguments: [false, true])
    func whatIsCertainGoesFirst(isReversed: Bool) {
        var names = CheckupReportNames(showsNames: false)
        func camera(_ mac: Int, _ last: Int) -> CheckupSubject {
            CheckupSubject(ip: "192.0.2.\(last)", kind: "camera", prints: ["mac:AA:BB:CC:00:00:0\(mac)", "name:ipcam", "ip:192.0.2.\(last)"], weight: "soon")
        }
        _ = names.shown([camera(1, 20), camera(2, 21)])
        let then = [camera(2, 90), camera(1, 20)], numbers = [2, 1].map { String(localized: "Camera \($0)") }
        #expect(names.shown(isReversed ? then.reversed() : then, ofThen: true).map(\.name) == (isReversed ? numbers.reversed() : numbers))
    }

    /// A camera of the last checkup, when the only thing in common is the name its maker gave it.
    @Test func aDeviceOfThenIsNotTakenForAnother() {
        func camera(_ name: String, _ prints: String...) -> CheckupSubject {
            CheckupSubject(name: name, kind: "camera", prints: prints + ["name:ipcam"], weight: "soon")
        }
        func then(_ camera: [CheckupSubject], after now: [CheckupSubject]) -> [String?] {
            var names = CheckupReportNames(showsNames: true, of: now + camera)
            _ = names.shown(now)
            return names.shown(camera, ofThen: true).map(\.name)
        }
        let hall = camera("Hall", "mac:AA:BB:CC:00:00:01", "ip:192.0.2.20"), yard = camera("Yard", "mac:AA:BB:CC:00:00:02", "ip:192.0.2.21")
        // Another address and name, the same hardware one.
        #expect(then([camera("Old yard", "mac:AA:BB:CC:00:00:02", "ip:192.0.2.90")], after: [hall, yard]) == ["Yard"])
        // The hardware addresses differ.
        #expect(then([yard], after: [hall]) == ["Yard"])
        // Without one the address has to be the same, and there has to be one such device.
        let old = camera("Old", "ip:192.0.2.90"), here = camera("Old", "ip:192.0.2.20")
        #expect(then([old], after: [hall]) == ["Old"])
        #expect(then([here], after: [hall, yard]) == ["Hall"])
        #expect(then([here, old], after: [hall]) == ["Hall", "Old"])
        #expect(then([here], after: [hall, camera("Twin", "mac:AA:BB:CC:00:00:03", "ip:192.0.2.20")]) == ["Old"])
        #expect(then([here, camera("Older", "ip:192.0.2.20", "name:older")], after: [hall]) == ["Old", "Older"])
        // Two of now have one hardware address and one name: there is no telling which.
        let both = [hall, camera("Yard", "mac:AA:BB:CC:00:00:01", "ip:192.0.2.21")]
        let moved = camera("Old", "mac:AA:BB:CC:00:00:01", "ip:192.0.2.90")
        #expect(then([moved], after: both) == ["Old"])
        #expect(then([moved], after: both.reversed()) == ["Old"])
        // One of them is at the same address.
        #expect(then([camera("Old", "mac:AA:BB:CC:00:00:01", "ip:192.0.2.21")], after: both) == ["Yard"])
    }

    /// A Wi‑Fi repeater gives everything behind it one hardware address.
    @Test func devicesBehindARepeaterAreNotOne() {
        func camera(_ name: String?, _ last: Int, _ mac: Int = 1) -> CheckupSubject {
            CheckupSubject(name: name, kind: "camera", prints: ["mac:AA:BB:CC:00:00:0\(mac)"] + (name.map { ["name:\($0.lowercased())"] } ?? []) + ["ip:192.0.2.\(last)"], weight: "soon")
        }
        func then(_ camera: [CheckupSubject], after now: [CheckupSubject]) -> [String?] {
            var names = CheckupReportNames(showsNames: true, of: now + camera)
            _ = names.shown(now)
            return names.shown(camera, ofThen: true).map(\.name)
        }
        let hall = camera("Hall", 20), yard = camera("Yard", 21)
        // Another name and another address: another device.
        #expect(then([camera("Old", 50)], after: [hall]) == ["Old"])
        #expect(then([camera("A", 50), camera("B", 51)], after: [hall]) == ["A", "B"])
        // One of the two is enough, and so is a name that is not known.
        #expect(then([camera("Old", 20)], after: [hall]) == ["Hall"])
        #expect(then([camera("Hall", 50)], after: [hall]) == ["Hall"])
        #expect(then([camera(nil, 50)], after: [hall]) == ["Hall"])
        for now in [[hall, yard], [yard, hall]] { #expect(then([camera("Old", 21)], after: now) == ["Yard"]) }
    }

    /// Both could be meant by the hardware address, so the name and the address decide: the same hardware is not in the way.
    @Test func theSameHardwareIsNotInTheWayOfTheLastStep() {
        func camera(_ name: String, _ last: Int) -> CheckupSubject {
            CheckupSubject(name: name, kind: "camera", prints: ["mac:AA:BB:CC:00:00:01", "name:ipcam", "ip:192.0.2.\(last)"], weight: "soon")
        }
        for isReversed in [false, true] {
            let now = [camera("Hall", 20), camera("Yard", 21)]
            var names = CheckupReportNames(showsNames: true)
            _ = names.shown(isReversed ? now.reversed() : now)
            var old = camera("Old", 21)
            old.prints.append("name:old")
            #expect(names.shown([old], ofThen: true).map(\.name) == ["Yard"])
        }
    }

    /// No hardware addresses, as is usual on an iPhone, and one name from the maker. FTP was open on the one, Telnet still
    /// is on the other: what is fixed is not the other's.
    @Test(arguments: [false, true], [false, true])
    func whatIsFixedIsNotTheNeighbours(showsNames: Bool, isReversed: Bool) {
        func camera(_ name: String, _ last: Int) -> CheckupSubject {
            CheckupSubject(name: name, ip: "192.0.2.\(last)", kind: "camera", prints: ["name:ipcam", "ip:192.0.2.\(last)"], weight: "now")
        }
        let hall = camera("Hall camera", 20), yard = camera("Yard camera", 21), both = isReversed ? [yard, hall] : [hall, yard]
        func fixed(_ before: [CheckupAction]) -> [CheckupReport.Line]? {
            Self.report(Self.checkup([Self.action(.telnet, [yard])]), after: [Self.checkup(before, at: 1_000)], names: showsNames)
                .sections.first { $0.kind == .comparison }?.lines.filter { if case .item = $0 { true } else { false } }
        }
        func line(_ rule: CheckupRule, _ camera: CheckupSubject) -> CheckupReport.Line {
            let name = showsNames ? camera.name : String(localized: "Camera \(camera == yard ? 1 : 2)")
            return .item(CheckupTexts.title(rule, [CheckupSubject(name: name, prints: [], weight: "")], value: nil))
        }
        #expect(fixed([Self.action(.ftp, [hall]), Self.action(.telnet, [yard])]) == [line(.ftp, hall)])
        #expect(fixed([Self.action(.ftp, both), Self.action(.telnet, [yard])]) == both.map { line(.ftp, $0) })
    }

    @Test func aNumberThatIsSomeonesNameIsSkipped() {
        let first = String(localized: "Camera \(1)"), second = String(localized: "Camera \(2)")
        let subjects = [Self.device(nil, 20, kind: .camera), Self.device(first.uppercased(), 21, kind: .tv)]
        var names = CheckupReportNames(showsNames: true, of: subjects)
        #expect(names.shown(subjects).map(\.name) == [second, first.uppercased()])
        // Not shown, so not in the way.
        names = CheckupReportNames(showsNames: false, of: subjects)
        #expect(names.shown(subjects).first?.name == first)
        let report = Self.report(Self.checkup([Self.action(.ftp, [subjects[0]]), Self.action(.telnet, [subjects[1]])]), names: true)
        #expect(report.texts.contains(String(localized: "Devices: \("\(second) (192.0.2.20)")")))
        // Even when that name is only in the comparison.
        let before = Self.checkup([Self.action(.telnet, [subjects[1]])], at: 1_000)
        let compared = Self.report(Self.checkup([Self.action(.ftp, [subjects[0]])]), after: [before], names: true)
        #expect(compared.texts.contains(String(localized: "Devices: \("\(second) (192.0.2.20)")")))
        #expect(compared.sections.first { $0.kind == .comparison }?.lines.contains(
            .item(CheckupTexts.title(.telnet, [CheckupSubject(name: first.uppercased(), prints: [], weight: "")], value: nil))) == true)
    }

    @Test(arguments: [("בית", true), ("Cam دار", true), ("Example", false), ("Дача 1", false)])
    func aNameFromTheRightIsClosedBeforeItsAddress(name: String, isClosed: Bool) {
        let shown = CheckupSubject(name: name, ip: "192.0.2.20", prints: [], weight: "")
        #expect(CheckupReportNames.withAddress(shown) == (isClosed ? "\u{2068}\(name)\u{2069} (192.0.2.20)" : "\(name) (192.0.2.20)"))
        #expect(CheckupReportNames.withAddress(CheckupSubject(name: name, prints: [], weight: "")) == name)
    }

    @Test func withNamesADeviceHasOneName() {
        var names = CheckupReportNames(showsNames: true)
        #expect(names.shown([Self.device("Example Now", 20)])[0].name == "Example Now")
        #expect(names.shown([Self.device("Example Then", 20)], ofThen: true)[0].name == "Example Now")
        #expect(names.shown([Self.device(" \n", 21)])[0].name == String(localized: "Device \(2)"))
        #expect(names.shown([Self.device("Example\nTwo\tLines", 22)])[0].name == "Example Two Lines")
    }

    @Test func onlyIPv4IsAnAddressToShow() {
        var names = CheckupReportNames(showsNames: true), device = Self.device("Example", 20)
        #expect(names.shown([device])[0].ip == "192.0.2.20")
        device.ip = "fe80::a8bb:ccff:fe00:2"
        #expect(names.shown([device])[0].ip == nil)
    }

    @Test func tagsAreCalledByTheirKind() {
        for showsNames in [false, true] {
            var names = CheckupReportNames(showsNames: showsNames)
            #expect(names.shown([Self.tag("kind:tile", name: "Mara's Bag")])[0].name == "Tile")
            #expect(names.shown([Self.tag("kind:findMy", name: "Mara's Bag")])[0].name == TrackerAssessment.Kind.findMy.label)
            #expect(names.shown([Self.tag("kind:other:mara's keys", name: "Mara's Keys")])[0].name == String(localized: "Tag"))
        }
    }

    @Test func withNamesDevicesHaveNamesAndAddresses() {
        let report = Self.report(Self.full, after: [Self.before], names: true, isSeen: Self.isSeen)
        #expect(report.sections[0].lines[1] == .text("Example Home"))
        let device = String(localized: "Device \(1)")
        #expect(report.texts.contains(String(localized: "Devices: \("Example NAS (192.0.2.30), Mara's Laptop (192.0.2.21), \(device) (192.0.2.31)")")))
        #expect(report.texts.contains(String(localized: "Devices: \("Porch Example (192.0.2.20)")")))
        #expect(!report.texts.contains { $0.contains("Mara's Keys") || $0.contains("192.0.2.0/24") })
    }

    @Test func devicesAreListedWithoutNamesOnlyWhenTheTitleIsShort() {
        func list(_ count: Int) -> String? {
            let subjects = (0..<count).map { Self.device("Example \($0)", 20 + $0, kind: .camera) }
            return Self.report(Self.checkup([Self.action(.ftp, subjects)])).texts.first { $0.hasPrefix(String(localized: "Devices: \("")")) }
        }
        #expect(list(1) == nil)
        #expect(list(2) == nil)
        let all = (1...3).map { String(localized: "Camera \($0)") }.joined(separator: ", ")
        #expect(list(3) == String(localized: "Devices: \(all)"))
    }

    /// Hardware addresses are never there, not even inside a name.
    @Test(arguments: ["AA:BB:CC:00:00:02", "Cam aa-bb-cc-00-00-02", "AABB.CC00.0002", "camera_AABBCC000002", "xAA:BB:CC:00:00:02x",
                      "AA_BB_CC_00_00_02", "Cam AA BB CC 00 00 02", "AA‑BB‑CC‑00‑00‑02", "AA:BB:CC\n00:00:02",
                      "AA: BB: CC: 00: 00: 02", "Cam AA - BB - CC - 00 - 00 - 02", "AA:BB:CC:0:0:2", "cam a-b-c-0-0-2", "ＡＡ：ＢＢ：ＣＣ：００：００：０２",
                      "AA:BB:CC:٠٠:٠٠:٠٢", "AAꞏBBꞏCCꞏ0ꞏ0ꞏ2", "AAːBBːCCː00ː00ː02", "AA:BB:\u{200B}CC:00\u{2060}:00:02", "AABB\u{202E}CC000002"])
    func addressInsideANameHidesTheName(name: String) {
        let home = CheckupNetwork(ssid: name, gateway: "AA:BB:CC:00:00:01", subnet: "192.0.2.0/24")
        let action = Self.action(.ftp, [Self.device(name, 2, kind: .camera), Self.device("Example", 3)])
        let report = Self.report(Self.checkup([action], network: home), after: [Self.checkup([Self.action(.adb, action.subjects)], at: 1_000, network: home)],
                                 names: true)
        #expect(report.sections[0].lines[1] == .text(String(localized: "Home network")))
        #expect(report.texts.contains { $0.contains(String(localized: "Camera \(1)")) })
        #expect(Self.leaks(["AABBCC000002", "AABBCC000001", name], in: report.texts) == [])
        #expect(report.texts.contains { $0.contains("Example") })
    }

    @Test(arguments: [
        ("Exam\u{202E}ple", "Example"), ("\u{FEFF}Example\u{00A0}\u{2028} Two", "Example Two"), ("\u{200B}", nil), (" \u{2060}\n\u{200D}", nil), ("", nil),
        // The joiner stays only where it makes one picture of several.
        ("Home 👨‍👩‍👧 ❤️‍🔥", "Home 👨‍👩‍👧 ❤️‍🔥"), ("Exam\u{200D}ple", "Example"), ("Example  \u{301}Two", "Example \u{301}Two"), ("Example™ ½", "Example™ ½"), ("👧\u{200D}", "👧"),
    ] as [(String, String?)])
    func whatIsNotSeenIsNotKept(name: String, expected: String?) {
        #expect(CheckupReportNames.allowed(name).map { Array($0.unicodeScalars) } == expected.map { Array($0.unicodeScalars) })
    }

    @Test(arguments: ["AA:BB:CC", "Example 192.0.2.200", "Camera 2026", "1.2.3.4.5", "Дача 2026"])
    func otherNamesAreKept(name: String) {
        var names = CheckupReportNames(showsNames: true)
        #expect(names.shown([Self.device(name, 2)])[0].name == name)
    }

    @Test func networkIsNamedByWhoseItIs() {
        func network(_ place: CheckupPlace, _ network: CheckupNetwork?, names: Bool) -> CheckupReport.Line {
            Self.report(Self.checkup([], network: network, place: place), names: names).sections[0].lines[1]
        }
        // A place from a later version: nothing is said about it, but the name is still known.
        var odd = Self.checkup([])
        odd.place = "moon"
        #expect(Self.report(odd).sections[0].lines.map(\.text).last == "OS 0 · Spectra 0.0.0")
        #expect(Self.report(odd).sections[0].lines.count == 2)
        #expect(Self.report(odd, names: true).sections[0].lines[1] == .text("Example Home"))
        #expect(network(.own, Sample.home, names: false) == .text(String(localized: "Home network")))
        #expect(network(.foreign, Sample.home, names: false) == .text(String(localized: "Someone else's network")))
        #expect(network(.none, nil, names: true) == .text(String(localized: "No network")))
        #expect(network(.own, CheckupNetwork(gateway: "AA:BB:CC:00:00:01"), names: true) == .text(String(localized: "Home network")))
    }

    // MARK: Comparison

    @Test func changesAreListed() throws {
        let report = Self.report(Self.full, after: [Self.before], isSeen: Self.isSeen)
        let lines = try #require(report.sections.first { $0.kind == .comparison }).lines
        #expect(lines.first == .text(String(localized: "Since the last checkup (\("November 20, 2026")): \(2) fixed, \(5) new")))
        #expect(lines.compactMap { if case .label(let text) = $0 { text } else { nil } } == [
            String(localized: "Fixed"), String(localized: "checkup.compare.new", defaultValue: "New"), String(localized: "Not on the network then"),
        ])
        #expect(lines.last == .item(String(localized: "Replace FTP on “\(String(localized: "Printer \(1)"))”: its password is sent in the clear")))
    }

    /// Not in what there is to fix, so the comparison is the first to number them.
    @Test func twoDevicesOfOneChangeAreTwo() {
        let twins = [20, 21].map { last in
            var camera = Self.device(nil, last, kind: .camera)
            camera.prints.insert("name:ipcam", at: 1)
            return camera
        }
        let lines = Self.report(Self.checkup([]), after: [Self.checkup([Self.action(.telnet, twins)], at: 1_000)])
            .sections.first { $0.kind == .comparison }?.lines
        #expect(lines?.suffix(2) == [1, 2].map { .item(String(localized: "Turn off Telnet on “\(String(localized: "Camera \($0)"))”")) })
    }

    @Test func nothingToCompareWithIsNoSection() {
        #expect(!Self.report(Self.full).sections.contains { $0.kind == .comparison })
        let unknown = Self.checkup([], network: CheckupNetwork(subnet: "192.0.2.0/24"))
        #expect(!Self.report(unknown, after: [Self.before]).sections.contains { $0.kind == .comparison })
    }

    @Test func noChangesIsOneLine() {
        let report = Self.report(Self.checkup([]), after: [Self.checkup([], at: 1_795_201_500_000)])
        #expect(report.sections.first { $0.kind == .comparison }?.lines == [.text(String(localized: "No changes since \("November 20, 2026")"))])
    }

    @Test func firstCheckupOfANetworkSaysWhatChangedInThePhone() {
        let elsewhere = Self.checkup([Self.action(.screenLockOff)], at: 1_000, network: CheckupNetwork(ssid: "Example Cafe"), place: .foreign)
        let lines = Self.report(Self.checkup([]), after: [elsewhere]).sections.first { $0.kind == .comparison }?.lines
        #expect(lines == [.text(String(localized: "First checkup of this network. Apart from it: \(1) fixed, \(0) new")),
                          .label(String(localized: "Fixed")), .item(String(localized: "Set a passcode on this phone"))])
    }

    // MARK: Old and odd ones

    @Test func anOldCheckupKeepsWhatWasHiddenThen() {
        let old = Self.checkup([Self.action(.telnet, [Self.camera], hidden: true), Self.action(.routerHttp)])
        let report = Self.report(old, after: [Self.full])
        #expect(report.sections[1].lines[0] == .text(CheckupTexts.verdict(.clear)))
        #expect(report.texts.contains(String(localized: "Hidden by you: \(1)")))
        #expect(!report.texts.contains { $0.contains("Telnet") })
    }

    @Test func unknownCodesAreSkipped() {
        var odd = Self.checkup([Self.action(.ftp, [Self.camera]), CheckupAction(rule: "alien", weight: "now", subjects: [Self.console])])
        odd.actions.append(CheckupAction(rule: "telnet", weight: "huge", subjects: [Self.console], hidden: true))
        odd.blocks["smell"] = .done
        odd.blocks["dns"] = CheckupBlockState(state: "unchecked", reason: "mood")
        odd.blocks["trackers"] = nil
        let report = Self.report(odd)
        #expect(report.sections.map(\.kind) == [.header, .verdict, .fixes, .checked, .unchecked, .footer])
        #expect(report.sections[4].lines == [.item(CheckupTexts.block(.dns)), .item(CheckupTexts.block(.trackers))])
        #expect(!report.texts.contains { $0.contains(String(localized: "Game console \(1)")) })
    }

    // MARK: File name

    @Test(arguments: ["en_US", "ar_SA@calendar=islamic-umalqura;numbers=arab", "th_TH@calendar=buddhist;numbers=thai", "fa_IR@calendar=persian;numbers=arabext"])
    func fileNameIsTheSameInEveryLanguage(locale: String) {
        #expect(Self.report(Self.full, names: true, locale: locale).fileName == "spectra-checkup-20261220-1906.pdf")
    }

    // MARK: The dump for comparing with Android

    /// `TEST_RUNNER_CHECKUP_DUMPS=<folder> xcodebuild test …`, once in each language.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CHECKUP_DUMPS"] != nil), arguments: ["3301", "3303"], [false, true])
    func dump(id: String, names: Bool) throws {
        let folder = URL(filePath: try #require(ProcessInfo.processInfo.environment["CHECKUP_DUMPS"]))
        let language = Bundle.main.preferredLocalizations.first ?? "en"
        try Self.example(id, names: names).dump
            .write(to: folder.appending(path: "ios-\(id)-\(language)-\(names ? "names" : "plain").txt"), atomically: true, encoding: .utf8)
    }

    /// Of a checkup from the example both platforms share: its time is written with 24 hours.
    static func example(_ id: String, names: Bool) throws -> CheckupReport {
        let file = FileManager.default.temporaryDirectory.appending(path: "report-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data(CheckupStoreTests.example.utf8).write(to: file)
        let store = CheckupStore(file: file), checkup = try #require(store.checkups.first { $0.id.hasSuffix(id) })
        var parts = Locale.Components(identifier: Bundle.main.preferredLocalizations.first == "ru" ? "ru_RU" : "en_US")
        parts.hourCycle = .zeroToTwentyThree
        return CheckupReport(checkup, comparison: store.comparison(of: checkup), showsNames: names, system: "OS 0", version: "0.0.0",
                             locale: Locale(components: parts), timeZone: .gmt)
    }
}

/// The finished file, opened as any other app would open it.
struct CheckupPDFTests {
    /// Ten actions, many devices, and a checkup before it.
    private static func long(names: Bool, devices: Int = 24, rules: [CheckupRule] = [
        .internetDanger, .adb, .telnet, .guestShares, .redis, .newDevice, .remoteAccess, .dataServices, .camera, .ftp,
    ]) -> (report: CheckupReport, secrets: [String]) {
        let kinds: [DeviceArt] = [.camera, .router, .tv, .storage, .printer, .console, .laptop, .phone, .hub]
        let subjects = (0..<devices).map { index in
            CheckupSubject(name: "Zu\(index)rich Device of Mara With a Rather Long Name", ip: "198.51.100.\(index + 1)", kind: kinds[index % kinds.count].rawValue,
                           prints: [String(format: "mac:AA:BB:CC:00:01:%02X", index), "ip:198.51.100.\(index + 1)"], weight: "now")
        }
        func checkup(_ rules: [CheckupRule], at time: Int) -> Checkup {
            Checkup(id: "\(time)", startedAt: time, finishedAt: time + 72_000, rules: 1, place: "own",
                    network: CheckupNetwork(ssid: "Zurich Example", gateway: "AA:BB:CC:00:00:01", subnet: "198.51.100.0/24"),
                    blocks: Dictionary(uniqueKeysWithValues: CheckupSample.done(except: [.trackers: .bluetoothOff]).map { ($0.key.rawValue, $0.value) }),
                    actions: rules.map { CheckupAction(rule: $0.rawValue, weight: $0.weight.rawValue, subjects: subjects) })
        }
        let current = checkup(rules, at: 1_797_793_500_000), before = checkup([.suspiciousDevice, .adb], at: 1_795_201_500_000)
        let report = CheckupReport(current, comparison: CheckupRules.compare(current, with: [before]) { _ in true }, showsNames: names,
                                   system: "iOS 26.3", version: "2.1.0", timeZone: .gmt)
        return (report, subjects.flatMap { [$0.name!, $0.ip!] } + ["Zurich Example", "198.51.100", "AA:BB:CC"])
    }

    private func open(_ report: CheckupReport) throws -> PDFDocument { try #require(PDFDocument(data: CheckupPDF(report).data())) }

    private func plain(_ text: String) -> String { text.filter { !$0.isWhitespace } }

    /// The lines of a page from its top to its foot. PDFKit's own order puts a short last line of a paragraph first.
    private func lines(_ page: PDFPage) throws -> [(text: String, bounds: CGRect)] {
        try #require(page.selection(for: page.bounds(for: .mediaBox))).selectionsByLine()
            .map { (plain($0.string ?? ""), $0.bounds(for: page)) }
            .sorted { abs($0.1.midY - $1.1.midY) > 2 ? $0.1.midY > $1.1.midY : $0.1.minX < $1.1.minX }
    }

    /// The text of every page without its head and foot, which are on every one of them.
    private func pages(_ document: PDFDocument, _ report: CheckupReport) throws -> [String] {
        try (0..<document.pageCount).map { index in
            let text = try lines(#require(document.page(at: index))).map(\.text).joined()
            let head = "Spectra" + (index == 0 ? "" : plain(report.title))
            let foot = plain(report.day + "veilixlab.com" + String(localized: "Page \(index + 1) of \(document.pageCount)"))
            #expect(text.hasPrefix(head) && text.hasSuffix(foot), "page \(index + 1)")
            return String(text.dropFirst(head.count).dropLast(foot.count))
        }
    }

    @Test func fileWithoutNamesHasNoneOfThem() throws {
        let (report, secrets) = Self.long(names: false)
        let document = try open(report)
        let text = try #require(document.string), everything = plain(text).lowercased()
        #expect(everything.count > 2_000)
        for secret in secrets { #expect(!everything.contains(plain(secret).lowercased()), "\(secret)") }
        let attributes = try #require(document.documentAttributes)
        let properties = attributes.values.map { "\($0)" }.joined(separator: " ")
        for secret in secrets { #expect(!properties.localizedCaseInsensitiveContains(secret), "\(secret)") }
        #expect(attributes[PDFDocumentAttribute.titleAttribute] as? String == String(localized: "Network and phone checkup"))
        #expect(attributes[PDFDocumentAttribute.creatorAttribute] as? String == "Spectra")
        #expect(attributes[PDFDocumentAttribute.authorAttribute] == nil)
        // Nor in what is not text: the raw bytes hold no name either.
        let raw = String(decoding: CheckupPDF(report).data(), as: UTF8.self)
        #expect(!raw.contains("Mara") && !raw.contains("198.51"))
    }

    @Test func fileWithNamesHasNoHardwareAddress() throws {
        let (report, _) = Self.long(names: true)
        let text = plain(try #require(open(report).string))
        #expect(text.contains("198.51.100.24") && text.contains("ZurichExample"))
        #expect(!text.contains("AA:BB:CC") && !text.contains("AABBCC") && !text.contains("198.51.100.0"))
    }

    @Test(arguments: [false, true])
    func longReportLosesNothing(names: Bool) throws {
        let (report, _) = Self.long(names: names)
        let document = try open(report), pages = try pages(document, report)
        #expect(pages.count >= 4)
        #expect(!pages.contains(""))
        // One after another, so nothing is out of its place either.
        var rest = Substring(pages.joined())
        for line in report.lines {
            guard let range = rest.range(of: plain(line)) else {
                Issue.record("lost: \(line)")
                continue
            }
            rest = rest[range.upperBound...]
        }
        #expect(rest.isEmpty)
    }

    /// Nothing over the edge, nothing over another line.
    @Test(arguments: [false, true])
    func linesStayInsideThePage(names: Bool) throws {
        let document = try open(Self.long(names: names).report)
        for index in 0..<document.pageCount {
            let page = try #require(document.page(at: index)), bounds = page.bounds(for: .mediaBox)
            #expect(bounds.size == CheckupPDF.page || abs(bounds.width - 595.2) < 1 && abs(bounds.height - 841.8) < 1)
            let lines = try lines(page).map(\.bounds)
            let inside = bounds.insetBy(dx: CheckupPDF.margin - 1, dy: CheckupPDF.margin - 8)
            for line in lines { #expect(inside.contains(line), "page \(index + 1): \(line)") }
            for (above, below) in zip(lines, lines.dropFirst()) where below.minX < above.maxX && above.minX < below.maxX {
                #expect(above.midY - below.midY > 9, "page \(index + 1): \(above), \(below)")
            }
        }
    }

    @Test func anActionStaysOnOnePageAndAHeadingIsNotLeftBehind() throws {
        let (report, _) = Self.long(names: false)
        let pages = try pages(open(report), report)
        let fixes = try #require(report.sections.first { $0.kind == .fixes })
        var action: [String] = []
        func check() {
            guard !action.isEmpty else { return }
            #expect(pages.contains { page in action.allSatisfy { page.contains(plain($0)) } }, "\(action[0])")
        }
        for line in fixes.lines {
            if case .action(_, _, let title) = line {
                check()
                action = [title]
            } else {
                action.append(line.text)
            }
        }
        check()
        let introductions = report.sections.compactMap(\.heading) + report.sections.flatMap(\.lines).compactMap { if case .label(let text) = $0 { text } else { nil } }
        for page in pages { #expect(!introductions.contains { page.hasSuffix(plain($0)) }) }
    }

    private static func report(_ lines: [CheckupReport.Line], footer: String = String(repeating: "last ", count: 40)) -> CheckupReport {
        CheckupReport(sections: [.init(kind: .fixes, lines: lines), .init(kind: .footer, lines: [.text(footer)])], title: "", day: "Example day", fileName: "", verdict: .act)
    }

    /// Wherever the page ends: after a list, and after an action that is longer than a page.
    @Test(arguments: [false, true])
    func theLastWordsAreNotAlone(isAction: Bool) throws {
        for count in isAction ? 80...125 : 30...55 {
            let steps = (1...count).map { isAction ? CheckupReport.Line.step($0, "step") : .item("step") }
            let report = Self.report(isAction ? [.action(.now, word: "Now", title: "Title")] + steps : steps)
            let last = try #require(pages(open(report), report).last)
            #expect(last.contains("step"), "\(count)")
            #expect(last.components(separatedBy: "last").count == 41, "\(count)")
        }
    }

    /// A name written from the right does not turn the line around.
    @Test func aLineGoesFromTheLeft() throws {
        let report = Self.report([.text("בית Example"), .item("דוגמה Sample")], footer: "end")
        let document = try open(report), page = try #require(document.page(at: 0))
        for (name, word) in [("בית", "Example"), ("דוגמה", "Sample")] {
            let left = try #require(document.findString(name, withOptions: []).first).bounds(for: page)
            let right = try #require(document.findString(word, withOptions: []).first).bounds(for: page)
            #expect(left.minX < CheckupPDF.margin + 20 && left.maxX <= right.minX + 1, "\(left), \(right)")
        }
    }

    /// Every address stands right after its own name, whatever is written from the right.
    @Test(arguments: [["בית", "דוגמה", "מטבח"], ["בית", "Example", "מטבח"], ["Example", "בית", "Sample"]])
    func everyAddressIsNextToItsName(names: [String]) throws {
        let subjects = names.enumerated().map { index, name in
            CheckupSubject(name: name, ip: "192.0.2.\(index + 20)", kind: "camera", prints: ["name:\(name)", "ip:192.0.2.\(index + 20)"], weight: "now")
        }
        let checkup = CheckupReportTests.checkup([CheckupReportTests.action(.ftp, subjects)])
        let document = try open(CheckupReport(checkup, comparison: nil, showsNames: true, system: "OS 0", version: "0.0.0", timeZone: .gmt))
        let page = try #require(document.page(at: 0))
        // The title has the names too, above the list.
        let bounds = try subjects.map { subject in
            let name = try #require(document.findString(subject.name!, withOptions: []).map { $0.bounds(for: page) }.min { $0.minY < $1.minY })
            let ip = try #require(document.findString(subject.ip!, withOptions: []).first).bounds(for: page)
            #expect(abs(name.midY - ip.midY) < 6 && name.maxX <= ip.minX + 1 && ip.minX - name.maxX < 14, "\(name), \(ip)")
            return (name, ip)
        }
        for (one, next) in zip(bounds, bounds.dropFirst()) { #expect(one.1.maxX < next.0.minX + 1) }
    }

    @Test func anActionLongerThanAPageGoesOn() throws {
        let (report, _) = Self.long(names: true, devices: 90, rules: [.telnet])
        let document = try open(report), text = try pages(document, report).joined()
        let action = try #require(report.sections.first { $0.kind == .fixes }).lines.map(\.text)
        #expect(plain(action.joined()).count > 5_000)
        #expect(report.lines.allSatisfy { text.contains(plain($0)) })
    }

    /// `TEST_RUNNER_CHECKUP_PDFS=<folder> xcodebuild test …`, once in each language: pages to look at.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CHECKUP_PDFS"] != nil), arguments: ["short", "long"], [false, true])
    func pagesToLookAt(size: String, names: Bool) throws {
        let folder = URL(filePath: try #require(ProcessInfo.processInfo.environment["CHECKUP_PDFS"]))
        let language = Bundle.main.preferredLocalizations.first ?? "en"
        let report = try size == "long" ? Self.long(names: names).report : CheckupReportTests.example("3301", names: names)
        try CheckupPDF(report).data().write(to: folder.appending(path: "\(size)-\(language)-\(names ? "names" : "plain").pdf"))
    }

    // MARK: How it looks

    /// A page as it is seen, two pixels in a point.
    private struct Picture {
        private var bytes: [UInt8]
        private let width: Int

        init(_ page: PDFPage) throws {
            let size = CheckupPDF.page, width = Int(size.width * 2), height = Int(size.height * 2)
            let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
            var bytes = [UInt8](repeating: 255, count: width * height * 4)
            try bytes.withUnsafeMutableBytes { buffer in
                let context = try #require(CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                                     space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.scaleBy(x: 2, y: 2)
                page.draw(with: .mediaBox, to: context)
            }
            (self.bytes, self.width) = (bytes, width)
        }

        /// The colour at a point, measured from the top left corner.
        func color(_ x: CGFloat, _ y: CGFloat) -> [Int] {
            let start = (Int(y * 2) * width + Int(x * 2)) * 4
            return bytes[start..<start + 3].map(Int.init)
        }

        func `is`(_ color: [Int], at x: CGFloat, _ y: CGFloat) -> Bool { zip(self.color(x, y), color).allSatisfy { abs($0 - $1) <= 3 } }
    }

    private static let cards: [CheckupVerdict: (bar: [Int], background: [Int])] = [
        .act: ([0xBF, 0x1A, 0x1A], [0xFB, 0xF1, 0xF0]), .improve: ([0x94, 0x59, 0x00], [0xFB, 0xF5, 0xEA]),
        .incomplete: ([0x5C, 0x5C, 0x66], [0xF3, 0xF4, 0xF6]), .clear: ([0x0C, 0x6B, 0x84], [0xEE, 0xF7, 0xFA]),
    ]

    private static func checkup(_ verdict: CheckupVerdict) -> Checkup {
        let camera = CheckupSubject(ip: "192.0.2.20", kind: DeviceArt.camera.rawValue, prints: ["ip:192.0.2.20"], weight: "soon")
        return switch verdict {
        case .act: CheckupReportTests.checkup([CheckupReportTests.action(.routerUpnp), CheckupReportTests.action(.telnet, [camera])])
        case .improve: CheckupReportTests.checkup([CheckupReportTests.action(.newDevice, [camera]), CheckupReportTests.action(.routerUpnp)])
        case .incomplete: CheckupReportTests.checkup([], except: [.devices: .stopped])
        case .clear: CheckupReportTests.checkup([])
        }
    }

    private static func report(_ verdict: CheckupVerdict) -> CheckupReport {
        CheckupReport(checkup(verdict), comparison: nil, showsNames: false, system: "iOS 26.3", version: "2.1.0", timeZone: .gmt)
    }

    /// Where words are, from the top of the page.
    private func place(_ text: String, on page: PDFPage, _ document: PDFDocument) throws -> CGRect {
        let bounds = try #require(document.findString(text, withOptions: []).first { $0.pages.contains(page) }, "\(text)").bounds(for: page)
        return CGRect(x: bounds.minX, y: CheckupPDF.page.height - bounds.maxY, width: bounds.width, height: bounds.height)
    }

    @Test(arguments: CheckupVerdict.allCases)
    func theCardHasTheColourOfItsVerdict(verdict: CheckupVerdict) throws {
        let report = Self.report(verdict), card = try #require(Self.cards[verdict])
        #expect(report.verdict == verdict)
        let document = try open(report), page = try #require(document.page(at: 0)), picture = try Picture(page)
        let title = try place(CheckupTexts.verdict(verdict), on: page, document)
        let count = try place(String(localized: "Checked \(Self.checkup(verdict).checkedCount) of \(CheckupBlock.allCases.count)"), on: page, document)
        // One card behind both lines, from edge to edge, and the bar along all of it.
        #expect(abs(title.minX - 65) < 2 && abs(count.minX - 65) < 2)
        for y in stride(from: title.minY - 5, through: count.maxY + 5, by: 1) {
            #expect(picture.is(card.bar, at: 49.5, y), "\(y): \(picture.color(49.5, y))")
            #expect(picture.is(card.background, at: 57, y) && picture.is(card.background, at: 545, y), "\(y): \(picture.color(57, y))")
        }
        for y in [title.minY - 18, count.maxY + 16] { #expect(picture.is([255, 255, 255], at: 57, y), "\(y)") }
        // The right corners are round, the left ones are not.
        let top = try #require(stride(from: title.minY - 20, to: title.minY, by: 0.5).first { picture.is(card.bar, at: 49.5, $0) })
        #expect(picture.is([255, 255, 255], at: 546.5, top + 0.5) && picture.is(card.bar, at: 48.5, top + 0.5))
    }

    /// 4.5 : 1 for the text on the card. What the text is drawn in is the darkest there.
    @Test(arguments: CheckupVerdict.allCases)
    func theCardIsReadable(verdict: CheckupVerdict) throws {
        func light(_ color: [Int]) -> Double {
            let parts = color.map { Double($0) / 255 }.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return 0.2126 * parts[0] + 0.7152 * parts[1] + 0.0722 * parts[2]
        }
        let document = try open(Self.report(verdict)), page = try #require(document.page(at: 0)), picture = try Picture(page)
        let title = try place(CheckupTexts.verdict(verdict), on: page, document)
        let ink = try #require(stride(from: title.minX, to: title.maxX, by: 0.5).flatMap { x in
            stride(from: title.minY, to: title.maxY, by: 0.5).map { light(picture.color(x, $0)) }
        }.min())
        let card = try #require(Self.cards[verdict])
        #expect((light(card.background) + 0.05) / (ink + 0.05) > 4.5)
    }

    /// Wherever the page ends.
    @Test func theCardIsNotTorn() throws {
        var isSecond = false
        for count in 25...50 {
            let report = CheckupReport(sections: [.init(kind: .header, lines: (0..<count).map { .text("filler \($0)") }),
                                                  .init(kind: .verdict, lines: [.text("Verdict words"), .text("Counted words")])],
                                       title: "", day: "Example day", fileName: "", verdict: .improve)
            let document = try open(report), pages = try pages(document, report)
            let index = try #require(pages.firstIndex { $0.contains("Verdictwords") })
            #expect(pages[index].contains("Countedwords"), "\(count)")
            let page = try #require(document.page(at: index)), picture = try Picture(page), card = try #require(Self.cards[.improve])
            let top = try place("Verdict words", on: page, document).minY - 5, bottom = try place("Counted words", on: page, document).maxY + 5
            #expect(bottom < 779)
            #expect(picture.is(card.bar, at: 49.5, top) && picture.is(card.bar, at: 49.5, bottom), "\(count)")
            isSecond = isSecond || index == 1
        }
        #expect(isSecond)
    }

    /// On every page the head and the foot are in their places and the text between them.
    @Test(arguments: [false, true])
    func textStaysBetweenTheHeadAndTheFoot(names: Bool) throws {
        let (report, _) = Self.long(names: names)
        let document = try open(report)
        #expect(document.pageCount > 2)
        for index in 0..<document.pageCount {
            let page = try #require(document.page(at: index)), picture = try Picture(page)
            let icon: CGFloat = index == 0 ? 30 : 14, line: CGFloat = index == 0 ? 90 : 70
            let places = try lines(page).map { CGRect(x: $0.bounds.minX, y: CheckupPDF.page.height - $0.bounds.maxY, width: $0.bounds.width, height: $0.bounds.height) }
            let head = places.filter { $0.minY < line }, foot = places.filter { $0.maxY > 779 }
            #expect(!head.isEmpty && !foot.isEmpty && head.count + foot.count < places.count)
            for place in head { #expect(place.maxY <= line && abs(place.midY - 48 - icon / 2) < 3, "page \(index + 1): \(place)") }
            let left = try #require(head.map(\.minX).min())
            #expect(left >= 48 + icon + 8)
            for place in foot { #expect(place.minY >= 779, "page \(index + 1): \(place)") }
            for place in places where place.minY >= line && place.maxY <= 779 { #expect(place.minY >= line + 1.5 + 10, "page \(index + 1): \(place)") }
            // The icon with its corners cut, the line from violet to blue, the grey one.
            #expect(picture.color(48 + icon / 2, 50).allSatisfy { $0 < 90 } && picture.is([255, 255, 255], at: 48, 48))
            #expect(picture.is([0x5B, 0x3F, 0xD6], at: 48.5, line + 0.5) && picture.is([0x1F, 0xA3, 0xC4], at: 546, line + 0.5), "page \(index + 1)")
            #expect(stride(from: 778.0, through: 780, by: 0.5).contains { picture.color(300, $0)[0] < 240 })
        }
    }

    /// Under every heading there is a line, on the same page and over the text that follows.
    @Test func headingsAreUnderlined() throws {
        let report = Self.report(.act), document = try open(report), page = try #require(document.page(at: 0)), picture = try Picture(page)
        for heading in report.sections.filter({ $0.kind != .header }).compactMap(\.heading) {
            let place = try place(heading, on: page, document)
            #expect(stride(from: place.maxY - 2, to: place.maxY + 6, by: 0.5).contains { picture.color(540, $0)[0] < 240 }, "\(heading)")
        }
    }

    @Test func withoutTheIconTheReportIsMadeAllTheSame() throws {
        #expect(UIImage(named: "ReportIcon")?.cgImage?.width == 240)
        let (report, _) = Self.long(names: false)
        let with = CheckupPDF(report), without = CheckupPDF(report, icon: nil)
        #expect(with.pageCount == without.pageCount)
        let documents = try [with, without].map { try #require(PDFDocument(data: $0.data())) }
        #expect(try pages(documents[0], report) == pages(documents[1], report))
        let page = try #require(documents[1].page(at: 0)), name = try #require(lines(page).first)
        #expect(name.bounds.minX < 50)
    }

    @Test func theIconIsInTheFileOnce() throws {
        func images(_ data: Data) -> Int { String(decoding: data, as: UTF8.self).components(separatedBy: "/Subtype /Image").count - 1 }
        let (report, _) = Self.long(names: false)
        let data = CheckupPDF(report).data(), short = CheckupPDF(Self.report(.act)).data()
        #expect(CheckupPDF(report).pageCount > 3)
        #expect(images(data) == 1 && images(short) == 1 && images(CheckupPDF(report, icon: nil).data()) == 0)
        #expect(short.count <= 300_000, "\(short.count)")
    }

    /// The look adds no properties, and no words but the name, the title and the site.
    @Test func theLookTellsNothingElse() throws {
        let report = Self.report(.act), document = try open(report)
        let known: Set = [PDFDocumentAttribute.titleAttribute, .creatorAttribute, .producerAttribute, .creationDateAttribute, .modificationDateAttribute]
        let properties = try #require(document.documentAttributes).keys.compactMap { $0 as? PDFDocumentAttribute }
        #expect(!properties.isEmpty && Set(properties).isSubset(of: known))
        #expect(try pages(document, report).joined() == plain(report.lines.joined()))
        #expect((0..<document.pageCount).allSatisfy { document.page(at: $0)?.annotations.isEmpty == true })
        let raw = String(decoding: CheckupPDF(report).data(), as: UTF8.self)
        for word in ["/Metadata", "Exif", "xmpmeta", "ReportIcon"] { #expect(!raw.contains(word), "\(word)") }
    }

    /// The same folder as above: a page for every verdict.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CHECKUP_PDFS"] != nil), arguments: CheckupVerdict.allCases)
    func verdictsToLookAt(verdict: CheckupVerdict) throws {
        let folder = URL(filePath: try #require(ProcessInfo.processInfo.environment["CHECKUP_PDFS"]))
        let language = Bundle.main.preferredLocalizations.first ?? "en"
        try CheckupPDF(Self.report(verdict)).data().write(to: folder.appending(path: "verdict-\(verdict.rawValue)-\(language).pdf"))
    }

    @Test func aShortReportIsOnePage() throws {
        let checkup = CheckupSample.checkup(CheckupSample.facts(), hidden: [.routerUpnp])
        let report = CheckupReport(checkup, comparison: nil, showsNames: false, system: "iOS 26.3", version: "2.1.0")
        #expect(try open(report).pageCount == 1)
    }
}

struct CheckupReportFileTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "report-\(UUID().uuidString)")
    private var file: CheckupReportFile { CheckupReportFile(folder: folder.appending(path: "share")) }
    /// Whatever is there, with the folder it is in.
    private var paths: [String] { (try? FileManager.default.subpathsOfDirectory(atPath: file.folder.path)) ?? [] }
    private var names: [String] { paths.filter { $0.contains("/") }.map { ($0 as NSString).lastPathComponent } }

    private func request(at time: Int = 1_797_793_500_000) -> CheckupReportRequest {
        CheckupReportRequest(checkup: CheckupSample.checkup(CheckupSample.facts(), id: "\(time)", at: time), comparison: nil)
    }

    @Test func theNextReportTakesThePlaceOfTheLast() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = try await request().make(showsNames: false, file: file, isAllowed: true)
        #expect(PDFDocument(url: first) != nil)
        let second = try await request(at: 1_795_201_500_000).make(showsNames: true, file: file, isAllowed: true)
        #expect(names == [second.lastPathComponent])
        #expect(paths.count == 2)
    }

    /// An app that was given a report without names must not read the next one in its place.
    @Test func theSameReportHasAnotherPlaceEveryTime() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let plain = try await request().make(showsNames: false, file: file, isAllowed: true)
        let named = try await request().make(showsNames: true, file: file, isAllowed: true)
        #expect(plain != named)
        #expect(plain.lastPathComponent == named.lastPathComponent)
        #expect(!FileManager.default.fileExists(atPath: plain.path))
    }

    @Test func aLockedReportMakesNoFile() async {
        await #expect(throws: CheckupReportRequest.Locked.self) { try await request().make(showsNames: false, file: file, isAllowed: false) }
        #expect(names == [])
    }

    @Test func aFileThatCannotBeWrittenIsAFailure() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        // A file where the folder should be.
        try Data().write(to: folder)
        await #expect(throws: (any Error).self) { try await request().make(showsNames: false, file: file, isAllowed: true) }
        // The folder can be made, the file cannot: nothing is left of it.
        let long = String(repeating: "x", count: 300)
        try FileManager.default.removeItem(at: folder)
        #expect(throws: (any Error).self) { try file.write(Data([1]), name: long) }
        #expect(paths == [])
    }

    /// Closing the sheet cancels it.
    @Test func aReportNobodyWaitsForLeavesNoFile() async {
        defer { try? FileManager.default.removeItem(at: folder) }
        let request = request(), file = file
        let making = Task { try await request.make(showsNames: true, file: file, isAllowed: true) }
        making.cancel()
        await #expect(throws: CancellationError.self) { try await making.value }
        #expect(names == [])
    }

    private struct Making {
        let store: CheckupStore, request: CheckupReportRequest, maker = CheckupReportMaker()

        func make() async -> URL? { await maker.make(request, showsNames: true, store: store, isAllowed: true) }
    }

    private func making() -> Making {
        let store = CheckupStore(file: folder.appending(path: "spectra-checkups.json"), report: file)
        let making = Making(store: store, request: CheckupReportRequest(checkup: store.record(CheckupSample.facts(), startedAt: .now, finishedAt: .now)))
        making.maker.start()
        return making
    }

    /// Runs `act` when the file is there and its maker does not know yet: this holds the main thread until then.
    private func whenWritten(_ making: Making, _ act: () -> Void) async -> URL? {
        var hasBegun = false
        let task = Task {
            hasBegun = true
            return await making.make()
        }
        while !hasBegun { await Task.yield() }
        let deadline = Date.now + 20
        while !names.contains(where: { $0.hasSuffix(".pdf") }), Date.now < deadline { usleep(1_000) }
        #expect(names.contains { $0.hasSuffix(".pdf") })
        act()
        return await task.value
    }

    @Test func aReportThatIsWaitedForIsGiven() async {
        defer { try? FileManager.default.removeItem(at: folder) }
        let making = making()
        #expect(making.maker.isMaking)
        let url = await whenWritten(making) {}
        #expect(url?.lastPathComponent == names.first)
        // Until the sheet is gone nothing in it can be pressed again.
        #expect(making.maker.isMaking && !making.maker.hasFailed)
    }

    /// The sheet is still on its way down when the report is ready. The system cancels nothing before it is gone.
    @Test func aReportReadyAfterTheSheetWasClosedIsNotGiven() async {
        defer { try? FileManager.default.removeItem(at: folder) }
        let making = making()
        let url = await whenWritten(making) { making.maker.close(making.store) }
        #expect(url == nil)
        #expect(paths == [])
        #expect(!making.maker.hasFailed)
    }

    @Test func aSheetClosedBeforeTheWorkBeganMakesNothing() async {
        defer { try? FileManager.default.removeItem(at: folder) }
        let making = making()
        making.maker.close(making.store)
        #expect(await making.make() == nil)
        #expect(paths == [])
        making.maker.start()
        #expect(await making.make() == nil)
    }

    /// Given already, and then "Cancel" on a sheet that is closing.
    @Test func aReportGivenToAClosingSheetIsDeleted() async {
        defer { try? FileManager.default.removeItem(at: folder) }
        let making = making()
        #expect(await making.make() != nil)
        making.maker.close(making.store)
        #expect(paths == [])
    }

    @Test func aReportOfADeletedCheckupIsNotGiven() async {
        defer { try? FileManager.default.removeItem(at: folder) }
        let making = making()
        let url = await whenWritten(making) { making.store.delete(making.request.checkup.id) }
        #expect(url == nil)
        #expect(paths == [])
    }

    @Test func afterAFailureItCanBeTriedAgain() async {
        defer { try? FileManager.default.removeItem(at: folder) }
        let making = making()
        #expect(await making.maker.make(making.request, showsNames: false, store: making.store, isAllowed: false) == nil)
        #expect(making.maker.hasFailed && !making.maker.isMaking)
        making.maker.start()
        #expect(!making.maker.hasFailed)
        #expect(await making.make() != nil)
    }

    @Test func deletingACheckupDeletesTheReport() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = CheckupStore(file: folder.appending(path: "spectra-checkups.json"), report: file)
        let checkup = store.record(CheckupSample.facts(), startedAt: .now, finishedAt: .now)
        _ = try await CheckupReportRequest(checkup: checkup).make(showsNames: true, file: store.report, isAllowed: true)
        #expect(names.count == 1)
        // Of any checkup.
        store.delete("another")
        #expect(paths == [])
    }

    @Test func deletingAllCheckupsDeletesTheReport() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = CheckupStore(file: folder.appending(path: "spectra-checkups.json"), report: file)
        let checkup = store.record(CheckupSample.facts(), startedAt: .now, finishedAt: .now)
        _ = try await CheckupReportRequest(checkup: checkup).make(showsNames: false, file: store.report, isAllowed: true)
        #expect(names.count == 1)
        store.deleteAll()
        #expect(names == [])
        #expect(store.deleted == [checkup.id])
    }

    /// The sheet about a checkup closes when it is deleted, not when another one ends.
    @Test func aCheckupThatGaveWayIsNotADeletedOne() {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = CheckupStore(file: folder.appending(path: "spectra-checkups.json"), report: file)
        let onlyPhone = Dictionary(uniqueKeysWithValues: CheckupBlock.allCases.filter { $0 != .phone }.map { ($0, CheckupReason.stopped) })
        let unsaved = store.record(CheckupSample.facts(except: onlyPhone), startedAt: .now, finishedAt: .now)
        #expect(store.unsaved?.id == unsaved.id)
        let next = store.record(CheckupSample.facts(), startedAt: .now, finishedAt: .now)
        #expect(store.checkup(unsaved.id) == nil)
        #expect(store.deleted == [])
        store.delete(next.id)
        #expect(store.deleted == [next.id])
    }
}

private extension CheckupReport.Line {
    var text: String {
        switch self {
        case .text(let text), .label(let text), .item(let text), .note(let text): text
        case .action(_, let word, let title): "\(word)\n\(title)"
        case .step(let number, let text): "\(number).\(text)"
        }
    }
}

private extension CheckupReport {
    /// Every line in order, the headings too.
    var lines: [String] {
        sections.flatMap { [$0.heading].compactMap(\.self) + $0.lines.map { line in
            if case .item(let text) = line { "•\(text)" } else { line.text }
        } }
    }
    var texts: [String] { sections.flatMap { [$0.heading].compactMap(\.self) + $0.lines.map(\.text) } + [title, day, fileName] }

    var dump: String {
        sections.flatMap { section in
            [section.heading.map { "# \($0)" }].compactMap(\.self) + section.lines.map { line in
                switch line {
                case .text(let text), .label(let text), .note(let text): text
                case .action(_, let word, let title): "## \(word): \(title)"
                case .step(_, let text): "- \(text)"
                case .item(let text): "* \(text)"
                }
            }
        }.joined(separator: "\n") + "\n"
    }
}
