package cattivole.spectra.platform

import android.content.Context
import cattivole.spectra.core.BleDevice
import cattivole.spectra.core.CheckupNetwork
import cattivole.spectra.core.CheckupReason
import cattivole.spectra.core.ClientTraffic
import cattivole.spectra.core.NetworkStore
import cattivole.spectra.core.StayHost
import cattivole.spectra.core.StayReason
import cattivole.spectra.core.StayTag
import cattivole.spectra.core.TrackerAssessment
import cattivole.spectra.core.TrackerDetector
import kotlinx.coroutines.delay

/** The app's own radios and scanner, as a hotel check asks them. Main thread. */
class PhoneStayProbes(
    context: Context,
    private val lan: LanScanner,
    private val ble: DeviceBleScanner,
    link: SensorLink,
    store: NetworkStore,
    /** The two never run at once, so the checkup's way to the network, the page and Bluetooth serves here too. */
    private val usual: CheckupProbes,
) : StayProbes {
    private val guard = VpnGuard(context.applicationContext)

    override suspend fun link(): CheckupLink = usual.link()
    override fun hasVpn(): Boolean = guard.activeVpn() != null
    override suspend fun page(): CheckupReason? = usual.page()

    override suspend fun scan(isSame: suspend () -> Boolean?, found: (StaySweep) -> Unit): StayReason? {
        // The user's own scan of the LAN tab goes first: two at once would drown each other out.
        while (lan.scanning) delay(POLL)
        return lan.lookGently(isSame, found)
    }

    override fun listen(on: Boolean) = usual.listen(on)
    override fun bluetoothTrouble(): CheckupReason? = usual.bluetoothTrouble()

    override fun tags(start: Long): Map<String, StayTag> = tags(ble.heard.values, start, System.currentTimeMillis())

    override val sensor = object : StaySensor {
        override val isConnected get() = link.isConnected
        override val isScanning get() = store.isScanning
        override val scans get() = store.wholeScans
        override val traffic: List<ClientTraffic>? get() = store.clientTraffic.takeIf { store.countsClients }
        override fun scan() = link.scanNow()
    }

    private companion object {
        const val POLL = 100L
    }
}

/** The tags among [heard], by their addresses, each with its strongest signal since [start]. */
internal fun tags(heard: Collection<BleDevice>, start: Long, now: Long): Map<String, StayTag> = buildMap {
    // The list still holds what was heard a while ago, maybe on the way here.
    for (device in heard) if (device.lastSeen >= start) {
        val tag = TrackerDetector.assess(device, now) ?: continue
        val signal = device.samples.filter { it.date >= start }.maxOfOrNull { it.rssi } ?: device.rssi
        put(device.address, StayTag(tag.kind, tag.separated, signal))
    }
}

/** Made-up answers for the screenshot demo ([cattivole.spectra.DemoMode]): nothing is sent, the devices are the demo's own. */
class DemoStayProbes(private val lan: LanScanner) : StayProbes {
    override suspend fun link() = CheckupLink(CheckupLink.Kind.WIFI, CheckupNetwork("Guest Example", subnet = lan.networkLabel), 1)
    override fun hasVpn() = false

    override suspend fun page(): CheckupReason? {
        delay(900)
        return null
    }

    override suspend fun scan(isSame: suspend () -> Boolean?, found: (StaySweep) -> Unit): StayReason? {
        val hosts = lan.devices.map { StayHost.of(it, answered = true) }
        for (step in 1..25) {
            delay(400)
            val part = step / 25f
            found(StaySweep(hosts.take((hosts.size * part).toInt()), (ADDRESSES * part).toInt(), ADDRESSES, ADDRESSES))
        }
        return null
    }

    override fun listen(on: Boolean) = Unit
    override fun bluetoothTrouble(): CheckupReason? = null
    override fun tags(start: Long) = mapOf("tile" to StayTag(TrackerAssessment.Kind.TILE, separated = null, rssi = -83))

    override val sensor = object : StaySensor {
        override val isConnected = false
        override val isScanning = false
        override val scans = 0
        override val traffic: List<ClientTraffic>? = null
        override fun scan() = Unit
    }

    private companion object {
        const val ADDRESSES = 254
    }
}
