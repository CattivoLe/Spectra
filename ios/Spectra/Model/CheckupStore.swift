import Foundation
import Observation

/// The checkups this phone has made, the networks it was asked about, what was hidden and the marks in the checklist.
/// They live in a file of their own: an older version reads the whole history at once and would drop all of it over one
/// kind of entry it does not know.
@Observable
final class CheckupStore {
    /// Newest first.
    private(set) var checkups: [Checkup] = []
    private(set) var networks: [CheckupKnownNetwork] = []
    private(set) var hidden: [CheckupHidden] = []
    private(set) var checklist: [String: CheckupMark] = [:]
    /// The last checkup, when nothing but the phone itself could be checked: shown, not kept.
    private(set) var unsaved: Checkup?

    static let limit = 100

    /// The file is there, but could not be read: the phone has not been unlocked since it was turned on. Until it is
    /// read, nothing is written over it.
    @ObservationIgnored private var isUnread = false
    @ObservationIgnored private let file: URL
    @ObservationIgnored private let queue = DispatchQueue(label: "cattivole.checkups", qos: .utility)

    init(file: URL = CheckupStore.standardFile) {
        self.file = file
        load()
    }

    nonisolated static var standardFile: URL {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return folder.appending(path: Edition.storage.checkups)
    }

    var latest: Checkup? { unsaved ?? checkups.first }

    // MARK: Networks

    func known(_ network: CheckupNetwork?) -> CheckupKnownNetwork? {
        index(of: network).map { networks[$0] }
    }

    private func index(of network: CheckupNetwork?) -> Int? {
        guard let network, network.isRecognisable else { return nil }
        return networks.firstIndex { network.isSame(as: $0.network) }
    }

    /// Remembers whose network this is. One that cannot be recognised is asked about every time.
    func answer(own: Bool, for network: CheckupNetwork) {
        guard network.isRecognisable else { return }
        keep(network, own: own)
        save()
    }

    @discardableResult
    private func keep(_ network: CheckupNetwork, own: Bool) -> Int {
        if let index = index(of: network) {
            networks[index].network = network.filled(from: networks[index].network)
            networks[index].own = own
            return index
        }
        networks.append(CheckupKnownNetwork(network, own: own))
        return networks.count - 1
    }

    // MARK: Checkups

    /// Judges what a run has found, keeps it and remembers the devices it saw.
    @discardableResult
    func record(_ facts: CheckupFacts, id: UUID = UUID(), startedAt: Date, finishedAt: Date) -> Checkup {
        let finished = finishedAt.milliseconds
        let checkup = judge(facts, id: id, startedAt: startedAt, finishedAt: finishedAt)
        guard checkup.isWorthSaving else {
            unsaved = checkup
            return checkup
        }
        unsaved = nil
        if facts.place == .own, facts.isDone(.devices), let network = facts.network, network.isRecognisable {
            let index = keep(network, own: known(network)?.own ?? true)
            networks[index].devices = CheckupRules.devices(networks[index].devices, seeing: facts.hosts, at: finished)
            networks[index].baselineAt = networks[index].baselineAt ?? finished
        }
        checkups.insert(checkup, at: 0)
        checkups = Array(checkups.prefix(Self.limit))
        save()
        return checkup
    }

    /// What the facts say, against what was known of the network before. Changes nothing: the scene uses it during a run.
    func judge(_ facts: CheckupFacts, id: UUID = UUID(), startedAt: Date = .now, finishedAt: Date = .now) -> Checkup {
        var actions = CheckupRules.actions(facts, known: known(facts.network))
        for index in actions.indices where CheckupRules.isCovered(actions[index], on: facts.network, by: hidden) {
            actions[index].hidden = true
        }
        return Checkup(
            id: id.uuidString, startedAt: startedAt.milliseconds, finishedAt: finishedAt.milliseconds, rules: CheckupRule.version,
            place: facts.place.rawValue, network: facts.network,
            blocks: Dictionary(uniqueKeysWithValues: facts.blocks.map { ($0.key.rawValue, $0.value) }), actions: actions)
    }

    /// What changed since the checkups before this one. Nil when the network cannot be told from another.
    func comparison(of checkup: Checkup) -> CheckupComparison? {
        guard let network = checkup.network, network.isRecognisable else { return nil }
        let devices = known(network)?.devices.filter { $0.lastSeen >= checkup.startedAt }.map(\.prints) ?? []
        return CheckupRules.compare(checkup, with: checkups) { CheckupRules.index(of: $0, in: devices) != nil }
    }

    /// The devices of the networks go too, so everything on them is looked at anew. The checklist and what was hidden stay.
    func deleteAll() {
        checkups = []
        networks = []
        unsaved = nil
        save()
        // The files set aside hold the same names and addresses.
        queue.async { [file] in
            let folder = file.deletingLastPathComponent(), name = file.deletingPathExtension().lastPathComponent
            for copy in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            where copy.hasPrefix(name + ".") && copy.hasSuffix(".bak") {
                try? FileManager.default.removeItem(at: folder.appending(path: copy))
            }
        }
    }

    // MARK: Hiding

    /// Only the last checkup's actions can be hidden: the older ones keep the verdict they had.
    func hide(_ action: CheckupAction, at now: Date = .now) {
        guard let checkup = latest, let rule = action.knownRule else { return }
        mark(action.rule, hidden: true)
        let everywhere = CheckupRules.isHiddenEverywhere(rule)
        if everywhere || checkup.network?.isRecognisable == true {
            let entry = CheckupHidden(rule: action.rule, weight: action.weight, network: everywhere ? nil : checkup.network,
                                      prints: action.subjects.flatMap(\.prints), at: now.milliseconds)
            hidden.removeAll { old in
                old.rule == entry.rule && CheckupRules.isInScope(old, rule, on: checkup.network)
                    && (CheckupWeight(rawValue: old.weight) ?? .now) <= (action.knownWeight ?? .tip)
                    && Set(old.prints).isSubset(of: entry.prints)
            }
            hidden.append(entry)
        }
        save()
    }

    func unhide(_ action: CheckupAction) {
        guard let checkup = latest, let rule = action.knownRule else { return }
        mark(action.rule, hidden: false)
        hidden.removeAll { $0.rule == action.rule && CheckupRules.isInScope($0, rule, on: checkup.network) }
        save()
    }

    private func mark(_ rule: String, hidden: Bool) {
        func change(_ checkup: inout Checkup) {
            for index in checkup.actions.indices where checkup.actions[index].rule == rule {
                checkup.actions[index].hidden = hidden ? true : nil
            }
        }
        if unsaved != nil { change(&unsaved!) } else if !checkups.isEmpty { change(&checkups[0]) }
    }

    // MARK: Checklist

    /// `nil` takes the mark off.
    func mark(_ item: String, _ state: CheckupMark.State?, at now: Date = .now) {
        checklist[item] = state.map { CheckupMark(state: $0.rawValue, at: now.milliseconds) }
        save()
    }

    // MARK: File

    private nonisolated struct Document: Codable, Sendable {
        static let format = "spectra-checkups"
        static let version = 1

        var format = Document.format
        var version = Document.version
        var checkups: [Checkup] = []
        var networks: [CheckupKnownNetwork] = []
        var hidden: [CheckupHidden] = []
        var checklist: [String: CheckupMark] = [:]

        init() {}

        /// One record that cannot be read is left out, not the file.
        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            format = try values.decode(String.self, forKey: .format)
            version = try values.decode(Int.self, forKey: .version)
            guard format == Self.format, version <= Self.version else {
                throw DecodingError.dataCorruptedError(forKey: .version, in: values, debugDescription: "Made by a newer version")
            }
            checkups = try values.decodeIfPresent([Readable<Checkup>].self, forKey: .checkups)?.compactMap(\.value) ?? []
            networks = try values.decodeIfPresent([Readable<CheckupKnownNetwork>].self, forKey: .networks)?.compactMap(\.value) ?? []
            hidden = try values.decodeIfPresent([Readable<CheckupHidden>].self, forKey: .hidden)?.compactMap(\.value) ?? []
            checklist = try values.decodeIfPresent([String: Readable<CheckupMark>].self, forKey: .checklist)?.compactMapValues(\.value) ?? [:]
        }
    }

    private nonisolated struct Readable<Value: Decodable>: Decodable {
        var value: Value?
        init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
    }

    /// The app is on the screen, so the phone is unlocked.
    func loadIfNeeded() {
        if isUnread { load() }
    }

    private func load() {
        isUnread = false
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        guard let data = try? Data(contentsOf: file) else {
            isUnread = true
            return
        }
        do {
            let document = try JSONDecoder().decode(Document.self, from: data)
            checkups = document.checkups.sorted { $0.startedAt > $1.startedAt }
            networks = document.networks
            hidden = document.hidden
            checklist = document.checklist
        } catch {
            // Not ours to overwrite: a newer version may have written it.
            let backup = file.deletingPathExtension().appendingPathExtension("\(Date.now.milliseconds).bak")
            try? FileManager.default.moveItem(at: file, to: backup)
        }
    }

    private func save() {
        guard !isUnread else { return }
        var document = Document()
        document.checkups = checkups
        document.networks = networks
        document.hidden = hidden
        document.checklist = checklist
        // One after another, so an older state never lands on top of a newer one.
        queue.async { [document, file] in
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? encoder.encode(document).write(to: file, options: .atomic)
        }
    }

    /// Returns once everything changed so far is on disk.
    func flush() async {
        await withCheckedContinuation { done in queue.async { done.resume() } }
    }
}
