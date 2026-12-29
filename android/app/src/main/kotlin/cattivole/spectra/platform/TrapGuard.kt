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
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.os.SystemClock
import android.util.Log
import cattivole.spectra.core.DeviceLabels
import cattivole.spectra.core.KnownHosts
import cattivole.spectra.core.SensorProtocol
import cattivole.spectra.core.SerialQueue
import cattivole.spectra.core.TextStore
import cattivole.spectra.core.TrapAlertPlanner
import cattivole.spectra.core.TrapBait
import cattivole.spectra.core.TrapCheck
import cattivole.spectra.core.TrapFind
import cattivole.spectra.core.TrapGuest
import cattivole.spectra.core.TrapJournal
import cattivole.spectra.core.TrapNames
import cattivole.spectra.core.TrapProtocol
import cattivole.spectra.core.TrapScan
import cattivole.spectra.core.TrapSecrets
import cattivole.spectra.core.TrapSetup
import cattivole.spectra.core.TrapStatus
import cattivole.spectra.core.TrapVisit
import cattivole.spectra.core.TrapVisitor
import cattivole.spectra.core.u8
import cattivole.spectra.ui.TrapTexts
import kotlinx.coroutines.CoroutineExceptionHandler
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.net.Inet4Address
import java.net.NetworkInterface
import java.util.UUID
import kotlin.math.abs

/**
 * Keeps a link to every sensor that stands guard, several at once, next to the one [SensorLink] has with the scanner. A
 * sensor belongs to one of the two: the role decides, and they hand it to each other. There is one for the process, and
 * it outlives the screens: [TrapService] keeps the process alive while there is a trap. Main thread only. Mirrors the
 * iOS TrapGuard.swift.
 */
class TrapGuard private constructor(private val app: Context) {
    enum class Reach {
        BLUETOOTH_OFF,
        NO_PERMISSION,

        /** Asked for; Android completes it whenever the sensor is in range. */
        WAITING,
        CONNECTED,
    }

    val roster = sensorRosterOf(app)
    val journal = TrapJournal(FileTextStore(app.filesDir), FileTextStore.disk)

    private val reach = HashMap<String, Reach>()

    /** The sensor kept its old role after it was given a new one. */
    private val refused = HashSet<String>()

    /** A sensor scans again: [SensorLink] may have it. */
    var onScanner: (String) -> Unit = {}

    private val adapter: BluetoothAdapter? = app.getSystemService(BluetoothManager::class.java)?.adapter
    private val scope = CoroutineScope(
        SupervisorJob() + Dispatchers.Main.immediate + CoroutineExceptionHandler { _, error ->
            // A binder failure in the Bluetooth stack must not take the process down.
            Log.w(TAG, "a trap's link failed", error)
        },
    )
    private val links = HashMap<String, Link>()
    private val retries = HashMap<String, Job>()

    /** Links in a row that came to nothing: the next one waits longer. */
    private val failures = HashMap<String, Int>()

    /** How many times to look for a sensor at once: it was here a moment ago. Later Android waits for it, which is slower and spares the battery. */
    private val near = HashMap<String, Int>()

    /** Settings for a sensor that is not connected yet. In memory only: a password is among them. */
    private val waiting = HashMap<String, ByteArray>()

    /** When a sensor was told to stand guard: until it has read that, it still names its old role. */
    private val ordered = HashMap<String, Long>()
    private val planner = TrapAlertPlanner()

    /** Checks of the traps, by sensor: the phone knocks by itself. */
    private val checks = HashMap<String, TrapCheck>()

    /** What the sensor will say the phone asked for, while a check goes on. */
    private val expected = HashMap<String, String>()

    /** Guests that are asked for their names, by visitor. */
    private val asking = HashMap<String, Boolean>()

    /** The questions still out, so that a card can wait for the answer. */
    private val questions = HashMap<String, Job>()

    /** When the router was asked about a guest: one that does not know is not asked at every knock. */
    private val askedRouter = HashMap<String, Long>()
    private val notices = TrapNotices(app, scope)
    private val listeners = mutableListOf<() -> Unit>()
    private var active = false

    fun observe(listener: () -> Unit): () -> Unit {
        listeners.add(listener)
        return { listeners.remove(listener) }
    }

    private fun publish() = listeners.toList().forEach { it() }

    fun reach(id: String): Reach = reach[id] ?: Reach.WAITING

    fun isRefused(id: String): Boolean = id in refused

    /** Its new settings wait for it to come into range. */
    fun hasOrder(id: String): Boolean = id in waiting

    private fun activate() {
        if (active) return
        active = true
        // A broadcast of the system, which needs no exported receiver.
        val filter = IntentFilter(BluetoothAdapter.ACTION_STATE_CHANGED)
        if (Build.VERSION.SDK_INT >= 33) {
            app.registerReceiver(adapterReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("UnspecifiedRegisterReceiverFlag")
            app.registerReceiver(adapterReceiver, filter)
        }
        roster.traps.forEach { connect(it.id) }
    }

    private val adapterReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            when (intent?.getIntExtra(BluetoothAdapter.EXTRA_STATE, BluetoothAdapter.ERROR)) {
                BluetoothAdapter.STATE_OFF -> {
                    // The links are gone with it, and the objects are not valid any more.
                    links.values.toList().forEach(::drop)
                    retries.values.forEach { it.cancel() }
                    retries.clear()
                    roster.traps.forEach { reach[it.id] = Reach.BLUETOOTH_OFF }
                    publish()
                }
                BluetoothAdapter.STATE_ON -> {
                    failures.clear()
                    roster.traps.forEach { connect(it.id) }
                    publish()
                }
            }
        }
    }

    init {
        // After every property, the receiver among them: it is registered here.
        if (roster.traps.isNotEmpty()) activate()
    }

    /** The app is on the screen, or a permission was given: links that could not be asked for are asked for now. */
    fun refresh() {
        roster.traps.forEach { connect(it.id) }
        TrapService.update(app)
        publish()
    }

    // Roles

    /** Takes a sensor that says it is a trap. */
    fun take(id: String) {
        roster.setTrap(id, true)
        begin(id)
    }

    /** Makes a sensor a trap, or changes the settings of one. False: the network's name or password is too long. */
    fun set(id: String, setup: TrapSetup): Boolean {
        val command = setup.command ?: return false
        refused.remove(id)
        roster.setTrap(id, true)
        // Before the link: it may be up at once, and the settings go out as soon as it is.
        order(id, command)
        begin(id)
        return true
    }

    private fun begin(id: String) {
        if (links[id] == null) near[id] = NEAR_TRIES
        activate()
        connect(id)
        TrapService.update(app)
        publish()
    }

    /** The sensor leaves the network and scans again. Until it is in range the wish waits. */
    fun backToScanning(id: String) {
        refused.remove(id)
        order(id, SensorProtocol.backToScanning)
        connect(id)
        publish()
    }

    /** Takes back a change the sensor has not come for. */
    fun cancelOrder(id: String) {
        waiting.remove(id)
        publish()
    }

    /** Forgets the sensor; it stands guard on until somebody gives it another role. */
    fun remove(id: String) {
        release(id)
        waiting.remove(id)
        refused.remove(id)
        journal.remove(id)
        notices.remove(id)
        roster.remove(id)
        TrapService.update(app)
        publish()
    }

    fun clear(id: String) {
        journal.clear(id)
        notices.remove(id)
        publish()
    }

    /** The person has the trap's page before them: its notices have nothing more to tell. */
    fun seen(id: String) = notices.removeShown(id)

    fun mute(visitor: String, isMuted: Boolean) {
        journal.mute(visitor, isMuted)
        publish()
    }

    // Baits and passwords of the person's own

    fun addBait(place: String): TrapBait = journal.addBait(place).also { publish() }

    fun removeBait(id: String) {
        journal.removeBait(id)
        publish()
    }

    /** What tried passwords are compared with. Read anew each time: the networks are changed elsewhere too. */
    fun secrets(): TrapSecrets = TrapSecrets(journal.baits, savedNetworksOf(app).all())

    // Names

    /** True while a guest is asked for its name, false when nobody answered. */
    fun isAsking(visitor: String): Boolean? = asking[visitor]

    /** Asks the guest itself, too, so it may notice. The job ends with the answer kept. */
    fun askName(visitor: TrapVisitor): Job? {
        if (asking[visitor.id] == true) return questions[visitor.id]
        asking[visitor.id] = true
        publish()
        return scope.launch {
            val name = HostNames.ask(app, visitor.ip, directly = true)
            if (name != null) journal.setName(visitor.id, name)
            if (name != null) asking.remove(visitor.id) else asking[visitor.id] = false
            questions.remove(visitor.id)
            publish()
        }.also { if (it.isActive) questions[visitor.id] = it }
    }

    fun forgetAsking(visitor: String) {
        if (asking[visitor] != false) return
        asking.remove(visitor)
        publish()
    }

    /** An address changes hands, so an old guest is not looked up. The guest itself hears nothing. */
    private fun askRouter(visit: TrapVisit) {
        val visitor = visit.visitor
        val now = System.currentTimeMillis()
        if (visit.isOwn || journal.name(visitor) != null || now - visit.time > RECENT_MS) return
        if (now - (askedRouter[visitor] ?: 0) < ROUTER_MS) return
        askedRouter[visitor] = now
        scope.launch {
            journal.setName(visitor, HostNames.ask(app, visit.ip, directly = false) ?: return@launch)
            publish()
        }
    }

    private fun who(visit: TrapVisit): TrapNotices.Who {
        val saved = app.getSharedPreferences("spectra-hosts", Context.MODE_PRIVATE)
        val readOnly = object : TextStore {
            override fun read(key: String): String? = saved.getString(key, null)
            override fun write(key: String, value: String) = Unit
        }
        val names = TrapNames(DeviceLabels(readOnly), KnownHosts(readOnly))
        val kept = journal.name(visit.visitor)
        // What the guest was months ago says little about now.
        val around = journal.visits(visit.visitor, visit.sensor).filter { abs(it.time - visit.time) < RECENT_MS }
        return TrapNotices.Who(names.label(visit.ip, visit.mac, kept) ?: kept ?: names.host(visit.ip, visit.mac), TrapScan.of(around))
    }

    // Check

    fun checkOf(id: String): TrapCheck? = checks[id]

    /** Knocks at the trap from this phone and waits until its sensor tells about it. */
    fun check(id: String) {
        val status = journal.status(id) ?: return
        val ip = status.ip ?: return
        val port = TrapCheck.port(status) ?: return
        if (checks[id]?.isRunning == true) return
        val path = TrapCheck.newPath()
        val request = "GET $path"
        expected[id] = request
        setCheck(id, TrapCheck.KNOCKING)
        scope.launch {
            val answered = TrapKnock.knock(app, ip, port, path)
            // The sensor may have told already.
            if (expected[id] != request) return@launch
            if (answered) {
                setCheck(id, TrapCheck.WAITING)
                delay(CHECK_MS)
                if (expected[id] != request) return@launch
            }
            expected.remove(id)
            setCheck(id, if (answered) TrapCheck.NOT_TOLD else TrapCheck.NO_ANSWER)
        }
    }

    /** Drops the result of a check, not a check that goes on. */
    fun forgetCheck(id: String) {
        if (checks[id]?.isRunning == false) setCheck(id, null)
    }

    private fun setCheck(id: String, check: TrapCheck?) {
        if (check == null) checks.remove(id) else checks[id] = check
        publish()
    }

    private fun order(id: String, command: ByteArray) {
        val link = links[id]
        if (link != null && reach[id] == Reach.CONNECTED) {
            waiting.remove(id)
            give(link, command)
        } else {
            waiting[id] = command
        }
    }

    // Links

    @SuppressLint("MissingPermission")
    private fun connect(id: String) {
        retries.remove(id)?.cancel()
        if (roster[id]?.isTrap != true) return
        if (!Permissions.canConnectBluetooth(app)) {
            reach[id] = Reach.NO_PERMISSION
            return
        }
        if (adapter?.isEnabled != true) {
            reach[id] = Reach.BLUETOOTH_OFF
            return
        }
        if (links[id] != null) return
        reach[id] = Reach.WAITING
        val device = try {
            adapter.getRemoteDevice(id)
        } catch (_: IllegalArgumentException) {
            return
        }
        val link = Link(id)
        links[id] = link
        val tries = near[id] ?: 0
        if (tries > 0) near[id] = tries - 1
        link.gatt = try {
            device.connectGatt(app, tries == 0, link, BluetoothDevice.TRANSPORT_LE)
        } catch (_: Exception) {
            null
        }
        if (link.gatt == null) lost(link)
    }

    /** Out of range or restarted: a request stays with Android until the sensor is back. */
    private fun lost(link: Link) {
        if (links[link.id] !== link) return
        val id = link.id
        drop(link)
        reach[id] = Reach.WAITING
        val count = (failures[id] ?: 0) + 1
        failures[id] = count
        retries.remove(id)?.cancel()
        // A failure can come back at once; do not spin on it.
        retries[id] = scope.launch {
            delay((RETRY_MS * count).coerceAtMost(LONGEST_RETRY_MS))
            connect(id)
            publish()
        }
        publish()
    }

    private fun drop(link: Link) {
        if (links[link.id] === link) links.remove(link.id)
        // The sensor may not have them: they go out again with the next link, unless there are newer ones.
        link.unconfirmed?.let { waiting.putIfAbsent(link.id, it) }
        link.close()
    }

    private fun release(id: String) {
        links.remove(id)?.close()
        retries.remove(id)?.cancel()
        failures.remove(id)
        near.remove(id)
        ordered.remove(id)
        reach.remove(id)
    }

    private fun give(link: Link, command: ByteArray) {
        if (command.contentEquals(SensorProtocol.backToScanning)) {
            ordered.remove(link.id)
        } else {
            ordered[link.id] = SystemClock.elapsedRealtime()
        }
        link.unconfirmed = command
        link.queue.add(Step.ORDER) {
            link.sending = command
            link.write(command)
        }
    }

    /** The sensor is listened to: it gets its new settings first, then the time, which it answers with its state. */
    private fun listened(link: Link) {
        reach[link.id] = Reach.CONNECTED
        near.remove(link.id)
        waiting.remove(link.id)?.let { give(link, it) }
        val clock = TrapProtocol.clock(System.currentTimeMillis())
        link.queue.add(Step.WRITE) { link.write(clock) }
        publish()
    }

    private enum class Step { DISCOVERY, MTU, SUBSCRIPTION, ORDER, WRITE }

    /** One connection. Its events arrive on threads of the Bluetooth stack and are dealt with on the main one, while it is the current one. */
    private inner class Link(val id: String) : BluetoothGattCallback() {
        var gatt: BluetoothGatt? = null
        private var control: BluetoothGattCharacteristic? = null

        /** Settings the sensor has not confirmed. */
        var unconfirmed: ByteArray? = null

        /** The settings being written now. */
        var sending: ByteArray? = null
        val queue = SerialQueue<Step> { lost(this) }

        private fun on(gatt: BluetoothGatt, act: () -> Unit) {
            scope.launch { if (links[id] === this@Link && gatt === this@Link.gatt) act() }
        }

        @SuppressLint("MissingPermission")
        fun close() {
            queue.clear()
            unconfirmed = null
            control = null
            val current = gatt
            gatt = null
            try {
                current?.disconnect()
                current?.close()
            } catch (_: Exception) {
                // The Bluetooth process has already dropped this client.
            }
        }

        @SuppressLint("MissingPermission")
        fun write(bytes: ByteArray): Boolean = attempt { gatt, control ->
            if (Build.VERSION.SDK_INT >= 33) {
                gatt.writeCharacteristic(control, bytes, BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT) == BluetoothStatusCodes.SUCCESS
            } else {
                @Suppress("DEPRECATION")
                control.writeType = BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT
                @Suppress("DEPRECATION")
                control.value = bytes
                @Suppress("DEPRECATION")
                gatt.writeCharacteristic(control)
            }
        }

        private fun attempt(start: (BluetoothGatt, BluetoothGattCharacteristic) -> Boolean): Boolean {
            val gatt = gatt ?: return false
            val control = control ?: return false
            return runCatching { start(gatt, control) }.getOrDefault(false)
        }

        @SuppressLint("MissingPermission")
        override fun onConnectionStateChange(gatt: BluetoothGatt, status: Int, newState: Int) = on(gatt) {
            if (newState != BluetoothProfile.STATE_CONNECTED || status != BluetoothGatt.GATT_SUCCESS) {
                lost(this)
                return@on
            }
            queue.add(Step.DISCOVERY) { runCatching { gatt.discoverServices() }.getOrDefault(false) }
            scope.launch {
                // Some phones never report the end of a step.
                delay(SETUP_MS)
                if (reach[id] != Reach.CONNECTED) lost(this@Link)
            }
        }

        @SuppressLint("MissingPermission")
        override fun onServicesDiscovered(gatt: BluetoothGatt, status: Int) = on(gatt) {
            if (!queue.finished(Step.DISCOVERY)) return@on
            val service = gatt.getService(SensorProtocol.SERVICE)
            control = service?.getCharacteristic(SensorProtocol.CONTROL)
            val results = service?.getCharacteristic(SensorProtocol.RESULTS)
            val descriptor = results?.getDescriptor(CCCD)
            if (control == null || results == null || descriptor == null) {
                lost(this)
                return@on
            }
            // Without a larger one the sensor cuts the texts of a guest.
            queue.add(Step.MTU) { runCatching { gatt.requestMtu(517) }.getOrDefault(false) || queue.finished(Step.MTU) }
            queue.add(Step.SUBSCRIPTION) { runCatching { subscribe(gatt, results, descriptor) }.getOrDefault(false) }
        }

        @SuppressLint("MissingPermission")
        private fun subscribe(gatt: BluetoothGatt, results: BluetoothGattCharacteristic, descriptor: BluetoothGattDescriptor): Boolean {
            if (!gatt.setCharacteristicNotification(results, true)) return false
            val payload = BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE
            if (Build.VERSION.SDK_INT >= 33) return gatt.writeDescriptor(descriptor, payload) == BluetoothStatusCodes.SUCCESS
            @Suppress("DEPRECATION")
            descriptor.value = payload
            @Suppress("DEPRECATION")
            return gatt.writeDescriptor(descriptor)
        }

        override fun onMtuChanged(gatt: BluetoothGatt, mtu: Int, status: Int) = on(gatt) { queue.finished(Step.MTU) }

        override fun onDescriptorWrite(gatt: BluetoothGatt, descriptor: BluetoothGattDescriptor, status: Int) = on(gatt) {
            if (!queue.finished(Step.SUBSCRIPTION)) return@on
            if (status == BluetoothGatt.GATT_SUCCESS) listened(this) else lost(this)
        }

        override fun onCharacteristicWrite(gatt: BluetoothGatt, characteristic: BluetoothGattCharacteristic, status: Int) = on(gatt) {
            if (status != BluetoothGatt.GATT_SUCCESS) {
                lost(this)
                return@on
            }
            failures.remove(id)
            val step = queue.running
            if (step == Step.ORDER && unconfirmed === sending) unconfirmed = null
            if (step == Step.ORDER || step == Step.WRITE) queue.finished(step)
        }

        override fun onCharacteristicChanged(gatt: BluetoothGatt, characteristic: BluetoothGattCharacteristic, value: ByteArray) =
            on(gatt) { receive(this, value) }

        @Deprecated("Deprecated in API 33")
        override fun onCharacteristicChanged(gatt: BluetoothGatt, characteristic: BluetoothGattCharacteristic) {
            if (Build.VERSION.SDK_INT >= 33) return
            @Suppress("DEPRECATION")
            val value = characteristic.value ?: return
            on(gatt) { receive(this, value) }
        }

        /** Other firmware came up under the same address: what was found before does not count. */
        override fun onServiceChanged(gatt: BluetoothGatt) = on(gatt) { lost(this) }
    }

    // Messages

    private fun receive(link: Link, data: ByteArray) {
        if (data.isEmpty()) return
        when (data.u8(0)) {
            TrapProtocol.STATE -> TrapStatus.decode(data)?.let { receive(link, it) }
            TrapProtocol.GUEST -> {
                val guest = TrapGuest.decode(data) ?: return
                // Kept first, confirmed after: the sensor forgets confirmed guests before others.
                val isCheck = guest.request == expected[link.id]
                val isOwn = isCheck || guest.ip in ownAddresses()
                val fresh = journal.fresh(guest, link.id)
                val news = journal.receive(guest, link.id, isOwn = isOwn)
                val ack = TrapProtocol.ack(guest)
                link.queue.add(Step.WRITE) { link.write(ack) }
                val finds = if (fresh.isEmpty() || isOwn) emptyList() else secrets().finds(fresh)
                finds.forEach { if (it is TrapFind.Bait) journal.takeBait(it.id) }
                // A password that means something is news even when the sensor told about the attempt before.
                val visit = news ?: if (finds.isEmpty()) null else TrapVisit(guest, link.id, System.currentTimeMillis(), isOwn)
                if (visit != null) alert(visit, finds)
                if (isCheck) {
                    expected.remove(link.id)
                    checks[link.id] = if (notices.showCheck(link.id, roster.name(link.id))) TrapCheck.PASSED else TrapCheck.PASSED_SILENT
                }
                publish()
            }
        }
    }

    private fun receive(link: Link, status: TrapStatus) {
        val id = link.id
        if (status.isTrap) {
            ordered.remove(id)
            journal.setStatus(id, status)
            publish()
            return
        }
        val sent = ordered[id]
        // Settings were just sent, and this may be the state before them.
        if (sent != null && SystemClock.elapsedRealtime() - sent < ORDER_MS) {
            scope.launch {
                delay(ORDER_MS)
                // A sensor that has gone meanwhile names its role when it is back.
                if (ordered[id] != sent || links[id] !== link) return@launch
                refused.add(id)
                giveBack(id)
            }
            return
        }
        if (sent != null) refused.add(id)
        giveBack(id)
    }

    private fun giveBack(id: String) {
        release(id)
        roster.setTrap(id, false)
        TrapService.update(app)
        onScanner(id)
        publish()
    }

    private fun alert(visit: TrapVisit, finds: List<TrapFind>) {
        // A device that is not worth a notice otherwise is worth one with the person's own password.
        if (visit.isOwn || (finds.isEmpty() && journal.isMuted(visit.visitor))) return
        val plan = planner.note(
            "${visit.sensor} ${visit.visitor}", visit.level, visit.port, TrapTexts.names(visit.users), finds.toSet(), System.currentTimeMillis(),
        )
        // The notice waits a moment for the rest of what the guest does: the name mostly comes in time.
        askRouter(visit)
        notices.show(plan, visit, roster.name(visit.sensor), { who(visit) }) { plan.news.finds.isNotEmpty() || !journal.isMuted(visit.visitor) }
    }

    /** Every IPv4 address of this phone: through a VPN its place on the Wi‑Fi is not the first one Android names. */
    private fun ownAddresses(): Set<String> = runCatching {
        NetworkInterface.getNetworkInterfaces().asSequence().flatMap { it.inetAddresses.asSequence() }
            .filterIsInstance<Inet4Address>().mapNotNull { it.hostAddress }.toSet()
    }.getOrDefault(emptySet())

    companion object {
        private const val TAG = "SpectraTrap"

        /** The sensor reads a command within a second, or two when it is just leaving a scan. */
        private const val ORDER_MS = 8_000L
        private const val CHECK_MS = 15_000L
        private const val RECENT_MS = 3_600_000L
        private const val ROUTER_MS = 600_000L
        private const val RETRY_MS = 800L
        private const val LONGEST_RETRY_MS = 30_000L
        private const val SETUP_MS = 40_000L
        private const val NEAR_TRIES = 2
        private val CCCD: UUID = UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")

        // It holds the application's context, never a screen's.
        @SuppressLint("StaticFieldLeak")
        private var shared: TrapGuard? = null

        /** The one of this process. */
        fun of(context: Context): TrapGuard = shared ?: TrapGuard(context.applicationContext).also { shared = it }
    }
}
