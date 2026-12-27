package cattivole.spectra.platform

import cattivole.spectra.core.DiscoveredPort
import cattivole.spectra.core.HttpBanner
import cattivole.spectra.core.LanDevice
import cattivole.spectra.core.LanIdentity
import cattivole.spectra.core.MacAddress
import cattivole.spectra.core.NotableDevice
import cattivole.spectra.core.RtspService
import cattivole.spectra.core.StayCoverage
import cattivole.spectra.core.StayHost
import cattivole.spectra.core.StayReason
import cattivole.spectra.core.StayRules
import cattivole.spectra.core.SubnetInfo
import cattivole.spectra.core.UPnPIdentity
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.async
import kotlinx.coroutines.cancelChildren
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit

/** How far a scan has got. */
data class StaySweep(
    val hosts: List<StayHost> = emptyList(),
    val swept: Int = 0,
    /** Addresses the whole subnet has. */
    val total: Int = 0,
    /** Addresses the scan is going to ask. */
    val planned: Int = 0,
    /** [swept] without the phone's own address. */
    val asked: Int = swept,
) {
    /** Every address that was to be asked has been. */
    val isWhole: Boolean get() = planned > 0 && swept >= planned
}

/**
 * Whether a scan still has the connection it began on. One that was lost has left devices unasked even when the phone is
 * back on the same network, so the scan does not count, while what it has found does. [isSame] says whether the phone is
 * on the network the user has agreed about, null when the system does not say.
 */
internal class StayLine(private val isSame: suspend () -> Boolean?) {
    private var connection: Any? = null
    private var subnet: String? = null

    /** [now] is the system's own mark of the connection, another one after every reconnection; null without a network. */
    suspend fun trouble(now: Any?, subnet: String?): StayReason? {
        val began = connection
        if (now == null) return if (began == null) StayReason.NETWORK_CHANGED else StayReason.NO_ANSWER
        if (now != began) {
            if (!(isSame() ?: return StayReason.NO_ANSWER)) return StayReason.NETWORK_CHANGED
            if (began != null) return StayReason.NO_ANSWER
            connection = now
            this.subnet = subnet
        }
        // The same connection may have been given addresses of another subnet.
        return if (subnet == this.subnet) null else StayReason.NETWORK_CHANGED
    }
}

/**
 * The scan of someone else's network, made with the user's consent: finds out who is there and whether it is a camera,
 * and asks nothing beyond that. Everything it may send is in [Line], and what it sends where is decided here; it never
 * opens a video stream, signs in or guesses a password. Nothing it finds goes to the LAN tab.
 */
class StayScan(
    private val line: Line,
    /** Addresses asked at once, on all [ports]. */
    private val atOnce: Int = AT_ONCE,
    /** Told after every step, so that what was found is not lost when the scan is cut short. */
    private val found: (StaySweep) -> Unit,
) {
    /** What the phone can send to the network. */
    interface Line {
        /** Why nothing more may be sent: this is another network by now, or a VPN takes it over. Asked before every batch. */
        suspend fun trouble(): StayReason?

        /** One try for each, all together: true when it was taken, false when refused, null when nobody answered. */
        suspend fun connect(targets: List<Pair<String, Int>>): List<Boolean?>

        /** Asks everybody over SSDP; the answers by address. */
        suspend fun searchEverybody(): Map<String, List<LanIdentity.Ssdp>>

        /** The same question to one address. */
        suspend fun search(ip: String): List<LanIdentity.Ssdp>

        /** The page a device describes itself on. */
        suspend fun description(location: String): String?

        /** What announces itself over mDNS. */
        suspend fun announced(): LanScanner.Announced

        /** `OPTIONS`, and nothing else of RTSP. */
        suspend fun rtsp(ip: String, port: Int): RtspService?

        /** The first page as anybody sees it. */
        suspend fun page(ip: String, port: Int): HttpBanner?

        /** The neighbours' hardware addresses, where Android still tells them. */
        suspend fun hardwareAddresses(): Map<String, MacAddress>
    }

    private val devices = linkedMapOf<String, LanDevice>()

    /** [devices] as the rules see them; only what has changed is worked out anew. */
    private val hosts = linkedMapOf<String, StayHost>()
    private val answered = hashSetOf<String>()

    /** Those that have said something of themselves: they are there whatever answers for the rest. */
    private val named = hashSetOf<String>()
    private val inspected = hashSetOf<String>()

    /** Those whose UPnP description was read. */
    private val described = hashSetOf<String>()

    /** The type of a camera a device has answered as. Kept apart from its description, which may be of the whole it is built into. */
    private val cameraTypes = hashMapOf<String, String>()
    private val gate = Semaphore(INSPECTED_AT_ONCE)
    private val askedRtsp = hashSetOf<String>()
    private var edges = emptySet<String>()
    private var knowsRouter = true
    private var swept = 0
    private var asked = 0
    private var total = 0
    private var planned = 0

    private fun publish(vararg changed: LanDevice) {
        for (device in changed) {
            val ip = device.ipAddress
            hosts[ip] = StayHost.of(device, ip in answered, mayBeRouter = !knowsRouter || ip in edges, cameraType = cameraTypes[ip])
        }
        found(StaySweep(hosts.values.toList(), swept, total, planned, asked))
    }

    /** Null when the scan has reached its end, otherwise what stopped it. Runs on one thread; the waiting is the [line]'s. */
    suspend fun run(info: SubnetInfo): StayReason? {
        line.trouble()?.let { return it }
        val trouble = coroutineScope {
            val trouble = go(info)
            if (trouble != null) coroutineContext.cancelChildren()
            trouble
        }
        // Every device has answered or not by now. A VPN that came up meanwhile has made them silent.
        return trouble ?: line.trouble()
    }

    private suspend fun CoroutineScope.go(info: SubnetInfo): StayReason? {
        val coverage = StayCoverage(info)
        total = coverage.total
        planned = coverage.hosts.size
        edges = coverage.edges
        knowsRouter = info.gateway != null
        val called = async { hearCalled(info) }
        val announced = async { hearAnnounced(info) }
        // Held back while it looks as if something answers for every address: there would be hundreds to ask.
        val waiting = mutableListOf<LanDevice>()
        for (batch in coverage.hosts.chunked(atOnce)) {
            line.trouble()?.let { return it }
            val here = sweep(info, batch)
            waiting += here
            swept += batch.size
            asked += batch.count { it != info.localIp }
            publish(*here.toTypedArray())
            if (StayRules.answersForAll(asked, answered.size)) continue
            waiting.forEach { launch { inspect(it) } }
            waiting.clear()
        }
        // A few that take video connections stand out even among those that are answered for.
        val video = devices.values.filter { device -> device.openPorts.any { it.number in rtspPorts } }
        if (waiting.isNotEmpty() && video.size <= FEW) video.forEach { launch { gate.withPermit { askRtsp(it) } } }
        called.await()
        announced.await()
        line.trouble()?.let { return it }
        readHardwareAddresses(info)
        for (ip in named) devices[ip]?.let { launch { inspect(it) } }
        return null
    }

    private fun device(ip: String, info: SubnetInfo): LanDevice =
        devices.getOrPut(ip) { LanDevice(ip, isGateway = ip == info.gateway, isLocalDevice = ip == info.localIp) }

    /** Tries the ports of a batch of addresses, the silent ones twice: a camera may be slow. Gives those that answered. */
    private suspend fun sweep(info: SubnetInfo, batch: List<String>): List<LanDevice> {
        var left = batch.filter { it != info.localIp }.flatMap { ip -> ports.map { ip to it } }
        val open = linkedMapOf<String, MutableList<Int>>()
        repeat(TRIES) {
            if (left.isEmpty()) return@repeat
            val outcomes = line.connect(left)
            left.forEachIndexed { index, (ip, port) ->
                val taken = outcomes[index] ?: return@forEachIndexed
                val mine = open.getOrPut(ip) { mutableListOf() }
                if (taken) mine.add(port)
            }
            left = left.filterIndexed { index, _ -> outcomes[index] == null }
        }
        return open.map { (ip, numbers) ->
            answered.add(ip)
            device(ip, info).also { it.openPorts = numbers.sorted().map { port -> DiscoveredPort(port, DiscoveredPort.serviceName(port)) } }
        }
    }

    private suspend fun hearCalled(info: SubnetInfo) = coroutineScope {
        for ((ip, replies) in line.searchEverybody()) {
            if (!info.contains(ip) || ip == info.localIp) continue
            answered.add(ip)
            named.add(ip)
            val device = device(ip, info)
            publish(device)
            // Side by side: there may be dozens of them, and some are slow.
            launch { gate.withPermit { describe(device, replies) } }
        }
    }

    private suspend fun hearAnnounced(info: SubnetInfo) {
        val heard = line.announced()
        for (ip in heard.names.keys + heard.services.keys + heard.addresses.keys) {
            if (!info.contains(ip) || ip == info.localIp) continue
            answered.add(ip)
            named.add(ip)
            val device = device(ip, info)
            heard.addresses[ip]?.let { device.macAddress = it }
            heard.names[ip]?.let { device.hostnames = it }
            heard.services[ip]?.let { device.services = it }
            publish(device)
        }
    }

    private suspend fun readHardwareAddresses(info: SubnetInfo) {
        val all = line.hardwareAddresses().filterKeys(info::contains)
        // One address for several: something answers for them.
        val own = all.filter { (_, mac) -> all.values.count { it == mac } == 1 }
        for ((ip, mac) in own) {
            val device = device(ip, info)
            if (device.macAddress != null) continue
            device.macAddress = mac
            publish(device)
        }
    }

    private suspend fun describe(device: LanDevice, replies: List<LanIdentity.Ssdp>) {
        val ip = device.ipAddress
        val called = replies.mapNotNull { it.deviceType }
        called.firstOrNull(NotableDevice::isCameraType)?.let {
            cameraTypes[ip] = it
            publish(device)
        }
        if (ip in described && device.profile.upnp?.deviceType != null) return
        var best: UPnPIdentity? = null
        val locations = replies.mapNotNull { it.location }.distinct().filter { mayAsk(it, ip) }.take(DESCRIPTIONS)
        for (location in locations) {
            val identity = LanIdentity.parseUpnpDescription(line.description(location) ?: continue)
            if (best == null || NotableDevice.isCameraType(identity.deviceType)) best = identity
            if (NotableDevice.isCameraType(identity.deviceType)) break
        }
        if (best != null) described.add(ip)
        val known = best ?: device.profile.upnp ?: UPnPIdentity()
        // Without a description the answer itself still says what answers.
        val types = listOfNotNull(known.deviceType, device.profile.upnp?.deviceType) +
            called.sortedByDescending(NotableDevice::isCameraType)
        val upnp = known.copy(deviceType = types.firstOrNull())
        if (upnp == (device.profile.upnp ?: UPnPIdentity())) return
        device.profile = device.profile.copy(upnp = upnp)
        publish(device)
    }

    /** Asks one device what it is, once. */
    private suspend fun inspect(device: LanDevice) = gate.withPermit {
        val ip = device.ipAddress
        if (device.isLocalDevice || !inspected.add(ip)) return@withPermit
        // First of all what tells a camera best.
        askRtsp(device)
        if (ip !in described) describe(device, line.search(ip))
        for (port in device.openPorts.map { it.number }.filter { it in pagePorts }) {
            val banner = line.page(ip, port) ?: continue
            device.profile = device.profile.copy(banners = device.profile.banners + banner)
            publish(device)
        }
    }

    private suspend fun askRtsp(device: LanDevice) {
        val ip = device.ipAddress
        if (!askedRtsp.add(ip)) return
        for (port in device.openPorts.map { it.number }.filter { it in rtspPorts }) {
            val answer = line.rtsp(ip, port) ?: continue
            device.profile = device.profile.copy(rtsp = device.profile.rtsp + answer)
            publish(device)
        }
    }

    companion object {
        /** The ports tried on every address, and no others. */
        val ports = listOf(80, 443, 554, 7000, 8000, 8080, 8554, 62078)
        val rtspPorts = setOf(554, 8554)
        val pagePorts = setOf(80, 443, 8000, 8080)

        /** Not opened even when a device says that its description is there. */
        private val closedPorts = setOf(23, 137, 445, 5555)

        const val AT_ONCE = 64
        const val TRIES = 2

        /** How long one try waits, ms. */
        const val PATIENCE = 1500

        /** How long an answer to `OPTIONS` is waited for in all, ms. A camera may be slow. */
        const val RTSP_PATIENCE = 4000
        private const val INSPECTED_AT_ONCE = 16
        private const val DESCRIPTIONS = 4

        /** With no more than so many open video ports they are asked about even where something answers for everybody. */
        private const val FEW = 16

        /** Only a page on the very device that has named it. */
        internal fun mayAsk(location: String, ip: String): Boolean =
            LanIdentity.locationIsOnHost(location, ip) && runCatching { java.net.URI(location).port }.getOrNull()?.let { it !in closedPorts } == true
    }
}
