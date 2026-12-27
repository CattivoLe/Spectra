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
        #expect(StayTexts.title(finding([.trackerNearby], value: "tile", count: 2)) == "Tile ×2")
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

    /// Every text of the check in Russian, straight from the app's bundle, and none that promises there is nothing.
    @Test func everythingIsTranslated() throws {
        let path = try #require(Bundle.main.path(forResource: "ru", ofType: "lproj"))
        let russian = try #require(Bundle(path: path))
        var texts = StayVerdict.allCases.map(StayTexts.verdict) + StayVerdict.allCases.compactMap(StayTexts.rest)
        texts += [StayWeight.look, .check].map(StayTexts.weight) + StayBlock.allCases.flatMap { [StayTexts.block($0), StayTexts.step($0)] }
        texts += StayReason.allCases.filter { ![.noSensor, .ipv6Only].contains($0) }.map(StayTexts.reason)
        texts += ["stay.weight.note", "stay.reason.noSensor", StayTexts.several]
        texts += [StaySign.rtsp, .upnpCamera, .cameraName, .cameraMaker].flatMap { StayTexts.reasons(finding([$0])) }
        texts += [-50, -90].flatMap { StayTexts.reasons(finding([.stream], rssi: $0)) }
        texts += StayTexts.steps + StayTexts.tagSteps + StayTexts.limits(hearsOnly24: true) + StayRoomItem.allCases.map(StayTexts.room)
        texts += [StayMark.State.ok, .odd].map(StayTexts.mark)
        texts += [
            "It also looks like: %@.", "A tag away from its owner: %@. The phone cannot tell whose it is.",
            "A tag nearby: %@. It may be on your keys or a neighbour's things.", "Devices visible: %lld. The network may not show all of them.",
            "A large network: checked %lld addresses of %lld", "Tablet", "Hotel or rental", "Look for cameras and tags", "What to do", "Sorted out",
            "Spectra looks at what is visible on the Wi‑Fi and which tags are nearby. It cannot find everything, so look around the room too.",
            "Check this network and Bluetooth", "Bluetooth and the sensor", "To look for cameras, join the Wi‑Fi of this place.",
            "Spectra asks the devices on this network what they are, without passwords or video. If the network's rules forbid this, choose “Bluetooth only”.",
            "The sensor listens for devices nearby that keep sending. It does not join this network.", "Look around the room yourself",
            "What this cannot find", "New place", "The usual checkup", "Delete this check", "Bluetooth only",
        ]
        let promises = ["камер нет", "чисто", "безопасно", "детектор камер", "no cameras", "all clear", "you are safe", "is safe", "camera detector"]
        for text in Set(texts) {
            let translated = russian.localizedString(forKey: text, value: "", table: nil)
            #expect(text == "Bluetooth only" || translated.contains { ("а"..."я").contains($0.lowercased()) }, "\(text)")
            #expect(!promises.contains { text.lowercased().contains($0) || translated.lowercased().contains($0) }, "\(text)")
        }
    }
}
