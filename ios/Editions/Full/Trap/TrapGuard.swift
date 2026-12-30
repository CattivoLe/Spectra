import CoreBluetooth
import Foundation
import Observation
import os

/// Keeps a link to every sensor that stands guard, several at once, next to the one `SensorLink` has with the scanner. A
/// sensor belongs to one of the two: the role decides, and they hand it to each other. iOS brings the app back for a
/// sensor in range even after the app was closed by the system.
@Observable
final class TrapGuard: NSObject {
    enum Reach: Equatable {
        case bluetoothOff
        /// Asked for; iOS completes it whenever the sensor is in range.
        case waiting
        case connected
        /// The sensor is let go of until the person sees to it.
        case refused(SensorHandshake.Refusal)
        /// Left alone, for another phone to pair with it.
        case addingPhone(until: Date)
    }

    let roster: SensorRoster
    let journal: TrapJournal
    private(set) var reach: [String: Reach] = [:]
    /// The sensor kept its old role after it was given a new one.
    private(set) var refused: Set<String> = []
    /// Its new settings wait for it to come into range.
    private(set) var hasOrder: Set<String> = []
    /// The phones each connected sensor knows.
    private(set) var phones: [String: SensorPhones] = [:]
    /// The notices through ntfy, by connected sensor. The sensor keeps the settings.
    private(set) var ntfy: [String: TrapNtfy] = [:]
    /// Connected sensors whose firmware sends none.
    private(set) var tooOldForNtfy: Set<String> = []
    /// Those that have got this phone's words and quiet devices over this link.
    @ObservationIgnored private var toldWords: Set<String> = []
    /// Everything written goes past here: tests and the demo listen.
    @ObservationIgnored var onWrite: (_ data: Data, _ id: String) -> Void = { _, _ in }

    /// Checks of the traps, by sensor: the phone knocks by itself.
    private(set) var checks: [String: TrapCheck] = [:]
    /// What the sensor will say the phone asked for, while a check goes on.
    @ObservationIgnored private var expected: [String: String] = [:]
    /// Read anew each time: the list is changed elsewhere too.
    @ObservationIgnored var savedNetworks: () -> [SavedWiFiNetwork] = { KnownNetworks().all() }
    /// Tests put their own in place of these two.
    @ObservationIgnored var knock: (_ ip: String, _ port: UInt16, _ path: String) async -> Bool = { await TrapKnock.knock($0, port: $1, path: $2) }
    @ObservationIgnored var showCheck: (_ id: String, _ trap: String) async -> Bool = { await TrapNotifier.showCheck(of: $0, trap: $1) }

    /// Guests that are asked for their names, by visitor. False: nobody answered.
    private(set) var asking: [String: Bool] = [:]
    @ObservationIgnored var ask: (_ ip: String, _ directly: Bool) async -> String? = { await TrapNames.ask($0, directly: $1) }
    /// Read anew each time, as the networks are.
    @ObservationIgnored var known: () -> TrapNames = { TrapNames(labels: DeviceLabels(), hosts: KnownHosts()) }
    @ObservationIgnored var showNotice: (TrapAlertPlanner.Plan, TrapVisit, _ trap: String, _ name: String?, TrapScan?) -> Void = {
        TrapNotifier.show($0, visit: $1, trap: $2, name: $3, scan: $4)
    }
    /// When the router was asked about a guest: one that does not know is not asked at every knock.
    @ObservationIgnored private var askedRouter: [String: Date] = [:]
    /// The latest notice about each guest.
    @ObservationIgnored private var notices: [String: (TrapAlertPlanner.Plan, TrapVisit)] = [:]

    /// A sensor scans again: `SensorLink` may have it.
    @ObservationIgnored var onScanner: (UUID) -> Void = { _ in }

    @ObservationIgnored private var central: CBCentralManager?
    @ObservationIgnored private var peripherals: [String: CBPeripheral] = [:]
    @ObservationIgnored private var controls: [String: CBCharacteristic] = [:]
    @ObservationIgnored private var handshakes: [String: SensorHandshake] = [:]
    /// Links in a row that broke before the sensor proved itself.
    @ObservationIgnored private var broken: [String: Int] = [:]
    @ObservationIgnored private let keys = SensorKeys()
    /// Settings for a sensor that is not connected yet. In memory only: a password is among them.
    @ObservationIgnored private var waiting: [String: Data] = [:]
    /// When a sensor was told to stand guard: until it has read that, it still names its old role.
    @ObservationIgnored private var ordered: [String: Date] = [:]
    /// What was written and is not confirmed yet, in order; nil for anything but settings.
    @ObservationIgnored private var writes: [String: [Data?]] = [:]
    @ObservationIgnored private var planner = TrapAlertPlanner()
    @ObservationIgnored private let log = Logger(subsystem: "cattivole.Spectra", category: "trap")

    private static let restoreID = "cattivole.Spectra.traps"
    /// The sensor reads a command within a second, or two when it is just leaving a scan.
    private static let orderTime: TimeInterval = 8

    init(roster: SensorRoster = .shared, journal: TrapJournal = TrapJournal()) {
        self.roster = roster
        self.journal = journal
        super.init()
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-trapDemo") {
            pretend()
            return
        }
        #endif
        if !roster.traps.isEmpty { activate() }
    }

    private func activate() {
        guard central == nil else { return }
        central = CBCentralManager(delegate: self, queue: nil, options: [
            CBCentralManagerOptionShowPowerAlertKey: false,
            CBCentralManagerOptionRestoreIdentifierKey: Self.restoreID,
        ])
    }

    // MARK: Roles

    /// Takes a sensor that says it is a trap.
    func take(_ id: UUID) {
        letGoOfRefusal(id.uuidString)
        roster.setTrap(id.uuidString, true)
        activate()
        connect(id.uuidString)
    }

    /// Makes a sensor a trap, or changes the settings of one. False: the network's name or password is too long.
    @discardableResult
    func set(_ id: String, _ setup: TrapSetup) -> Bool {
        guard let command = setup.command else { return false }
        refused.remove(id)
        letGoOfRefusal(id)
        roster.setTrap(id, true)
        activate()
        order(command, for: id)
        return true
    }

    /// The sensor leaves the network and scans again. Until it is in range the wish waits.
    func backToScanning(_ id: String) {
        refused.remove(id)
        letGoOfRefusal(id)
        order(SensorProtocol.backToScanning, for: id)
    }

    /// The person asks for something: worth another try.
    private func letGoOfRefusal(_ id: String) {
        switch reach[id] {
        case .refused, .addingPhone: reach[id] = nil
        default: break
        }
    }

    /// Takes back a change the sensor has not come for.
    func cancelOrder(_ id: String) {
        waiting[id] = nil
        hasOrder.remove(id)
    }

    /// Forgets the sensor; it stands guard on until somebody gives it another role.
    func remove(_ id: String) {
        release(id)
        waiting[id] = nil
        hasOrder.remove(id)
        refused.remove(id)
        keys.forget(id)
        notices = notices.filter { $0.value.1.sensor != id }
        journal.remove(id)
        TrapNotifier.remove(sensor: id)
    }

    // MARK: Phones of the sensor

    /// Leaves the sensor alone, for another phone to pair with it: it holds one link at a time.
    func addPhone(_ id: String) {
        guard reach[id] == .connected else { return }
        let until = Date.now.addingTimeInterval(TimeInterval(SensorPhones.window))
        write(SensorPhones.accept, to: id)
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard let self, self.reach[id] == .connected else { return }
            self.release(id)
            self.reach[id] = .addingPhone(until: until)
            try? await Task.sleep(for: .seconds(SensorPhones.window))
            if self.reach[id] == .addingPhone(until: until) { self.retry(id) }
        }
    }

    func forgetOtherPhones(_ id: String) { write(SensorPhones.forgetOthers, to: id) }

    /// Makes it nobody's: it stops being a trap, and forgets every phone and all it was told and has found.
    func erase(_ id: String) async {
        write(SensorPhones.erase, to: id)
        try? await Task.sleep(for: .milliseconds(500))
        remove(id)
    }

    /// After a refusal, or when no more phones are awaited.
    func retry(_ id: String) {
        guard roster[id]?.isTrap == true else { return }
        release(id)
        activate()
        connect(id)
    }

    /// See `SensorLink.pairAnew`. The guests stay.
    func pairAnew(_ id: String) {
        keys.forget(id)
        retry(id)
    }

    func clear(_ id: String) {
        notices = notices.filter { $0.value.1.sensor != id }
        journal.clear(id)
        TrapNotifier.remove(sensor: id)
    }

    // MARK: Notices through ntfy

    /// Shown as set at once; the sensor's answer has the last word.
    func setNtfy(_ id: String, _ setup: TrapNtfy.Setup) {
        guard var shown = ntfy[id], let command = setup.command else { return }
        shown.hasToken = setup.token.map { !$0.isEmpty } ?? (shown.hasToken && shown.server == setup.server)
        shown.isOn = setup.isOn
        shown.isAlways = setup.isAlways
        shown.server = setup.server
        shown.topic = setup.topic
        ntfy[id] = shown
        write(command, to: id)
    }

    func testNtfy(_ id: String) {
        ntfy[id]?.result = .sending
        write(Data([TrapProtocol.testNtfy]), to: id)
    }

    func mute(_ visitor: String, _ isMuted: Bool) {
        journal.mute(visitor, isMuted)
        for (id, one) in ntfy where one.isOn { write(TrapNtfy.quiet(journal.document.muted), to: id) }
    }

    private func receive(_ state: TrapNtfy, from id: String) {
        ntfy[id] = state
        guard state.isOn, toldWords.insert(id).inserted else { return }
        write(TrapNtfy.words(TrapTexts.ntfyWords), to: id)
        write(TrapNtfy.quiet(journal.document.muted), to: id)
    }

    private func forgetNtfy(_ id: String) {
        ntfy[id] = nil
        tooOldForNtfy.remove(id)
        toldWords.remove(id)
    }

    // MARK: Names

    /// Asks the guest itself, too, so it may notice.
    func askName(of visitor: TrapVisitor) async {
        guard asking[visitor.id] != true else { return }
        asking[visitor.id] = true
        let name = await ask(visitor.ip, true)
        if let name { journal.setName(name, of: visitor.id) }
        asking[visitor.id] = name == nil ? false : nil
    }

    func forgetAsking(_ visitor: String) {
        if asking[visitor] == false { asking[visitor] = nil }
    }

    /// An address changes hands, so an old guest is not looked up. The guest itself hears nothing.
    private func askRouter(_ visit: TrapVisit, then: @escaping () -> Void) {
        let visitor = visit.visitor, now = Date.now
        guard visit.isOwn != true, journal.name(of: visitor) == nil, now.timeIntervalSince(visit.when) < 3600,
              askedRouter[visitor].map({ now.timeIntervalSince($0) > 600 }) ?? true else { return }
        askedRouter[visitor] = now
        Task { [weak self] in
            guard let self, let name = await self.ask(visit.ip, false) else { return }
            self.journal.setName(name, of: visitor)
            then()
        }
    }

    // MARK: Check

    /// Knocks at the trap from this phone and waits until its sensor tells about it.
    func check(_ id: String, patience: Duration = .seconds(15)) async {
        guard checks[id]?.isRunning != true, let status = journal.status(of: id), let ip = status.ip, let port = TrapCheck.port(of: status) else { return }
        let path = TrapCheck.newPath(), request = "GET \(path)"
        expected[id] = request
        checks[id] = .knocking
        let answered = await knock(ip, port, path)
        // The sensor may have told already.
        guard expected[id] == request else { return }
        if answered {
            checks[id] = .waiting
            let clock = ContinuousClock(), end = clock.now + patience
            while clock.now < end, expected[id] == request { try? await Task.sleep(for: .milliseconds(200)) }
            guard expected[id] == request else { return }
        }
        expected[id] = nil
        checks[id] = answered ? .notTold : .noAnswer
    }

    /// Drops the result of a check, not a check that goes on.
    func forgetCheck(_ id: String) {
        if checks[id]?.isRunning == false { checks[id] = nil }
    }

    private func checked(_ id: String) {
        expected[id] = nil
        Task {
            let shown = await showCheck(id, roster.name(of: id))
            checks[id] = .passed(notices: shown)
        }
    }

    /// What tried passwords are compared with.
    func secrets() -> TrapSecrets { TrapSecrets(baits: journal.baits, networks: savedNetworks()) }

    private func order(_ command: Data, for id: String) {
        if reach[id] == .connected, controls[id] != nil {
            give(command, to: id)
        } else {
            waiting[id] = command
            hasOrder.insert(id)
            connect(id)
        }
    }

    // MARK: Links

    private func connect(_ id: String) {
        guard let central, central.state == .poweredOn else {
            reach[id] = central.map { $0.state == .unknown || $0.state == .resetting } == true ? .waiting : .bluetoothOff
            return
        }
        guard peripherals[id] == nil else { return }
        switch reach[id] {
        case .refused, .addingPhone: return
        default: reach[id] = .waiting
        }
        guard let uuid = UUID(uuidString: id), let peripheral = central.retrievePeripherals(withIdentifiers: [uuid]).first else {
            log.error("no such sensor any more: \(id, privacy: .public)")
            return
        }
        adopt(peripheral)
        central.connect(peripheral)
    }

    private func adopt(_ peripheral: CBPeripheral) {
        peripherals[peripheral.identifier.uuidString] = peripheral
        peripheral.delegate = self
    }

    private func release(_ id: String) {
        if let peripheral = peripherals[id] { central?.cancelPeripheralConnection(peripheral) }
        peripherals[id] = nil
        controls[id] = nil
        writes[id] = nil
        ordered[id] = nil
        reach[id] = nil
        handshakes[id] = nil
        phones[id] = nil
        broken[id] = nil
        forgetNtfy(id)
    }

    private func take(_ step: SensorHandshake.Step, of id: String) {
        switch step {
        case .wait:
            break
        case .write(let data):
            if let control = controls[id] {
                writes[id, default: []].append(nil)
                peripherals[id]?.writeValue(data, for: control, type: .withResponse)
            }
        case .trusted(let newKey):
            if let newKey { keys.keep(newKey, of: id) }
            if reach[id] != .connected { begin(id) }
        // Firmware that obeys any phone is given no password and does not stand guard for this app.
        case .old:
            refuse(id, .changed)
        case .refused(let reason):
            refuse(id, reason)
        }
    }

    private func refuse(_ id: String, _ reason: SensorHandshake.Refusal) {
        log.error("trap refused: \(String(describing: reason), privacy: .public)")
        repeatOrder(id)
        release(id)
        reach[id] = .refused(reason)
    }

    private func give(_ command: Data, to id: String) {
        ordered[id] = command == SensorProtocol.backToScanning ? nil : .now
        write(command, to: id, isOrder: true)
    }

    private func write(_ data: Data, to id: String, isOrder: Bool = false) {
        onWrite(data, id)
        guard let control = controls[id] else { return }
        writes[id, default: []].append(isOrder ? data : nil)
        peripherals[id]?.writeValue(data, for: control, type: .withResponse)
    }

    /// The sensor is listened to: it gets its new settings first, then the time, which it answers with its state.
    private func begin(_ id: String) {
        reach[id] = .connected
        broken[id] = nil
        if phones[id]?.secondsLeft ?? 0 > 0 { write(SensorPhones.acceptNoMore, to: id) }
        if let command = waiting.removeValue(forKey: id) {
            hasOrder.remove(id)
            give(command, to: id)
        }
        write(TrapProtocol.clock(.now), to: id)
    }

    // MARK: Messages

    func receive(_ data: Data, from id: String) {
        switch data.first {
        case TrapProtocol.state:
            if let status = TrapStatus(data) { receive(status, from: id) }
        case TrapProtocol.ntfyState:
            if let state = TrapNtfy(data) { receive(state, from: id) }
        case TrapProtocol.guest:
            guard let guest = TrapGuest(data) else { return }
            // Kept first, confirmed after: the sensor forgets confirmed guests before others.
            let isCheck = expected[id] != nil && expected[id] == guest.request
            // Through a VPN the phone may not know its own address on the Wi‑Fi.
            let isOwn = isCheck || SubnetInfo.current()?.localIP == guest.ip
            let fresh = journal.fresh(guest, from: id)
            let news = journal.receive(guest, from: id, isOwn: isOwn)
            write(TrapProtocol.ack(guest), to: id)
            let finds = fresh.isEmpty || isOwn ? [] : secrets().finds(in: fresh)
            for case .bait(let bait, _) in finds { journal.takeBait(bait, at: .now) }
            // A password that means something is news even when the sensor told about the attempt before.
            if let visit = news ?? (finds.isEmpty ? nil : TrapVisit(guest, from: id, at: .now, isOwn: isOwn)) { alert(visit, finds: finds) }
            if isCheck { checked(id) }
        default:
            break
        }
    }

    private func receive(_ status: TrapStatus, from id: String) {
        if status.isTrap {
            ordered[id] = nil
            journal.setStatus(status, of: id)
            return
        }
        // Settings were just sent, and this may be the state before them.
        if let sent = ordered[id], Date.now.timeIntervalSince(sent) < Self.orderTime {
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(Self.orderTime))
                // A sensor that has gone meanwhile names its role when it is back.
                guard let self, self.ordered[id] == sent, self.reach[id] == .connected else { return }
                self.refused.insert(id)
                self.giveBack(id)
            }
            return
        }
        if ordered[id] != nil { refused.insert(id) }
        giveBack(id)
    }

    private func giveBack(_ id: String) {
        release(id)
        roster.setTrap(id, false)
        if let uuid = UUID(uuidString: id) { onScanner(uuid) }
    }

    private func alert(_ visit: TrapVisit, finds: [TrapFind]) {
        // A device that is not worth a notice otherwise is worth one with the person's own password.
        guard visit.isOwn != true, !finds.isEmpty || !journal.isMuted(visit.visitor) else { return }
        let plan = planner.note("\(visit.sensor) \(visit.visitor)", level: visit.level, port: visit.port, users: TrapTexts.names(in: visit.users), finds: Set(finds), at: .now)
        let guest = "\(visit.sensor) \(visit.visitor)"
        notices[guest] = (plan, visit)
        show(plan, visit)
        // The notice waits a moment for the rest of what the guest does: the name mostly comes in time.
        askRouter(visit) { [weak self] in
            if let self, let (plan, visit) = self.notices[guest], plan.due > .now { self.show(plan, visit) }
        }
    }

    private func show(_ plan: TrapAlertPlanner.Plan, _ visit: TrapVisit) {
        let names = known(), kept = journal.name(of: visit.visitor)
        let name = names.label(ip: visit.ip, mac: visit.mac, kept: kept) ?? kept ?? names.host(ip: visit.ip, mac: visit.mac)
        // What the guest was months ago says little about now.
        let around = journal.visits(of: visit.visitor, at: visit.sensor).filter { abs($0.when.timeIntervalSince(visit.when)) < 3600 }
        showNotice(plan, visit, roster.name(of: visit.sensor), name, TrapScan(around))
    }

    #if DEBUG && targetEnvironment(simulator)
    /// There is no Bluetooth in the simulator: messages as sensors would send them, to look at the screens.
    private func pretend() {
        func bytes(_ text: String) -> Data { Data([UInt8(text.utf8.count)]) + Data(text.utf8) }
        func guest(_ seq: UInt8, ip: UInt8, mac: [UInt8], port: UInt16, service: TrapService, level: TrapLevel, age: UInt8, logins: UInt8 = 0,
                   users: String = "", request: String = "", client: String = "", tries: String = "") -> Data {
            Data([TrapProtocol.guest, seq, 0, 0, 0, 1, age, 1, 0, 0, age, 0, 0, 0, 192, 168, 1, ip] + mac
                + [UInt8(port & 0xFF), UInt8(port >> 8), service.rawValue, level.rawValue, logins > 0 ? 1 : 0, max(1, logins), 0, logins, 0])
                + bytes(users) + bytes(request) + bytes(client) + bytes(tries)
        }
        let camera = "00000000-0000-0000-0000-0000000000C5", server = "00000000-0000-0000-0000-000000000053"
        for (id, board, title) in [(camera, "ESP32-C5", "Hallway"), (server, "ESP32-S3", "")] {
            roster.add(id, board: board)
            roster.rename(id, title)
            roster.setTrap(id, true)
        }
        reach = [camera: .connected, server: .waiting]
        ntfy[camera] = TrapNtfy()
        onWrite = { [weak self] data, id in
            guard id == camera, data.first == TrapProtocol.testNtfy else { return }
            Task {
                try? await Task.sleep(for: .seconds(1))
                self?.ntfy[id]?.result = .sent
                self?.ntfy[id]?.lastSent = .now
            }
        }
        let bait = journal.baits.first ?? journal.addBait("Work laptop")
        savedNetworks = { [SavedWiFiNetwork(ssid: "Attic", password: "Attic-2019")] }
        // The made-up address may be somebody's: nothing goes out to it.
        knock = { [weak self] _, _, path in
            try? await Task.sleep(for: .seconds(1))
            self?.receive(guest(4, ip: 60, mac: [0x3C, 0x22, 0xFB, 0x44, 0x55, 0x66], port: 80, service: .http, level: .talk, age: 0, request: "GET \(path)", client: "Spectra"), from: camera)
            return true
        }
        ask = { _, directly in
            try? await Task.sleep(for: .seconds(1))
            return directly ? "Office-MacBook" : nil
        }
        let phone: [UInt8] = [0x3C, 0x22, 0xFB, 0x11, 0x22, 0x33], unknown = [UInt8](repeating: 0, count: 6)
        receive(Data([TrapProtocol.state, 1, 1, 2, 192, 168, 1, 77, 0x0F, 0, 0, 0]) + bytes("IPCamera-02") + bytes("Attic"), from: camera)
        for message in [
            guest(1, ip: 50, mac: phone, port: 80, service: .http, level: .login, age: 200, logins: 3, users: "admin, root", request: "GET /login", client: "curl/8.7.1", tries: "admin\tadmin\nroot\t12345678\nadmin\tAttic-2019\nadmin\t\(bait.password)"),
            guest(2, ip: 50, mac: phone, port: 23, service: .telnet, level: .scan, age: 230),
            guest(3, ip: 1, mac: unknown, port: 554, service: .rtsp, level: .talk, age: 90, request: "OPTIONS *"),
            guest(5, ip: 64, mac: [0x3C, 0x22, 0xFB, 0x77, 0x88, 0x99], port: 80, service: .http, level: .scan, age: 30,
                  request: "GET /nice%20ports%2C/Tri%6Eity.txt%2ebak", client: "Mozilla/5.0 (compatible; Nmap Scripting Engine;"),
        ] { receive(message, from: camera) }
    }
    #endif
}

extension TrapGuard: CBCentralManagerDelegate {
    func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        for peripheral in dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral] ?? [] {
            adopt(peripheral)
            reach[peripheral.identifier.uuidString] = .waiting
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central.state == .poweredOn else {
            // The links are gone with it, and the objects are not valid any more.
            if central.state != .unknown, central.state != .resetting {
                for id in Array(writes.keys) { repeatOrder(id) }
                peripherals = [:]
                controls = [:]
                handshakes = [:]
                phones = [:]
                for id in Array(ntfy.keys) + Array(tooOldForNtfy) { forgetNtfy(id) }
                for sensor in roster.traps { reach[sensor.id] = .bluetoothOff }
            }
            return
        }
        for (id, peripheral) in peripherals {
            if roster[id]?.isTrap != true {
                release(id)
            } else if peripheral.state == .connected {
                peripheral.discoverServices([SensorProtocol.service])
            } else {
                central.connect(peripheral)
            }
        }
        for sensor in roster.traps { connect(sensor.id) }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripherals[peripheral.identifier.uuidString] == peripheral else { return }
        peripheral.discoverServices([SensorProtocol.service])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        lost(peripheral, error)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        lost(peripheral, error)
    }

    /// Out of range or restarted: the request stays with iOS until the sensor is back.
    private func lost(_ peripheral: CBPeripheral, _ error: Error?) {
        let id = peripheral.identifier.uuidString
        guard peripherals[id] == peripheral else { return }
        if (error as? CBError)?.code == .peerRemovedPairingInformation {
            refuse(id, .forgotten)
            return
        }
        if let handshake = handshakes.removeValue(forKey: id), !handshake.isDone {
            broken[id, default: 0] += 1
            if handshake.isPairing || broken[id, default: 0] >= 3 {
                refuse(id, .notPaired)
                return
            }
        }
        phones[id] = nil
        forgetNtfy(id)
        controls[id] = nil
        reach[id] = .waiting
        repeatOrder(id)
        central?.connect(peripheral)
    }

    /// Settings the sensor has not confirmed go out again with the next link, unless there are newer ones.
    private func repeatOrder(_ id: String) {
        guard let order = writes.removeValue(forKey: id)?.compactMap({ $0 }).last, waiting[id] == nil else { return }
        waiting[id] = order
        hasOrder.insert(id)
    }
}

extension TrapGuard: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let service = peripheral.services?.first(where: { $0.uuid == SensorProtocol.service }) else { return }
        peripheral.discoverCharacteristics([SensorProtocol.info, SensorProtocol.control, SensorProtocol.results], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        let id = peripheral.identifier.uuidString
        guard peripherals[id] == peripheral, let found = service.characteristics,
              let info = found.first(where: { $0.uuid == SensorProtocol.info }),
              let results = found.first(where: { $0.uuid == SensorProtocol.results }) else { return }
        controls[id] = found.first { $0.uuid == SensorProtocol.control }
        do {
            // The list of services may be read twice within one link.
            if handshakes[id] == nil { handshakes[id] = SensorHandshake(key: try keys.key(of: id)) }
        } catch {
            // The phone was not unlocked since it started: later.
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(30))
                if self?.peripherals[id] == peripheral, self?.handshakes[id] == nil { peripheral.discoverServices([SensorProtocol.service]) }
            }
            return
        }
        peripheral.readValue(for: info)
        // Already so when iOS brought the app back with the link still up: the sensor gives its word after Info is read.
        if results.isNotifying { _ = handshakes[id]?.subscribed() } else { peripheral.setNotifyValue(true, for: results) }
    }

    func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
        peripheral.discoverServices([SensorProtocol.service])
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        let id = peripheral.identifier.uuidString
        guard characteristic.uuid == SensorProtocol.results, characteristic.isNotifying, peripherals[id] == peripheral else { return }
        if let step = handshakes[id]?.subscribed() { take(step, of: id) }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        let id = peripheral.identifier.uuidString
        guard characteristic.uuid == SensorProtocol.control, error == nil, peripherals[id] == peripheral, writes[id]?.isEmpty == false else { return }
        writes[id]?.removeFirst()
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        let id = peripheral.identifier.uuidString
        guard let data = characteristic.value, peripherals[id] == peripheral else { return }
        if characteristic.uuid == SensorProtocol.info {
            let info = try? JSONDecoder().decode(SensorInfo.self, from: data)
            if let proto = info?.proto, proto < SensorProtocol.ntfyVersion { tooOldForNtfy.insert(id) }
            if let step = handshakes[id]?.read(proto: info?.proto ?? 0, own: info?.own) { take(step, of: id) }
            return
        }
        guard characteristic.uuid == SensorProtocol.results else { return }
        if let known = SensorPhones(data) { phones[id] = known }
        if let step = handshakes[id]?.receive(data) { take(step, of: id) }
        // Whatever a sensor says before it proved itself is not taken.
        if handshakes[id]?.isDone == true { receive(data, from: id) }
    }
}
