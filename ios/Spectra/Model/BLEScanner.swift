import CoreBluetooth
import Foundation
import Observation

/// Listens for every Bluetooth LE advertisement the iPhone can hear.
///
/// An unfiltered scan only delivers while the app is in the foreground, so it
/// is suspended as soon as the scene backgrounds.
@Observable
final class BLEScanner: NSObject {
    /// When a device was first met, if it was before.
    @ObservationIgnored var earlier: ((UUID) -> Date?)?
    enum Availability: Equatable {
        case starting, poweredOff, unauthorized, unsupported
    }

    enum State: Equatable {
        case unavailable(Availability)
        case idle
        case scanning
    }

    /// What the Bluetooth tab shows. The checkup may be listening while the tab is at rest.
    private(set) var state: State = .unavailable(.starting)
    /// The radio is on, for the tab or for the checkup.
    private(set) var isHearing = false
    private(set) var devices: [UUID: BLEDevice] = [:]
    /// Flips only when the list goes empty or gains its first device.
    /// The options menu reads this instead of `devices`, which changes on
    /// every advertisement and would redraw the open menu.
    private(set) var hasDevices = false
    /// Bumped once a second so rows can dim devices that stopped advertising.
    private(set) var now = Date.now

    // MARK: GATT connection

    enum GATTState: Equatable {
        case idle
        case connecting
        case discovering
        case connected
        /// The device dropped the link after giving its services, as many
        /// headphones and trackers do within a second or two. What was read
        /// stays on screen.
        case ended
        case failed(String)
    }

    private(set) var gattState: GATTState = .idle
    private(set) var gattServices: [GATTService] = []
    /// The device the GATT section is bound to, so a stale connection to an
    /// earlier device does not spill into another device's detail view.
    private(set) var gattDeviceID: UUID?
    /// The last GATT read that returned anything, kept after the link is dropped so the assistant can still
    /// explain it ("what did that device say about itself?"). Replaced by the next read of any device.
    private(set) var lastRead: GATTRead?

    var isScanning: Bool { state == .scanning }

    var nearbyCount: Int {
        devices.values.filter { $0.isNearby(at: now) }.count
    }

    private var central: CBCentralManager?
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var wantsScan = false
    /// Set when the user presses Stop, so a later appearance of the list
    /// (opening a device, for instance) does not turn the radio back on.
    private var pausedByUser = false
    /// The checkup listens as well, whatever tab is open. A wish of its own: neither leaving the Bluetooth tab nor Stop
    /// there ends it, and the tab shows only what the user wants of it.
    private var checkupListens = false
    private var isOnTab = false
    /// What the checkup hears while the paused list is on the screen, which is not to change before one's eyes. It joins
    /// the list once that is out of sight or scans again.
    @ObservationIgnored private var aside: [UUID: BLEDevice]?
    /// Everything the radio hears, on the tab or not.
    var heard: [UUID: BLEDevice] { aside ?? devices }
    private var isWanted: Bool { wantsScan || checkupListens }
    private var ticker: Timer?
    /// When the running scan started; a device is only judged gone on time it could have been heard.
    private var scanningSince: Date?

    func start() {
        pausedByUser = false
        wantsScan = true
        joinAside()
        #if DEBUG && targetEnvironment(simulator)
        if ScreenshotDemo.isOn {
            hearDemo()
            return
        }
        #endif
        ensureCentral()
        beginScanIfPossible()
        ensureClock()
    }

    #if DEBUG && targetEnvironment(simulator)
    private func hearDemo() {
        showHearing()
        guard !isHearing else { return }
        scanningSince = .now
        isHearing = true
        ensureClock()
        Task { @MainActor in
            while isHearing {
                for device in ScreenshotDemo.bluetooth {
                    absorb(device.fields, from: device.id, peripheralName: nil, rssi: device.rssi + Int.random(in: -3...3))
                }
                try? await Task.sleep(for: .seconds(1.5))
            }
        }
    }
    #endif

    func listenForCheckup() {
        checkupListens = true
        setAsideIfPaused()
        #if DEBUG && targetEnvironment(simulator)
        if ScreenshotDemo.isOn {
            hearDemo()
            return
        }
        #endif
        ensureCentral()
        beginScanIfPossible()
        ensureClock()
    }

    func endCheckupListening() {
        checkupListens = false
        rest()
    }

    /// The user's pause is the tab's: the checkup goes on listening.
    func stop() {
        pausedByUser = true
        wantsScan = false
        setAsideIfPaused()
        rest()
    }

    /// Starts a scan the user has not paused. Appearing again after Stop does nothing.
    func resumeUnlessPaused() {
        isOnTab = true
        guard !pausedByUser else { return setAsideIfPaused() }
        start()
    }

    /// The Bluetooth tab went away. Opening a device does not come through
    /// here, so Stop stays stopped and a running scan keeps running in the detail.
    func leave() {
        isOnTab = false
        wantsScan = false
        joinAside()
        rest()
    }

    /// Whoever has no more use for the radio lets go of it; it is turned off once nobody is left.
    private func rest() {
        if !wantsScan, isScanning { state = .idle }
        guard !isWanted else { return }
        central?.stopScan()
        isHearing = false
    }

    private func setAsideIfPaused() {
        guard isOnTab, pausedByUser, checkupListens, aside == nil else { return }
        aside = devices.mapValues(BLEDevice.init(copying:))
    }

    private func joinAside() {
        guard let aside else { return }
        self.aside = nil
        devices = aside
        hasDevices = !devices.isEmpty
    }

    /// Drops the radio without forgetting that the user wants it back when
    /// the app is foregrounded again.
    func suspend() {
        central?.stopScan()
        isHearing = false
        if isScanning { state = .idle }
    }

    func resumeIfWanted() {
        guard isWanted else { return }
        beginScanIfPossible()
    }

    func clear() {
        devices = [:]
        if aside != nil { aside = [:] }
        hasDevices = false
    }

    /// Connects to the peripheral and reads its services and characteristics.
    func connectGATT(_ id: UUID) {
        ensureCentral()
        guard let central, let peripheral = peripherals[id] else {
            gattState = .failed(String(localized: "Device is no longer in range."))
            return
        }
        cancelConnection()
        // Reconnecting to the same device adds to what was read before
        // instead of blanking the list, which made the screen jump.
        if gattDeviceID != id { gattServices = [] }
        gattDeviceID = id
        gattState = .connecting
        peripheral.delegate = self
        central.connect(peripheral, options: nil)
    }

    func disconnectGATT() {
        cancelConnection()
        gattState = .idle
        gattServices = []
        gattDeviceID = nil
    }

    private func cancelConnection() {
        if let id = gattDeviceID, let peripheral = peripherals[id] {
            central?.cancelPeripheralConnection(peripheral)
        }
    }

    private func upsertService(_ service: CBService) {
        let uuid = service.uuid.uuidString
        if !gattServices.contains(where: { $0.uuid == uuid }) {
            gattServices.append(
                GATTService(
                    uuid: BLENumbers.displayUUID(uuid),
                    name: BLENumbers.serviceName(uuid: uuid),
                    characteristics: []
                )
            )
        }
    }

    private func ensureCentral() {
        guard central == nil else { return }
        central = CBCentralManager(
            delegate: self,
            queue: .main,
            options: [CBCentralManagerOptionShowPowerAlertKey: false]
        )
    }

    private func beginScanIfPossible() {
        guard isWanted, let central, central.state == .poweredOn else { return }
        if !isHearing { scanningSince = .now }
        if !central.isScanning {
            central.scanForPeripherals(
                withServices: nil,
                options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
            )
        }
        isHearing = true
        showHearing()
    }

    private func showHearing() {
        if wantsScan {
            state = .scanning
        } else if case .unavailable = state {
            state = .idle
        }
    }

    private func ensureClock() {
        guard ticker == nil else { return }
        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.now = .now
                self.dropSilent()
            }
        }
    }

    /// Only a running scan can tell that a device left, so a stopped list stays as it is.
    private func dropSilent() {
        guard isHearing, let scanningSince else { return }
        let gone = heard.values.filter {
            $0.id != gattDeviceID && now.timeIntervalSince(max($0.lastSeen, scanningSince)) > BLEDevice.removalWindow
        }
        guard !gone.isEmpty else { return }
        for device in gone {
            if aside != nil { aside?[device.id] = nil } else { devices[device.id] = nil }
            // A row of the paused list can still be connected to.
            if devices[device.id] == nil { peripherals[device.id] = nil }
        }
        hasDevices = !devices.isEmpty
    }

    private func remember(
        _ peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi: Int
    ) {
        let fields = BLEFields(
            localName: advertisementData[CBAdvertisementDataLocalNameKey] as? String,
            manufacturerData: advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data,
            serviceUUIDs: uuids(advertisementData[CBAdvertisementDataServiceUUIDsKey]),
            overflowServiceUUIDs: uuids(advertisementData[CBAdvertisementDataOverflowServiceUUIDsKey]),
            solicitedServiceUUIDs: uuids(advertisementData[CBAdvertisementDataSolicitedServiceUUIDsKey]),
            serviceData: serviceData(advertisementData[CBAdvertisementDataServiceDataKey]),
            txPower: (advertisementData[CBAdvertisementDataTxPowerLevelKey] as? NSNumber)?.intValue,
            isConnectable: (advertisementData[CBAdvertisementDataIsConnectable] as? NSNumber)?.boolValue
        )
        peripherals[peripheral.identifier] = peripheral
        absorb(fields, from: peripheral.identifier, peripheralName: peripheral.name, rssi: rssi)
    }

    func absorb(_ fields: BLEFields, from id: UUID, peripheralName: String?, rssi: Int) {
        let seen = Date.now
        let device = heard[id] ?? newDevice(id, rssi: rssi == 127 ? -100 : rssi, seen: seen)
        device.absorb(BLEAdvertisement.parse(fields), peripheralName: peripheralName, rssi: rssi, at: seen)
        guard aside == nil else {
            aside?[id] = device
            return
        }
        devices[id] = device
        if !hasDevices { hasDevices = true }
    }

    private func newDevice(_ id: UUID, rssi: Int, seen: Date) -> BLEDevice {
        let device = BLEDevice(id: id, rssi: rssi, seen: seen)
        if let date = earlier?(id) { device.firstSeen = date }
        return device
    }

    private func uuids(_ value: Any?) -> [String] {
        (value as? [CBUUID])?.map(\.uuidString) ?? []
    }

    private func serviceData(_ value: Any?) -> [String: Data] {
        guard let raw = value as? [CBUUID: Data] else { return [:] }
        var result: [String: Data] = [:]
        for (uuid, data) in raw {
            result[uuid.uuidString] = data
        }
        return result
    }

    private func noteState(_ central: CBCentralManager) {
        if central.state != .poweredOn { isHearing = false }
        switch central.state {
        case .poweredOn:
            if isWanted {
                beginScanIfPossible()
            } else if case .unavailable = state {
                state = .idle
            }
        case .poweredOff:
            state = .unavailable(.poweredOff)
        case .unauthorized:
            state = .unavailable(.unauthorized)
        case .unsupported:
            state = .unavailable(.unsupported)
        case .resetting, .unknown:
            state = .unavailable(.starting)
        @unknown default:
            state = .unavailable(.starting)
        }
    }
}

extension BLEScanner: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        noteState(central)
    }

    func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        remember(peripheral, advertisementData: advertisementData, rssi: RSSI.intValue)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral.identifier == gattDeviceID else { return }
        gattState = .discovering
        peripheral.discoverServices(nil)
    }

    func centralManager(
        _ central: CBCentralManager,
        didFailToConnect peripheral: CBPeripheral,
        error: Error?
    ) {
        guard peripheral.identifier == gattDeviceID else { return }
        gattState = .failed(error?.localizedDescription ?? String(localized: "Could not connect."))
        gattDeviceID = nil
    }

    func centralManager(
        _ central: CBCentralManager,
        didDisconnectPeripheral peripheral: CBPeripheral,
        error: Error?
    ) {
        guard peripheral.identifier == gattDeviceID else { return }
        // A disconnect the user did not ask for is a failure; an intentional one
        // has already reset the state in disconnectGATT.
        if case .idle = gattState {
            return
        }
        if !gattServices.isEmpty {
            // Keep the device bound so its services stay visible.
            gattState = .ended
            return
        }
        if let error {
            gattState = .failed(error.localizedDescription)
        } else if case .connected = gattState {
            gattState = .idle
        }
        gattDeviceID = nil
    }
}

extension BLEScanner: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral.identifier == gattDeviceID else { return }
        if let error {
            gattState = .failed(error.localizedDescription)
            return
        }
        for service in peripheral.services ?? [] {
            upsertService(service)
            peripheral.discoverCharacteristics(nil, for: service)
        }
        gattState = .connected
        noteRead()
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didDiscoverCharacteristicsFor service: CBService,
        error: Error?
    ) {
        guard peripheral.identifier == gattDeviceID, error == nil else { return }
        let serviceKey = BLENumbers.displayUUID(service.uuid.uuidString)
        guard let index = gattServices.firstIndex(where: { $0.uuid == serviceKey }) else { return }
        gattServices[index].characteristics = (service.characteristics ?? []).map { characteristic in
            GATTCharacteristic(
                uuid: BLENumbers.displayUUID(characteristic.uuid.uuidString),
                properties: Self.propertyLabels(characteristic.properties),
                value: characteristic.value
            )
        }
        for characteristic in service.characteristics ?? []
        where characteristic.properties.contains(.read) {
            peripheral.readValue(for: characteristic)
        }
        noteRead()
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        guard peripheral.identifier == gattDeviceID, error == nil,
              let service = characteristic.service else { return }
        let serviceKey = BLENumbers.displayUUID(service.uuid.uuidString)
        let charKey = BLENumbers.displayUUID(characteristic.uuid.uuidString)
        guard let si = gattServices.firstIndex(where: { $0.uuid == serviceKey }),
              let ci = gattServices[si].characteristics.firstIndex(where: { $0.uuid == charKey })
        else { return }
        gattServices[si].characteristics[ci].value = characteristic.value
        noteRead()
    }

    /// Copies what the bound device has given so far into `lastRead`.
    private func noteRead() {
        guard let id = gattDeviceID, !gattServices.isEmpty else { return }
        let device = devices[id]
        lastRead = GATTRead(deviceID: id, name: device?.displayName ?? String(localized: "Unknown device"),
                            rssi: device?.rssi, services: gattServices, readAt: .now)
    }

    private static func propertyLabels(_ properties: CBCharacteristicProperties) -> String {
        var parts: [String] = []
        if properties.contains(.read) { parts.append("Read") }
        if properties.contains(.write) { parts.append("Write") }
        if properties.contains(.writeWithoutResponse) { parts.append("WriteNR") }
        if properties.contains(.notify) { parts.append("Notify") }
        if properties.contains(.indicate) { parts.append("Indicate") }
        return parts.joined(separator: " · ")
    }
}

struct GATTCharacteristic: Identifiable, Equatable {
    let uuid: String
    let properties: String
    var value: Data?
    var id: String { uuid }
}

/// What one device published over GATT, as last read.
struct GATTRead: Equatable {
    let deviceID: UUID
    let name: String
    let rssi: Int?
    let services: [GATTService]
    let readAt: Date
}

struct GATTService: Identifiable, Equatable {
    let uuid: String
    let name: String?
    var characteristics: [GATTCharacteristic]
    var id: String { uuid }
}
