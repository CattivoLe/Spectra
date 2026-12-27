import Foundation
import Observation

/// The last check of a hotel room and the marks in the list of the room. In a file of its own: in that of the checkups an
/// older version would take it for the last checkup of a home, and drop what it does not know at the first change.
@Observable
final class StayStore {
    /// The last made first.
    private(set) var stays: [Stay] = []
    /// The last one, when nothing could be checked and nothing was found: shown, not kept.
    private(set) var unsaved: Stay?
    /// The marks of the room while a check is on its way: it belongs to no record yet.
    private(set) var draft: [String: StayMark]?

    static let limit = 1

    /// The file is there, but could not be read: the phone has not been unlocked since it was turned on. Or it could be
    /// neither understood nor set aside. Until that is settled, nothing is written over it.
    private var isUnread = false
    /// There are files set aside: they hold names and addresses too.
    private var hasCopies = false
    /// What was changed meanwhile, to be done again on top of what the file holds. Not kept across launches.
    @ObservationIgnored private var missed: [(StayStore) -> Void] = []
    @ObservationIgnored private let file: URL
    @ObservationIgnored private let queue = DispatchQueue(label: "cattivole.stays", qos: .utility)

    init(file: URL = StayStore.standardFile) {
        self.file = file
        load()
    }

    nonisolated static var standardFile: URL {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return folder.appending(path: Edition.storage.stays)
    }

    var latest: Stay? { unsaved ?? stays.first }
    var isLatestSaved: Bool { unsaved == nil && !stays.isEmpty }

    // MARK: Checks

    /// A run begins. The marks of the room stay when it is the same place.
    func begin(inSamePlace: Bool) { draft = inSamePlace ? latest?.room ?? [:] : [:] }

    @discardableResult
    func record(_ facts: StayFacts, id: UUID = UUID(), startedAt: Date, finishedAt: Date) -> Stay {
        var network = facts.network
        // Some routers name the network after their hardware address.
        network?.ssid = facts.network?.ssid.flatMap(StayRules.withoutAddress)
        let stay = Stay(
            id: id.uuidString, startedAt: startedAt.milliseconds, finishedAt: finishedAt.milliseconds, rules: StayRules.version,
            network: network, blocks: Dictionary(uniqueKeysWithValues: facts.blocks.map { ($0.key.rawValue, $0.value) }),
            swept: facts.swept, total: facts.total, seen: facts.seen, findings: StayRules.findings(facts), room: draft ?? [:])
        draft = nil
        put(stay)
        return stay
    }

    private func put(_ stay: Stay) {
        if stay.isWorthSaving {
            unsaved = nil
            stays = Array(([stay] + stays).prefix(Self.limit))
        } else {
            unsaved = stay
        }
        save { $0.put(stay) }
    }

    /// The person has found out what it is, or has changed their mind.
    func explain(_ finding: String, in id: String, _ isExplained: Bool) {
        change(id) { stay in
            for index in stay.findings.indices where stay.findings[index].id == finding {
                stay.findings[index].explained = isExplained ? true : nil
            }
        }
    }

    /// `nil` takes the mark off.
    func mark(_ item: StayRoomItem, _ state: StayMark.State?, at now: Date = .now) {
        let mark = state.map { StayMark(state: $0.rawValue, at: now.milliseconds) }
        if draft != nil {
            draft?[item.rawValue] = mark
        } else if let latest {
            change(latest.id) { $0.room[item.rawValue] = mark }
        }
    }

    /// The marks to show: of the check that is on its way, or of the last one.
    func mark(_ item: StayRoomItem) -> StayMark.State? { (draft ?? latest?.room)?[item.rawValue]?.known }

    private func change(_ id: String, _ change: @escaping (inout Stay) -> Void) {
        if unsaved?.id == id { change(&unsaved!) }
        for index in stays.indices where stays[index].id == id { change(&stays[index]) }
        save { $0.change(id, change) }
    }

    func delete(_ id: String) {
        stays.removeAll { $0.id == id }
        if unsaved?.id == id { unsaved = nil }
        save { $0.delete(id) }
    }

    /// A file that cannot be read may hold anything.
    var hasSomethingToDelete: Bool { latest != nil || isUnread || hasCopies }

    /// The file goes whole, with those set aside: nothing in it is to be kept, so it does not have to be read for that.
    func deleteAll() {
        stays = []
        unsaved = nil
        missed = []
        isUnread = false
        hasCopies = false
        queue.async { [file] in
            for old in [file] + CheckupStore.copies(of: file) { try? FileManager.default.removeItem(at: old) }
        }
    }

    // MARK: File

    private nonisolated struct Document: Codable, Sendable {
        static let format = "spectra-stays"
        static let version = 1

        var format = Document.format
        var version = Document.version
        var stays: [Stay] = []

        init() {}

        /// A record without something it has to have makes the whole file broken: it is set aside, not thinned out.
        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            format = try values.decode(String.self, forKey: .format)
            version = try values.decode(Int.self, forKey: .version)
            guard format == Self.format, version <= Self.version else {
                throw DecodingError.dataCorruptedError(forKey: .version, in: values, debugDescription: "Made by a newer version")
            }
            stays = try values.decode([Stay].self, forKey: .stays)
        }
    }

    /// The app is on the screen, so the phone is unlocked.
    func loadIfNeeded() {
        if isUnread { load() }
    }

    private func load() {
        let found = read()
        hasCopies = !CheckupStore.copies(of: file).isEmpty
        guard let found else {
            isUnread = true
            return
        }
        isUnread = false
        stays = found.stays
        unsaved = nil
        let changes = missed
        missed = []
        for change in changes { change(self) }
    }

    /// What the file holds, empty when there is none. Nil: it is there, but can be neither read nor set aside.
    private func read() -> Document? {
        guard FileManager.default.fileExists(atPath: file.path) else { return Document() }
        guard let data = try? Data(contentsOf: file) else { return nil }
        if let document = try? JSONDecoder().decode(Document.self, from: data) { return document }
        // Not ours to overwrite: a newer version may have written it.
        let backup = file.deletingPathExtension().appendingPathExtension("\(Date.now.milliseconds).bak")
        do { try FileManager.default.moveItem(at: file, to: backup) } catch { return nil }
        return Document()
    }

    /// `change` is what has just been done, in case the file is still to be read.
    private func save(_ change: @escaping (StayStore) -> Void) {
        guard !isUnread else { return missed.append(change) }
        var document = Document()
        document.stays = stays
        // One after another, so an older state never lands on top of a newer one.
        queue.async { [document, file] in
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let data = try? encoder.encode(document) { try? data.write(to: file, options: .atomic) }
        }
    }

    /// Returns once everything changed so far is on disk.
    func flush() async {
        await withCheckedContinuation { done in queue.async { done.resume() } }
    }
}
