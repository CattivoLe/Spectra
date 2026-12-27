import Foundation

/// Every word of the hotel check that depends on what was found. The texts are the same on Android, and written out
/// whole: the App Store edition is built only with the strings the sources mention.
enum StayTexts {
    // MARK: Verdict, blocks, reasons

    static func verdict(_ verdict: StayVerdict) -> String {
        switch verdict {
        case .look: String(localized: "Something here looks like a camera")
        case .check: String(localized: "A few things are worth a look")
        case .partial: String(localized: "Nothing suspicious noticed, but not everything was checked")
        case .quiet: String(localized: "Nothing suspicious noticed")
        }
    }

    /// Under a verdict that found nothing: it is no promise.
    static func rest(_ verdict: StayVerdict) -> String? {
        switch verdict {
        case .partial, .quiet: String(localized: "There may still be cameras: go through the room with the list below.")
        case .look, .check: nil
        }
    }

    static func weight(_ weight: StayWeight) -> String {
        switch weight {
        case .look: String(localized: "Look now")
        case .check: String(localized: "Worth checking")
        case .note: String(localized: "stay.weight.note", defaultValue: "Good to know")
        }
    }

    static func block(_ block: StayBlock) -> String {
        switch block {
        case .network: CheckupTexts.block(.devices)
        case .air: String(localized: "The air")
        case .trackers: CheckupTexts.block(.trackers)
        }
    }

    static func reason(_ reason: StayReason) -> String {
        switch reason {
        case .notAgreed: String(localized: "You chose not to check it")
        case .noNeighbours: String(localized: "Only the router is visible: there are no devices, or the network hides them from each other")
        case .answersForAll: String(localized: "The network answers for every address, so real devices cannot be told apart")
        case .noSensor: String(localized: "stay.reason.noSensor", defaultValue: "No sensor")
        case .sensorOld: String(localized: "The sensor's firmware cannot do this")
        case .noPermission, .noWifi, .mobileOnly, .ipv6Only, .vpn, .noInternet, .captivePortal, .bluetoothOff, .unsupported,
             .noAnswer, .timedOut, .networkChanged, .stopped, .interrupted:
            CheckupReason(rawValue: reason.rawValue).map(CheckupTexts.reason) ?? ""
        }
    }

    /// Which access to allow, for a block without one.
    static func hint(_ block: StayBlock) -> String? {
        switch block {
        case .network: CheckupTexts.hint(.devices)
        case .air: nil
        case .trackers: CheckupTexts.hint(.trackers)
        }
    }

    static func step(_ step: StayBlock) -> String {
        switch step {
        case .network: String(localized: "Looking at who is on the network")
        case .air: String(localized: "Listening to the air")
        case .trackers: String(localized: "Looking for tags nearby")
        }
    }

    /// Nil when nobody was seen, and when something answers for all: there is no telling how many there are.
    static func seen(_ stay: Stay) -> String? {
        guard let count = stay.seen, count > 0, stay.state(.network)?.stayReason != .answersForAll else { return nil }
        return String(localized: "Devices visible: \(count). The network may not show all of them.")
    }

    /// Nil when the whole network was tried, or when a small one was left halfway: the block tells why by itself.
    static func coverage(_ stay: Stay) -> String? {
        guard stay.isPartOfNetwork, let swept = stay.swept, let total = stay.total, total > StayScope.most else { return nil }
        return String(localized: "A large network: checked \(swept) addresses of \(total)")
    }

    // MARK: Findings

    static func title(_ finding: StayFinding) -> String {
        if finding.isTag {
            guard let count = finding.count, count > 1 else { return tag(finding) }
            return tag(finding) + " × \(count)"
        }
        if let name = finding.name ?? finding.maker { return name }
        if finding.knownSigns.contains(.stream) { return String(localized: "A device keeps sending data") }
        if let ip = finding.ip { return ip }
        return String(localized: "Unknown device")
    }

    /// A tag's kind is kept by its code, so it reads in the language of the app. One this version does not know is just a tag.
    private static func tag(_ finding: StayFinding) -> String {
        finding.value.flatMap { CheckupTexts.tag("kind:" + $0) } ?? String(localized: "Tag")
    }

    /// Why this is here, one sentence for each thing known.
    static func reasons(_ finding: StayFinding) -> [String] {
        var lines: [String] = []
        for sign in finding.knownSigns {
            switch sign {
            case .rtsp: lines.append(String(localized: "Answers like a video camera. An intercom or a video recorder may do so too."))
            case .upnpCamera: lines.append(String(localized: "Calls itself a camera."))
            case .cameraName: lines.append(String(localized: "Has a camera's name."))
            case .cameraMaker: lines.append(String(localized: "Made by a company that makes cameras, among other things."))
            case .stream: lines.append(String(localized: "Keeps sending over Wi‑Fi, as a camera, a backup or a live broadcast does."))
            case .trackerLost: lines.append(String(localized: "A tag away from its owner: \(tag(finding)). The phone cannot tell whose it is."))
            case .trackerNearby: lines.append(String(localized: "A tag nearby: \(tag(finding)). It may be on your keys or a neighbour's things."))
            }
        }
        if let name = StayRules.otherKind(finding)?.stayName {
            lines.append(String(localized: "It also looks like: \(name)."))
        }
        if let rssi = finding.rssi {
            lines.append(rssi >= StayRules.nearby
                ? String(localized: "Probably not far, but it may be behind a wall.")
                : String(localized: "Probably not in this room."))
        }
        return lines
    }

    static var several: String { String(localized: "Several cameras at once. It may be the building's own surveillance.") }

    /// What to do about something that may be a camera.
    static var steps: [String] {
        [
            String(localized: "Find the thing by eye. Do not break it, sign in to it or guess its password."),
            String(localized: "Ask the host or the front desk what it is. The listing may mention a doorbell or an outdoor camera."),
            String(localized: "If a lens points into the room, cover it and take photos of the thing and where it is."),
            String(localized: "If there is no clear answer, ask for another room or leave, and contact the booking service and the police."),
        ]
    }

    /// Those of the checkup for a tag that stays around.
    static var tagSteps: [String] {
        let rule = CheckupRule.trackerFollows
        return CheckupTexts.steps(CheckupAction(rule: rule.rawValue, weight: rule.weight.rawValue, subjects: []), place: .none)
    }

    /// What has to be done now is open at once.
    static func opensSteps(_ finding: StayFinding) -> Bool { finding.knownWeight == .look && !finding.isExplained }

    static func steps(_ finding: StayFinding) -> [String] { finding.isTag ? tagSteps : steps }
    static func steps(_ item: StayRoomItem) -> [String] { item == .belongings ? tagSteps : steps }

    // MARK: The room

    static func room(_ item: StayRoomItem) -> String {
        switch item {
        case .listing: String(localized: "Read the listing and house rules: cameras may be mentioned there")
        case .facing: String(localized: "Look at what faces the bed and the shower: smoke detectors, clocks, vents, shelves")
        case .sockets: String(localized: "Check chargers, sockets and power strips, above all ones that seem out of place")
        case .lens: String(localized: "Turn off the lights and move a flashlight slowly: a lens gives a small bright glint")
        case .belongings: String(localized: "Check the pockets of your bags for a tag that is not yours")
        }
    }

    static func mark(_ mark: StayMark.State) -> String {
        switch mark {
        case .ok: String(localized: "Looked")
        case .odd: String(localized: "Something is odd")
        }
    }

    // MARK: What cannot be found

    /// `hearsOnly24` when a sensor took part and has no 5 GHz.
    static func limits(hearsOnly24: Bool) -> [String] {
        [
            String(localized: "A camera that records to a memory card and stays offline"),
            String(localized: "A camera on a cable, a SIM card or another network"),
            String(localized: "A camera that is off"),
            String(localized: "AirTags: iOS hides them from apps and warns about unknown ones itself"),
        ] + (hearsOnly24 ? [String(localized: "A camera on 5 GHz: the sensor hears 2.4 GHz only")] : [])
    }
}

private extension DeviceArt {
    /// What a thing looks like, in a word. Nil for what no device of a network is drawn as.
    var stayName: String? {
        switch self {
        case .router: String(localized: "Router")
        case .phone: String(localized: "Phone")
        case .tablet: String(localized: "Tablet")
        case .watch: String(localized: "Watch")
        case .laptop: String(localized: "Laptop")
        case .desktop: String(localized: "Computer")
        case .tv: String(localized: "TV")
        case .box: String(localized: "Media player")
        case .camera: String(localized: "Camera")
        case .speaker: String(localized: "Speaker")
        case .storage: String(localized: "Storage")
        case .printer: String(localized: "Printer")
        case .console: String(localized: "Game console")
        case .board: String(localized: "Board")
        case .plug: String(localized: "Smart plug")
        case .hub: String(localized: "Smart home")
        case .tag: String(localized: "Tag")
        default: nil
        }
    }
}
