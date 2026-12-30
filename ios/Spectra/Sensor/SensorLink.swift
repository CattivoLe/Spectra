import CoreBluetooth
import Foundation
import Observation
import UIKit
import os

/// Connection and firmware update trail, readable in Console as subsystem cattivole.spectra.
private let log = Logger(subsystem: "cattivole.spectra", category: "sensor")

/// The Bluetooth connection to a Spectra sensor (a Cardputer or a bare ESP32 board running the firmware in
/// /firmware), or the built-in demo standing in for one.
///
/// Not everyone has a sensor, so Bluetooth is not touched for it until one is looked for: `activate()` runs at launch
/// only when a sensor was connected before.
@Observable
final class SensorLink: NSObject {
    enum State: Equatable {
        case bluetoothUnavailable(Unavailability)
        case idle
        case searching
        case connecting(name: String)
        case connected(name: String)
        case demo
    }

    enum Unavailability: Equatable {
        case starting, poweredOff, unauthorized, unsupported
    }

    struct DiscoveredSensor: Identifiable, Equatable {
        var id: UUID
        var name: String
        var rssi: Int
        var lastSeen: Date
    }

    private(set) var state: State = .idle
    /// A sensor was connected on this phone and not removed since. Remembered.
    private(set) var hasSensor: Bool {
        didSet { UserDefaults.standard.set(hasSensor, forKey: Keys.hasSensor) }
    }
    /// Every sensor this phone knows; this link is to one of those that scan.
    let roster: SensorRoster
    /// The connected sensor turned out to stand guard: whoever looks after traps takes it over. Set by the edition; without
    /// it the sensor stays here, and the screen offers to put it back to scanning.
    @ObservationIgnored var onTrap: ((UUID) -> Void)?
    /// Looking for one more sensor while this one stays connected.
    private(set) var isLookingForMore = false
    /// "Find sensor" was pressed before Bluetooth was up.
    private var wantsSearch = false
    private(set) var discovered: [DiscoveredSensor] = []
    private(set) var info: SensorInfo?
    /// Why the sensor asked for last was let go of. Its name comes with it: it may not be on the list.
    private(set) var refusal: (id: UUID, name: String, reason: SensorHandshake.Refusal)?
    /// The phones the sensor knows; nil when its firmware lets any phone in.
    private(set) var phones: SensorPhones?
    /// The sensor was left alone for another phone to pair with it.
    private(set) var adding: (id: UUID, until: Date)?
    /// The system asks the person to agree to the pairing.
    var isPairing: Bool { handshake?.isPairing == true }
    private var handshake: SensorHandshake?
    private let keys = SensorKeys()
    /// Links in a row that broke before the sensor proved itself.
    private var brokenHandshakes = 0
    private(set) var batteryLevel: Int?
    private(set) var isCharging: Bool?
    private(set) var loraDevices: [SensorProtocol.LoRaDevice] = []
    private(set) var loraScanning = false
    /// Frequency and spreading factor of the dwell in progress. Nil until the
    /// first step of a scan, and again once the scan ends.
    private(set) var loraTune: (freqKHz: UInt32, spreadingFactor: Int, step: Int, total: Int)?
    private var loraWatch: Task<Void, Never>?
    /// The networks with passwords the app shares with the sensor. Only the Full edition keeps any.
    let saved = SavedNetworkList()
    struct CapFix: Equatable {
        var latitude: Double
        var longitude: Double
        var satellites: Int
    }
    private(set) var capFix: CapFix?
    /// Set while an application image is being sent to the sensor.
    private(set) var firmwareUpdate: FirmwareUpdateProgress?

    // MARK: Raw frame capture

    /// A short, thinned sniff of one channel, collected from `0x24` frames and
    /// written to a `.pcap` on the phone.
    private(set) var rawCapturing = false
    private(set) var rawFrameCount = 0
    private(set) var rawByteCount = 0
    /// Which WPA 4-way handshake messages (1…4) have been heard in this capture,
    /// updated as frames arrive so the recording screen can show them live.
    private(set) var rawEapolMessages: Set<Int> = []
    /// True once any frame was lost — the capture has gaps, which is expected
    /// over BLE and worth saying in the UI.
    private(set) var rawDropped = false
    /// The network whose card started the current or last capture.
    private(set) var rawCaptureNetwork: BSSID?
    private var rawFrames: [PcapWriter.Frame] = []
    private var rawAssembler = RawFrameAssembler()
    private var rawCaptureStart: Date?
    private var rawFirstDeviceTs: UInt32?
    private var demoRawTask: Task<Void, Never>?
    /// Stop on our own once a capture reaches these, so a run cannot grow without
    /// bound on the narrow BLE link.
    static let rawFrameCap = 2000
    static let rawByteCap = 1_000_000

    /// Seconds between automatic scans while connected; 0 means scan only on
    /// request. Remembered across launches.
    var liveInterval: Int {
        didSet {
            UserDefaults.standard.set(liveInterval, forKey: Keys.liveInterval)
            send(.setInterval(seconds: liveInterval))
            send(.setPeer(name: UIDevice.current.name))
            demo?.interval = liveInterval
        }
    }

    /// How the sensor announces findings on its own. Remembered across launches.
    enum AlertMode: Int, CaseIterable, Identifiable {
        case soundAndLight = 3
        case lightOnly = 2
        case soundOnly = 1
        case silent = 0

        var id: Int { rawValue }
        var sound: Bool { rawValue & 0x01 != 0 }
        var light: Bool { rawValue & 0x02 != 0 }

        var label: String {
            switch self {
            case .soundAndLight: String(localized: "Sound and light")
            case .lightOnly: String(localized: "Light only")
            case .soundOnly: String(localized: "Sound only")
            case .silent: String(localized: "Silent")
            }
        }
    }

    var alertMode: AlertMode {
        didSet {
            UserDefaults.standard.set(alertMode.rawValue, forKey: Keys.alertMode)
            send(.setAlerts(sound: alertMode.sound, light: alertMode.light))
        }
    }

    /// Watched BSSIDs and Bluetooth addresses, in the form the sensor matches.
    private var watchedAddresses: [BSSID] = []

    /// Hands the watch list to the sensor. Ids that are not addresses are skipped.
    func setWatched(_ ids: Set<String>) {
        let addresses = ids.compactMap(SensorProtocol.Command.address(fromWatchID:))
            .sorted { $0.description < $1.description }
        guard addresses != watchedAddresses else { return }
        watchedAddresses = addresses
        send(.setWatch(addresses: addresses))
    }

    private func pushAlertSettings() {
        send(.setAlerts(sound: alertMode.sound, light: alertMode.light))
        send(.setWatch(addresses: watchedAddresses))
    }

    var isConnected: Bool {
        switch state {
        case .connected, .demo: true
        default: false
        }
    }

    private let store: NetworkStore
    private let history: HistoryStore
    private var central: CBCentralManager?
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var sensor: CBPeripheral?
    private var control: CBCharacteristic?
    private var infoCharacteristic: CBCharacteristic?
    private var firmware: CBCharacteristic?
    private var userDisconnected = false
    /// The sensor let go of for the one being connected.
    private var previous: UUID?
    private var firmwareWriteWait: CheckedContinuation<Void, Error>?
    private var firmwareWriteGeneration = 0
    private var pendingStatuses: [FirmwareUpdate.Status] = []
    private var firmwareCancel = false
    private var updateTask: Task<Void, Never>?
    /// Set when a drop should be followed by a scan, not by sitting on
    /// "Not connected". A firmware install and a reboot both set it.
    private var shouldReconnect = false
    private var demo: DemoSensor?
    /// Questions about the network the sensor has not answered yet, by request id.
    private var questions: [UInt8: LANQuestion] = [:]
    private var lastQuestion: UInt8 = 0

    private struct LANQuestion {
        var continuation: CheckedContinuation<LANHelp.Addresses?, Never>
        var found: [String: MACAddress] = [:]
        var parts: Set<Int> = []
        var timeout: Task<Void, Never>
    }

    private enum Keys {
        static let lastSensor = "lastSensorIdentifier"
        static let hasSensor = "sensorAdded"
        static let liveInterval = "liveInterval"
        static let alertMode = "sensorAlertMode"
    }

    static let liveIntervals = [0, 10, 30, 60, 120, 180, 240]

    static func intervalLabel(_ seconds: Int) -> String {
        if seconds <= 0 { return String(localized: "Off") }
        if seconds.isMultiple(of: 60) {
            return String(localized: "Every \(seconds / 60) min")
        }
        return String(localized: "Every \(seconds) s")
    }

    init(store: NetworkStore, history: HistoryStore, roster: SensorRoster = .shared) {
        self.store = store
        self.history = history
        self.roster = roster
        let saved = UserDefaults.standard.object(forKey: Keys.liveInterval) as? Int
        liveInterval = saved.flatMap { Self.liveIntervals.contains($0) ? $0 : nil } ?? 30
        let savedAlerts = UserDefaults.standard.object(forKey: Keys.alertMode) as? Int
        alertMode = savedAlerts.flatMap(AlertMode.init(rawValue:)) ?? .soundAndLight
        // Versions before the flag remembered only the sensor itself.
        hasSensor = UserDefaults.standard.object(forKey: Keys.hasSensor) as? Bool
            ?? (UserDefaults.standard.string(forKey: Keys.lastSensor) != nil)
        super.init()
        // Versions before the list knew one sensor.
        if roster.sensors.isEmpty, hasSensor, let last = UserDefaults.standard.string(forKey: Keys.lastSensor) {
            roster.add(last, board: "")
        }
        self.saved.send = { [weak self] in self?.send($0) }
        if hasSensor { activate() }
    }

    /// Brings Bluetooth up for the sensor. The first call shows the system's Bluetooth question.
    private func activate() {
        guard central == nil else { return }
        state = .bluetoothUnavailable(.starting)
        central = CBCentralManager(delegate: self, queue: nil, options: [CBCentralManagerOptionShowPowerAlertKey: false])
    }

    // MARK: Actions

    func startSearching() {
        guard central?.state == .poweredOn else {
            wantsSearch = true
            activate()
            return
        }
        beginScan(autoConnect: false)
    }

    /// Looks for sensors the phone does not know yet, without letting go of the connected one.
    func lookForMore() {
        guard let central, central.state == .poweredOn, state != .demo else {
            startSearching()
            return
        }
        guard sensor != nil else {
            beginScan(autoConnect: false)
            return
        }
        discovered = []
        isLookingForMore = true
        central.scanForPeripherals(withServices: [SensorProtocol.service], options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
    }

    func stopSearching() {
        if isLookingForMore {
            isLookingForMore = false
            central?.stopScan()
        }
        guard state == .searching else { return }
        central?.stopScan()
        state = .idle
    }

    /// The sensor that is connected, or that a connection is asked for.
    var sensorID: UUID? { sensor?.identifier }

    /// The one connected before is let go of, and stays on the list.
    func connect(to id: UUID) {
        guard let central, central.state == .poweredOn else {
            // Bluetooth is not up yet: `restoreLastSensor` takes it from here.
            UserDefaults.standard.set(id.uuidString, forKey: Keys.lastSensor)
            activate()
            return
        }
        guard sensor?.identifier != id, let peripheral = peripherals[id] ?? central.retrievePeripherals(withIdentifiers: [id]).first else { return }
        peripherals[id] = peripheral
        central.stopScan()
        isLookingForMore = false
        refusal = nil
        adding = nil
        previous = sensor?.identifier
        if let old = sensor {
            central.cancelPeripheralConnection(old)
            resetConnection()
        }
        userDisconnected = false
        sensor = peripheral
        peripheral.delegate = self
        state = .connecting(name: name(of: peripheral))
        central.connect(peripheral)
    }

    /// Lets go of the sensor for another link of this app to take it. It stays on the list.
    func letGo(of id: String) {
        if sensor?.identifier.uuidString == id { disconnect() }
    }

    /// Writes a command of the edition's own, such as the settings of the trap.
    func write(_ data: Data) {
        guard let sensor, let control, case .connected = state else { return }
        sensor.writeValue(data, for: control, type: .withResponse)
    }

    /// Asks for the Info again: the sensor changes its role a moment after the command.
    func readInfo() {
        guard let sensor, let infoCharacteristic, case .connected = state else { return }
        sensor.readValue(for: infoCharacteristic)
    }

    func disconnect() {
        userDisconnected = true
        previous = nil
        isLookingForMore = false
        shouldReconnect = false
        wantsSearch = false
        adding = nil
        brokenHandshakes = 0
        UserDefaults.standard.removeObject(forKey: Keys.lastSensor)
        if let sensor {
            central?.cancelPeripheralConnection(sensor)
        }
        resetConnection()
        state = .idle
    }

    /// Forgets the sensor of this link. After the last one the next launch leaves Bluetooth alone. What it saved in
    /// History stays.
    func removeSensor() {
        if state == .demo { setDemo(false) }
        let id = sensor?.identifier.uuidString ?? UserDefaults.standard.string(forKey: Keys.lastSensor) ?? roster.scanners.first?.id
        disconnect()
        if let id { drop(id) }
    }

    /// After a refusal: the person says that the sensor is theirs, so the old key goes and a new one comes.
    func pairAnew(_ id: UUID) {
        keys.forget(id.uuidString)
        connect(to: id)
    }

    private func drop(_ id: String) {
        roster.remove(id)
        keys.forget(id)
        if refusal?.id.uuidString == id { refusal = nil }
        hasSensor = !roster.sensors.isEmpty
    }

    // MARK: Phones of the sensor

    /// Leaves the sensor alone, for another phone to pair with it: it holds one link at a time.
    func addPhone() {
        guard let sensor, phones != nil, case .connected = state else { return }
        let id = sensor.identifier, until = Date.now.addingTimeInterval(TimeInterval(SensorPhones.window))
        write(SensorPhones.accept)
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            guard self.sensor == sensor else { return }
            userDisconnected = true
            central?.cancelPeripheralConnection(sensor)
            resetConnection()
            state = .idle
            adding = (id, until)
            try? await Task.sleep(for: .seconds(SensorPhones.window))
            if adding?.until == until { stopAdding() }
        }
    }

    func stopAdding() {
        guard let adding else { return }
        connect(to: adding.id)
    }

    func forgetOtherPhones() { write(SensorPhones.forgetOthers) }

    /// Makes it nobody's: it forgets every phone, every password and all it has found, and leaves the list.
    func eraseSensor() {
        guard phones != nil else { return }
        write(SensorPhones.erase)
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            removeSensor()
        }
    }

    /// Forgets any sensor of the list.
    func forget(_ id: String) {
        if sensor?.identifier.uuidString == id { removeSensor() } else { drop(id) }
    }

    func scanLoRa() {
        guard state != .demo, !loraScanning else { return }
        loraDevices = []
        loraTune = nil
        loraScanning = true
        armLoraWatch()
        send(.scanLoRa)
    }

    /// The line the Cardputer draws while it dwells: frequency, SF, and how
    /// far through the channel list this step is.
    var loraStatus: String {
        guard let tune = loraTune else {
            return String(localized: "Scanning the 864–870 MHz band…")
        }
        return String(
            format: "%d.%03d MHz · SF%d · %d/%d",
            Int(tune.freqKHz / 1000),
            Int(tune.freqKHz % 1000),
            tune.spreadingFactor,
            tune.step,
            tune.total
        )
    }

    /// A quiet pass is about forty seconds. If the end notice is lost, stop
    /// the spinner once the link has been silent for two minutes.
    private func armLoraWatch() {
        loraWatch?.cancel()
        loraWatch = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 120_000_000_000)
            guard !Task.isCancelled, let self, self.loraScanning else { return }
            self.loraScanning = false
            self.loraTune = nil
        }
    }

    private func endLoraScan() {
        loraWatch?.cancel()
        loraWatch = nil
        loraScanning = false
        loraTune = nil
    }

    func scanNow() {
        if let demo {
            demo.scan()
        } else {
            send(.scanOnce)
        }
    }

    /// Whether the connected sensor can capture on `channel`.
    enum CaptureSupport: Equatable {
        case ok
        /// A 5 GHz channel on a sensor that hears 2.4 GHz only (Cardputer, WROOM-32).
        case bandNotHeard
        /// A 5 GHz channel on a sensor whose firmware ignores captures above channel 14.
        case firmwareTooOld(version: String)
    }

    /// The firmware that first tunes a raw capture to 5 GHz channels.
    static let fiveGHzCaptureFirmware = "0.10.1"

    func captureSupport(channel: Int) -> CaptureSupport {
        guard demo == nil, let info else { return .ok }
        return Self.captureSupport(channel: channel, bands: info.bands, firmware: info.fw)
    }

    static func captureSupport(channel: Int, bands: [String], firmware: String) -> CaptureSupport {
        guard channel > 14 else { return .ok }
        guard bands.contains("5") else { return .bandNotHeard }
        if firmware.compare(fiveGHzCaptureFirmware, options: .numeric) == .orderedAscending {
            return .firmwareTooOld(version: firmware)
        }
        return .ok
    }

    /// Begin a raw-frame capture on `channel`. `bssid` is an optional filter;
    /// left nil, the sensor sends every frame on the channel. `network` is the
    /// card the capture was started from, which alone shows its frames.
    func startRawCapture(channel: Int, bssid: BSSID? = nil, network: BSSID? = nil) {
        guard isConnected, !rawCapturing else { return }
        rawCaptureNetwork = network
        rawFrames.removeAll(keepingCapacity: true)
        rawAssembler = RawFrameAssembler()
        rawFrameCount = 0
        rawByteCount = 0
        rawEapolMessages = []
        rawDropped = false
        rawCaptureStart = .now
        rawFirstDeviceTs = nil
        rawCapturing = true
        if demo != nil {
            startDemoRawCapture(channel: channel)
        } else {
            send(.startRawCapture(channel: channel, bssid: bssid))
        }
    }

    func stopRawCapture() {
        guard rawCapturing else { return }
        rawCapturing = false
        demoRawTask?.cancel()
        demoRawTask = nil
        if demo == nil {
            send(.stopRawCapture)
        }
    }

    /// The captured frames as a `.pcap` (radiotap link type), ready to share.
    func rawCapturePcap() -> Data {
        PcapWriter.pcap(rawFrames)
    }

    /// Drop a capture in progress because the link or the demo went away. The
    /// frames already collected stay, so a finished capture can still be saved.
    private func endRawCapture() {
        rawCapturing = false
        demoRawTask?.cancel()
        demoRawTask = nil
    }

    /// Feeds synthetic beacons so the capture flow works in the simulator's demo.
    private func startDemoRawCapture(channel: Int) {
        demoRawTask?.cancel()
        demoRawTask = Task { [weak self] in
            var seq: UInt16 = 0
            let start = DispatchTime.now().uptimeNanoseconds
            while !Task.isCancelled {
                guard let self, self.rawCapturing else { return }
                let frame = Self.demoBeacon(channel: channel, seq: seq)
                let micros = UInt32(truncatingIfNeeded: (DispatchTime.now().uptimeNanoseconds - start) / 1000)
                let fragment = SensorProtocol.RawFrameFragment(
                    seq: seq, fragmentIndex: 0, fragmentCount: 1,
                    timestampMicros: micros, channel: channel,
                    rssi: Int.random(in: -82 ... -42), originalLength: frame.count, payload: frame
                )
                self.handleRawFrame(fragment)
                seq &+= 1
                try? await Task.sleep(for: .milliseconds(140))
            }
        }
    }

    /// A minimal 802.11 beacon for the demo: enough for the decoder to name it.
    private static func demoBeacon(channel: Int, seq: UInt16) -> [UInt8] {
        let bssid: [UInt8] = [0x02, 0x00, 0x5E, 0x10, 0x00, UInt8(truncatingIfNeeded: Int(seq) % 4)]
        var frame: [UInt8] = [0x80, 0x00, 0x00, 0x00]      // beacon, no duration
        frame += [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF]      // addr1 broadcast
        frame += bssid                                      // addr2
        frame += bssid                                      // addr3
        frame += [0x00, 0x00]                               // sequence control
        frame += [UInt8](repeating: 0, count: 8)            // timestamp
        frame += [0x64, 0x00]                               // beacon interval
        frame += [0x01, 0x04]                               // capability info
        let ssid = Array("Spectra-Demo".utf8)
        frame += [0x00, UInt8(ssid.count)] + ssid           // SSID element
        frame += [0x03, 0x01, UInt8(clamping: channel)]     // DS parameter set
        return frame
    }

    private func handleRawFrame(_ fragment: SensorProtocol.RawFrameFragment) {
        guard rawCapturing else { return }
        guard let completed = rawAssembler.ingest(fragment) else {
            rawDropped = rawAssembler.dropped > 0
            return
        }
        if rawFirstDeviceTs == nil { rawFirstDeviceTs = completed.timestampMicros }
        let base = rawCaptureStart ?? .now
        // Unsigned subtraction wraps cleanly across the sensor's 32-bit clock.
        let delta = completed.timestampMicros &- (rawFirstDeviceTs ?? completed.timestampMicros)
        rawFrames.append(PcapWriter.Frame(
            timestamp: base.addingTimeInterval(Double(delta) / 1_000_000),
            channel: completed.channel,
            rssi: completed.rssi,
            originalLength: completed.originalLength,
            bytes: completed.bytes
        ))
        rawFrameCount = rawFrames.count
        rawByteCount += completed.bytes.count
        if let message = PacketDissector.dissect(linkType: .ieee802_11, completed.bytes).eapolMessage {
            rawEapolMessages.insert(message)
        }
        rawDropped = rawAssembler.dropped > 0
        if rawFrameCount >= Self.rawFrameCap || rawByteCount >= Self.rawByteCap {
            stopRawCapture()
        }
    }

    func installFirmware(_ image: Data) {
        guard firmwareUpdate?.isRunning != true else { return }
        do {
            try FirmwareUpdate.validate(image)
        } catch let error as FirmwareUpdate.ImageError {
            firmwareUpdate = FirmwareUpdateProgress(stage: .failed(error.message))
            return
        } catch {
            firmwareUpdate = FirmwareUpdateProgress(stage: .failed(String(localized: "Could not read the firmware file.")))
            return
        }
        firmwareCancel = false
        pendingStatuses.removeAll()
        firmwareUpdate = FirmwareUpdateProgress(stage: .preparing)
        updateTask = Task {
            guard await self.waitUntilReadyForUpdate() else {
                if self.firmwareCancel {
                    self.firmwareUpdate = FirmwareUpdateProgress(stage: .failed(FirmwareUpdate.TransferError.cancelled.message))
                } else {
                    self.firmwareUpdate = FirmwareUpdateProgress(stage: .failed(self.notReadyMessage))
                    self.shouldReconnect = true
                    self.beginScan(autoConnect: true)
                }
                return
            }
            await self.runFirmwareUpdate(image)
        }
    }

    func cancelFirmwareUpdate() {
        firmwareCancel = true
    }

    func dismissFirmwareUpdate() {
        guard firmwareUpdate?.isRunning != true else { return }
        firmwareUpdate = nil
    }

    func failFirmwareUpdate(_ message: String) {
        guard firmwareUpdate?.isRunning != true else { return }
        firmwareUpdate = FirmwareUpdateProgress(stage: .failed(message))
    }

    func setDemo(_ on: Bool) {
        if on {
            if sensor != nil { disconnect() }
            central?.stopScan()
            let demo = DemoSensor { [weak self] data in self?.receive(data) }
            demo.interval = liveInterval
            self.demo = demo
            info = SensorInfo(proto: SensorProtocol.version, fw: String(localized: "Demo"), chip: String(localized: "Simulated"), bands: ["2.4"], interval: liveInterval)
            batteryLevel = 72
            isCharging = false
            state = .demo
            demo.scan()
        } else {
            demo?.stop()
            demo = nil
            info = nil
            loraDevices = []
            endLoraScan()
            endRawCapture()
            capFix = nil
            store.abandonScan()
            updateIdleState()
        }
    }

    /// Names of the networks a password is stored for.
    var knownSSIDs: Set<String> {
        saved.knownSSIDs
    }

    /// The stored password for this network name, or nil when none was saved.
    func knownPassword(for ssid: String) -> String? {
        saved.password(for: ssid)
    }

    // MARK: Help on the phone's network

    /// A sweep the sensor has to finish first, joining the network and the question itself.
    private static let answerWait: Duration = .seconds(45)

    private var canHelpOnLAN: Bool {
        guard case .connected = state, control != nil, !updateHoldsScans, let info else { return false }
        return info.proto >= SensorProtocol.lanHelpVersion
    }

    /// Sends one question and waits for its whole answer; nil when none comes.
    private func ask(_ command: (UInt8) -> SensorProtocol.Command) async -> LANHelp.Addresses? {
        guard canHelpOnLAN else { return nil }
        lastQuestion &+= 1
        let id = lastQuestion
        let command = command(id)
        return await withCheckedContinuation { continuation in
            let timeout = Task { [weak self] in
                try? await Task.sleep(for: Self.answerWait)
                guard !Task.isCancelled else { return }
                self?.finishQuestion(id, with: nil)
            }
            questions[id] = LANQuestion(continuation: continuation, timeout: timeout)
            send(command)
        }
    }

    private func finishQuestion(_ id: UInt8, with answer: LANHelp.Addresses?) {
        guard let question = questions.removeValue(forKey: id) else { return }
        question.timeout.cancel()
        question.continuation.resume(returning: answer)
    }

    /// The link is gone, and the answers with it.
    private func dropQuestions() {
        for id in Array(questions.keys) { finishQuestion(id, with: nil) }
    }

    private func receive(_ part: LANHelp.Addresses) {
        let id = part.answer.id
        guard var question = questions[id] else { return }
        question.found.merge(part.found) { $1 }
        question.parts.insert(part.part)
        questions[id] = question
        guard question.parts.count >= part.parts else { return }
        var whole = part
        whole.found = question.found
        finishQuestion(id, with: whole)
    }

    // MARK: Plumbing

    private func send(_ command: SensorProtocol.Command) {
        guard let sensor, let control, case .connected = state else { return }
        // Passwords go only to a sensor that proved to be the person's own.
        if phones == nil {
            switch command {
            case .rememberWifi, .resetKnown: return
            default: break
            }
        }
        sensor.writeValue(command.data, for: control, type: .withResponse)
    }

    private func receive(_ data: Data) {
        if let status = FirmwareUpdate.Status.decode(data) {
            if status.phase != .progress {
                log.notice("update status \(String(describing: status.phase), privacy: .public) accepted \(status.bytesAccepted) failure \(String(describing: status.failure), privacy: .public)")
            }
            pendingStatuses.append(status)
            return
        }
        if let message = SensorProtocol.decode(data) {
            if case .savedPosition(let captureID, let latitude, let longitude) = message {
                history.notePosition(captureID: captureID, source: sensorSource, latitude: latitude, longitude: longitude)
                return
            }
            if case .gps(let valid, let latitude, let longitude, let satellites) = message {
                capFix = valid ? CapFix(latitude: latitude, longitude: longitude, satellites: satellites) : nil
                return
            }
            if case .loraScan(_, let started, _, _) = message {
                if started {
                    loraDevices = []
                    loraTune = nil
                    loraScanning = true
                    armLoraWatch()
                } else {
                    endLoraScan()
                }
                return
            }
            if case .loraProgress(_, let freqKHz, let spreadingFactor, let step, let total) = message {
                loraTune = (freqKHz, spreadingFactor, step, total)
                loraScanning = true
                armLoraWatch()
                return
            }
            if case .lora(_, let device) = message {
                if let index = loraDevices.firstIndex(where: {
                    $0.freqKHz == device.freqKHz && $0.spreadingFactor == device.spreadingFactor && $0.id == device.id
                }) {
                    if device.rssi > loraDevices[index].rssi {
                        loraDevices[index] = device
                    }
                } else {
                    loraDevices.append(device)
                }
                loraDevices.sort { $0.rssi > $1.rssi }
                return
            }
            if case .saved(let record) = message {
                if history.ingest(record, source: sensorSource) {
                    send(.ackSaved(captureID: record.captureID))
                }
                return
            }
            if case .knownWifi(let index, let total, let ssid, let password) = message {
                saved.receive(ssid: ssid, password: password, isLast: index + 1 == total)
                return
            }
            if case .addresses(let part) = message {
                receive(part)
                return
            }
            if case .wakeAnswer(let answer) = message {
                finishQuestion(answer.id, with: LANHelp.Addresses(answer: answer, part: 0, parts: 1, found: [:]))
                return
            }
            if case .rawFrame(let fragment) = message {
                handleRawFrame(fragment)
                return
            }
            if case .battery(_, let level, let charging) = message {
                batteryLevel = level
                isCharging = charging
            }
            store.handle(message)
        }
    }

    private var sensorSource: String {
        if case .connected(let name) = state { return name }
        return "Sensor"
    }

    private func name(of peripheral: CBPeripheral) -> String {
        let id = peripheral.identifier.uuidString
        guard let known = roster[id], known.title != nil || peripheral.name == nil else {
            return peripheral.name ?? String(localized: "Spectra sensor")
        }
        return roster.name(of: id)
    }

    /// The list of sensors has a new name for the connected one.
    func nameChanged() {
        guard let sensor else { return }
        switch state {
        case .connected: state = .connected(name: name(of: sensor))
        case .connecting: state = .connecting(name: name(of: sensor))
        default: break
        }
    }

    private func resetConnection() {
        sensor = nil
        control = nil
        infoCharacteristic = nil
        firmware = nil
        info = nil
        handshake = nil
        phones = nil
        loraDevices = []
        endLoraScan()
        endRawCapture()
        capFix = nil
        batteryLevel = nil
        isCharging = nil
        store.abandonScan()
        dropQuestions()
        finishFirmwareWrite(FirmwareUpdate.TransferError.linkLost)
    }

    private func updateIdleState() {
        switch central?.state {
        case .poweredOn, nil: state = .idle
        case .poweredOff: state = .bluetoothUnavailable(.poweredOff)
        case .unauthorized: state = .bluetoothUnavailable(.unauthorized)
        case .unsupported: state = .bluetoothUnavailable(.unsupported)
        default: state = .bluetoothUnavailable(.starting)
        }
    }

    /// The sensor that was connected last. Another one nearby may be a trap, or somebody else's.
    private func isLost(_ id: String) -> Bool {
        let last = UserDefaults.standard.string(forKey: Keys.lastSensor)
        return last == nil ? roster[id]?.isTrap != true : last == id
    }

    /// Reconnects to the sensor used last time, if iOS still knows it.
    @discardableResult
    private func restoreLastSensor() -> Bool {
        guard sensor == nil, let central,
              let saved = UserDefaults.standard.string(forKey: Keys.lastSensor),
              let id = UUID(uuidString: saved),
              let peripheral = central.retrievePeripherals(withIdentifiers: [id]).first
        else { return false }
        peripherals[id] = peripheral
        connect(to: id)
        return true
    }

    private func beginScan(autoConnect: Bool) {
        guard let central, central.state == .poweredOn, sensor == nil else { return }
        wantsSearch = false
        shouldReconnect = autoConnect
        discovered = []
        state = .searching
        central.scanForPeripherals(
            withServices: [SensorProtocol.service],
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
        )
    }

    /// The file picker and a reboot both drop the link. Wait until the
    /// characteristics are back before sending an image.
    private func waitUntilReadyForUpdate() async -> Bool {
        log.notice("update waits for the link: state \(String(describing: self.state), privacy: .public), firmware characteristic \(self.firmware != nil)")
        if case .connected = state, firmware != nil { return true }
        shouldReconnect = true
        if case .connecting = state {
            // A connection request is already pending.
        } else if !restoreLastSensor() {
            beginScan(autoConnect: true)
        }
        let deadline = ContinuousClock.now.advanced(by: .seconds(25))
        while ContinuousClock.now < deadline {
            if firmwareCancel { return false }
            if case .connected = state, firmware != nil { return true }
            if case .idle = state {
                shouldReconnect = true
                if !restoreLastSensor() { beginScan(autoConnect: true) }
            }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return false
    }

    // MARK: Firmware update

    /// The link can drop while the sensor finishes a sweep or during the
    /// transfer; the sensor abandons a half-written image when it does. The
    /// update then starts over on the next link, up to three tries.
    private func runFirmwareUpdate(_ image: Data) async {
        let resumeInterval = liveInterval
        var attempt = 0
        while true {
            attempt += 1
            switch await attemptFirmwareUpdate(image) {
            case .finished:
                if case .failed = firmwareUpdate?.stage {
                    send(.setInterval(seconds: resumeInterval))
                }
                return
            case .retry(let error) where attempt < 3 && !firmwareCancel:
                firmwareUpdate = FirmwareUpdateProgress(stage: .preparing)
                guard await waitUntilReadyForUpdate() else {
                    firmwareUpdate = FirmwareUpdateProgress(stage: .failed(firmwareCancel
                        ? FirmwareUpdate.TransferError.cancelled.message
                        : error == .notConnected ? notReadyMessage : error.message))
                    return
                }
            case .retry(let error):
                firmwareUpdate = FirmwareUpdateProgress(stage: .failed(firmwareCancel
                    ? FirmwareUpdate.TransferError.cancelled.message
                    : error.message))
                send(.setInterval(seconds: resumeInterval))
                return
            }
        }
    }

    private enum UpdateOutcome {
        case finished
        /// The link went away; worth another go on a fresh one.
        case retry(FirmwareUpdate.TransferError)
    }

    private func attemptFirmwareUpdate(_ image: Data) async -> UpdateOutcome {
        log.notice("update attempt, \(image.count) bytes, chunk \(self.currentChunkSize())")
        send(.setInterval(seconds: 0))
        await waitUntilNotScanning()
        if firmwareCancel {
            firmwareUpdate = FirmwareUpdateProgress(stage: .failed(FirmwareUpdate.TransferError.cancelled.message))
            return .finished
        }
        // A sweep that was running can take the link down with it.
        guard case .connected = state, firmware != nil else {
            log.error("update: link gone after the sweep, state \(String(describing: self.state), privacy: .public)")
            return .retry(.notConnected)
        }
        pendingStatuses.removeAll()

        var upload = FirmwareUpload(image: image, chunkSize: currentChunkSize())
        var packet: Data? = upload.begin()
        do {
            while let current = packet {
                if firmwareCancel { throw FirmwareUpdate.TransferError.cancelled }
                try await writeFirmware(current)
                switch upload.phase {
                case .waitReady, .waitDone:
                    // Erasing the inactive slot, and checking it at the end,
                    // both outlast a normal command. The write itself returns
                    // immediately; Ready and Done arrive when the flash is done.
                    let status = try await waitForStatus(timeout: .seconds(120))
                    if upload.phase == .waitReady, status.phase == .failed, status.failure == .busy {
                        // The sensor was still sweeping. Let it finish and start over.
                        return .retry(.notConnected)
                    }
                    packet = upload.handle(status)
                    if upload.phase == .sending {
                        firmwareUpdate = FirmwareUpdateProgress(stage: .uploading(sent: 0, total: image.count))
                    }
                case .sending:
                    if let failure = consumeFailure() {
                        packet = upload.handle(FirmwareUpdate.Status(phase: .failed, bytesAccepted: 0, failure: failure))
                        break
                    }
                    let acknowledged = upload.offset
                    packet = upload.onWriteCompleted()
                    if upload.phase == .waitDone {
                        firmwareUpdate = FirmwareUpdateProgress(stage: .finishing)
                    } else {
                        firmwareUpdate = FirmwareUpdateProgress(stage: .uploading(sent: acknowledged, total: image.count))
                    }
                default:
                    packet = nil
                }
                if case .succeeded = upload.phase {
                    firmwareUpdate = FirmwareUpdateProgress(stage: .rebooting)
                    await waitForReboot()
                    return .finished
                }
                if case .failed(let failure) = upload.phase {
                    firmwareUpdate = FirmwareUpdateProgress(stage: .failed(failure.message))
                    return .finished
                }
            }
            firmwareUpdate = FirmwareUpdateProgress(stage: .failed(FirmwareUpdate.TransferError.linkLost.message))
            return .finished
        } catch let error as FirmwareUpdate.TransferError {
            log.error("update attempt failed: \(String(describing: error), privacy: .public) in \(String(describing: upload.phase), privacy: .public) at \(upload.offset)")
            if case .cancelled = error, case .connected = state {
                try? await writeFirmware(upload.abortCommand)
            }
            switch error {
            case .notConnected, .linkLost:
                // The sensor dropped the half-done image with the link; start over.
                return .retry(error)
            default:
                firmwareUpdate = FirmwareUpdateProgress(stage: .failed(error.message))
                return .finished
            }
        } catch {
            log.error("update write failed: \(error.localizedDescription, privacy: .public) in \(String(describing: upload.phase), privacy: .public) at \(upload.offset)")
            if case .connected = state {
                try? await writeFirmware(upload.abortCommand)
            }
            firmwareUpdate = FirmwareUpdateProgress(stage: .failed(FirmwareUpdate.TransferError.linkLost.message))
            return .finished
        }
    }

    /// Why the update could not start. Connected without the Firmware
    /// characteristic means iOS is using a list of the sensor's services from
    /// before it could take updates.
    private var notReadyMessage: String {
        if case .connected = state, firmware == nil {
            return String(localized: "iOS does not see the sensor's update channel, probably from an old cached list of its services. Turn Bluetooth off and on in Settings, reconnect and try again.")
        }
        return FirmwareUpdate.TransferError.notConnected.message
    }

    /// Preparing and sending: a sweep now would compete with the transfer for the radio.
    private var updateHoldsScans: Bool {
        switch firmwareUpdate?.stage {
        case .preparing, .uploading, .finishing: true
        default: false
        }
    }

    /// A sweep with 5 GHz takes half a minute.
    private func waitUntilNotScanning() async {
        let deadline = ContinuousClock.now.advanced(by: .seconds(45))
        while store.isScanning, ContinuousClock.now < deadline, !firmwareCancel {
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    private func waitForStatus(timeout: Duration) async throws -> FirmwareUpdate.Status {
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while ContinuousClock.now < deadline {
            if firmwareCancel { throw FirmwareUpdate.TransferError.cancelled }
            if let status = popStatus() { return status }
            // The sensor drops a half-done update with the link; no status is coming.
            if firmware == nil { throw FirmwareUpdate.TransferError.linkLost }
            try await Task.sleep(for: .milliseconds(40))
        }
        throw FirmwareUpdate.TransferError.timedOut
    }

    /// A failure that arrived while chunks were still going out.
    private func consumeFailure() -> FirmwareUpdate.Status.Failure? {
        while !pendingStatuses.isEmpty {
            let next = pendingStatuses.removeFirst()
            if next.phase == .failed {
                return next.failure == .none ? .finalizeFailed : next.failure
            }
        }
        return nil
    }

    private func popStatus() -> FirmwareUpdate.Status? {
        while !pendingStatuses.isEmpty {
            let next = pendingStatuses.removeFirst()
            if next.phase != .progress { return next }
        }
        return nil
    }

    private func waitForReboot() async {
        shouldReconnect = true
        var sawDrop = false
        let deadline = ContinuousClock.now.advanced(by: .seconds(45))
        // New firmware may ask to pair: the person needs time to type the code in, and the sensor hangs up by itself.
        while ContinuousClock.now < deadline || isPairing {
            switch state {
            case .connecting, .searching, .bluetoothUnavailable:
                sawDrop = true
            case .idle where refusal != nil:
                shouldReconnect = false
                firmwareUpdate = FirmwareUpdateProgress(
                    stage: .failed(String(localized: "The firmware is installed, but the phone is not paired with the sensor yet."))
                )
                return
            case .idle:
                sawDrop = true
                beginScan(autoConnect: true)
            case .connected where sawDrop && info != nil:
                shouldReconnect = false
                firmwareUpdate = FirmwareUpdateProgress(stage: .succeeded(version: info?.fw ?? ""))
                // The reconnect happened while the update still held scans back.
                send(.setInterval(seconds: liveInterval))
                send(.setPeer(name: UIDevice.current.name))
                pushAlertSettings()
                return
            default:
                break
            }
            try? await Task.sleep(for: .milliseconds(250))
        }
        firmwareUpdate = FirmwareUpdateProgress(
            stage: .failed(String(localized: "The sensor rebooted, but the app could not reconnect. It is looking for it again."))
        )
        shouldReconnect = true
        beginScan(autoConnect: true)
    }

    private func currentChunkSize() -> Int {
        guard let sensor else { return 180 }
        let maxWrite = sensor.maximumWriteValueLength(for: .withResponse)
        guard maxWrite > 5 else { return 16 }
        return min(FirmwareUpdate.maxChunkBytes, maxWrite - 5)
    }

    private func writeFirmware(_ data: Data) async throws {
        guard let sensor, let firmware, case .connected = state else {
            throw FirmwareUpdate.TransferError.notConnected
        }
        firmwareWriteGeneration += 1
        let generation = firmwareWriteGeneration
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            firmwareWriteWait = continuation
            sensor.writeValue(data, for: firmware, type: .withResponse)
            Task {
                try? await Task.sleep(for: .seconds(20))
                guard self.firmwareWriteGeneration == generation else { return }
                self.finishFirmwareWrite(FirmwareUpdate.TransferError.timedOut)
            }
        }
    }

    private func finishFirmwareWrite(_ error: Error?) {
        guard let waiter = firmwareWriteWait else { return }
        firmwareWriteWait = nil
        firmwareWriteGeneration += 1
        if let error {
            waiter.resume(throwing: error)
        } else {
            waiter.resume()
        }
    }
}

extension SensorLink: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard demo == nil else { return }
        if central.state != .poweredOn {
            resetConnection()
        }
        updateIdleState()
        if central.state == .poweredOn {
            if wantsSearch {
                beginScan(autoConnect: false)
            } else {
                restoreLastSensor()
            }
        }
        #if targetEnvironment(simulator)
        // There is no Bluetooth in the simulator; show something to look at.
        if central.state == .unsupported {
            setDemo(true)
        }
        #endif
    }

    func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        peripherals[peripheral.identifier] = peripheral
        if shouldReconnect, case .searching = state, isLost(peripheral.identifier.uuidString) {
            connect(to: peripheral.identifier)
        }
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? name(of: peripheral)
        let found = DiscoveredSensor(
            id: peripheral.identifier, name: name, rssi: RSSI.intValue, lastSeen: .now
        )
        if let index = discovered.firstIndex(where: { $0.id == found.id }) {
            discovered[index] = found
        } else {
            discovered.append(found)
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        log.notice("connected to \(peripheral.identifier, privacy: .public); write limit \(peripheral.maximumWriteValueLength(for: .withResponse))")
        do {
            handshake = SensorHandshake(key: try keys.key(of: peripheral.identifier.uuidString))
        } catch {
            // The phone was not unlocked since it started.
            central.cancelPeripheralConnection(peripheral)
            resetConnection()
            updateIdleState()
            return
        }
        peripheral.discoverServices([SensorProtocol.service])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        log.error("connect failed: \(error?.localizedDescription ?? "no error", privacy: .public)")
        if peripheral == sensor, Self.isForgotten(error) {
            refuse(.forgotten)
            return
        }
        let retry = shouldReconnect
        resetConnection()
        if retry, central.state == .poweredOn {
            beginScan(autoConnect: true)
        } else {
            updateIdleState()
        }
    }

    func centralManager(
        _ central: CBCentralManager,
        didDisconnectPeripheral peripheral: CBPeripheral,
        error: Error?
    ) {
        log.error("disconnected: \(error?.localizedDescription ?? "no error", privacy: .public); update \(String(describing: self.firmwareUpdate?.stage), privacy: .public)")
        guard peripheral == sensor, !userDisconnected else { return }
        if handshake?.isDone != true {
            brokenHandshakes += 1
            if Self.isForgotten(error) {
                refuse(.forgotten)
                return
            }
            if isPairing || brokenHandshakes >= 3 {
                refuse(.notPaired)
                return
            }
        }
        handshake = nil
        phones = nil
        infoCharacteristic = nil
        // Out of range or rebooted: keep a connection request pending, which
        // iOS completes whenever the sensor comes back. If that request
        // fails, didFailToConnect scans again.
        shouldReconnect = true
        control = nil
        firmware = nil
        info = nil
        loraDevices = []
        endLoraScan()
        endRawCapture()
        capFix = nil
        store.abandonScan()
        dropQuestions()
        finishFirmwareWrite(FirmwareUpdate.TransferError.linkLost)
        state = .connecting(name: name(of: peripheral))
        central.connect(peripheral)
    }
}

extension SensorLink: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        log.notice("services: \(peripheral.services?.map(\.uuid.uuidString).joined(separator: ", ") ?? "none", privacy: .public) \(error?.localizedDescription ?? "", privacy: .public)")
        guard let service = peripheral.services?.first(where: { $0.uuid == SensorProtocol.service }) else {
            disconnect()
            return
        }
        peripheral.discoverCharacteristics(
            [SensorProtocol.info, SensorProtocol.control, SensorProtocol.results, SensorProtocol.firmware],
            for: service
        )
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        log.notice("characteristics: \(service.characteristics?.map(\.uuid.uuidString).joined(separator: ", ") ?? "none", privacy: .public) \(error?.localizedDescription ?? "", privacy: .public)")
        for characteristic in service.characteristics ?? [] {
            switch characteristic.uuid {
            case SensorProtocol.info:
                infoCharacteristic = characteristic
                peripheral.readValue(for: characteristic)
            case SensorProtocol.control:
                control = characteristic
            case SensorProtocol.results:
                peripheral.setNotifyValue(true, for: characteristic)
            case SensorProtocol.firmware:
                firmware = characteristic
            default:
                break
            }
        }
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateNotificationStateFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        guard peripheral == sensor, characteristic.uuid == SensorProtocol.results, characteristic.isNotifying else { return }
        if let step = handshake?.subscribed() { take(step) }
    }

    /// The next step with a sensor that has not proved itself yet.
    private func take(_ step: SensorHandshake.Step) {
        guard let sensor else { return }
        switch step {
        case .wait:
            break
        case .write(let data):
            if let control { sensor.writeValue(data, for: control, type: .withResponse) }
        case .old:
            if let info, !absorb(info, of: sensor) { return }
            begin(sensor)
        case .trusted(let newKey):
            if let newKey { keys.keep(newKey, of: sensor.identifier.uuidString) }
            // Until now it told only whose it is.
            if case .connecting = state, let infoCharacteristic { sensor.readValue(for: infoCharacteristic) }
        case .refused(let reason):
            refuse(reason)
        }
    }

    private func refuse(_ reason: SensorHandshake.Refusal) {
        guard let sensor else { return }
        let refused = (id: sensor.identifier, name: name(of: sensor), reason: reason)
        log.error("sensor refused: \(String(describing: reason), privacy: .public)")
        let update = firmwareUpdate?.isRunning == true ? UserDefaults.standard.string(forKey: Keys.lastSensor) : nil
        disconnect()
        if let update { UserDefaults.standard.set(update, forKey: Keys.lastSensor) }
        refusal = refused
    }

    /// iOS still holds a pairing the sensor has forgotten. Only the person can drop it, in Settings.
    private static func isForgotten(_ error: Error?) -> Bool {
        (error as? CBError)?.code == .peerRemovedPairingInformation
    }

    /// False when it is a trap, and was handed over.
    private func absorb(_ decoded: SensorInfo, of peripheral: CBPeripheral) -> Bool {
        info = decoded
        roster.add(peripheral.identifier.uuidString, board: decoded.name ?? "")
        if decoded.isTrap, onTrap != nil, firmwareUpdate?.isRunning != true {
            // The one let go of for it goes on scanning.
            let scanner = previous
            disconnect()
            onTrap?(peripheral.identifier)
            if let scanner { connect(to: scanner) }
            return false
        }
        if let bat = decoded.batteryLevel {
            batteryLevel = bat
            isCharging = decoded.isCharging ?? false
        }
        if let latitude = decoded.latitude, let longitude = decoded.longitude {
            capFix = CapFix(latitude: latitude, longitude: longitude, satellites: decoded.satellites ?? 0)
        }
        return true
    }

    private func begin(_ peripheral: CBPeripheral) {
        brokenHandshakes = 0
        UserDefaults.standard.set(peripheral.identifier.uuidString, forKey: Keys.lastSensor)
        state = .connected(name: name(of: peripheral))
        hasSensor = true
        roster.add(peripheral.identifier.uuidString, board: peripheral.name ?? "")
        // The sensor keeps the last interval, and the phone sets it again on
        // every connect. An update in progress keeps the sensor quiet instead.
        if updateHoldsScans {
            send(.setInterval(seconds: 0))
            return
        }
        send(.setInterval(seconds: liveInterval))
        send(.setPeer(name: UIDevice.current.name))
        saved.push()
        pushAlertSettings()
        if liveInterval == 0 {
            send(.scanOnce)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral == sensor, let data = characteristic.value else { return }
        switch characteristic.uuid {
        case SensorProtocol.results:
            if let known = SensorPhones(data) { phones = known }
            if let step = handshake?.receive(data) { take(step) }
            // Whatever a sensor says before it proved itself is not taken.
            if handshake?.isDone == true { receive(data) }
        case SensorProtocol.info:
            let decoded = try? JSONDecoder().decode(SensorInfo.self, from: data)
            if let step = handshake?.read(proto: decoded?.proto ?? 0, own: decoded?.own) {
                if let decoded { info = decoded }
                take(step)
            }
            guard handshake?.isDone == true, self.sensor == peripheral, let decoded, absorb(decoded, of: peripheral) else { return }
            // The whole Info of a sensor that has just proved itself.
            if phones != nil, case .connecting = state {
                begin(peripheral)
                // The person came back before another phone did.
                if phones?.secondsLeft ?? 0 > 0 { write(SensorPhones.acceptNoMore) }
            }
        default:
            break
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        if let error {
            log.error("write to \(characteristic.uuid.uuidString, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
        }
        guard characteristic.uuid == SensorProtocol.firmware else { return }
        finishFirmwareWrite(error)
    }

    /// The sensor's services changed under a cached copy, as after flashing
    /// firmware with new characteristics. Look again instead of using the old list.
    func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
        log.notice("services changed: \(invalidatedServices.map(\.uuid.uuidString).joined(separator: ", "), privacy: .public)")
        guard invalidatedServices.contains(where: { $0.uuid == SensorProtocol.service }) else { return }
        control = nil
        firmware = nil
        peripheral.discoverServices([SensorProtocol.service])
    }
}

extension SensorLink: LANHelper {
    func hardwareAddresses(of ips: [String], on subnet: SubnetInfo, ssid: String?) async -> LANHelp.Found {
        var found = LANHelp.Found()
        var networks = networksToTry(ssid)
        for start in stride(from: 0, to: ips.count, by: LANHelp.atOnce) {
            let some = Array(ips[start..<min(start + LANHelp.atOnce, ips.count)])
            let (reply, network, trouble) = await askOnLAN(networks, subnet: subnet, ssid: ssid) { .findAddresses(id: $0, ssid: $1, ips: some) }
            guard !Task.isCancelled, let reply else {
                found.trouble = trouble
                break
            }
            // The one that worked is enough for the rest of a long list.
            networks = [network]
            found.addresses.merge(reply.found) { $1 }
        }
        return found
    }

    func wake(_ address: MACAddress, last ip: String, on subnet: SubnetInfo, ssid: String?) async -> LANHelp.Wake {
        let (reply, _, trouble) = await askOnLAN(networksToTry(ssid), subnet: subnet, ssid: ssid) {
            .wake(id: $0, ssid: $1, address: address, last: ip)
        }
        if reply != nil { return .sent }
        switch trouble {
        case .needsPassword, .joinFailed, .notJoined, .elsewhere: return .elsewhere
        case .noSensor, .oldFirmware, .noAnswer, nil: return .unavailable
        }
    }

    private func networksToTry(_ ssid: String?) -> [String] {
        let known = saved.joinable(ssid)
        return known.isEmpty ? [""] : known
    }

    /// Asks with each of `networks` in turn until the sensor gets through to the phone's network. A sensor already on one
    /// stays there whatever it is told.
    private func askOnLAN(
        _ networks: [String], subnet: SubnetInfo, ssid: String?,
        _ command: (UInt8, String) -> SensorProtocol.Command
    ) async -> (reply: LANHelp.Addresses?, network: String, trouble: LANHelp.Trouble?) {
        guard case .connected = state, control != nil else { return (nil, "", .noSensor) }
        if let info, info.proto < SensorProtocol.lanHelpVersion { return (nil, "", .oldFirmware) }
        var trouble: LANHelp.Trouble?
        for network in networks {
            guard let reply = await ask({ command($0, network) }) else { return (nil, network, trouble ?? .noAnswer) }
            let new: LANHelp.Trouble
            switch reply.answer.status {
            case .ok:
                if reply.answer.place.isOn(subnet) { return (reply, network, nil) }
                new = .elsewhere
            case .notJoined: new = SavedNetworkList.letsSensorJoin ? .needsPassword(ssid) : .notJoined
            case .noPassword: new = .needsPassword(network)
            case .joinFailed: new = .joinFailed(network)
            case .otherNetwork: new = .elsewhere
            case .busy, .failed: return (nil, network, .noAnswer)
            }
            // The phone's own network comes first, and what went wrong there says the most.
            trouble = trouble ?? new
        }
        return (nil, "", trouble)
    }
}
