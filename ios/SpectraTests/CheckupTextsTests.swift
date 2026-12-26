import Foundation
import Testing
@testable import Spectra

@MainActor
struct CheckupTextsTests {
    private static let ofAndroid: Set<CheckupRule> = [.wifiWpa1, .oldPatch, .usbDebugging]

    private func subject(_ name: String, kind: DeviceArt? = nil, ports: [Int]? = nil) -> CheckupSubject {
        CheckupSubject(name: name, ip: "192.0.2.20", kind: kind?.rawValue, ports: ports, prints: ["name:\(name)"], weight: "soon")
    }

    private func action(_ rule: CheckupRule, _ subjects: [CheckupSubject] = [], value: String? = nil) -> CheckupAction {
        CheckupAction(rule: rule.rawValue, weight: rule.weight.rawValue, subjects: subjects, value: value)
    }

    @Test(arguments: CheckupRule.allCases.filter { !CheckupTextsTests.ofAndroid.contains($0) })
    func everyRuleSaysWhatWhyAndHow(rule: CheckupRule) {
        for kind in [DeviceArt.router, .camera, .storage, .console, .laptop] {
            let action = action(rule, [subject("Example", kind: kind)], value: "12")
            #expect(!CheckupTexts.title(action).isEmpty)
            #expect(!CheckupTexts.why(action).isEmpty)
            for place in [CheckupPlace.own, .foreign] {
                #expect((2...3).contains(CheckupTexts.steps(action, place: place).count))
            }
        }
    }

    @Test func severalDevicesAreNamedTogether() {
        let names = ["MacBook", "NAS", "Console", "TV"].map { subject($0) }
        #expect(CheckupTexts.names(Array(names.prefix(1))) == "MacBook")
        #expect(CheckupTexts.names(Array(names.prefix(2))) == String(localized: "\("MacBook") and \("NAS")"))
        #expect(CheckupTexts.names(names) == String(localized: "\("MacBook"), \("NAS") and \(2) more"))
        // Without a name the address stands for the device.
        #expect(CheckupTexts.names([CheckupSubject(ip: "192.0.2.31", prints: ["ip:192.0.2.31"], weight: "tip")]) == "192.0.2.31")
    }

    @Test func textAboutAKindFitsEveryDeviceOfTheAction() {
        let router = CheckupTexts.why(action(.telnet, [subject("Router", kind: .router)]))
        let other = CheckupTexts.why(action(.telnet, [subject("TV", kind: .tv)]))
        #expect(router != other)
        #expect(CheckupTexts.why(action(.telnet, [subject("Router", kind: .router), subject("TV", kind: .tv)])) == other)
    }

    @Test func textAboutPortsFitsEveryPortOfTheAction() {
        let general = CheckupTexts.why(action(.dataServices))
        let shares = CheckupTexts.why(action(.dataServices, [subject("NAS", ports: [139, 445])]))
        #expect(shares != general)
        #expect(CheckupTexts.why(action(.dataServices, [subject("NAS", ports: [445]), subject("Mac", ports: [139])])) == shares)
        #expect(CheckupTexts.why(action(.dataServices, [subject("NAS", ports: [445, 1883])])) == general)
        #expect(CheckupTexts.why(action(.dataServices, [subject("NAS", ports: [445]), subject("Hub")])) == general)
    }

    @Test func firstCheckupOfANetworkStillSaysWhatElseChanged() {
        let lock = CheckupChange(rule: .screenLockOff)
        let nothing = CheckupTexts.comparison(CheckupComparison())
        #expect(nothing == String(localized: "First checkup of this network: nothing to compare yet"))
        #expect(CheckupTexts.comparison(CheckupComparison(fixed: [lock]))
            == String(localized: "First checkup of this network. Apart from it: \(1) fixed, \(0) new"))
        #expect(CheckupTexts.comparison(CheckupComparison(new: [lock])) != nothing)
    }

    @Test func airTagsAreSaidToBeInvisible() {
        for isDone in [true, false] {
            #expect(CheckupTexts.notes(.trackers, isDone: isDone).contains { $0.contains("AirTag") })
        }
    }

    @Test func routerForwardsAreSaidToBeIncomplete() {
        #expect(CheckupTexts.notes(.forwarding, isDone: true).count == 1)
    }

    @Test func missingAccessSaysWhatToAllow() {
        for block in [CheckupBlock.wifi, .devices, .forwarding, .trackers] { #expect(CheckupTexts.hint(block) != nil) }
        for reason in CheckupReason.allCases { #expect(!CheckupTexts.reason(reason).isEmpty) }
    }

    @Test func checklistHasTheItemsOfThisPlatform() {
        #expect(CheckupChecklist.items(isPhone: true).map(\.id)
            == ["router.password", "ios.updates", "ios.stolenDevice", "ios.findMy", "ios.twoFactor", "ios.passwords"])
        #expect(!CheckupChecklist.items(isPhone: false).map(\.id).contains("ios.stolenDevice"))
    }

    @Test func pastDaysAreNamedAndTheYearIsOnlyOfAnotherOne() throws {
        let calendar = Calendar.current, now = Date.now
        #expect(CheckupTexts.day(now) == String(localized: "Today"))
        #expect(CheckupTexts.day(try #require(calendar.date(byAdding: .day, value: -1, to: now))) == String(localized: "Yesterday"))
        // The other end of this year, never today or yesterday.
        let year = calendar.component(.year, from: now)
        let day = calendar.component(.month, from: now) > 6 ? DateComponents(month: 3, day: 12) : DateComponents(month: 9, day: 12)
        func date(_ year: Int) throws -> Date {
            try #require(calendar.date(from: DateComponents(year: year, month: day.month, day: day.day, hour: 12)))
        }
        let (this, last) = (try date(year), try date(year - 1))
        #expect(!CheckupTexts.day(this).contains(String(year)))
        #expect(CheckupTexts.day(this).contains("12"))
        #expect(CheckupTexts.day(last).contains(String(year - 1)))
        var old = CheckupSample.checkup(CheckupSample.facts(), at: this.milliseconds)
        #expect(!CheckupTexts.note(old).contains(String(year)))
        old.finishedAt = last.milliseconds
        #expect(CheckupTexts.note(old).contains(String(year - 1)))
        // "12 марта 2025 г." has a full stop of its own, and so has the sentence.
        let russian = CheckupTexts.noteDay(last, locale: Locale(identifier: "ru_RU"))
        #expect(russian.contains(String(year - 1)))
        #expect(!russian.hasSuffix("."))
    }

    @Test func timeHasTheYearOnlyOfAnotherOne() throws {
        let calendar = Calendar.current, now = Date.now, year = calendar.component(.year, from: now)
        let month = calendar.component(.month, from: now) > 6 ? 3 : 9
        for (of, hasYear) in [(year, false), (year - 1, true)] {
            let day = try #require(calendar.date(from: DateComponents(year: of, month: month, day: 12, hour: 8, minute: 5)))
            var checkup = CheckupSample.checkup(CheckupSample.facts())
            checkup.finishedAt = day.milliseconds
            for locale in ["en_US", "ru_RU"] {
                let text = CheckupTexts.time(checkup, locale: Locale(identifier: locale))
                #expect(text.contains(String(of)) == hasYear, "\(text)")
                #expect(text.contains("12") && text.contains("8:05"), "\(text)")
                #expect(!text.contains(".."), "\(text)")
            }
        }
        var checkup = CheckupSample.checkup(CheckupSample.facts())
        checkup.finishedAt = now.milliseconds
        #expect(CheckupTexts.time(checkup, locale: Locale(identifier: "ru_RU")).hasPrefix("Сегодня"))
    }

    /// Every text of the checkup in Russian, straight from the app's bundle.
    @Test func everythingIsTranslated() throws {
        let path = try #require(Bundle.main.path(forResource: "ru", ofType: "lproj"))
        let russian = try #require(Bundle(path: path))
        var texts: [String] = CheckupVerdict.allCases.map(CheckupTexts.verdict)
        texts += CheckupReason.allCases.filter { $0 != .ipv6Only }.map(CheckupTexts.reason)
        texts += CheckupChecklist.items(isPhone: true).flatMap { [$0.title, $0.path] }
        for rule in CheckupRule.allCases where !Self.ofAndroid.contains(rule) {
            for kind in [DeviceArt.router, .camera, .storage, .console, .laptop] {
                let action = action(rule, [subject("Example", kind: kind)])
                texts.append(CheckupTexts.why(action))
                texts += CheckupTexts.steps(action, place: .own) + CheckupTexts.steps(action, place: .foreign)
            }
        }
        texts += ["Past checkups", "Your checkups will appear here", "Checkups stay on this phone, the last 100", "fixed %lld", "new %lld",
                  "Home network", "No network", "Older checkups: %lld", "Delete this checkup", "Delete this checkup?",
                  "Only this result is erased. The known devices and the answers about your networks stay.",
                  "Checkup from %@. Things may be different now", "Check up now", "Not on the network then"]
        for text in Set(texts) {
            let translated = russian.localizedString(forKey: text, value: "", table: nil)
            #expect(translated.contains { ("а"..."я").contains($0.lowercased()) }, "\(text)")
            let promises = ["антивирус", "полная защита", "в безопасности", "antivirus", "full protection", "you are safe"]
            #expect(!promises.contains { text.lowercased().contains($0) || translated.lowercased().contains($0) }, "\(text)")
        }
    }
}

struct VPNInterfaceTests {
    /// The part that needs no VPN: which interfaces can carry one. Whether the phone's own tunnels stay out of the default
    /// route can only be seen on a phone.
    @Test func tunnelsByName() {
        for name in ["utun4", "ipsec0", "ppp0", "tun0", "tap0"] { #expect(LinkHTTP.isTunnel(name)) }
        for name in ["en0", "pdp_ip0", "awdl0", "bridge100", "lo0", "llw0"] { #expect(!LinkHTTP.isTunnel(name)) }
    }
}
