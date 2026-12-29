import Foundation
import Observation

/// The checkups this phone has made, the networks it was asked about, what was hidden and the marks in the checklist.
/// They live in a file of their own: an older version reads the whole history at once and would drop all of it over one
/// kind of entry it does not know.
@Observable
final class CheckupStore {
    /// The last made first, even if the clock was set back since.
    private(set) var checkups: [Checkup] = []
    private(set) var networks: [CheckupKnownNetwork] = []
    private(set) var hidden: [CheckupHidden] = []
    private(set) var checklist: [String: CheckupMark] = [:]
    /// The last checkup, when nothing but the phone itself could be checked: shown, not kept.
    private(set) var unsaved: Checkup?
    /// What was deleted since the app was opened. One that is gone for another reason is not here: a new checkup took the
    /// place of one that was not kept, or pushed out the hundredth.
    private(set) var deleted: Set<String> = []

    /// Told after a checkup was kept or deleted, and when a file that could not be read at first has been.
    @ObservationIgnored var onChanged: (() -> Void)?

    static let limit = 100

    /// The file is there, but could not be read: the phone has not been unlocked since it was turned on. Or it could be
    /// neither understood nor set aside. Until that is settled, nothing is written over it.
    private var isUnread = false
    /// There are files set aside: they hold names and addresses too.
    private var hasCopies = false
    /// What was changed meanwhile, to be done again on top of what the file holds. Not kept across launches.
    @ObservationIgnored private var missed: [(CheckupStore) -> Void] = []
    @ObservationIgnored private let file: URL
    /// The PDF made for the share sheet: it says the same as the checkups, so it is deleted with them.
    @ObservationIgnored let report: CheckupReportFile
    /// The check of a hotel room goes with the checkups when all of them are deleted. It has nothing else to do with them.
    @ObservationIgnored private let stays: StayStore?
    /// Is there while the checkups in the file are to be deleted, but the file could not be read yet.
    private var eraseMark: URL { file.deletingPathExtension().appendingPathExtension("erase") }
    @ObservationIgnored private let queue = DispatchQueue(label: "cattivole.checkups", qos: .utility)

    init(file: URL = CheckupStore.standardFile, report: CheckupReportFile = CheckupReportFile(), stays: StayStore? = nil) {
        self.file = file
        self.report = report
        self.stays = stays
        load()
    }

    nonisolated static var standardFile: URL {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return folder.appending(path: Edition.storage.checkups)
    }

    var latest: Checkup? { unsaved ?? checkups.first }

    /// The one with this id; nil is the last one.
    func checkup(_ id: String?) -> Checkup? {
        guard let id else { return latest }
        return unsaved?.id == id ? unsaved : checkups.first { $0.id == id }
    }

    /// The last one: its actions can still be hidden, and it is about now. The older ones are only read. One that was not
    /// kept does not make the newest of those that were an old one.
    func isCurrent(_ checkup: Checkup) -> Bool { checkup.id == unsaved?.id || checkup.id == checkups.first?.id }

    func isCurrent(_ id: String) -> Bool { checkup(id).map(isCurrent) ?? false }

    // MARK: Networks

    func known(_ network: CheckupNetwork?) -> CheckupKnownNetwork? {
        index(of: network).map { networks[$0] }
    }

    /// Whether the person said the network of this name is theirs. Until asked, it is taken for someone else's.
    func isOwn(ssid: String?) -> Bool { ssid.map { known(CheckupNetwork(ssid: $0))?.own == true } ?? false }

    private func index(of network: CheckupNetwork?) -> Int? {
        guard let network, network.isRecognisable else { return nil }
        // One that was met without its name may have the same router; the one of this name is the closer match.
        let named = network.ssid.flatMap { ssid in networks.firstIndex { $0.ssid == ssid } }
        return named ?? networks.firstIndex { network.isSame(as: $0.network) }
    }

    /// Remembers whose network this is. One that cannot be recognised is asked about every time.
    func answer(own: Bool, for network: CheckupNetwork) {
        guard network.isRecognisable else { return }
        keep(network, own: own)
        save { $0.answer(own: own, for: network) }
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
        var checkup = judge(facts, id: id, startedAt: startedAt, finishedAt: finishedAt)
        let again = { (store: CheckupStore) in _ = store.record(facts, id: id, startedAt: startedAt, finishedAt: finishedAt) }
        guard checkup.isWorthSaving else {
            unsaved = checkup
            if isUnread { missed.append(again) }
            return checkup
        }
        unsaved = nil
        if facts.place == .own, facts.isDone(.devices), let network = facts.network, network.isRecognisable {
            let index = keep(network, own: known(network)?.own ?? true)
            networks[index].devices = CheckupRules.devices(networks[index].devices, seeing: facts.hosts, at: finished)
            networks[index].baselineAt = networks[index].baselineAt ?? finished
        }
        if checkup.network?.isRecognisable == true {
            checkup.unseen = CheckupRules.unseen(in: checkup, after: checkups, isSeen: isSeen(during: checkup))
        }
        checkups.insert(checkup, at: 0)
        checkups = Array(checkups.prefix(Self.limit))
        save(again)
        onChanged?()
        return checkup
    }

    /// What the facts say, against what was known of the network before. Changes nothing: the scene uses it during a run.
    func judge(_ facts: CheckupFacts, id: UUID = UUID(), startedAt: Date = .now, finishedAt: Date = .now) -> Checkup {
        var actions = CheckupRules.actions(facts, known: known(facts.network))
        for index in actions.indices where CheckupRules.isCovered(actions[index], on: facts.network, by: hidden, among: facts.hosts) {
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
        guard let unseen = checkup.unseen else {
            return CheckupRules.compare(checkup, with: checkups, isSeen: isSeen(during: checkup))
        }
        return CheckupRules.compare(checkup, with: checkups) { !unseen.contains($0) }
    }

    /// How far the person has come with their network. Nil when there is nothing to praise, and on an old checkup.
    func progress(of checkup: Checkup) -> CheckupProgress? {
        guard checkup.knownPlace == .own, checkup.isWorthSaving, isCurrent(checkup) else { return nil }
        let progress = CheckupProgress(checkup, among: checkups) { checkup, prints in
            checkup.unseen.map { !$0.contains(prints) } ?? isSeen(during: checkup)(prints)
        }
        return progress.isWorthShowing ? progress : nil
    }

    /// By when the network last saw each device, which is true only until the next checkup.
    private func isSeen(during checkup: Checkup) -> ([String]) -> Bool {
        let devices = known(checkup.network)?.devices ?? []
        return { CheckupRules.isSeen($0, among: devices, since: checkup.startedAt) }
    }

    /// Only this record goes: the networks and their devices stay, so nothing on them turns new.
    func delete(_ id: String) {
        checkups.removeAll { $0.id == id }
        deleted.insert(id)
        // Whichever checkup it is of: its folder does not say.
        report.delete()
        save { $0.delete(id) }
        onChanged?()
    }

    /// The answers about networks outlive checkups deleted one by one. A file that cannot be read may hold anything.
    var hasSomethingToDelete: Bool { latest != nil || !networks.isEmpty || isUnread || hasCopies || stays?.hasSomethingToDelete == true }

    /// The devices of the networks go too, so everything on them is looked at anew. The checklist and what was hidden stay.
    func deleteAll() {
        loadIfNeeded()
        deleted.formUnion((checkups + [unsaved].compactMap(\.self)).map(\.id))
        report.delete()
        checkups = []
        networks = []
        unsaved = nil
        // The checklist and the hidden in a file that cannot be read are not to be lost, so it is only marked. The mark
        // says nothing about anyone, and before the first unlock no other kind of file can be made.
        if isUnread { queue.async { [eraseMark] in try? Data().write(to: eraseMark, options: .noFileProtection) } }
        save { $0.deleteAll() }
        // The files set aside hold the same names and addresses.
        hasCopies = false
        queue.async { [file] in
            for copy in Self.copies(of: file) { try? FileManager.default.removeItem(at: copy) }
        }
        stays?.deleteAll()
        onChanged?()
    }

    /// What was set aside from this file.
    nonisolated static func copies(of file: URL) -> [URL] {
        let folder = file.deletingLastPathComponent(), name = file.deletingPathExtension().lastPathComponent
        return ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { $0.hasPrefix(name + ".") && $0.hasSuffix(".bak") }
            .map { folder.appending(path: $0) }
    }

    // MARK: Hiding

    /// Only the last checkup's actions can be hidden: the older ones keep the verdict they had. `id` is the checkup on
    /// the screen, the last one unless said otherwise.
    func hide(_ action: CheckupAction, in id: String? = nil, at now: Date = .now) {
        guard let checkup = checkup(id), isCurrent(checkup), let rule = action.knownRule else { return }
        mark(action.rule, in: checkup, hidden: true)
        let everywhere = CheckupRules.isHiddenEverywhere(rule)
        if everywhere || checkup.network?.isRecognisable == true {
            let entry = CheckupHidden(rule: action.rule, weight: action.weight, network: everywhere ? nil : checkup.network,
                                      prints: action.subjects.flatMap(\.prints), at: now.milliseconds)
            hidden.removeAll { old in
                old.rule == entry.rule && CheckupRules.isInScope(old, rule, on: checkup.network)
                    && (CheckupWeight(rawValue: old.weight) ?? .now) <= (action.knownWeight ?? .tip)
                    && CheckupRules.devices(in: old).allSatisfy { was in
                        CheckupRules.devices(in: entry).contains { Set(was).isSubset(of: $0) }
                    }
            }
            hidden.append(entry)
        }
        save { $0.hide(action, in: checkup.id, at: now) }
    }

    func unhide(_ action: CheckupAction, in id: String? = nil) {
        guard let checkup = checkup(id), isCurrent(checkup), let rule = action.knownRule else { return }
        mark(action.rule, in: checkup, hidden: false)
        hidden.removeAll { $0.rule == action.rule && CheckupRules.isInScope($0, rule, on: checkup.network) }
        save { $0.unhide(action, in: checkup.id) }
    }

    private func mark(_ rule: String, in checkup: Checkup, hidden: Bool) {
        func change(_ checkup: inout Checkup) {
            for index in checkup.actions.indices where checkup.actions[index].rule == rule {
                checkup.actions[index].hidden = hidden ? true : nil
            }
        }
        if unsaved?.id == checkup.id { change(&unsaved!) } else if checkups.first?.id == checkup.id { change(&checkups[0]) }
    }

    // MARK: Looking again

    /// Puts what another look at one finding has found into the checkup it is of. Older ones are only read.
    func settle(_ look: CheckupRecheck.Look, in id: String, at now: Date = .now) {
        guard let checkup = checkup(id), isCurrent(checkup) else { return }
        let settled = CheckupRecheck.settle(look, in: checkup, known: known(checkup.network), at: now.milliseconds) {
            CheckupRules.isCovered($0, on: checkup.network, by: hidden, among: look.facts.hosts)
        }
        if unsaved?.id == id { unsaved = settled } else if checkups.first?.id == id { checkups[0] = settled }
        save { $0.settle(look, in: id, at: now) }
    }

    // MARK: Checklist

    /// `nil` takes the mark off.
    func mark(_ item: String, _ state: CheckupMark.State?, at now: Date = .now) {
        checklist[item] = state.map { CheckupMark(state: $0.rawValue, at: now.milliseconds) }
        save { $0.mark(item, state, at: now) }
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
            // A list that may be missing, but not be something else, `null` included: then the whole file makes no sense.
            func list<Value>(_ key: CodingKeys) throws -> [Value] where Value: Decodable {
                try values.contains(key) ? values.decode([Readable<Value>].self, forKey: key).compactMap(\.value) : []
            }
            checkups = try list(.checkups)
            networks = try list(.networks)
            hidden = try list(.hidden)
            if values.contains(.checklist) {
                checklist = try values.decode([String: Readable<CheckupMark>].self, forKey: .checklist).compactMapValues(\.value)
            }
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
        let erases = FileManager.default.fileExists(atPath: eraseMark.path)
        let found = read(erases: erases)
        hasCopies = !Self.copies(of: file).isEmpty
        guard var document = found else {
            isUnread = true
            return
        }
        isUnread = false
        if erases {
            document.checkups = []
            document.networks = []
        }
        // As they were made, not by their time: the clock may have been set back in between.
        checkups = document.checkups
        networks = document.networks
        hidden = document.hidden
        checklist = document.checklist
        unsaved = nil
        let changes = missed
        missed = []
        for change in changes { change(self) }
        if erases { save() }
        onChanged?()
    }

    /// What the file holds, empty when there is none. Nil: it is there, but can be neither read nor set aside.
    private func read(erases: Bool) -> Document? {
        guard FileManager.default.fileExists(atPath: file.path) else { return Document() }
        guard let data = try? Data(contentsOf: file) else { return nil }
        if let document = try? JSONDecoder().decode(Document.self, from: data) { return document }
        do {
            if erases {
                // A copy set aside would keep what was to be deleted.
                try FileManager.default.removeItem(at: file)
            } else {
                // Not ours to overwrite: a newer version may have written it.
                let backup = file.deletingPathExtension().appendingPathExtension("\(Date.now.milliseconds).bak")
                try FileManager.default.moveItem(at: file, to: backup)
            }
            return Document()
        } catch {
            return nil
        }
    }

    /// `change` is what has just been done, in case the file is still to be read.
    private func save(_ change: @escaping (CheckupStore) -> Void) {
        if isUnread { missed.append(change) } else { save() }
    }

    private func save() {
        var document = Document()
        document.checkups = checkups
        document.networks = networks
        document.hidden = hidden
        document.checklist = checklist
        // One after another, so an older state never lands on top of a newer one.
        queue.async { [document, file, eraseMark] in
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            do {
                try encoder.encode(document).write(to: file, options: .atomic)
                // Whatever was to be deleted is gone with this, and what is there now is to stay.
                try? FileManager.default.removeItem(at: eraseMark)
            } catch {}
        }
    }

    /// Returns once everything changed so far is on disk.
    func flush() async {
        await withCheckedContinuation { done in queue.async { done.resume() } }
    }
}
