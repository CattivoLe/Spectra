package cattivole.spectra.platform

import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothGattDescriptor
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.bluetooth.BluetoothStatusCodes
import android.bluetooth.le.ScanResult
import android.content.Context
import android.os.Build
import cattivole.spectra.core.HistoryStore
import cattivole.spectra.core.LanHelp
import cattivole.spectra.core.LanHelper
import cattivole.spectra.core.SubnetInfo
import cattivole.spectra.core.LoraDevice
import cattivole.spectra.core.MacAddress
import cattivole.spectra.core.DemoSensor
import cattivole.spectra.core.FirmwareUpdate
import cattivole.spectra.core.FirmwareUpdateProgress
import cattivole.spectra.core.FirmwareUpload
import cattivole.spectra.core.NetworkStore
import cattivole.spectra.core.SensorHandshake
import cattivole.spectra.core.SensorInfo
import cattivole.spectra.core.SensorPhones
import cattivole.spectra.core.SensorProtocol
import cattivole.spectra.core.SensorRoster
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineExceptionHandler
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import java.util.UUID

/**
 * GATT client for a Spectra sensor. Android does not raise the ATT MTU on
 * its own the way iOS does, so the link asks for 517 and sizes firmware
 * chunks from whatever the sensor actually grants. The last sensor is
 * remembered by its hardware address, which Android exposes, and the next
 * launch connects to that address directly. Every sensor that was connected
 * stays on the [roster]; this link is to one of those that scan.
 */
class SensorLink(
    context: Context,
    private val store: NetworkStore,
    private val radio: BleRadio,
    private val history: HistoryStore,
    val roster: SensorRoster = sensorRosterOf(context),
) : LanHelper {
    sealed class State {
        data object Starting : State()
        data object PoweredOff : State()
        data object Unauthorized : State()
        data object Unsupported : State()
        data object Idle : State()
        data object Searching : State()
        data class Connecting(val name: String) : State()
        data class Connected(val name: String) : State()
        data object Demo : State()
    }

    data class Discovered(val address: String, val name: String, var rssi: Int, var lastSeen: Long)

    var state: State = State.Starting
        private set
    var discovered: List<Discovered> = emptyList()
        private set

    /** Looking for one more sensor while this one stays connected. */
    var isLookingForMore = false
        private set

    /** The connected sensor turned out to stand guard: whoever looks after traps takes it over. */
    var onTrap: ((String) -> Unit)? = null

    /** The sensor this link is to, or was last asked to be to. */
    private var sensorAddress: String? = null

    /** The one let go of for the sensor that is being connected: it goes on if that one turns out to be a trap. */
    private var previous: String? = null

    /** The sensor that is connected, or that a connection is asked for. */
    val sensorId: String? get() = sensorAddress.takeIf { state is State.Connected || state is State.Connecting }
    var info: SensorInfo? = null
        private set

    /** Why the sensor asked for last was let go of. Its name comes with it: it may not be on the list. */
    class Refused(val address: String, val name: String, val reason: SensorHandshake.Refusal)

    var refusal: Refused? = null
        private set

    /** The phones the sensor knows; null when its firmware lets any phone in. */
    var phones: SensorPhones? = null
        private set

    /** A sensor left alone for another phone to pair with it, and until when. */
    class Adding(val address: String, val name: String, val until: Long)

    var adding: Adding? = null
        private set
    private var addingJob: Job? = null

    /** The system asks the person to agree to the pairing. */
    val isPairing: Boolean get() = state is State.Connecting && handshake?.isPairing == true
    private var handshake: SensorHandshake? = null
    private var handshakeJob: Job? = null

    /** Links in a row that broke before the sensor proved itself. */
    private var brokenHandshakes = 0

    /** Info is to be read again as soon as nothing is being written. */
    private var readsAgain = false

    /** The services are being looked at again on the same link. */
    private var rediscovers = false

    /** The phone held a pairing with it before this link: one made on it ends too soon to be told apart later. */
    private var wasBonded = false
    var batteryLevel: Int? = null
        private set
    var isCharging: Boolean? = null
        private set
    var loraDevices: List<LoraDevice> = emptyList()
        private set
    var loraScanning: Boolean = false
        private set
    var loraProgress: SensorProtocol.Message.LoraProgress? = null
        private set
    private var loraWatch: Job? = null
    data class CapFix(val latitude: Double, val longitude: Double, val satellites: Int)

    var capFix: CapFix? = null
        private set
    var firmwareUpdate: FirmwareUpdateProgress? = null
        private set
    var liveInterval: Int = 30
        private set

    /** How the sensor announces findings on its own. Remembered across launches. */
    enum class AlertMode(val flags: Int) {
        SoundAndLight(3), LightOnly(2), SoundOnly(1), Silent(0);

        val sound: Boolean get() = flags and 0x01 != 0
        val light: Boolean get() = flags and 0x02 != 0
    }

    var alertMode: AlertMode = AlertMode.SoundAndLight
        private set

    /** Watched BSSIDs and Bluetooth addresses, in the form the sensor matches. */
    private var watchedAddresses: List<MacAddress> = emptyList()

    // Raw frame capture: a short, thinned sniff of one channel, collected from
    // 0x24 frames and written to a .pcap on the phone.
    var rawCapturing = false
        private set
    var rawFrameCount = 0
        private set
    var rawByteCount = 0
        private set
    /** Which WPA 4-way handshake messages (1..4) have been heard in this capture,
     *  updated as frames arrive so the recording screen can show them live. */
    var rawEapolMessages: Set<Int> = emptySet()
        private set
    /** True once any frame was lost — gaps are expected over BLE. */
    var rawDropped = false
        private set
    /** The network whose screen started the current or last capture. */
    var rawCaptureNetwork: MacAddress? = null
        private set
    private val rawFrames = ArrayList<cattivole.spectra.core.PcapWriter.Frame>()
    private var rawAssembler = cattivole.spectra.core.RawFrameAssembler()
    private var rawCaptureStartMs = 0L
    private var rawFirstDeviceTs: Long? = null
    private var demoRawJob: Job? = null

    val isConnected: Boolean get() = state is State.Connected || state is State.Demo

    private val app = context.applicationContext
    private val knownNetworks = savedNetworksOf(context)
    private val keys = sensorKeysOf(context)

    /** Passwords go only to a sensor that proved to be the person's own. */
    private fun tellPassword(ssid: String, password: String) {
        if (phones != null) enqueue(control, SensorProtocol.Command.RememberWifi(ssid, password).data)
    }

    /** SSIDs the phone can rejoin because a password was stored for them. */
    fun knownSsids(): Set<String> = knownNetworks.all().mapNotNull { (ssid, pass) ->
        ssid.takeIf { pass.isNotEmpty() }
    }.toSet()

    /** Every network the app keeps, newest first: the password, or "" for an open one. */
    fun savedNetworks(): List<Pair<String, String>> = knownNetworks.all()

    /** Adds or replaces a network by hand; the sensor gets it too when it has a password. */
    fun saveNetwork(ssid: String, password: String) {
        if (ssid.isBlank()) return
        knownNetworks.remember(ssid.trim(), password)
        if (password.isNotEmpty()) tellPassword(ssid.trim(), password)
        publish()
    }

    /** Drops a network from the app's list. The sensor's own copy goes with the next full list it is sent. */
    fun forgetSaved(ssid: String) {
        knownNetworks.forget(ssid)
        if (control != null) pushKnownNetworks()
        publish()
    }

    /** The stored password for this network name, or null when none was saved. */
    fun knownPassword(ssid: String): String? =
        knownNetworks.all().firstOrNull { it.first == ssid && it.second.isNotEmpty() }?.second

    /**
     * A password that just put the phone on [ssid]. Kept with the sensor's
     * list and handed to the Cardputer, so either can rejoin.
     */
    fun rememberJoined(ssid: String, password: String) {
        if (password.isEmpty()) {
            // An open network goes on the phone's own list only; there is nothing for the sensor to keep.
            if (knownNetworks.all().none { it.first == ssid }) knownNetworks.remember(ssid, "")
            publish()
            return
        }
        knownNetworks.remember(ssid, password)
        tellPassword(ssid, password)
        publish()
    }

    private val prefs = app.getSharedPreferences("spectra", Context.MODE_PRIVATE)
    private val adapter: BluetoothAdapter? =
        app.getSystemService(BluetoothManager::class.java)?.adapter
    private val scope = CoroutineScope(
        SupervisorJob() + Dispatchers.Main.immediate + CoroutineExceptionHandler { _, _ ->
            // A binder failure in the Bluetooth stack must not take the process down.
        },
    )
    private val found = linkedMapOf<String, Discovered>()

    private var gatt: BluetoothGatt? = null
    private var control: BluetoothGattCharacteristic? = null
    private var firmwareChar: BluetoothGattCharacteristic? = null
    private var results: BluetoothGattCharacteristic? = null
    private var mtu = 23
    /** The name the sensor reports over GATT this session. */
    private var gapName: String? = null
    private var userDisconnected = false
    /** The current connection was asked for as with a sensor nearby: Android gives it up in half a minute. */
    private var isDirect = false
    private var shouldReconnect = false
    /**
     * The activity is not on screen. The GATT client is closed so a later
     * launch does not meet a half-dead client in the Bluetooth stack — that
     * is what was crashing the process on the next start after a connection.
     */
    private var pausedByBackground = true
    private var reconnectAttempt = 0
    private var reconnectJob: Job? = null
    private var writing = false
    /** Each write keeps its own characteristic: a control command can queue behind firmware chunks. */
    private val writes = ArrayDeque<Pair<BluetoothGattCharacteristic, ByteArray>>()
    private var rebootJob: Job? = null
    private var upload: FirmwareUpload? = null
    private var updateJob: Job? = null
    private var firmwareCancel = false
    private var demo: DemoSensor? = null
    private var demoJob: Job? = null

    private val listeners = mutableListOf<() -> Unit>()

    fun observe(listener: () -> Unit): () -> Unit {
        listeners.add(listener)
        return { listeners.remove(listener) }
    }

    init {
        val saved = prefs.getInt(KEY_INTERVAL, 30)
        liveInterval = if (saved in liveIntervals) saved else 30
        val savedAlerts = prefs.getInt(KEY_ALERTS, AlertMode.SoundAndLight.flags)
        alertMode = AlertMode.entries.firstOrNull { it.flags == savedAlerts } ?: AlertMode.SoundAndLight
        // Versions before the list knew one sensor. Without a name of its own it was kept under its address.
        val last = prefs.getString(KEY_SENSOR, null)
        roster.migrate(last, prefs.getString(KEY_SENSOR_NAME, null)?.takeIf { it != last && it != "Spectra" }.orEmpty())
        radio.addListener { result -> onScan(result) }
        radio.onAdapterChange { adapterChanged() }
        refreshAvailability(connectSaved = false)
    }

    /**
     * The activity is visible again. Reconnect to the last sensor from here,
     * not from construction: [connectGatt] during [android.app.Activity.onCreate]
     * throws on some phones when a previous client was still registered.
     */
    fun resumeFromForeground() {
        pausedByBackground = false
        reconnectAttempt = 0
        refreshAvailability(connectSaved = false)
        if (userDisconnected || demo != null || gatt != null) return
        if (state is State.Idle) connectSaved()
    }

    /** Drop the radio client while the app is not visible. The address is kept. */
    fun releaseForBackground() {
        if (state is State.Demo || firmwareUpdate?.isRunning == true) return
        pausedByBackground = true
        reconnectJob?.cancel()
        rebootJob?.cancel()
        shouldReconnect = false
        isLookingForMore = false
        radio.setWants(sensor = false, devices = radioKeepsDevices())
        closeGatt()
        resetSession()
        if (state is State.Connected || state is State.Connecting || state is State.Searching) {
            state = State.Idle
        }
        publish()
    }

    /** Bluetooth was switched on or off in the system. */
    private fun adapterChanged() {
        if (state is State.Demo) return
        if (adapter?.isEnabled != true) {
            isLookingForMore = false
            closeGatt()
            resetSession()
            state = State.PoweredOff
            publish()
        } else if (!pausedByBackground) {
            refreshAvailability(connectSaved = true)
        } else {
            refreshAvailability(connectSaved = false)
        }
    }

    fun refreshAvailability(connectSaved: Boolean = false) {
        // The demo needs no radio; a missing permission must not end it.
        if (state is State.Demo) return
        when {
            adapter == null -> state = State.Unsupported
            !Permissions.canScanBluetooth(app) -> state = State.Unauthorized
            adapter.isEnabled != true -> state = State.PoweredOff
            state is State.Starting || state is State.Unauthorized || state is State.PoweredOff -> {
                state = State.Idle
                if (connectSaved) connectSaved()
            }
        }
        publish()
    }

    fun startSearching() {
        if (!readyForRadio()) return
        userDisconnected = false
        found.clear()
        discovered = emptyList()
        state = State.Searching
        radio.setWants(sensor = true, devices = radioKeepsDevices())
        publish()
    }

    /** Looks for sensors the phone does not know yet, without letting go of the connected one. */
    fun lookForMore() {
        if (sensorId == null) {
            startSearching()
            return
        }
        found.clear()
        discovered = emptyList()
        isLookingForMore = true
        tuneRadio()
        publish()
    }

    fun stopSearching() {
        if (state !is State.Searching && !isLookingForMore) return
        isLookingForMore = false
        if (state is State.Searching) state = State.Idle
        tuneRadio()
        publish()
    }

    /** Listens for sensors while one is looked for. */
    private fun tuneRadio() = radio.setWants(sensor = state is State.Searching || isLookingForMore, devices = radioKeepsDevices())

    /** Scans with another sensor of the list, or with one just found. The one connected before is let go of, and stays on the list. */
    fun switchTo(address: String, name: String = address) {
        if (address == sensorId || firmwareUpdate?.isRunning == true) return
        previous = sensorId
        connectOrRemember(address, name)
    }

    /** A sensor that stood guard scans again. One scans at a time: the one that does already goes on. */
    fun offer(address: String) {
        if (state is State.Demo || sensorId != null || prefs.getString(KEY_SENSOR, null) != null) return
        connectOrRemember(address, boardName(address))
    }

    private fun connectOrRemember(address: String, name: String) {
        if (!pausedByBackground && readyForRadio()) {
            connect(address, name)
            return
        }
        // It is connected as the last one once the app is in front and Bluetooth is on.
        userDisconnected = false
        prefs.edit().putString(KEY_SENSOR, address).putString(KEY_SENSOR_NAME, name).apply()
        publish()
    }

    /** Lets go of the sensor for another link of this app to take it. It stays on the list. */
    fun letGo(address: String) {
        if (sensorId == address) disconnect() else forgetLast(address)
    }

    /** Forgets a sensor of the list. What it saved in History stays. */
    fun forget(address: String) {
        letGo(address)
        roster.remove(address)
        keys.forget(address)
        if (refusal?.address == address) refusal = null
        publish()
    }

    /** After a refusal: the person says that the sensor is theirs, so the old key goes and a new one comes. */
    fun pairAnew(address: String, name: String) {
        keys.forget(address)
        connect(address, name)
    }

    // Phones of the sensor

    /** Leaves the sensor alone, for another phone to pair with it: it holds one link at a time. */
    fun addPhone() {
        val address = sensorId ?: return
        val name = (state as? State.Connected)?.name ?: return
        if (phones == null) return
        enqueue(control, SensorPhones.accept)
        addingJob?.cancel()
        addingJob = scope.launch {
            delay(SETTLE_MS)
            if (sensorId != address) return@launch
            closeGatt()
            resetSession()
            userDisconnected = true
            state = State.Idle
            adding = Adding(address, name, System.currentTimeMillis() + SensorPhones.WINDOW * 1000L)
            publish()
            delay(SensorPhones.WINDOW * 1000L)
            stopAdding()
        }
    }

    fun stopAdding() {
        val wait = adding ?: return
        connectOrRemember(wait.address, wait.name)
    }

    fun forgetOtherPhones() = enqueue(control, SensorPhones.forgetOthers)

    /** Makes it nobody's: it forgets every phone, every password and all it has found, and leaves the list. */
    fun eraseSensor() {
        val address = sensorId ?: return
        if (phones == null) return
        enqueue(control, SensorPhones.erase)
        scope.launch {
            delay(SETTLE_MS)
            forget(address)
        }
    }

    /** The next launch does not go looking for it. */
    private fun forgetLast(address: String) {
        if (prefs.getString(KEY_SENSOR, null) == address) prefs.edit().remove(KEY_SENSOR).remove(KEY_SENSOR_NAME).apply()
    }

    fun rename(address: String, title: String) {
        roster.rename(address, title)
        if (address == sensorId) {
            when (state) {
                is State.Connected -> state = State.Connected(shownName(address, boardName(address)))
                is State.Connecting -> state = State.Connecting(shownName(address, boardName(address)))
                else -> Unit
            }
        }
        publish()
    }

    /** The name the person gave it, else [name]. */
    private fun shownName(address: String, name: String): String = roster[address]?.title ?: name

    private fun boardName(address: String): String = roster[address]?.board.orEmpty().ifEmpty { "Spectra" }

    /**
     * [background] keeps the request pending until the sensor is in range,
     * which is how the last sensor and a dropped link come back by themselves.
     */
    @SuppressLint("MissingPermission")
    fun connect(address: String, name: String = address, background: Boolean = false) {
        if (pausedByBackground || !readyForRadio()) return
        val device = try {
            adapter?.getRemoteDevice(address)
        } catch (_: IllegalArgumentException) {
            null
        } ?: return
        userDisconnected = false
        refusal = null
        adding = null
        reconnectJob?.cancel()
        val replaced = gatt != null
        closeGatt()
        // What the sensor before it said is not about this one.
        if (replaced) resetSession()
        sensorAddress = address
        isDirect = !background
        // A link that comes back by itself does not end the search.
        if (!background) isLookingForMore = false
        state = State.Connecting(shownName(address, name))
        tuneRadio()
        publish()
        gatt = openGatt(device, background)
        if (gatt == null) scheduleReconnect(address, name)
        else reconnectAttempt = 0
    }

    /**
     * Some stacks throw from inside `registerClient` when the previous GATT
     * client is still tearing down. That used to escape [android.app.Activity.onCreate]
     * and the app would not start again after it had connected once.
     */
    @SuppressLint("MissingPermission")
    private fun openGatt(device: BluetoothDevice, autoConnect: Boolean): BluetoothGatt? = try {
        device.connectGatt(app, autoConnect, callback, BluetoothDevice.TRANSPORT_LE)
    } catch (_: Exception) {
        null
    }

    private fun scheduleReconnect(address: String, name: String) {
        if (pausedByBackground || userDisconnected || demo != null) return
        reconnectJob?.cancel()
        if (reconnectAttempt >= 5) {
            state = State.Idle
            publish()
            return
        }
        val waitMs = 600L * (reconnectAttempt + 1)
        reconnectAttempt += 1
        reconnectJob = scope.launch {
            delay(waitMs)
            if (pausedByBackground || userDisconnected || gatt != null || demo != null) return@launch
            connect(address, name, background = true)
        }
    }

    @SuppressLint("MissingPermission")
    fun disconnect() {
        userDisconnected = true
        shouldReconnect = false
        isLookingForMore = false
        previous = null
        adding = null
        brokenHandshakes = 0
        reconnectJob?.cancel()
        rebootJob?.cancel()
        prefs.edit().remove(KEY_SENSOR).remove(KEY_SENSOR_NAME).apply()
        closeGatt()
        resetSession()
        state = State.Idle
        tuneRadio()
        publish()
    }

    /** What belongs to one connection: forgotten when it ends. The captured
     *  frames themselves are kept, so a finished capture can still be saved. */
    private fun resetSession() {
        info = null
        batteryLevel = null
        isCharging = null
        loraDevices = emptyList()
        endLoraScan()
        endRawCapture()
        capFix = null
        store.abandonScan()
        if (upload != null) failUpdate(FirmwareUpdate.TransferError.LINK_LOST.message)
    }

    fun scanNow() {
        if (demo != null) demo?.scan() else enqueue(control, SensorProtocol.Command.ScanOnce.data)
    }

    fun scanLora() {
        if (demo != null || loraScanning) return
        loraDevices = emptyList()
        loraProgress = null
        loraScanning = true
        armLoraWatch()
        enqueue(control, SensorProtocol.Command.ScanLora.data)
        publish()
    }

    /** Whether the connected sensor can capture on a channel. */
    sealed class CaptureSupport {
        data object Ok : CaptureSupport()
        /** A 5 GHz channel on a sensor that hears 2.4 GHz only (Cardputer, WROOM-32). */
        data object BandNotHeard : CaptureSupport()
        /** A 5 GHz channel on a sensor whose firmware ignores captures above channel 14. */
        data class FirmwareTooOld(val version: String) : CaptureSupport()
    }

    fun captureSupport(channel: Int): CaptureSupport {
        val info = info
        if (demo != null || info == null) return CaptureSupport.Ok
        return captureSupport(channel, info.bands, info.fw)
    }

    /** Begin a raw-frame capture on [channel]. [bssid] is an optional filter;
     *  left null, the sensor sends every frame on the channel. */
    fun startRawCapture(channel: Int, bssid: MacAddress? = null, network: MacAddress? = bssid) {
        if (!isConnected || rawCapturing) return
        rawCaptureNetwork = network
        rawFrames.clear()
        rawAssembler = cattivole.spectra.core.RawFrameAssembler()
        rawFrameCount = 0
        rawByteCount = 0
        rawEapolMessages = emptySet()
        rawDropped = false
        rawCaptureStartMs = System.currentTimeMillis()
        rawFirstDeviceTs = null
        rawCapturing = true
        if (demo != null) {
            startDemoRawCapture(channel)
        } else {
            enqueue(control, SensorProtocol.Command.StartRawCapture(channel, bssid).data)
        }
        publish()
    }

    fun stopRawCapture() {
        if (!rawCapturing) return
        rawCapturing = false
        demoRawJob?.cancel()
        demoRawJob = null
        if (demo == null) enqueue(control, SensorProtocol.Command.StopRawCapture.data)
        publish()
    }

    /** The captured frames as a `.pcap` (radiotap link type), ready to share. */
    fun rawCapturePcap(): ByteArray = cattivole.spectra.core.PcapWriter.pcap(rawFrames)

    private fun endRawCapture() {
        rawCapturing = false
        demoRawJob?.cancel()
        demoRawJob = null
    }

    private fun handleRawFrame(fragment: SensorProtocol.RawFrameFragment) {
        if (!rawCapturing) return
        val completed = rawAssembler.ingest(fragment)
        rawDropped = rawAssembler.dropped > 0
        if (completed == null) return
        if (rawFirstDeviceTs == null) rawFirstDeviceTs = completed.timestampMicros
        val first = rawFirstDeviceTs ?: completed.timestampMicros
        // Unsigned 32-bit subtraction wraps cleanly across the sensor's clock.
        val deltaMicros = (completed.timestampMicros - first) and 0xFFFFFFFFL
        val timestamp = rawCaptureStartMs / 1000.0 + deltaMicros / 1_000_000.0
        rawFrames.add(
            cattivole.spectra.core.PcapWriter.Frame(
                timestamp, completed.channel, completed.rssi, completed.originalLength, completed.bytes,
            ),
        )
        rawFrameCount = rawFrames.size
        rawByteCount += completed.bytes.size
        cattivole.spectra.core.PacketDissector
            .dissect(cattivole.spectra.core.LinkType.IEEE802_11, completed.bytes)
            .eapolMessage?.let { rawEapolMessages = rawEapolMessages + it }
        if (rawFrameCount >= RAW_FRAME_CAP || rawByteCount >= RAW_BYTE_CAP) stopRawCapture()
    }

    /** Feeds synthetic beacons so the capture flow works in demo mode. */
    private fun startDemoRawCapture(channel: Int) {
        demoRawJob?.cancel()
        demoRawJob = scope.launch {
            var seq = 0
            val start = System.nanoTime()
            while (rawCapturing) {
                val frame = demoBeacon(channel, seq)
                val micros = ((System.nanoTime() - start) / 1000) and 0xFFFFFFFFL
                handleRawFrame(
                    SensorProtocol.RawFrameFragment(
                        seq = seq, fragmentIndex = 0, fragmentCount = 1,
                        timestampMicros = micros, channel = channel,
                        rssi = (-82..-42).random(), originalLength = frame.size, payload = frame,
                    ),
                )
                publish()
                seq = (seq + 1) and 0xFFFF
                delay(140)
            }
        }
    }

    private fun demoBeacon(channel: Int, seq: Int): ByteArray {
        val bssid = byteArrayOf(0x02, 0x00, 0x5E, 0x10, 0x00, (seq % 4).toByte())
        val ssid = "Spectra-Demo".encodeToByteArray()
        return byteArrayOf(0x80.toByte(), 0, 0, 0) +
            byteArrayOf(-1, -1, -1, -1, -1, -1) + // broadcast addr1
            bssid + bssid +
            byteArrayOf(0, 0) +                   // sequence control
            ByteArray(8) +                        // timestamp
            byteArrayOf(0x64, 0) +                // beacon interval
            byteArrayOf(0x01, 0x04) +             // capability info
            byteArrayOf(0x00, ssid.size.toByte()) + ssid +
            byteArrayOf(0x03, 0x01, channel.toByte())
    }

    /** A quiet pass is about forty seconds. Stop if the end notice never arrives. */
    private fun armLoraWatch() {
        loraWatch?.cancel()
        loraWatch = scope.launch {
            delay(120_000)
            if (loraScanning) endLoraScan()
            publish()
        }
    }

    private fun endLoraScan() {
        loraWatch?.cancel()
        loraWatch = null
        loraScanning = false
        loraProgress = null
    }

    /** The firmware file could not be read. */
    fun failFirmwareUpdate(message: String) {
        firmwareUpdate = FirmwareUpdateProgress(FirmwareUpdateProgress.Stage.Failed(message))
        publish()
    }

    /** The sensor draws this list. Eighty is as many as its screen buffer keeps. */
    private fun pushKnownNetworks() {
        val ctrl = control ?: return
        if (phones == null) return
        enqueue(ctrl, SensorProtocol.Command.ResetKnown.data)
        knownNetworks.all().filter { it.second.isNotEmpty() }.take(80).forEach { (ssid, password) ->
            enqueue(ctrl, SensorProtocol.Command.RememberWifi(ssid, password).data)
        }
    }

    // Help on the phone's network: LanHelper.

    /** A question about the network the sensor has not answered yet; a long answer comes in parts. */
    private class Question {
        val answer = CompletableDeferred<LanHelp.Addresses?>()
        private val found = LinkedHashMap<String, MacAddress>()
        private val parts = HashSet<Int>()

        fun take(part: LanHelp.Addresses) {
            found.putAll(part.found)
            parts.add(part.part)
            if (parts.size >= part.parts) answer.complete(part.copy(found = found))
        }
    }

    private val questions = HashMap<Int, Question>()
    private var lastQuestion = 0

    /** Sends one question and waits for its whole answer; null when none comes. */
    private suspend fun ask(command: (Int) -> SensorProtocol.Command): LanHelp.Addresses? = withContext(Dispatchers.Main.immediate) {
        val proto = info?.proto ?: 0
        if (state !is State.Connected || control == null || proto < SensorProtocol.LAN_HELP_VERSION) return@withContext null
        if (firmwareUpdate?.isRunning == true) return@withContext null
        lastQuestion = (lastQuestion + 1) and 0xFF
        val id = lastQuestion
        val question = Question()
        questions[id] = question
        try {
            enqueue(control, command(id).data)
            withTimeoutOrNull(ANSWER_WAIT_MS) { question.answer.await() }
        } finally {
            questions.remove(id)
        }
    }

    /** The networks a sensor that is on none may join to help; "" asks it to use only the one it is on. */
    private fun networksToTry(ssid: String?): List<String> =
        LanHelp.joinable(ssid, knownNetworks.all().filter { it.second.isNotEmpty() }.map { it.first }).ifEmpty { listOf("") }

    private class LanReply(val reply: LanHelp.Addresses?, val network: String, val trouble: LanHelp.Trouble?)

    /**
     * Asks with each of [networks] in turn until the sensor gets through to the phone's network. A sensor already on
     * one stays there whatever it is told.
     */
    private suspend fun askOnLan(
        networks: List<String>,
        subnet: SubnetInfo,
        ssid: String?,
        command: (Int, String) -> SensorProtocol.Command,
    ): LanReply {
        if (state !is State.Connected || control == null) return LanReply(null, "", LanHelp.Trouble.NoSensor)
        if ((info?.proto ?: SensorProtocol.LAN_HELP_VERSION) < SensorProtocol.LAN_HELP_VERSION) {
            return LanReply(null, "", LanHelp.Trouble.OldFirmware)
        }
        var trouble: LanHelp.Trouble? = null
        for (network in networks) {
            val reply = ask { command(it, network) } ?: return LanReply(null, network, trouble ?: LanHelp.Trouble.NoAnswer)
            val new = when (reply.answer.status) {
                LanHelp.Status.OK -> {
                    if (reply.answer.place.isOn(subnet)) return LanReply(reply, network, null)
                    LanHelp.Trouble.Elsewhere
                }
                LanHelp.Status.NOT_JOINED -> LanHelp.Trouble.NeedsPassword(ssid)
                LanHelp.Status.NO_PASSWORD -> LanHelp.Trouble.NeedsPassword(network)
                LanHelp.Status.JOIN_FAILED -> LanHelp.Trouble.JoinFailed(network)
                LanHelp.Status.OTHER_NETWORK -> LanHelp.Trouble.Elsewhere
                LanHelp.Status.BUSY, LanHelp.Status.FAILED -> return LanReply(null, network, LanHelp.Trouble.NoAnswer)
            }
            // The phone's own network comes first, and what went wrong there says the most.
            trouble = trouble ?: new
        }
        return LanReply(null, "", trouble)
    }

    override suspend fun hardwareAddresses(ips: List<String>, subnet: SubnetInfo, ssid: String?): LanHelp.Found {
        val found = LinkedHashMap<String, MacAddress>()
        var networks = networksToTry(ssid)
        for (some in ips.chunked(LanHelp.AT_ONCE)) {
            val answer = askOnLan(networks, subnet, ssid) { id, network -> SensorProtocol.Command.FindAddresses(id, network, some) }
            val reply = answer.reply ?: return LanHelp.Found(found, answer.trouble)
            // The one that worked is enough for the rest of a long list.
            networks = listOf(answer.network)
            found.putAll(reply.found)
        }
        return LanHelp.Found(found)
    }

    override suspend fun wake(address: MacAddress, last: String, subnet: SubnetInfo, ssid: String?): LanHelp.Wake {
        val answer = askOnLan(networksToTry(ssid), subnet, ssid) { id, network -> SensorProtocol.Command.Wake(id, network, address, last) }
        if (answer.reply != null) return LanHelp.Wake.SENT
        return when (answer.trouble) {
            is LanHelp.Trouble.NeedsPassword, is LanHelp.Trouble.JoinFailed, LanHelp.Trouble.Elsewhere -> LanHelp.Wake.ELSEWHERE
            LanHelp.Trouble.NoSensor, LanHelp.Trouble.OldFirmware, LanHelp.Trouble.NoAnswer, null -> LanHelp.Wake.UNAVAILABLE
        }
    }

    fun setLiveInterval(seconds: Int) {
        liveInterval = seconds
        prefs.edit().putInt(KEY_INTERVAL, seconds).apply()
        enqueue(control, SensorProtocol.Command.SetInterval(seconds).data)
        enqueue(control, SensorProtocol.Command.SetPeer(phoneName(app)).data)
        demo?.intervalSeconds = seconds
        publish()
    }

    fun setAlertMode(mode: AlertMode) {
        alertMode = mode
        prefs.edit().putInt(KEY_ALERTS, mode.flags).apply()
        enqueue(control, SensorProtocol.Command.SetAlerts(mode.sound, mode.light).data)
        publish()
    }

    /** Hands the watch list to the sensor. Ids that are not addresses are skipped. */
    fun setWatched(ids: Set<String>) {
        val addresses = ids.mapNotNull(SensorProtocol::addressFromWatchId).sortedBy { it.text }
        if (addresses == watchedAddresses) return
        watchedAddresses = addresses
        enqueue(control, SensorProtocol.Command.SetWatch(addresses).data)
    }

    private fun pushAlertSettings() {
        enqueue(control, SensorProtocol.Command.SetAlerts(alertMode.sound, alertMode.light).data)
        enqueue(control, SensorProtocol.Command.SetWatch(watchedAddresses).data)
    }

    fun setDemo(on: Boolean) {
        if (on) {
            if (gatt != null) disconnect()
            radio.setWants(sensor = false, devices = radioKeepsDevices())
            val sensor = DemoSensor(
                emit = { receive(it) },
                schedule = { delayMs, block ->
                    demoJob?.cancel()
                    demoJob = scope.launch {
                        delay(delayMs)
                        block()
                    }
                },
                cancelSchedule = { demoJob?.cancel() },
            )
            sensor.intervalSeconds = liveInterval
            demo = sensor
            info = SensorInfo(SensorProtocol.VERSION, "Demo", "Simulated", listOf("2.4"), liveInterval)
            batteryLevel = 72
            isCharging = false
            state = State.Demo
            sensor.scan()
        } else {
            demo?.stop()
            demo = null
            demoJob?.cancel()
            endRawCapture()
            info = null
            batteryLevel = null
            isCharging = null
            store.abandonScan()
            state = if (adapter?.isEnabled == true) State.Idle else State.PoweredOff
        }
        publish()
    }

    fun installFirmware(image: ByteArray) {
        if (firmwareUpdate?.isRunning == true) return
        val error = FirmwareUpdate.validate(image)
        if (error != null) {
            firmwareUpdate = FirmwareUpdateProgress(FirmwareUpdateProgress.Stage.Failed(error.message))
            publish()
            return
        }
        firmwareCancel = false
        firmwareUpdate = FirmwareUpdateProgress(FirmwareUpdateProgress.Stage.Preparing)
        publish()
        updateJob = scope.launch {
            if (!waitUntilReady()) {
                val reason = if (firmwareCancel) FirmwareUpdate.TransferError.CANCELLED else FirmwareUpdate.TransferError.NOT_CONNECTED
                firmwareUpdate = FirmwareUpdateProgress(FirmwareUpdateProgress.Stage.Failed(reason.message))
                publish()
                return@launch
            }
            val chunk = minOf(FirmwareUpdate.MAX_CHUNK_BYTES, (mtu - 3 - 5).coerceAtLeast(1))
            val session = FirmwareUpload(image, chunk)
            upload = session
            busyUntil = System.currentTimeMillis() + SWEEP_WAIT
            enqueue(firmwareChar, session.begin())
            firmwareUpdate = FirmwareUpdateProgress(FirmwareUpdateProgress.Stage.Uploading(0, image.size))
            publish()
        }
    }

    /** Until when a sensor that is still sweeping is asked again. */
    private var busyUntil = 0L

    fun cancelFirmwareUpdate() {
        firmwareCancel = true
        val session = upload
        if (session != null) {
            enqueue(firmwareChar, session.abortCommand)
        } else if (firmwareUpdate?.stage is FirmwareUpdateProgress.Stage.Preparing) {
            failUpdate(FirmwareUpdate.TransferError.CANCELLED.message)
        }
    }

    fun dismissFirmwareUpdate() {
        if (firmwareUpdate?.isRunning == true) return
        firmwareUpdate = null
        publish()
    }

    fun close() {
        demo?.stop()
        updateJob?.cancel()
        rebootJob?.cancel()
        reconnectJob?.cancel()
        scope.coroutineContext[Job]?.cancel()
        closeGatt()
    }

    fun noteDeviceScan(active: Boolean) {
        deviceScanWanted = active
        tuneRadio()
    }

    private var deviceScanWanted = false

    private fun radioKeepsDevices(): Boolean = deviceScanWanted

    private fun readyForRadio(): Boolean {
        refreshAvailability()
        return state is State.Idle || state is State.Searching || state is State.Connected || state is State.Connecting
    }

    @SuppressLint("MissingPermission")
    private fun connectSaved() {
        val address = prefs.getString(KEY_SENSOR, null) ?: return
        if (pausedByBackground || userDisconnected || demo != null || gatt != null) return
        connect(address, prefs.getString(KEY_SENSOR_NAME, null) ?: "Spectra", background = true)
    }

    private fun onScan(result: ScanResult) {
        val record = result.scanRecord
        val name = record?.deviceName ?: result.device.name
        val services = record?.serviceUuids?.map { it.uuid } ?: emptyList()
        val spectra = services.any { it == SensorProtocol.SERVICE } ||
            name == "M5Cardputer" ||
            name == "ESP32-C5" ||
            name == "WROOM32" ||
            (name?.startsWith("Spectra-") == true)
        if (!spectra || (state !is State.Searching && !isLookingForMore)) return
        val address = result.device.address ?: return
        // It has a link of its own.
        if (roster[address]?.isTrap == true) return
        if (state is State.Searching && shouldReconnect && address == prefs.getString(KEY_SENSOR, null)) {
            // Back after a reboot or out of range: no need to pick it again.
            connect(address, name ?: "Spectra")
            return
        }
        val row = found.getOrPut(address) {
            Discovered(address, name ?: "Spectra", result.rssi, System.currentTimeMillis())
        }
        row.rssi = result.rssi
        row.lastSeen = System.currentTimeMillis()
        if (!name.isNullOrBlank()) {
            found[address] = row.copy(name = name).also {
                it.rssi = row.rssi
                it.lastSeen = row.lastSeen
            }
        }
        discovered = found.values.sortedByDescending { it.rssi }
        publish()
    }

    private suspend fun waitUntilReady(): Boolean {
        enqueue(control, SensorProtocol.Command.SetInterval(0).data)
        val start = System.currentTimeMillis()
        while (store.isScanning && System.currentTimeMillis() - start < SWEEP_WAIT) {
            if (firmwareCancel) return false
            delay(200)
        }
        return state is State.Connected && firmwareChar != null && !firmwareCancel
    }

    private fun receive(data: ByteArray) {
        FirmwareUpdate.Status.decode(data)?.let { status ->
            val session = upload
            if (session != null) {
                if (session.isRefusedAsBusy(status) && !firmwareCancel && System.currentTimeMillis() < busyUntil) {
                    // Still sweeping, which a phone that has just connected cannot know. Ask again.
                    updateJob = scope.launch {
                        delay(BUSY_PAUSE)
                        if (upload === session) enqueue(firmwareChar, session.begin())
                    }
                    return
                }
                val next = session.handle(status)
                when (val phase = session.phase) {
                    is FirmwareUpload.Phase.Failed -> failUpdate(phase.failure.message)
                    FirmwareUpload.Phase.Succeeded -> {
                        firmwareUpdate = FirmwareUpdateProgress(FirmwareUpdateProgress.Stage.Rebooting)
                        upload = null
                        waitForReboot()
                    }
                    else -> if (next != null) enqueue(firmwareChar, next)
                }
                publish()
            }
            return
        }
        val message = SensorProtocol.decode(data) ?: return
        if (message is SensorProtocol.Message.SavedPosition) {
            history.notePosition(message.captureId, sensorName(), message.latitude, message.longitude)
            publish()
            return
        }
        if (message is SensorProtocol.Message.Gps) {
            capFix = if (message.valid) CapFix(message.latitude, message.longitude, message.satellites) else null
            publish()
            return
        }
        if (message is SensorProtocol.Message.LoraScan) {
            if (message.started) {
                loraDevices = emptyList()
                loraProgress = null
                loraScanning = true
                armLoraWatch()
            } else {
                endLoraScan()
            }
            publish()
            return
        }
        if (message is SensorProtocol.Message.LoraProgress) {
            loraProgress = message
            loraScanning = true
            armLoraWatch()
            publish()
            return
        }
        if (message is SensorProtocol.Message.Lora) {
            val next = loraDevices.toMutableList()
            val index = next.indexOfFirst {
                it.freqKhz == message.device.freqKhz && it.spreadingFactor == message.device.spreadingFactor && it.id == message.device.id
            }
            if (index >= 0) {
                if (message.device.rssi > next[index].rssi) next[index] = message.device
            } else {
                next.add(message.device)
            }
            loraDevices = next.sortedByDescending { it.rssi }
            publish()
            return
        }
        if (message is SensorProtocol.Message.Saved) {
            if (history.ingest(message, sensorName())) {
                enqueue(control, SensorProtocol.Command.AckSaved(message.captureId).data)
            }
            publish()
            return
        }
        if (message is SensorProtocol.Message.KnownWifi) {
            knownNetworks.remember(message.ssid, message.password)
            if (message.index + 1 == message.total) {
                enqueue(control, SensorProtocol.Command.AckKnown.data)
                pushKnownNetworks()
            }
            publish()
            return
        }
        if (message is SensorProtocol.Message.Addresses) {
            questions[message.part.answer.id]?.take(message.part)
            return
        }
        if (message is SensorProtocol.Message.WakeAnswer) {
            questions[message.answer.id]?.take(LanHelp.Addresses(message.answer, 0, 1, emptyMap()))
            return
        }
        if (message is SensorProtocol.Message.RawFrame) {
            handleRawFrame(message.fragment)
            publish()
            return
        }
        if (message is SensorProtocol.Message.Battery) {
            batteryLevel = message.level
            isCharging = message.isCharging
        }
        store.handle(message)
        publish()
    }

    /**
     * The sensor drops the link to boot the new image. Success is the same
     * sensor back, connected, with its info read again.
     */
    private fun waitForReboot() {
        shouldReconnect = true
        rebootJob?.cancel()
        rebootJob = scope.launch {
            var sawDrop = false
            val deadline = System.currentTimeMillis() + 45_000
            // New firmware may ask to pair: the person needs time to type the code in, and the sensor hangs up by itself.
            while (System.currentTimeMillis() < deadline || isPairing) {
                if (refusal != null) {
                    shouldReconnect = false
                    firmwareUpdate = FirmwareUpdateProgress(
                        FirmwareUpdateProgress.Stage.Failed("The firmware is installed, but the phone is not paired with the sensor yet."),
                    )
                    publish()
                    return@launch
                }
                when (val current = state) {
                    is State.Connecting, State.Searching, State.PoweredOff -> sawDrop = true
                    State.Idle -> {
                        sawDrop = true
                        val saved = prefs.getString(KEY_SENSOR, null)
                        if (saved != null) connect(saved, prefs.getString(KEY_SENSOR_NAME, null) ?: "Spectra", background = true)
                    }
                    is State.Connected -> if (sawDrop && info != null) {
                        shouldReconnect = false
                        firmwareUpdate = FirmwareUpdateProgress(FirmwareUpdateProgress.Stage.Succeeded(info?.fw ?: current.name))
                        publish()
                        handOver()
                        return@launch
                    }
                    else -> Unit
                }
                delay(250)
            }
            firmwareUpdate = FirmwareUpdateProgress(
                FirmwareUpdateProgress.Stage.Failed("The sensor rebooted, but the app could not reconnect. It is looking for the Cardputer again."),
            )
            publish()
        }
    }

    private fun sensorName(): String = (state as? State.Connected)?.name ?: "Cardputer"

    private fun enqueue(characteristic: BluetoothGattCharacteristic?, bytes: ByteArray) {
        if (characteristic == null || gatt == null || state !is State.Connected) return
        writes.addLast(characteristic to bytes)
        drain()
    }

    @SuppressLint("MissingPermission")
    private fun drain() {
        if (writing) return
        val gatt = gatt ?: return
        val (characteristic, bytes) = writes.removeFirstOrNull() ?: return
        writing = true
        val started = if (Build.VERSION.SDK_INT >= 33) {
            gatt.writeCharacteristic(characteristic, bytes, BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT) == BluetoothStatusCodes.SUCCESS
        } else {
            @Suppress("DEPRECATION")
            characteristic.writeType = BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT
            @Suppress("DEPRECATION")
            characteristic.value = bytes
            @Suppress("DEPRECATION")
            gatt.writeCharacteristic(characteristic)
        }
        if (!started) {
            writing = false
            failUpdate(FirmwareUpdate.TransferError.LINK_LOST.message)
        }
    }

    private fun failUpdate(message: String) {
        if (upload == null && firmwareUpdate?.isRunning != true) return
        upload = null
        firmwareUpdate = FirmwareUpdateProgress(FirmwareUpdateProgress.Stage.Failed(message))
        // The update paused automatic scans; give them back.
        enqueue(control, SensorProtocol.Command.SetInterval(liveInterval).data)
        enqueue(control, SensorProtocol.Command.SetPeer(phoneName(app)).data)
        pushAlertSettings()
        publish()
    }

    @SuppressLint("MissingPermission")
    private fun closeGatt() {
        val current = gatt
        gatt = null
        handshake = null
        handshakeJob?.cancel()
        phones = null
        readsAgain = false
        rediscovers = false
        gapName = null
        control = null
        firmwareChar = null
        results = null
        writes.clear()
        writing = false
        // The link is gone, and the answers with it.
        questions.values.toList().forEach { it.answer.complete(null) }
        if (current == null) return
        try {
            current.close()
        } catch (_: Exception) {
            // The Bluetooth process has already dropped this client.
        }
    }

    private val callback = object : BluetoothGattCallback() {
        @SuppressLint("MissingPermission")
        override fun onConnectionStateChange(gatt: BluetoothGatt, status: Int, newState: Int) {
            scope.launch {
                if (gatt != this@SensorLink.gatt) {
                    // A link that was already replaced or closed.
                    try {
                        gatt.close()
                    } catch (_: Exception) {
                    }
                    return@launch
                }
                if (newState == BluetoothProfile.STATE_CONNECTED && status == BluetoothGatt.GATT_SUCCESS) {
                    if (pausedByBackground) {
                        closeGatt()
                        return@launch
                    }
                    wasBonded = runCatching { gatt.device.bondState == BluetoothDevice.BOND_BONDED }.getOrDefault(false)
                    handshake = SensorHandshake(keys.key(gatt.device.address))
                    handshakeJob?.cancel()
                    handshakeJob = scope.launch {
                        // Some phones never report the end of a step. The person needs time to agree, or to type a code in.
                        delay(HANDSHAKE_MS)
                        if (handshake?.isDone == false) broken(gatt)
                    }
                    val started = try {
                        gatt.discoverServices()
                    } catch (_: Exception) {
                        false
                    }
                    if (!started) {
                        val name = (state as? State.Connecting)?.name ?: "Spectra"
                        val address = sensorAddress
                        closeGatt()
                        if (address != null) scheduleReconnect(address, name)
                    }
                    return@launch
                }
                val wasConnected = state is State.Connected
                val address = runCatching { gatt.device.address }.getOrNull() ?: sensorAddress
                val name = (state as? State.Connected)?.name ?: (state as? State.Connecting)?.name
                    ?: prefs.getString(KEY_SENSOR_NAME, null) ?: "Spectra"
                // One of the list that did not answer at once is waited for.
                val isKnown = isDirect && address != null && roster[address] != null
                if (breaks()) return@launch
                closeGatt()
                resetSession()
                when {
                    pausedByBackground || state is State.Demo || userDisconnected -> Unit
                    address != null && (wasConnected || shouldReconnect || isKnown) -> {
                        // Out of range or rebooting: keep a request pending, which
                        // Android completes whenever the sensor comes back.
                        state = State.Connecting(name)
                        publish()
                        // A failure can come back at once; do not spin on it.
                        delay(800)
                        if (!pausedByBackground && state is State.Connecting && this@SensorLink.gatt == null && sensorAddress == address && !userDisconnected) {
                            connect(address, name, background = true)
                        }
                    }
                    else -> state = State.Idle
                }
                publish()
            }
        }

        override fun onServicesDiscovered(gatt: BluetoothGatt, status: Int) {
            scope.launch {
                if (gatt != this@SensorLink.gatt) return@launch
                val service = gatt.getService(SensorProtocol.SERVICE)
                if (service == null) {
                    disconnect()
                    return@launch
                }
                control = service.getCharacteristic(SensorProtocol.CONTROL)
                results = service.getCharacteristic(SensorProtocol.RESULTS)
                firmwareChar = service.getCharacteristic(SensorProtocol.FIRMWARE)
                if (rediscovers) {
                    // The phone has dropped the subscription, the sensor has not.
                    rediscovers = false
                    results?.let { gatt.setCharacteristicNotification(it, true) }
                    return@launch
                }
                // The sensor may still count the last link's subscription, and speak as soon as Info is read.
                results?.let { gatt.setCharacteristicNotification(it, true) }
                if (!gatt.requestMtu(517)) readInfo(gatt)
            }
        }

        /** The sensor says so on every connection, for a phone that keeps its services since other firmware. */
        @SuppressLint("MissingPermission")
        override fun onServiceChanged(gatt: BluetoothGatt) {
            scope.launch {
                if (gatt != this@SensorLink.gatt || results == null) return@launch
                rediscovers = runCatching { gatt.discoverServices() }.getOrDefault(false)
            }
        }

        @SuppressLint("MissingPermission")
        override fun onMtuChanged(gatt: BluetoothGatt, mtu: Int, status: Int) {
            scope.launch {
                if (gatt != this@SensorLink.gatt) return@launch
                if (status == BluetoothGatt.GATT_SUCCESS) this@SensorLink.mtu = mtu
                readInfo(gatt)
            }
        }

        override fun onCharacteristicRead(gatt: BluetoothGatt, characteristic: BluetoothGattCharacteristic, value: ByteArray, status: Int) {
            scope.launch { onInfo(gatt, characteristic, value) }
        }

        @Deprecated("Deprecated in API 33")
        override fun onCharacteristicRead(gatt: BluetoothGatt, characteristic: BluetoothGattCharacteristic, status: Int) {
            if (Build.VERSION.SDK_INT >= 33) return
            @Suppress("DEPRECATION")
            val value = characteristic.value ?: return
            scope.launch { onInfo(gatt, characteristic, value) }
        }

        @SuppressLint("MissingPermission")
        override fun onDescriptorWrite(gatt: BluetoothGatt, descriptor: BluetoothGattDescriptor, status: Int) {
            scope.launch {
                if (gatt != this@SensorLink.gatt) return@launch
                handshake?.subscribed()?.let { take(it) }
            }
        }

        override fun onCharacteristicWrite(gatt: BluetoothGatt, characteristic: BluetoothGattCharacteristic, status: Int) {
            scope.launch {
                if (gatt != this@SensorLink.gatt) return@launch
                writing = false
                if (readsAgain) {
                    readAgain(gatt)
                    return@launch
                }
                if (characteristic.uuid == SensorProtocol.FIRMWARE && status == BluetoothGatt.GATT_SUCCESS) {
                    val next = upload?.onWriteCompleted()
                    if (next != null) {
                        val sent = upload?.offset ?: 0
                        val total = upload?.image?.size ?: 0
                        firmwareUpdate = FirmwareUpdateProgress(FirmwareUpdateProgress.Stage.Uploading(sent, total))
                        writes.addFirst(characteristic to next)
                    } else if (upload?.phase is FirmwareUpload.Phase.WaitDone) {
                        firmwareUpdate = FirmwareUpdateProgress(FirmwareUpdateProgress.Stage.Finishing)
                    }
                }
                drain()
                publish()
            }
        }

        override fun onCharacteristicChanged(gatt: BluetoothGatt, characteristic: BluetoothGattCharacteristic, value: ByteArray) {
            scope.launch { if (gatt == this@SensorLink.gatt) hear(value) }
        }

        @Deprecated("Deprecated in API 33")
        override fun onCharacteristicChanged(gatt: BluetoothGatt, characteristic: BluetoothGattCharacteristic) {
            if (Build.VERSION.SDK_INT >= 33) return
            @Suppress("DEPRECATION")
            val value = characteristic.value ?: return
            scope.launch { if (gatt == this@SensorLink.gatt) hear(value) }
        }
    }

    @SuppressLint("MissingPermission")
    private fun onInfo(gatt: BluetoothGatt, characteristic: BluetoothGattCharacteristic, value: ByteArray) {
        // The sensor may have been let go of since.
        if (gatt != this.gatt) return
        if (characteristic.uuid == GAP_DEVICE_NAME) {
            gapName = value.toString(Charsets.UTF_8).trim { it <= ' ' || it == '\u0000' }.ifEmpty { null }
            subscribe(gatt)
            return
        }
        if (characteristic.uuid == SensorProtocol.INFO) {
            val parsed = SensorInfo.decode(value.toString(Charsets.UTF_8))
            info = parsed
            if (handshake?.isDone == true) {
                // The whole Info of a sensor that has just proved itself.
                if (absorb() && state is State.Connecting) begin(gatt)
                publish()
                return
            }
            handshake?.read(parsed?.proto ?: 0, parsed?.own)?.let { step ->
                take(step)
                if (gatt != this.gatt) return
            }
            if (handshake?.isPairing == true) {
                if (wasBonded) {
                    // Erased since.
                    refuse(SensorHandshake.Refusal.FORGOTTEN)
                    return
                }
                // The sensor asks too, but the answer to that may come as a quiet notice only.
                if (gatt.device.bondState == BluetoothDevice.BOND_NONE) gatt.device.createBond()
                publish()
            }
        }
        val nameChar = gatt.getService(GAP_SERVICE)?.getCharacteristic(GAP_DEVICE_NAME)
        if (nameChar == null || !gatt.readCharacteristic(nameChar)) subscribe(gatt)
    }

    /** Messages of the sensor. What it says before it proved itself is not taken. */
    private fun hear(data: ByteArray) {
        val hand = handshake ?: return
        SensorPhones.decode(data)?.let {
            phones = it
            publish()
        }
        take(hand.receive(data))
        if (handshake?.isDone == true) receive(data)
    }

    /** The next step with a sensor that has not proved itself yet. */
    @SuppressLint("MissingPermission")
    private fun take(step: SensorHandshake.Step) {
        val gatt = gatt ?: return
        when (step) {
            SensorHandshake.Step.Wait -> Unit
            is SensorHandshake.Step.Write -> control?.let {
                writes.addLast(it to step.bytes)
                drain()
            }
            SensorHandshake.Step.Old -> if (absorb()) begin(gatt)
            is SensorHandshake.Step.Trusted -> {
                step.newKey?.let { runCatching { keys.keep(gatt.device.address, it) } }
                // Until now it told only whose it is.
                if (state is State.Connecting) readAgain(gatt)
            }
            is SensorHandshake.Step.Refused -> refuse(step.reason)
        }
    }

    @SuppressLint("MissingPermission")
    private fun readAgain(gatt: BluetoothGatt) {
        readsAgain = writing
        if (writing) return
        val infoChar = gatt.getService(SensorProtocol.SERVICE)?.getCharacteristic(SensorProtocol.INFO)
        if (infoChar == null || !gatt.readCharacteristic(infoChar)) begin(gatt)
    }

    /** What Info says of the sensor. False when it is a trap, and was handed over. */
    private fun absorb(): Boolean {
        val info = info ?: return true
        if (handOver()) return false
        if (info.batteryLevel != null) batteryLevel = info.batteryLevel
        if (info.isCharging != null) isCharging = info.isCharging
        if (info.latitude != null && info.longitude != null) capFix = CapFix(info.latitude, info.longitude, info.satellites ?: 0)
        return true
    }

    @SuppressLint("MissingPermission")
    private fun begin(gatt: BluetoothGatt) {
        // Android caches a device's name from its first pairing or scan, so the
        // sensor's own GAP name wins over it.
        previous = null
        brokenHandshakes = 0
        handshakeJob?.cancel()
        val address = gatt.device.address
        val board = gapName ?: info?.name ?: gatt.device.name.orEmpty()
        roster.add(address, board)
        val name = board.ifEmpty { boardName(address) }
        prefs.edit()
            .putString(KEY_SENSOR, address)
            .putString(KEY_SENSOR_NAME, name)
            .apply()
        state = State.Connected(shownName(address, name))
        tuneRadio()
        // The person came back before another phone did.
        if ((phones?.secondsLeft ?: 0) > 0) enqueue(control, SensorPhones.acceptNoMore)
        // The sensor keeps the last interval, and the phone sets it again on every connect.
        enqueue(control, SensorProtocol.Command.SetInterval(liveInterval).data)
        enqueue(control, SensorProtocol.Command.SetPeer(phoneName(app)).data)
        pushKnownNetworks()
        pushAlertSettings()
        if (liveInterval == 0) enqueue(control, SensorProtocol.Command.ScanOnce.data)
        publish()
    }

    private fun refuse(reason: SensorHandshake.Refusal) {
        val address = sensorAddress ?: return
        val name = (state as? State.Connecting)?.name ?: (state as? State.Connected)?.name ?: "Spectra"
        disconnect()
        refusal = Refused(address, name, reason)
        publish()
    }

    /** The link broke before the sensor proved itself. True when it is not tried again. */
    private fun breaks(): Boolean {
        val hand = handshake ?: return false
        if (hand.isDone) return false
        brokenHandshakes += 1
        if (!hand.isPairing && brokenHandshakes < 3) return false
        refuse(SensorHandshake.Refusal.NOT_PAIRED)
        return true
    }

    /** A handshake that came to nothing. */
    private fun broken(of: BluetoothGatt) {
        if (of !== gatt || breaks()) return
        val address = sensorAddress ?: return
        val name = (state as? State.Connecting)?.name ?: "Spectra"
        closeGatt()
        scheduleReconnect(address, name)
    }

    /** Gives a sensor that says it stands guard to whoever looks after traps. True when it is not this link's any more. */
    private fun handOver(): Boolean {
        val taker = onTrap ?: return false
        val address = gatt?.device?.address ?: return false
        val trap = info?.takeIf { it.isTrap } ?: return false
        // An update has to see the sensor back first.
        if (firmwareUpdate?.isRunning == true) return false
        roster.add(address, trap.name.orEmpty())
        val scanner = previous
        disconnect()
        taker(address)
        if (scanner != null && roster[scanner]?.isTrap == false) {
            // It is the last one again, also when it is out of range now.
            prefs.edit().putString(KEY_SENSOR, scanner).putString(KEY_SENSOR_NAME, boardName(scanner)).apply()
            connect(scanner, boardName(scanner), background = true)
        }
        return true
    }

    @SuppressLint("MissingPermission")
    private fun readInfo(gatt: BluetoothGatt) {
        val infoChar = gatt.getService(SensorProtocol.SERVICE)?.getCharacteristic(SensorProtocol.INFO)
        if (infoChar == null || !gatt.readCharacteristic(infoChar)) subscribe(gatt)
    }

    @SuppressLint("MissingPermission")
    private fun subscribe(gatt: BluetoothGatt) {
        val characteristic = results ?: return
        gatt.setCharacteristicNotification(characteristic, true)
        val descriptor = characteristic.getDescriptor(CCCD) ?: return
        val payload = BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE
        if (Build.VERSION.SDK_INT >= 33) {
            gatt.writeDescriptor(descriptor, payload)
        } else {
            @Suppress("DEPRECATION")
            descriptor.value = payload
            @Suppress("DEPRECATION")
            gatt.writeDescriptor(descriptor)
        }
    }

    private fun publish() {
        listeners.toList().forEach { it() }
    }

    companion object {
        /** Stop a capture on our own at these, so a run cannot grow without bound. */
        const val RAW_FRAME_CAP = 2000

        /** A sweep the sensor has to finish first, joining the network and the question itself. */
        private const val ANSWER_WAIT_MS = 45_000L
        const val RAW_BYTE_CAP = 1_000_000

        /** An update waits this long for the sweep to end: one with 5 GHz takes half a minute. */
        private const val SWEEP_WAIT = 45_000L
        private const val BUSY_PAUSE = 2_000L

        /** The sensor hangs up on a phone that is slower than this to pair. */
        private const val HANDSHAKE_MS = 75_000L

        /** For the last command to go out and be obeyed before the link is closed. */
        private const val SETTLE_MS = 700L
        val liveIntervals = listOf(0, 10, 30, 60, 120, 180, 240)

        /** The firmware that first tunes a raw capture to 5 GHz channels. */
        const val FIVE_GHZ_CAPTURE_FIRMWARE = "0.10.1"

        fun captureSupport(channel: Int, bands: List<String>, firmware: String): CaptureSupport {
            if (channel <= 14) return CaptureSupport.Ok
            if ("5" !in bands) return CaptureSupport.BandNotHeard
            if (compareVersions(firmware, FIVE_GHZ_CAPTURE_FIRMWARE) < 0) return CaptureSupport.FirmwareTooOld(firmware)
            return CaptureSupport.Ok
        }

        /** Whether the image in the app is older than what the sensor runs: it would take features away, so it is not offered. */
        fun isOlderFirmware(bundled: String?, installed: String): Boolean =
            bundled != null && compareVersions(bundled, installed) < 0

        /** Numeric comparison of dotted versions, the way "0.9.2" < "0.10.1". */
        fun compareVersions(a: String, b: String): Int {
            val left = a.split('.', '-').map { part -> part.takeWhile(Char::isDigit).toIntOrNull() ?: 0 }
            val right = b.split('.', '-').map { part -> part.takeWhile(Char::isDigit).toIntOrNull() ?: 0 }
            for (i in 0 until maxOf(left.size, right.size)) {
                val diff = left.getOrElse(i) { 0 }.compareTo(right.getOrElse(i) { 0 })
                if (diff != 0) return diff
            }
            return 0
        }

        fun intervalTitle(seconds: Int): String = when {
            seconds <= 0 -> "Only when asked"
            seconds % 60 == 0 -> "Every ${seconds / 60} min"
            else -> "Every $seconds s"
        }
        private val CCCD: UUID = UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")
        private val GAP_SERVICE: UUID = UUID.fromString("00001800-0000-1000-8000-00805f9b34fb")
        private val GAP_DEVICE_NAME: UUID = UUID.fromString("00002a00-0000-1000-8000-00805f9b34fb")
        private const val KEY_SENSOR = "lastSensor"
        private const val KEY_SENSOR_NAME = "lastSensorName"
        private const val KEY_INTERVAL = "liveInterval"
        private const val KEY_ALERTS = "sensorAlertMode"
    }
}
