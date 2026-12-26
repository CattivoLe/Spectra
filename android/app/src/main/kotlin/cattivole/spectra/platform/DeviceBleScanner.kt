package cattivole.spectra.platform

import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothClass
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothManager
import android.bluetooth.le.ScanRecord
import android.bluetooth.le.ScanResult
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import cattivole.spectra.core.BleAdvertisement
import cattivole.spectra.core.BleDevice
import cattivole.spectra.core.BleFields
import cattivole.spectra.core.BleList
import cattivole.spectra.core.MacAddress

/**
 * Every advertisement the phone can hear, plus an optional classic inquiry.
 * Android reports the hardware address and its type. Classic discovery is
 * separate because starting it pauses LE scanning on many controllers, so
 * it stays off until the user asks.
 */
class DeviceBleScanner(
    context: Context,
    private val radio: BleRadio,
    private val link: SensorLink,
) {
    enum class Availability { STARTING, POWERED_OFF, UNAUTHORIZED, UNSUPPORTED }

    sealed class State {
        data class Unavailable(val why: Availability) : State()
        data object Idle : State()
        data object Scanning : State()
    }

    var state: State = State.Unavailable(Availability.STARTING)
        private set
    private val list = BleList()

    /** What the Bluetooth tab shows. */
    val devices: Map<String, BleDevice> get() = list.shown

    /** Everything the radio hears: more than [devices] while the checkup listens and the tab shows a paused list. */
    val heard: Map<String, BleDevice> get() = list.heard
    var now: Long = System.currentTimeMillis()
        private set
    var classicInquiry: Boolean = false
        private set
    var classicNote: String? = null
        private set

    private val app = context.applicationContext
    private val adapter = app.getSystemService(BluetoothManager::class.java)?.adapter
    private var pausedByUser = false
    private var clock: android.os.Handler? = null
    private var classicReceiver: BroadcastReceiver? = null
    private val listeners = mutableListOf<() -> Unit>()
    private val ticker = object : Runnable {
        override fun run() {
            now = System.currentTimeMillis()
            dropSilent()
            if (onTab) publish()
            clock?.postDelayed(this, 1000)
        }
    }

    /** Screenshot demo ([cattivole.spectra.DemoMode]): the list is fed by [absorbDemo], not by the radio. */
    private var demo = false

    /** One made-up advertisement, as if the radio had heard it. */
    fun absorbDemo(address: String, fields: BleFields, rssi: Int, at: Long) {
        if (!demo) {
            demo = true
            scanningSince = at
            state = State.Scanning
            ensureClock()
        }
        val device = list.heard.getOrPut(address) { BleDevice(address, "Random", rssi, at, BleDevice.Transport.LE) }
        device.absorb(BleAdvertisement.parse(fields), null, rssi, at)
        publishSoon()
    }

    /** Gets devices just before they leave the list, so History can keep them. */
    var onEvict: ((List<BleDevice>) -> Unit)? = null

    /** A device held open over GATT, which often stops advertising while connected. */
    var keep: () -> String? = { null }

    /** When the running scan started; a device is only judged gone on time it could have been heard. */
    private var scanningSince = 0L

    /** Only a running scan can tell that a device left, so a stopped list stays as it is. */
    private fun dropSilent() {
        if (state !is State.Scanning) return
        val held = keep()
        val gone = list.heard.values.filter {
            it.address != held && now - maxOf(it.lastSeen, scanningSince) > BleDevice.REMOVAL_WINDOW_MS
        }
        if (gone.isEmpty()) return
        onEvict?.invoke(gone)
        gone.forEach { list.heard.remove(it.address) }
        list.refresh()
    }

    /** Busy airwaves deliver hundreds of packets a second; the list redraws a few times a second. */
    private var publishPending = false
    private val flush = Runnable {
        publishPending = false
        list.refresh()
        now = System.currentTimeMillis()
        publish()
    }

    private fun publishSoon() {
        if (publishPending) return
        publishPending = true
        ensureClock()
        clock?.postDelayed(flush, 250)
    }

    fun observe(listener: () -> Unit): () -> Unit {
        listeners.add(listener)
        return { listeners.remove(listener) }
    }

    init {
        radio.addListener { result -> remember(result) }
    }

    fun start() {
        pausedByUser = false
        onTab = true
        settleList()
        ensureClock()
        begin()
    }

    fun stop() {
        pausedByUser = true
        if (state is State.Scanning) state = State.Idle
        noteRadio()
        stopClassic()
        publish()
    }

    /** The Bluetooth tab is showing. A scan the user stopped stays stopped. */
    fun resumeUnlessPaused() {
        onTab = true
        if (!pausedByUser) {
            start()
        } else {
            settleList()
            ensureClock()
            if (state is State.Unavailable) state = availability()?.let { State.Unavailable(it) } ?: State.Idle
            publish()
        }
    }

    /**
     * The Bluetooth tab went away. Opening a device stays inside the tab, so
     * a running scan keeps running in the detail and Stop stays stopped.
     */
    fun leave() {
        onTab = false
        if (state is State.Scanning) state = State.Idle
        noteRadio()
        stopClassic()
        publish()
    }

    /** Bluetooth was switched on or off, or a permission changed. */
    fun availabilityChanged() {
        if (demo) return
        val missing = availability()
        when {
            missing != null -> {
                stopClassic()
                state = State.Unavailable(missing)
            }
            onTab && !pausedByUser -> {
                begin()
                return
            }
            state is State.Unavailable -> state = State.Idle
        }
        noteRadio()
        publish()
    }

    val isScanning: Boolean get() = state is State.Scanning
    val nearbyCount: Int get() = devices.values.count { it.isNearby(now) }

    fun clear() {
        list.clear()
        publish()
    }

    fun setClassic(on: Boolean) {
        classicInquiry = on
        if (on && state is State.Scanning) startClassic() else stopClassic()
        classicNote = if (on) {
            "Classic inquiry pauses low-energy scanning on many phones until it finishes."
        } else {
            null
        }
        publish()
    }

    /** The app went to the background. The scan comes back with it if it was running. */
    fun suspend() {
        val wasScanning = state is State.Scanning
        if (wasScanning) state = State.Idle
        noteRadio()
        stopClassic()
        resumeOnForeground = wasScanning
        publish()
    }

    fun resumeIfWanted() {
        if (!resumeOnForeground || pausedByUser || !onTab) return
        resumeOnForeground = false
        begin()
    }

    private var resumeOnForeground = false
    private var onTab = false

    /**
     * The checkup listens too, whether or not the Bluetooth tab shows and whether or not the user paused it there. The
     * tab's own state is left as it is.
     */
    var forCheckup = false
        set(value) {
            field = value
            noteRadio()
        }

    /** The radio works for the checkup now. Kept, since every packet asks. */
    private var checkupListens = false

    /** Why the checkup hears nothing; null when it listens. */
    val trouble: Availability? get() = if (demo) null else availability()

    /** The checkup's scan was not refused by the system. */
    val hearsForCheckup: Boolean get() = demo || (checkupListens && radio.hearsEverything)

    private fun noteRadio() {
        checkupListens = forCheckup && availability() == null
        settleList()
        link.noteDeviceScan(state is State.Scanning || checkupListens)
    }

    private fun settleList() = list.settle(onTab, pausedByUser, checkupListens)

    private fun availability(): Availability? = when {
        adapter == null -> Availability.UNSUPPORTED
        !Permissions.canScanBluetooth(app) -> Availability.UNAUTHORIZED
        adapter.isEnabled != true -> Availability.POWERED_OFF
        else -> null
    }

    private fun begin() {
        if (demo) {
            state = State.Scanning
            publish()
            return
        }
        val missing = availability()
        if (missing != null) {
            state = State.Unavailable(missing)
        } else {
            if (state !is State.Scanning) scanningSince = System.currentTimeMillis()
            state = State.Scanning
            noteRadio()
            if (classicInquiry) startClassic()
        }
        publish()
    }

    /** When a device was first met, if it was before. */
    var earlier: ((String) -> Long?)? = null

    /** The dates came in after the list had started to fill. */
    fun datesChanged() {
        (list.heard.values + list.shown.values).forEach { it.dated() }
        publish()
    }

    private fun BleDevice.dated(): BleDevice = apply {
        earlier?.invoke(address)?.let { if (it < firstSeen) firstSeen = it }
    }

    @SuppressLint("MissingPermission")
    private fun remember(result: ScanResult) {
        if (state !is State.Scanning && !checkupListens) return
        val address = result.device.address ?: return
        val kind = addressKind(result.device)
        val seen = System.currentTimeMillis()
        val device = list.heard.getOrPut(address) {
            BleDevice(address, kind, result.rssi, seen, BleDevice.Transport.LE).dated()
        }
        val name = result.scanRecord?.deviceName ?: result.device.name
        val fields = result.scanRecord.toFields().copy(isConnectable = result.isConnectable)
        device.absorb(BleAdvertisement.parse(fields), name, result.rssi, seen)
        publishSoon()
    }

    private fun ScanRecord?.toFields(): BleFields {
        if (this == null) return BleFields()
        val sparse = manufacturerSpecificData
        val manufacturer = if (sparse != null && sparse.size() > 0) {
            val id = sparse.keyAt(0)
            val payload = sparse.valueAt(0)
            byteArrayOf((id and 0xFF).toByte(), ((id shr 8) and 0xFF).toByte()) + payload
        } else {
            null
        }
        val services = serviceUuids?.map { it.uuid.toString() } ?: emptyList()
        val data = mutableMapOf<String, ByteArray>()
        serviceData?.forEach { (uuid, bytes) -> data[uuid.uuid.toString()] = bytes }
        val tx = txPowerLevel
        return BleFields(
            localName = deviceName,
            manufacturerData = manufacturer,
            serviceUuids = services,
            serviceData = data,
            txPower = tx.takeIf { it != Int.MIN_VALUE },
        )
    }

    @SuppressLint("MissingPermission")
    private fun addressKind(device: BluetoothDevice): String {
        if (Build.VERSION.SDK_INT >= 35) {
            return when (device.addressType) {
                BluetoothDevice.ADDRESS_TYPE_PUBLIC -> "Public"
                BluetoothDevice.ADDRESS_TYPE_RANDOM -> "Random"
                else -> "Unknown"
            }
        }
        return MacAddress.parse(device.address)?.bluetoothAddressKind ?: "Unknown"
    }

    @SuppressLint("MissingPermission")
    private fun startClassic() {
        if (classicReceiver != null || adapter == null) return
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                if (intent?.action == BluetoothAdapter.ACTION_DISCOVERY_FINISHED) {
                    // An inquiry lasts about 12 seconds. Keep it going while the tab scans.
                    if (classicInquiry && state is State.Scanning) {
                        try {
                            adapter?.startDiscovery()
                        } catch (_: SecurityException) {
                        }
                    }
                    return
                }
                if (intent?.action != BluetoothDevice.ACTION_FOUND) return
                val device = if (Build.VERSION.SDK_INT >= 33) {
                    intent.getParcelableExtra(BluetoothDevice.EXTRA_DEVICE, BluetoothDevice::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    intent.getParcelableExtra(BluetoothDevice.EXTRA_DEVICE)
                } ?: return
                val rssi = intent.getShortExtra(BluetoothDevice.EXTRA_RSSI, -100).toInt()
                val klass = device.bluetoothClass?.let { classicLabel(it) }
                val address = device.address ?: return
                val seen = System.currentTimeMillis()
                val row = list.heard.getOrPut(address) {
                    BleDevice(address, "Classic", rssi, seen, BleDevice.Transport.CLASSIC).dated()
                }
                row.transportNote(device.name, klass, rssi, seen)
                publishSoon()
            }
        }
        classicReceiver = receiver
        val filter = IntentFilter(BluetoothDevice.ACTION_FOUND).apply {
            addAction(BluetoothAdapter.ACTION_DISCOVERY_FINISHED)
        }
        if (Build.VERSION.SDK_INT >= 33) {
            app.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("UnspecifiedRegisterReceiverFlag")
            app.registerReceiver(receiver, filter)
        }
        try {
            adapter.startDiscovery()
        } catch (_: SecurityException) {
            stopClassic()
        }
    }

    private fun stopClassic() {
        classicReceiver?.let {
            try {
                app.unregisterReceiver(it)
            } catch (_: IllegalArgumentException) {
            }
        }
        classicReceiver = null
        try {
            adapter?.cancelDiscovery()
        } catch (_: SecurityException) {
        }
    }

    private fun classicLabel(klass: BluetoothClass): String = when (klass.majorDeviceClass) {
        BluetoothClass.Device.Major.AUDIO_VIDEO -> "Audio"
        BluetoothClass.Device.Major.COMPUTER -> "Computer"
        BluetoothClass.Device.Major.PHONE -> "Phone"
        BluetoothClass.Device.Major.PERIPHERAL -> "Peripheral"
        BluetoothClass.Device.Major.IMAGING -> "Imaging"
        BluetoothClass.Device.Major.WEARABLE -> "Wearable"
        BluetoothClass.Device.Major.TOY -> "Toy"
        else -> "Classic"
    }

    private fun ensureClock() {
        if (clock != null) return
        clock = android.os.Handler(android.os.Looper.getMainLooper())
        clock?.postDelayed(ticker, 1000)
    }

    fun shutdown() {
        clock?.removeCallbacks(ticker)
        clock?.removeCallbacks(flush)
        stopClassic()
        link.noteDeviceScan(false)
    }

    private fun publish() {
        listeners.toList().forEach { it() }
    }
}

private fun BleDevice.transportNote(name: String?, kind: String?, rssi: Int, seen: Long) {
    if (!name.isNullOrBlank()) peripheralName = name
    deviceClass = kind
    absorb(BleAdvertisement.parse(BleFields()), name, rssi, seen)
}
