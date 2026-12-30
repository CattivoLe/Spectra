import Foundation
import Observation

/// A guest of a trap as the phone keeps it.
nonisolated struct TrapVisit: Codable, Equatable, Identifiable, Sendable {
    /// Which sensor told, by its id on the list of sensors.
    var sensor: String
    var seq: UInt32
    var revision: UInt8
    var first: Date?
    var last: Date?
    /// When the phone heard of it: stands in for a time the sensor did not know.
    var heard: Date
    var ip: String
    var mac: String?
    var port: UInt16
    var service: UInt8
    var level: TrapLevel
    var sentPassword: Bool
    var knocks: Int
    var logins: Int
    var users: String
    var request: String
    var client: String
    var tries: [TrapTry]?
    /// It came from this very phone.
    var isOwn: Bool?

    var id: String { "\(sensor)-\(seq)" }
    /// Whose visit it is: the hardware address when the sensor saw one, else the IP address.
    var visitor: String { mac ?? ip }
    var when: Date { last ?? heard }

    init(_ guest: TrapGuest, from sensor: String, at now: Date, isOwn: Bool) {
        self.sensor = sensor
        seq = guest.seq
        revision = guest.revision
        first = guest.firstAge.map { now.addingTimeInterval(-Double($0)) }
        last = guest.lastAge.map { now.addingTimeInterval(-Double($0)) }
        heard = now
        ip = guest.ip
        mac = guest.mac
        port = guest.port
        service = guest.service
        level = guest.level
        sentPassword = guest.sentPassword
        knocks = guest.knocks
        logins = guest.logins
        users = guest.users
        request = guest.request
        client = guest.client
        tries = guest.tries.isEmpty ? nil : guest.tries
        self.isOwn = isOwn ? true : nil
    }

    /// The attempts known before and the new ones: the sensor tells each only once.
    mutating func add(_ more: [TrapTry]?, to known: [TrapTry]?) {
        var all = known ?? []
        for one in more ?? [] where !all.contains(one) && all.count < TrapJournal.triesLimit { all.append(one) }
        tries = all.isEmpty ? nil : all
    }
}

/// Everything one device did at one trap.
nonisolated struct TrapVisitor: Identifiable, Equatable {
    /// The latest first; never empty.
    var visits: [TrapVisit]

    var id: String { visits[0].visitor }
    var ip: String { visits[0].ip }
    var mac: String? { visits[0].mac }
    var last: Date { visits[0].when }
    var level: TrapLevel { visits.map(\.level).max() ?? .touch }
    var isOwn: Bool { visits.contains { $0.isOwn == true } }
    var ports: [UInt16] { Set(visits.map(\.port)).sorted() }
    /// The latest visit's first, each once.
    var tries: [TrapTry] {
        var seen = Set<TrapTry>()
        return visits.flatMap { $0.tries ?? [] }.filter { seen.insert($0).inserted }
    }

    static func all(_ visits: [TrapVisit]) -> [TrapVisitor] {
        Dictionary(grouping: visits, by: \.visitor).values
            .map { TrapVisitor(visits: $0.sorted { ($0.when, $0.seq) > ($1.when, $1.seq) }) }
            .sorted { ($0.last, $0.id) > ($1.last, $1.id) }
    }
}

/// The guests of all traps, kept on this phone. Mirrors TrapJournal.kt.
@Observable
final class TrapJournal {
    static let limit = 500
    /// The sensor remembers 48 guests and offers them again to every phone that connects.
    static let forgottenLimit = 64
    /// Passwords of one visit: a guest that goes through a dictionary must not fill the phone.
    nonisolated static let triesLimit = 100

    /// What is on disk.
    nonisolated struct Document: Codable, Equatable, Sendable {
        var visits: [TrapVisit] = []
        /// Visitors the person does not want to hear about.
        var muted: Set<String> = []
        /// Visits that were cleared, by sensor: number and revision. Only a guest that has done something since comes back.
        var forgotten: [String: [Forgotten]] = [:]
        /// How each trap was last known to be set, for the time it is out of range.
        var statuses: [String: TrapStatus] = [:]
        var baits: [TrapBait]?
        /// What visitors turned out to be called, by visitor.
        var names: [String: String]?
        /// What an export says about each trap, by sensor.
        var exports: [String: Export]?
    }

    nonisolated struct Export: Codable, Equatable, Sendable {
        /// Made at the first export, so that a later one is known to be of the same trap.
        var id: String?
        /// The last known address of the trap: its status loses it while the sensor joins the network.
        var ip: String?
    }

    nonisolated struct Forgotten: Codable, Equatable, Sendable {
        var seq: UInt32
        var revision: UInt8
    }

    private(set) var document: Document
    @ObservationIgnored private let file: URL?
    @ObservationIgnored private let queue = DispatchQueue(label: "cattivole.trap", qos: .utility)

    static var standardFile: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appending(path: "spectra-trap.json")
    }

    /// Without a file nothing is kept.
    init(file: URL? = TrapJournal.standardFile) {
        self.file = file
        guard let file, let data = try? Data(contentsOf: file) else {
            document = Document()
            return
        }
        if let read = try? JSONDecoder().decode(Document.self, from: data) {
            document = read
        } else {
            // Not ours to overwrite: a newer version may have written it.
            document = Document()
            try? FileManager.default.moveItem(at: file, to: file.deletingPathExtension().appendingPathExtension("\(Date.now.milliseconds).bak"))
        }
    }

    // MARK: Guests

    /// Takes a guest in. Returns the visit when it did something not known before, nil when it was only offered again.
    @discardableResult
    func receive(_ guest: TrapGuest, from sensor: String, isOwn: Bool = false, at now: Date = .now) -> TrapVisit? {
        if document.forgotten[sensor]?.contains(Forgotten(seq: guest.seq, revision: guest.revision)) == true { return nil }
        var visit = TrapVisit(guest, from: sensor, at: now, isOwn: isOwn)
        // Numbers start anew on a sensor that was erased: another address or port is another guest.
        if let index = document.visits.firstIndex(where: { $0.sensor == sensor && $0.seq == guest.seq && $0.ip == visit.ip && $0.port == visit.port }) {
            let old = document.visits[index]
            visit.add(visit.tries, to: old.tries)
            guard old.revision != visit.revision else {
                // Offered again over a wider link, a message may hold more of them.
                if visit.tries != old.tries {
                    document.visits[index].tries = visit.tries
                    save()
                }
                return nil
            }
            visit.heard = old.heard
            visit.first = old.first ?? visit.first
            visit.last = visit.last ?? old.last
            visit.isOwn = old.isOwn ?? visit.isOwn
            document.visits[index] = visit
            save()
            return visit.level > old.level || visit.knocks > old.knocks || visit.logins > old.logins ? visit : nil
        }
        document.visits.removeAll { $0.id == visit.id }
        document.visits.insert(visit, at: 0)
        if document.visits.count > Self.limit {
            document.visits.sort { $0.when > $1.when }
            document.visits.removeLast(document.visits.count - Self.limit)
        }
        save()
        return visit
    }

    /// The attempts in a message that are not kept yet.
    func fresh(_ guest: TrapGuest, from sensor: String) -> [TrapTry] {
        if document.forgotten[sensor]?.contains(Forgotten(seq: guest.seq, revision: guest.revision)) == true { return [] }
        let old = document.visits.first { $0.sensor == sensor && $0.seq == guest.seq && $0.ip == guest.ip && $0.port == guest.port }?.tries ?? []
        return guest.tries.filter { !old.contains($0) }
    }

    func visits(of visitor: String, at sensor: String) -> [TrapVisit] {
        document.visits.filter { $0.sensor == sensor && $0.visitor == visitor }
    }

    func visitors(of sensor: String) -> [TrapVisitor] {
        TrapVisitor.all(document.visits.filter { $0.sensor == sensor })
    }

    func clear(_ sensor: String) {
        let gone = document.visits.filter { $0.sensor == sensor }.sorted { $0.when > $1.when }
        let marks = gone.map { Forgotten(seq: $0.seq, revision: $0.revision) }
        document.forgotten[sensor] = Array((marks + (document.forgotten[sensor] ?? [])).prefix(Self.forgottenLimit))
        document.visits.removeAll { $0.sensor == sensor }
        forgetNames()
        save()
    }

    /// The sensor left the list: nothing about it stays.
    func remove(_ sensor: String) {
        document.visits.removeAll { $0.sensor == sensor }
        document.forgotten[sensor] = nil
        document.statuses[sensor] = nil
        document.exports?[sensor] = nil
        forgetNames()
        save()
    }

    // MARK: Names

    func name(of visitor: String) -> String? { document.names?[visitor] }

    /// Only for a guest that is still here.
    func setName(_ name: String, of visitor: String) {
        guard self.name(of: visitor) != name, document.visits.contains(where: { $0.visitor == visitor }) else { return }
        let here = Set(document.visits.map(\.visitor))
        var names = (document.names ?? [:]).filter { here.contains($0.key) }
        names[visitor] = name
        document.names = names
        save()
    }

    /// The names go with their guests.
    private func forgetNames() {
        guard let names = document.names else { return }
        let here = Set(document.visits.map(\.visitor)), left = names.filter { here.contains($0.key) }
        document.names = left.isEmpty ? nil : left
    }

    // MARK: Alerts

    func isMuted(_ visitor: String) -> Bool { document.muted.contains(visitor) }

    func mute(_ visitor: String, _ isMuted: Bool) {
        if isMuted { document.muted.insert(visitor) } else { document.muted.remove(visitor) }
        save()
    }

    // MARK: Baits

    /// The latest first. They belong to no trap: the password is recognized at any.
    var baits: [TrapBait] { document.baits ?? [] }

    func addBait(_ place: String, at now: Date = .now) -> TrapBait {
        let bait = TrapBait.make(place: place, now: now)
        document.baits = [bait] + baits
        save()
        return bait
    }

    func removeBait(_ id: String) {
        document.baits = baits.filter { $0.id != id }
        save()
    }

    func takeBait(_ id: String, at now: Date) {
        guard let index = baits.firstIndex(where: { $0.id == id }), baits[index].taken == nil else { return }
        document.baits?[index].taken = now
        save()
    }

    // MARK: Settings

    func status(of sensor: String) -> TrapStatus? { document.statuses[sensor] }

    func setStatus(_ status: TrapStatus, of sensor: String) {
        guard document.statuses[sensor] != status else { return }
        if let ip = status.ip ?? document.statuses[sensor]?.ip { keepExport(sensor) { $0.ip = ip } }
        document.statuses[sensor] = status
        save()
    }

    // MARK: Export

    /// The trap as an export names it.
    func exported(_ sensor: String) -> TrapExport.Trap {
        let id = document.exports?[sensor]?.id ?? UUID().uuidString.lowercased()
        if document.exports?[sensor]?.id == nil {
            keepExport(sensor) { $0.id = id }
            save()
        }
        let status = status(of: sensor)
        return .init(id: id, status: status, ip: status?.ip ?? document.exports?[sensor]?.ip)
    }

    private func keepExport(_ sensor: String, _ change: (inout Export) -> Void) {
        var all = document.exports ?? [:]
        change(&all[sensor, default: Export()])
        document.exports = all
    }

    // MARK: File

    private func save() {
        guard let file else { return }
        // One after another, so an older state never lands on top of a newer one.
        queue.async { [document] in
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            // Readable after the first unlock: guests come while the phone lies locked.
            guard let data = try? encoder.encode(document), (try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])) != nil else { return }
            // Passwords do not leave this phone. The mark goes with the old file at every write.
            var file = file
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? file.setResourceValues(values)
        }
    }

    /// Returns once everything changed so far is on disk.
    func flush() async {
        await withCheckedContinuation { done in queue.async { done.resume() } }
    }
}
