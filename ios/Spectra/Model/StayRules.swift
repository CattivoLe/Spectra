import Foundation

/// The table of rules of the hotel check: what the facts amount to. In step with StayRules.kt; the version grows when a
/// row changes.
nonisolated enum StayRules {
    static let version = 1

    /// How much a device that keeps sending matters. The threshold behind it has not been tried on real cameras in a
    /// room yet: with that done and passed it becomes `check`.
    static let streamWeight = StayWeight.note
    /// From this signal on a thing is probably in the room: "Close by" in `Proximity`.
    static let nearby = -72
    /// From this many addresses on, an answer from more than half of them is the network's own; of fewer, an answer from all
    /// but one.
    static let manyAddresses = 64
    /// This many cameras at once are more likely the building's.
    static let severalCameras = 3

    /// What is not a camera even if it streams video: it has a reason to.
    private static let streamsByItself: Set<DeviceArt> = [.tv, .box, .console, .phone, .tablet, .laptop, .desktop, .storage, .router]
    private static let cameraWords = ["camera", "ipcam", "ipcamera", "webcam", "netcam", "nvr", "dvr", "doorbell", "cctv", "tvt", "intelbras"]

    // MARK: Signs

    /// Whether someone named this after a camera or a company that makes them.
    static func isCameraName(_ text: String) -> Bool {
        WholeWords.contains(cameraWords, in: text, mayBeNumbered: true) || WholeWords.contains(SuspiciousOUI.cameraMakers, in: text)
    }

    static func signs(of host: StayHost) -> [StaySign] {
        guard !host.isPhone else { return [] }
        var signs: [StaySign] = []
        if host.hasRTSP { signs.append(.rtsp) }
        if NotableDevice.isCameraType(host.upnpType) { signs.append(.upnpCamera) }
        // What a router is called says nothing about what stands in the room.
        if host.isRouter { return signs }
        if host.words.contains(where: isCameraName) { signs.append(.cameraName) }
        if let maker = host.maker, WholeWords.contains(SuspiciousOUI.cameraMakers, in: maker) { signs.append(.cameraMaker) }
        return signs
    }

    /// The first row of the table that fits. Nil: nothing speaks for a camera or a tag.
    static func row(_ signs: [StaySign], kind: DeviceArt = .unknown, rssi: Int? = nil) -> (number: Int, weight: StayWeight)? {
        if signs.contains(.rtsp) || signs.contains(.upnpCamera) {
            return streamsByItself.contains(kind) ? (1, .check) : (2, .look)
        }
        if signs.contains(.cameraName) || signs.contains(.cameraMaker) { return (3, .check) }
        let isNear = (rssi ?? .min) >= nearby
        if isNear, signs.contains(.trackerLost) { return (4, .check) }
        if isNear, signs.contains(.stream), streamWeight == .check { return (4, .check) }
        return signs.isEmpty ? nil : (5, .note)
    }

    /// What else a device that answers like a camera may be: told only of those the first row is about.
    static func otherKind(_ finding: StayFinding) -> DeviceArt? {
        finding.kind.flatMap(DeviceArt.init).flatMap { row(finding.knownSigns, kind: $0)?.number == 1 ? $0 : nil }
    }

    // MARK: Findings

    /// Everything worth telling, in order.
    static func findings(_ facts: StayFacts) -> [StayFinding] {
        var found = facts.hosts.compactMap(finding) + facts.senders.compactMap(finding) + tagFindings(facts.tags)
        found.sort { goesFirst($0, $1) }
        return found.enumerated().map { index, found in
            var finding = found.finding
            finding.id = String(index + 1)
            return finding
        }
    }

    private typealias Ranked = (finding: StayFinding, weight: StayWeight, row: Int)

    private static func ranked(_ signs: [StaySign], kind: DeviceArt = .unknown, rssi: Int? = nil) -> Ranked? {
        row(signs, kind: kind, rssi: rssi).map { row in
            (StayFinding(id: "", signs: signs.map(\.rawValue), weight: row.weight.rawValue, rssi: rssi), row.weight, row.number)
        }
    }

    private static func finding(_ host: StayHost) -> Ranked? {
        let signs = signs(of: host), kind = host.isRouter ? DeviceArt.router : host.kind
        guard var found = ranked(signs, kind: kind) else { return nil }
        found.finding.name = host.name.flatMap(withoutAddress)
        found.finding.ip = host.ip
        found.finding.maker = host.maker
        // The maker alone does not make it a camera: the same companies make sockets and locks.
        found.finding.kind = kind != .unknown ? kind.rawValue : signs == [.cameraMaker] ? nil : DeviceArt.camera.rawValue
        return found
    }

    /// The sensor hears the neighbours too, so nothing but the stream counts, whoever made the device.
    private static func finding(_ sender: StaySender) -> Ranked? {
        guard var found = ranked([.stream], rssi: sender.rssi) else { return nil }
        found.finding.maker = sender.maker
        found.finding.rate = sender.rate
        return found
    }

    /// One for each kind, by its strongest signal: the address of a tag changes, so tags of a kind cannot be told apart.
    /// With some away from their owner it is about those alone: the others may be the person's own.
    private static func tagFindings(_ tags: [StayTag]) -> [Ranked] {
        let away = tags.filter { $0.separated != false }
        return Dictionary(grouping: away) { $0.kind == "other" ? "other:" + $0.name : $0.kind }.values.compactMap { all in
            let lost = all.filter { $0.separated == true }, same = lost.isEmpty ? all : lost
            guard let first = same.first, var found = ranked([lost.isEmpty ? .trackerNearby : .trackerLost], rssi: same.map(\.rssi).max()) else { return nil }
            found.finding.kind = DeviceArt.tag.rawValue
            found.finding.value = first.kind
            found.finding.count = same.count
            if first.kind == "other" { found.finding.name = withoutAddress(first.name) }
            return found
        }
    }

    /// Many devices put their hardware address into their name, and it is not to be kept. Nil when nothing else is left.
    static func withoutAddress(_ name: String) -> String? {
        // By twos, by fours, or twelve digits and more in a row, whatever stands around: better a letter of the name less than
        // an address kept.
        let address = #"(?i)[0-9a-f]{2}(?:[-:_. ][0-9a-f]{2}){5}|[0-9a-f]{4}(?:\.[0-9a-f]{4}){2}|[0-9a-f]{12,}"#
        guard name.range(of: address, options: .regularExpression) != nil else { return name }
        let rest = name.replacingOccurrences(of: address, with: "", options: .regularExpression)
            .trimmingCharacters(in: .alphanumerics.inverted)
        return rest.isEmpty ? nil : rest
    }

    private static func goesFirst(_ a: Ranked, _ b: Ranked) -> Bool {
        if a.weight != b.weight { return a.weight > b.weight }
        if a.row != b.row { return a.row < b.row }
        let (left, right) = (a.finding, b.finding)
        if left.rssi != right.rssi { return (left.rssi ?? .min) > (right.rssi ?? .min) }
        return isBefore(left.name?.lowercased(), right.name?.lowercased())
            ?? isBefore(left.ip.flatMap(parseIP), right.ip.flatMap(parseIP))
            ?? isBefore(left.value, right.value) ?? isBefore(left.maker, right.maker) ?? false
    }

    /// What is not there comes last. Nil: equal, the next thing decides.
    private static func isBefore<Value: Comparable>(_ a: Value?, _ b: Value?) -> Bool? {
        guard a != b else { return nil }
        guard let a else { return false }
        return b.map { a < $0 } ?? true
    }

    // MARK: Verdict

    /// What is shown: findings of a weight this version knows.
    static func visible(_ stay: Stay) -> [StayFinding] { stay.findings.filter { $0.knownWeight != nil } }

    static func verdict(_ stay: Stay) -> StayVerdict {
        let weights = visible(stay).filter { !$0.isExplained }.compactMap(\.knownWeight)
        if weights.contains(.look) { return .look }
        if weights.contains(.check) { return .check }
        return stay.isDone(.network) && stay.isDone(.trackers) && !stay.isPartOfNetwork ? .quiet : .partial
    }

    static func hasSeveralCameras(_ stay: Stay) -> Bool {
        visible(stay).count { !$0.isExplained && $0.knownWeight == .look } >= severalCameras
    }

    /// More answered than there can be devices: something answers for all. The phone is in neither number.
    static func answersForAll(tried: Int, answered: Int) -> Bool {
        tried >= manyAddresses ? answered * 2 > tried : tried > 0 && answered >= tried - 1
    }
}

/// Looks for words as people read them: "Ring" is in "Ring LLC" and not in "Manufacturing".
nonisolated enum WholeWords {
    /// Whether one of these is there with nothing but a boundary on both sides: anything except a letter or a digit.
    /// The words are in lower case. `mayBeNumbered`: digits right after it do not hide a word, as in "camera2".
    static func contains(_ words: [String], in text: String, mayBeNumbered: Bool = false) -> Bool {
        let text = text.lowercased()
        return words.contains { word in
            var rest = text.startIndex..<text.endIndex
            while let found = text.range(of: word, options: .literal, range: rest) {
                let before = text.unicodeScalars[..<found.lowerBound].last, tail = text.unicodeScalars[found.upperBound...]
                let after = mayBeNumbered ? tail.first { $0.properties.generalCategory != .decimalNumber } : tail.first
                if !isPart(before), !isPart(after) { return true }
                rest = text.index(after: found.lowerBound)..<text.endIndex
            }
            return false
        }
    }

    private static func isPart(_ scalar: Unicode.Scalar?) -> Bool {
        switch scalar?.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter, .decimalNumber: true
        default: false
        }
    }
}
