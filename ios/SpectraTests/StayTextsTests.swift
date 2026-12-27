import Foundation
import Testing
@testable import Spectra

@MainActor
struct StayTextsTests {
    private func finding(_ signs: [StaySign], kind: String? = nil, rssi: Int? = nil, value: String? = nil, count: Int? = nil) -> StayFinding {
        StayFinding(id: "1", signs: signs.map(\.rawValue), weight: "check", ip: "192.0.2.20", kind: kind, rssi: rssi, value: value, count: count)
    }

    @Test func reasonsAreToldInOrder() {
        #expect(StayTexts.reasons(finding([.cameraName, .rtsp], kind: "tv")) == [
            "Answers like a video camera. An intercom or a video recorder may do so too.", "Has a camera's name.", "It also looks like: TV.",
        ])
        // Only where it answers like a camera and has a reason to: a name alone calls nothing into question.
        #expect(StayTexts.reasons(finding([.upnpCamera], kind: "storage")) == ["Calls itself a camera.", "It also looks like: Storage."])
        #expect(StayTexts.reasons(finding([.cameraName], kind: "tv")) == ["Has a camera's name."])
        #expect(StayTexts.reasons(finding([.rtsp], kind: "hub")) == ["Answers like a video camera. An intercom or a video recorder may do so too."])
        #expect(StayTexts.reasons(finding([.cameraName], kind: "camera")) == ["Has a camera's name."])
        #expect(StayTexts.reasons(finding([.stream], rssi: -72)).last == "Probably not far, but it may be behind a wall.")
        #expect(StayTexts.reasons(finding([.stream], rssi: -73)).last == "Probably not in this room.")
        #expect(StayTexts.reasons(finding([.trackerNearby], rssi: -60, value: "tile")).first?.contains("Tile") == true)
    }

    /// The number is in the title alone, and a kind this version does not know is just a tag.
    @Test func whatAFindingIsCalled() {
        func title(_ signs: [StaySign], _ change: (inout StayFinding) -> Void = { _ in }) -> String {
            var finding = finding(signs)
            finding.ip = nil
            change(&finding)
            return StayTexts.title(finding)
        }
        let two = finding([.trackerNearby], rssi: -60, value: "tile", count: 2)
        #expect(StayTexts.title(two) == "Tile × 2")
        #expect(StayTexts.reasons(two).first == "A tag nearby: Tile. It may be on your keys or a neighbour's things.")
        #expect(title([.trackerLost]) { $0.value = "tile"; $0.count = 1 } == "Tile")
        for value in ["other", "later", nil] {
            #expect(title([.trackerNearby]) { $0.value = value; $0.name = "Example"; $0.count = 3 } == "Tag × 3")
        }
        #expect(StayTexts.reasons(finding([.trackerLost], value: "later")).first == "A tag away from its owner: Tag. The phone cannot tell whose it is.")
        #expect(title([.stream]) == "A device keeps sending data")
        #expect(title([.stream]) { $0.maker = "Example Maker" } == "Example Maker")
        #expect(title([.rtsp]) { $0.ip = "192.0.2.20" } == "192.0.2.20")
        #expect(title([.rtsp]) { $0.ip = "192.0.2.20"; $0.name = "Hall" } == "Hall")
    }

    @Test func tagsHaveStepsOfTheirOwn() {
        #expect(StayTexts.steps(finding([.rtsp])) == StayTexts.steps)
        #expect(StayTexts.tagSteps.count == 3)
        #expect(StayTexts.steps(finding([.trackerLost])) == StayTexts.tagSteps)
        #expect(StayTexts.steps(.belongings) == StayTexts.tagSteps)
        #expect(StayTexts.steps(.lens) == StayTexts.steps)
    }

    @Test func coverageIsNamedForALargeNetworkOnly() {
        func coverage(_ swept: Int, _ total: Int) -> String? {
            StayTexts.coverage(Stay(id: "1", startedAt: 0, finishedAt: 0, rules: 1, blocks: [:], swept: swept, total: total, findings: [], room: [:]))
        }
        #expect(coverage(1022, 65_534) == "A large network: checked 1,022 addresses of 65,534")
        #expect(coverage(1022, 1022) == nil)
        // Stopped halfway.
        #expect(coverage(128, 254) == nil)
    }

    @Test func whatCannotBeFoundIsAlwaysThere() {
        #expect(StayTexts.limits(hearsOnly24: false).count == 4)
        #expect(StayTexts.limits(hearsOnly24: true).count == 5)
        #expect(StayTexts.rest(.quiet) != nil)
        #expect(StayTexts.rest(.partial) != nil)
    }

    @Test func nobodySeenIsNotCounted() {
        func seen(_ count: Int?, _ network: CheckupBlockState = .done) -> String? {
            StayTexts.seen(Stay(id: "1", startedAt: 0, finishedAt: 0, rules: 1, blocks: ["network": network], seen: count, findings: [], room: [:]))
        }
        #expect(seen(3) == "Devices visible: 3. The network may not show all of them.")
        #expect(seen(0) == nil)
        #expect(seen(nil) == nil)
        #expect(seen(200, .unchecked(stay: .answersForAll)) == nil)
    }

    @Test func stepsOfACameraAreOpen() {
        var look = finding([.rtsp])
        look.weight = "look"
        #expect(StayTexts.opensSteps(look))
        look.explained = true
        #expect(!StayTexts.opensSteps(look))
        for weight in ["check", "note"] {
            var other = finding([.rtsp])
            other.weight = weight
            #expect(!StayTexts.opensSteps(other))
        }
    }

    // MARK: Both languages

    /// Every text of the check: as it is looked up, in English and in Russian, straight from the app's bundle.
    private func everything() throws -> [(key: String, english: String, russian: String)] {
        let path = try #require(Bundle.main.path(forResource: "ru", ofType: "lproj"))
        let russian = try #require(Bundle(path: path))
        let kinds = ["tv", "box", "console", "phone", "tablet", "laptop", "desktop", "storage", "router"]
        var texts = StayVerdict.allCases.map(StayTexts.verdict) + StayVerdict.allCases.compactMap(StayTexts.rest)
        texts += [StayWeight.look, .check].map(StayTexts.weight) + StayBlock.allCases.flatMap { [StayTexts.block($0), StayTexts.step($0)] }
        texts += StayReason.allCases.filter { ![.noSensor, .ipv6Only].contains($0) }.map(StayTexts.reason)
        texts += StayBlock.allCases.compactMap(StayTexts.hint) + [StayTexts.several, CheckupTexts.reason(.foreignNetwork)]
        texts += [StaySign.rtsp, .upnpCamera, .cameraName, .cameraMaker].flatMap { StayTexts.reasons(finding([$0])) }
        texts += [-50, -90].flatMap { StayTexts.reasons(finding([.stream], rssi: $0)) }
        texts += kinds.compactMap { StayTexts.reasons(finding([.rtsp], kind: $0)).last?.dropFirst("It also looks like: ".count).dropLast() }.map(String.init)
        texts += StayTexts.steps + StayTexts.tagSteps + StayTexts.limits(hearsOnly24: true) + StayRoomItem.allCases.map(StayTexts.room)
        texts += [StayMark.State.ok, .odd].map(StayTexts.mark)
        texts += [
            "It also looks like: %@.", "A tag away from its owner: %@. The phone cannot tell whose it is.",
            "A tag nearby: %@. It may be on your keys or a neighbour's things.", "Devices visible: %lld. The network may not show all of them.",
            "A large network: checked %lld addresses of %lld", "Tag", "Hotel or rental", "Look for cameras and tags", "What to do", "Sorted out",
            "Unknown device", "A device keeps sending data", "Not checked", "%@: not checked. %@", "Open Settings", "Check again", "Stop",
            "Spectra looks at what is visible on the Wi‑Fi and which tags are nearby. It cannot find everything, so look around the room too.",
            "Keep Spectra open until the checkup ends: it stops when the app goes to the background.",
            "Check this network and Bluetooth", "Bluetooth and the sensor", "To look for cameras, join the Wi‑Fi of this place.",
            "Spectra asks the devices on this network what they are, without passwords or video. If the network's rules forbid this, choose “Bluetooth only”.",
            "The sensor listens for devices nearby that keep sending. It does not join this network.", "Look around the room yourself",
            "What this cannot find", "New place", "The usual checkup", "Delete this check", "Bluetooth only",
            "The result and the marks of the room are erased.", "The check of a hotel or a rental is erased too.",
            "In your own network the checkup looks for devices and open ports. It does not scan other people's networks: for a hotel or a rental there is a separate check.",
            "On someone else's network the usual checkup looks only at your connection, Bluetooth and the phone itself. To look for cameras, choose “Hotel or rental”.",
        ]
        let found = Set(texts).map { ($0, $0, russian.localizedString(forKey: $0, value: "", table: nil)) }
        // Those whose key is no text.
        let named = [("stay.weight.note", StayTexts.weight(.note)), ("stay.reason.noSensor", StayTexts.reason(.noSensor)),
                     ("checkup.reason.ipv6Only", StayTexts.reason(.ipv6Only))]
        return found + named.map { ($0.0, $0.1, russian.localizedString(forKey: $0.0, value: "", table: nil)) }
    }

    @Test func everythingIsTranslated() throws {
        for text in try everything() {
            #expect(text.english == "Bluetooth only" || text.russian.contains { ("а"..."я").contains($0.lowercased()) }, "\(text.key)")
        }
    }

    /// The check says neither that there are no cameras nor that the place is safe.
    @Test func noPromises() throws {
        let english = #"(?i)\b(no cameras|all clear|clean|safe|safely|secure|detector|guarantee\w*)\b"#
        let russian = "(?i)камер нет|нет камер|чисто|безопасн|детектор|гарантир"
        for text in try everything() {
            #expect(text.english.range(of: english, options: .regularExpression) == nil, "\(text.english)")
            #expect(text.russian.range(of: russian, options: .regularExpression) == nil, "\(text.russian)")
        }
        // They do catch what they are for.
        #expect("There are No Cameras here".range(of: english, options: .regularExpression) != nil)
        #expect("Здесь Чисто".range(of: russian, options: .regularExpression) != nil)
    }

    @Test func placeholdersMatch() throws {
        func holders(_ text: String) -> [String] {
            text.matches(of: /%(?:\d+\$)?(@|lld)/).map { String($0.output.1) }.sorted()
        }
        let texts = try everything()
        for text in texts { #expect(holders(text.english) == holders(text.russian), "\(text.key)") }
        #expect(texts.contains { holders($0.russian) == ["lld", "lld"] })
    }
}
