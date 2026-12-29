package cattivole.spectra.platform

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.net.wifi.WifiManager
import cattivole.spectra.core.CheckupNetwork
import cattivole.spectra.core.Miio
import cattivole.spectra.core.DiscoveredPort
import cattivole.spectra.core.HttpBanner
import cattivole.spectra.core.LanDevice
import cattivole.spectra.core.LanHelp
import cattivole.spectra.core.LanHelp.with
import cattivole.spectra.core.LanHelper
import cattivole.spectra.core.LanIdentity
import cattivole.spectra.core.LanProfile
import cattivole.spectra.core.MacAddress
import cattivole.spectra.core.RtspService
import cattivole.spectra.core.SamsungTv
import cattivole.spectra.core.SamsungTvWaker
import cattivole.spectra.core.ServiceAdvertisement
import cattivole.spectra.core.StayReason
import cattivole.spectra.core.SubnetInfo
import cattivole.spectra.core.UPnPIdentity
import cattivole.spectra.core.WakeOnLan
import cattivole.spectra.core.WakeResult
import cattivole.spectra.core.WindowsHost
import cattivole.spectra.core.mayBeSamsungTv
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlin.coroutines.resume
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import kotlinx.coroutines.isActive
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.Inet4Address
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.Socket
import java.nio.channels.SelectionKey
import java.nio.channels.Selector
import java.nio.channels.SocketChannel
import java.util.concurrent.atomic.AtomicInteger
import javax.net.ssl.SSLSocket
import javax.net.ssl.SSLSocketFactory

/** The Wi-Fi or Ethernet network a probe should use. VPN tunnels are left out. */
data class LanRoute(
    val network: Network,
    val subnet: SubnetInfo,
    val validated: Boolean,
    val captive: Boolean,
)

/**
 * Walks the Wi-Fi (or Ethernet) subnet the phone is on. Android still fills
 * `/proc/net/arp` with neighbour hardware addresses, though only up to Android 9: later ones keep it from apps.
 * ICMP is not available without root. A host counts as present the same way
 * it does on iOS: a TCP connect that opens or is refused (the host answered),
 * an ARP entry left by that probe, or a service advertisement.
 */
class LanScanner(
    context: Context,
    /** Hosts every network has shown before, to tell a newcomer apart. */
    val knownHosts: cattivole.spectra.core.KnownHosts = cattivole.spectra.core.KnownHosts(),
    /** The user's names and verdicts for hosts. */
    val labels: cattivole.spectra.core.DeviceLabels = cattivole.spectra.core.DeviceLabels(),
) {
    /** What the last scan calls the device with this address. Android hides LAN addresses, so it is often null. */
    fun nameOf(address: cattivole.spectra.core.MacAddress): String? =
        devices.firstOrNull { it.macAddress == address }?.knownName

    /** What the last finished scan learned about new hosts on this network. */
    var lastVerdict: cattivole.spectra.core.KnownHosts.Verdict? = null
        private set

    /** Whether this network has a baseline to compare scans against. */
    val hasBaseline: Boolean get() = networkKey?.let { knownHosts.knows(it) } == true

    /** Drops what is known about the joined network and the New marks with it. */
    fun forgetKnownHosts() {
        val key = networkKey ?: return
        knownHosts.forget(key)
        devices.forEach { it.isNew = false }
        lastVerdict = null
        publish()
    }

    /** The sensor, which may see the hardware addresses Android hides. */
    var helper: LanHelper? = null

    /** The name of the Wi-Fi the phone is on, when Android says it. */
    var wifiName: () -> String? = { null }
    private var addressJob: Job? = null

    /** What became of asking the sensor for hardware addresses. Null before the first scan and without a sensor. */
    var addressHelp: LanHelp.Progress? = null
        private set

    /** A TV has the question on its screen whether the app may control it. */
    var tvIsAsking = false
        private set

    /** Set while the router is being asked for its port forwardings. */
    var checkingForwarding: Boolean = false
        private set

    /** Asks the router for its UPnP port-forwarding table again, by hand. */
    fun checkPortForwarding() {
        if (scanning || checkingForwarding) return
        scope.launch {
            if (lanRoute()?.let { aim(it) } != false) refreshPortForwarding() else publish()
        }
    }

    /**
     * Reads the gateway's forwardings and notes on every host which rules
     * point at it. Quiet when there is no gateway.
     */
    private suspend fun refreshPortForwarding() {
        val router = devices.firstOrNull { it.isGateway } ?: return
        checkingForwarding = true
        publish()
        try {
            val now = System.currentTimeMillis()
            val table = withContext(Dispatchers.IO) { portForwarding(router.ipAddress, now) }
            keep(table ?: cattivole.spectra.core.PortForwarding(now, supported = false), router)
        } finally {
            checkingForwarding = false
            publish()
        }
    }

    /** Notes the table on the router, and on every host the rules that lead to it. */
    private fun keep(table: cattivole.spectra.core.PortForwarding, router: LanDevice) {
        router.profile = router.profile.copy(portForwarding = table)
        val rules = table.mappings.filter { it.enabled }
        for (device in devices) {
            if (device.isGateway) continue
            val mine = rules.filter { it.internalClient == device.ipAddress }
            if (device.profile.inbound != mine) device.profile = device.profile.copy(inbound = mine)
        }
    }

    /** Blocking. Null when the router does not speak UPnP at all. */
    private fun portForwarding(ip: String, now: Long): cattivole.spectra.core.PortForwarding? {
        val control = cattivole.spectra.core.GatewayControl
        val replies = exchangeUdp(ip, 1900, control.ssdpGatewaySearch(ip), 1200) +
            exchangeUdp(ip, 1900, LanIdentity.ssdpSearch(ip), 800)
        val locations = replies.mapNotNull { LanIdentity.parseSsdp(it)?.location }
            .filter { LanIdentity.locationIsOnHost(it, ip) }.distinct()
        if (locations.isEmpty()) return null
        for (location in locations) {
            if (!location.startsWith("http://", ignoreCase = true)) continue
            val xml = fetchUrl(location) ?: continue
            for (service in control.services(xml)) {
                val url = control.resolveControlUrl(service.controlUrl, location, xml) ?: continue
                if (!LanIdentity.locationIsOnHost(url.toString(), ip)) continue
                val port = if (url.port > 0) url.port else 80
                fun call(action: String, arguments: List<Pair<String, String>> = emptyList()) =
                    exchangeTcp(ip, port, control.soapRequest(url, service.serviceType, action, arguments), 2000, 65_536, isWhole = ::endsHttp)
                        ?.let { control.soapOutcome(it) }
                // The external address doubles as the check that the service is live.
                val first = call("GetExternalIPAddress") ?: continue
                if (first.status != 200 && first.errorCode == null) continue
                val external = LanIdentity.tag("NewExternalIPAddress", first.body)?.takeIf { it.isNotEmpty() && it != "0.0.0.0" }
                val mappings = mutableListOf<cattivole.spectra.core.PortMapping>()
                for (index in 0 until 256) {
                    val reply = call("GetGenericPortMappingEntry", listOf("NewPortMappingIndex" to index.toString())) ?: break
                    if (reply.errorCode == control.INDEX_INVALID || reply.status != 200) break
                    mappings.add(control.parsePortMapping(reply.body) ?: break)
                }
                return cattivole.spectra.core.PortForwarding(now, supported = true, externalIp = external, mappings = mappings)
            }
        }
        return cattivole.spectra.core.PortForwarding(now, supported = false)
    }

    /** Stores the user's label for a host and redraws. */
    fun setLabel(device: LanDevice, label: cattivole.spectra.core.DeviceLabel) {
        labels.set(label, device)
        publish()
    }

    var devices: List<LanDevice> = emptyList()
        private set
    var subnet: SubnetInfo? = null
        private set
    var scanning: Boolean = false
        private set
    var progress: String = ""
        private set
    var widePrefix: Boolean = false
        private set
    /** 0..1 through the sweep, for the progress bar. */
    var fraction: Float = 0f
        private set
    var lastScanDate: Long? = null
        private set

    /** The network of the scan that ended then. */
    var lastScanned: CheckupNetwork? = null
        private set

    /** The network [devices] are of. [subnet] changes as soon as the next scan begins. */
    var listed: CheckupNetwork? = null
        private set

    /** The Wi-Fi name of one connection. Set by the model. */
    var wifiNameOf: (Network) -> String? = { null }

    /** The last attempt found no Wi-Fi or Ethernet to walk. */
    var noNetwork: Boolean = false
        private set

    /** The joined Wi-Fi or Ethernet gives this phone IPv6 only: there is no IPv4 subnet to sweep. */
    var ipv6Only: Boolean = false
        private set

    /**
     * Stable identity of the joined network, so repeat scans of the same LAN
     * merge into one saved session: the gateway's hardware address; falls back
     * to the subnet's network address and prefix.
     */
    val networkKey: String?
        get() {
            devices.firstOrNull { it.isGateway }?.macAddress?.let { return "lan:gw:${it.text}" }
            val info = subnet ?: return null
            return "lan:net:${info.networkLabel}"
        }

    /** Every key this network may have been saved under: before its router's hardware address was known, too. */
    val networkKeys: List<String>
        get() = listOfNotNull(
            devices.firstOrNull { it.isGateway }?.macAddress?.let { "lan:gw:${it.text}" },
            subnet?.let { "lan:net:${it.networkLabel}" },
        )

    /** When a host was first met on this network, if it was before. */
    var earlier: ((LanDevice, List<String>) -> Long?)? = null

    /** Moves the hosts' first sightings back to the earliest known. Their names and addresses are in by now. */
    fun datesChanged() {
        val key = networkKey ?: return
        val keys = networkKeys
        for (device in devices) {
            val date = listOfNotNull(knownHosts.firstSeen(device, key), earlier?.invoke(device, keys)).minOrNull() ?: continue
            if (date < device.firstSeen) device.firstSeen = date
        }
    }

    val networkLabel: String? get() = subnet?.networkLabel

    private val app = context.applicationContext
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var job: Job? = null
    private var portJob: Job? = null
    private var scanNumber = 0
    private val listeners = mutableListOf<() -> Unit>()
    private val known = linkedMapOf<String, LanDevice>()
    /**
     * The Wi-Fi or Ethernet network the sweep is walking, so probes do not leave via a VPN. Null when the VPN that is
     * on refuses that but leaves the local network alone: then probes go out unbound.
     */
    @Volatile private var routeNetwork: Network? = null
    private val guard by lazy { VpnGuard(app) }

    /**
     * The VPN that is on takes the local network into its tunnel and lets nothing go around it. A sweep would ask the
     * far end of the tunnel, which may answer for every address, so none is made.
     */
    var heldByVpn: Boolean = false
        private set

    /** Points the probes at [route]. False when the VPN does not let them reach it. */
    private suspend fun aim(route: LanRoute): Boolean {
        val path = pathTo(route)
        routeNetwork = route.network.takeUnless { path is VpnGuard.Path.Around }
        heldByVpn = path == VpnGuard.Path.Held
        return !heldByVpn
    }

    private suspend fun pathTo(route: LanRoute): VpnGuard.Path {
        val host = inet4(route.subnet.gateway ?: route.subnet.localIp) ?: return VpnGuard.Path.Bound
        return withContext(Dispatchers.IO) { guard.toLocal(route.network, host) }
    }

    /** The router's hardware address, where Android still tells it (up to Android 9). Blocking. */
    fun hardwareAddress(ip: String): MacAddress? = runCatching { readArp()[ip]?.let(MacAddress::parse) }.getOrNull()

    fun observe(listener: () -> Unit): () -> Unit {
        listeners.add(listener)
        return { listeners.remove(listener) }
    }

    /** Screenshot demo ([cattivole.spectra.DemoMode]): the made-up network and hosts shown instead of a sweep. */
    private var demoHosts: Pair<SubnetInfo, List<LanDevice>>? = null

    /** Lists [hosts] as if a sweep of [info] had found them. Nothing is sent; a rescan shows them again. */
    fun showDemo(info: SubnetInfo, hosts: List<LanDevice>) {
        job?.cancel()
        portJob?.cancel()
        demoHosts = info to hosts
        scanning = false
        noNetwork = false
        ipv6Only = false
        widePrefix = false
        subnet = info
        known.clear()
        hosts.forEach { known[it.ipAddress] = it }
        devices = hosts
        fraction = 1f
        progress = "${hosts.size} devices"
        lastScanDate = System.currentTimeMillis()
        listed = CheckupNetwork(subnet = info.networkLabel)
        lastScanned = listed
        publish()
    }

    fun scan() {
        demoHosts?.let { (info, hosts) ->
            showDemo(info, hosts)
            return
        }
        if (scanning) return
        portJob?.cancel()
        known.values.forEach { it.portScanFraction = null }
        val mine = ++scanNumber
        job = scope.launch {
            scanning = true
            widePrefix = false
            noNetwork = false
            heldByVpn = false
            fraction = 0.02f
            describedHosts.clear()
            progress = "Reading the network"
            publish()
            val route = lanRoute()
            val info = route?.subnet
            subnet = info
            if (route == null || info == null) {
                ipv6Only = ipv6OnlyNetwork() != null
                progress = "Join a Wi-Fi network to scan it"
                noNetwork = true
                scanning = false
                publish()
                return@launch
            }
            ipv6Only = false
            if (!aim(route)) {
                progress = ""
                scanning = false
                publish()
                return@launch
            }
            val name = wifiNameOf(route.network)
            val hosts = hostAddresses(info)
            progress = "Looking for ${hosts.size} addresses"
            fraction = 0.05f
            publish()
            val lock = multicastLock()
            try {
                val found = withContext(Dispatchers.IO) {
                    coroutineScope {
                        val ssdp = async { ssdpSearch() }
                        val xiaomi = async { miioHello(hosts, info) }
                        val poked = async { poke(hosts) }
                        val names = async { discoverMdns() }
                        val answered = poked.await()
                        val onLan = hosts.toHashSet().apply { add(info.localIp) }
                        val arp = readArp().filterKeys { it in onLan }
                        val mdns = names.await()
                        val announced = ssdp.await()
                        val miio = xiaomi.await()
                        val alive = (
                            answered + arp.keys + mdns.names.keys + mdns.services.keys +
                                announced.keys + miio + info.localIp
                            ).filter { it in onLan }.distinct()
                        progress = "Checking ${alive.size} hosts"
                        fraction = 0.6f
                        publishOnMain()
                        var checked = 0
                        val profiles = alive.map { ip ->
                            async {
                                // A Mi Home appliance usually has no TCP port: its UDP hello is the one door it has.
                                val ports = scanPorts(ip) + listOfNotNull(
                                    if (ip in miio) DiscoveredPort(Miio.PORT, Miio.PORT_NAME) else null,
                                )
                                val profile = identify(ip, ports)
                                withContext(Dispatchers.Main.immediate) {
                                    checked += 1
                                    fraction = 0.6f + 0.4f * checked / alive.size
                                    publish()
                                }
                                Triple(ip, ports, profile)
                            }
                        }.awaitAll()
                        Assembled(arp, mdns.names, mdns.services, mdns.addresses, announced, profiles)
                    }
                }
                // A VPN that came up halfway leaves nothing but silence behind: keep the list as it was.
                if (!aim(route)) return@launch
                apply(info, found)
                listed = CheckupNetwork(name ?: wifiNameOf(route.network), subnet = info.networkLabel)
                askForAddresses(info)
                progress = "Asking the router"
                publish()
                refreshPortForwarding()
                progress = "${devices.size} devices"
                lastScanDate = System.currentTimeMillis()
                lastScanned = listed
            } finally {
                lock?.release()
                // A scan that was stopped winds down while the next one may be on already.
                if (scanNumber == mine) scanning = false
                publish()
            }
        }
    }

    fun stop() {
        job?.cancel()
        scanning = false
        publish()
    }

    fun clear() {
        stop()
        portJob?.cancel()
        addressJob?.cancel()
        addressHelp = null
        known.clear()
        lastVerdict = null
        devices = emptyList()
        subnet = null
        lastScanDate = null
        lastScanned = null
        listed = null
        progress = ""
        publish()
    }

    /**
     * Ports of one host: the common list, or every TCP port from 1 to 65535.
     * Banners and Windows names are read again from what turns up.
     */
    fun scanHostPorts(ip: String, all: Boolean = false) {
        if (demoHosts != null) return
        val device = known[ip] ?: return
        if (scanning || device.portScanFraction != null) return
        portJob?.cancel()
        portJob = scope.launch {
            // The VPN may have come up, or gone, since the network was swept.
            if (lanRoute()?.let { !aim(it) } == true) {
                publish()
                return@launch
            }
            device.portScanFraction = 0f
            publish()
            try {
                val candidates = if (all) (1..65535).map { it to DiscoveredPort.serviceName(it) } else DiscoveredPort.commonPorts
                val gate = Semaphore(if (all) 384 else 24)
                val done = AtomicInteger()
                val ticker = launch {
                    while (true) {
                        delay(250)
                        device.portScanFraction = done.get().toFloat() / candidates.size
                        publish()
                    }
                }
                val found = withContext(Dispatchers.IO) {
                    coroutineScope {
                        candidates.map { (port, name) ->
                            async {
                                val open = gate.withPermit { probePort(ip, port, if (all) 350 else 400) }
                                done.incrementAndGet()
                                if (open) DiscoveredPort(port, name) else null
                            }
                        }.awaitAll().filterNotNull()
                    }
                }
                ticker.cancel()
                val miio = withContext(Dispatchers.IO) { miioHello(listOf(ip), null) }
                val withUdp = if (ip in miio) found + DiscoveredPort(Miio.PORT, Miio.PORT_NAME) else found
                val profile = withContext(Dispatchers.IO) { identify(ip, withUdp) }
                device.openPorts = withUdp
                device.portsScanned = true
                device.allPortsScannedAt = if (all) System.currentTimeMillis() else null
                if (ip in miio && device.services.none { it.type.contains("miio") }) {
                    device.services = device.services + ServiceAdvertisement(Miio.SERVICE_TYPE, "Mi Home")
                }
                // Names are kept when a probe misses them. What a closed port had behind it is gone.
                device.profile = profile.filled(device.profile.kept(withUdp.ports()))
                profile.windows?.hardwareAddress?.let { device.macAddress = it }
            } finally {
                device.portScanFraction = null
                publish()
            }
        }
    }

    private fun List<DiscoveredPort>.ports(): Set<Int> = map { it.number }.toSet()

    // Looking at a few hosts

    /** Whether probes reach the local network: a VPN may hold it. */
    suspend fun reachesLan(): Boolean = lanRoute()?.let { aim(it) } != false

    /**
     * Looks at these hosts alone and gives those that answered. When the list is of the network the phone is on
     * ([isListed]), what is found goes into it too; a host that is not there is not added.
     */
    suspend fun look(ips: Set<String>, isListed: Boolean): Map<String, LanDevice> {
        if (demoHosts != null) return emptyMap()
        val info = lanRoute()?.subnet ?: return emptyMap()
        val listed = if (isListed) known.filterKeys { it in ips } else emptyMap()

        /** What is asked of a host: the usual ports, and those that were open. */
        val names = ips.associateWith { ip ->
            listed[ip]?.openPorts.orEmpty().filter { it.number != Miio.PORT }.associate { it.number to it.service } + DiscoveredPort.commonPorts
        }
        val found = withContext(Dispatchers.IO) {
            primeArp(ips.toList())
            // The ports of a scan's first pass tell more often that a host is there at all.
            val targets = ips.flatMap { ip -> (names.getValue(ip).keys + discoveryPorts.toList()).sorted().map { ip to it } }
            fun probe(targets: List<Pair<String, Int>>) = targets.chunked(probeBatch).flatMap { probeTcp(it, LOOK_TIMEOUT_MS) }
            val outcomes = probe(targets).toMutableList()
            // A packet may have been lost, and a host asleep takes a moment: silence is asked once more.
            val silent = outcomes.indices.filter { outcomes[it] == HostProbe.SILENT }
            probe(silent.map(targets::get)).forEachIndexed { index, outcome -> outcomes[silent[index]] = outcome }
            val miio = miioHello(ips.toList(), null)
            coroutineScope {
                ips.map { ip ->
                    async {
                        val answers = targets.indices.filter { targets[it].first == ip && outcomes[it] != HostProbe.SILENT }
                        if (answers.isEmpty() && ip !in miio) return@async null
                        val open = answers.filter { outcomes[it] == HostProbe.OPEN }.mapNotNull { index ->
                            names.getValue(ip)[targets[index].second]?.let { DiscoveredPort(targets[index].second, it) }
                        } + listOfNotNull(if (ip in miio) DiscoveredPort(Miio.PORT, Miio.PORT_NAME) else null)
                        val profile = identify(ip, open)
                        Looked(ip, open.sortedBy { it.number }, profile, hardwareAddress(ip) ?: profile.windows?.hardwareAddress)
                    }
                }.awaitAll().filterNotNull()
            }
        }
        val result = found.associate { (ip, ports, profile, mac) ->
            // One that is not listed is told by its hardware address from another that has its address now.
            val device = listed[ip] ?: LanDevice(ip, mac, isGateway = ip == info.gateway, isLocalDevice = ip == info.localIp)
            device.openPorts = ports
            device.portsScanned = true
            device.lastSeen = System.currentTimeMillis()
            device.profile = profile.filled(device.profile.kept(ports.ports()))
            ip to device
        }
        publish()
        return result
    }

    /** What a look has found of one host. */
    private data class Looked(val ip: String, val ports: List<DiscoveredPort>, val profile: LanProfile, val mac: MacAddress?)

    /** The router's forwardings as they are now. Null when it does not tell them, twice in a row. */
    suspend fun forwardingsNow(isListed: Boolean): List<cattivole.spectra.core.PortMapping>? {
        val router = if (isListed) devices.firstOrNull { it.isGateway } else null
        val ip = router?.ipAddress ?: lanRoute()?.subnet?.gateway ?: return null
        repeat(2) {
            val table = withContext(Dispatchers.IO) { portForwarding(ip, System.currentTimeMillis()) }?.takeIf { it.supported } ?: return@repeat
            if (router != null && known[ip] === router) {
                keep(table, router)
                publish()
            }
            return table.mappings.filter { it.enabled }
        }
        return null
    }

    /**
     * Has the sensor fill in the hardware addresses the scan could not see. The scan does not wait: the sensor may
     * have a sweep to finish and the network to join first.
     */
    private fun askForAddresses(subnet: SubnetInfo) {
        addressJob?.cancel()
        addressHelp = null
        val helper = helper ?: return
        val asked = known.values.filter { it.macAddress == null && !it.isLocalDevice && !it.isGateway }.map { it.ipAddress }
        if (asked.isEmpty()) return
        addressHelp = LanHelp.Progress.Asking
        publish()
        addressJob = scope.launch {
            // The router is asked about only to notice it answering for others.
            val found = helper.hardwareAddresses(listOfNotNull(subnet.gateway) + asked, subnet, wifiName())
            val seen = known.values.mapNotNull { device -> device.macAddress?.let { device.ipAddress to it } }.toMap()
            addressHelp = when (val trouble = found.trouble) {
                null -> LanHelp.Progress.Answered
                LanHelp.Trouble.NoSensor -> null
                else -> LanHelp.Progress.Failed(trouble)
            }
            val own = LanHelp.own(found.addresses, seen, subnet.gateway)
            for ((ip, address) in own) {
                val device = known[ip]?.takeIf { !it.isGateway } ?: continue
                device.macAddress = address
            }
            // A name the user gave may have been kept under one of these addresses.
            labels.apply(known.values)
            publish()
        }
    }

    /** Asks the sensor again without another scan: it has the password now, or was busy. */
    fun askSensorAgain() {
        if (scanning || addressHelp == LanHelp.Progress.Asking) return
        // The list may be of a network the phone has left.
        val subnet = lanRoute()?.subnet?.takeIf { known[it.localIp]?.isLocalDevice == true } ?: return
        askForAddresses(subnet)
    }

    /**
     * Sends the Wake-on-LAN packet for [address] to the whole subnet, and to [ip], where the computer was last
     * seen: some routers keep broadcasts from Wi-Fi off the wire. What Android or a VPN refuses, a sensor on this
     * network can still do. Says only what was sent. A Samsung TV on standby is turned on by its power key instead,
     * which needs no address.
     */
    suspend fun wake(device: LanDevice, address: MacAddress?): WakeResult {
        val ip = device.ipAddress
        // Nothing leaves the phone in the screenshot demo.
        if (demoHosts != null) return WakeResult.SENT
        val route = lanRoute() ?: return WakeResult.AWAY
        if (!route.subnet.contains(ip)) return WakeResult.AWAY
        if (device.mayBeSamsungTv && aim(route)) {
            try {
                tvWaker.wake(ip) {
                    tvIsAsking = true
                    publish()
                }?.let { return it }
            } finally {
                tvIsAsking = false
                publish()
            }
        }
        if (address == null) return WakeResult.NEEDS_ADDRESS
        val own = wakeFromPhone(route, ip, address)
        val helper = helper
        if (own == WakeResult.SENT || helper == null) return own
        return own.with(helper.wake(address, ip, route.subnet, wifiName()))
    }

    private val tvWaker by lazy {
        SamsungTvWaker(
            tvTokensOf(app),
            object : SamsungTvWaker.Line {
                override suspend fun ask(ip: String): SamsungTv.Info? = withContext(Dispatchers.IO) {
                    exchangeTcp(ip, SamsungTv.INFO_PORT, SamsungTv.INFO_REQUEST.toByteArray(), 2000, limit = 64 * 1024, isWhole = ::endsHttp)
                        ?.let { SamsungTv.info(String(it, Charsets.UTF_8)) }
                }

                override suspend fun connect(ip: String, token: String?, pressingPower: Boolean, waitMs: Long): SamsungTv.Reply? =
                    withContext(Dispatchers.IO) { SamsungTvSocket.connect(routeNetwork, ip, token, pressingPower, waitMs) }

                override suspend fun pause(ms: Long) = delay(ms)
            },
        )
    }

    private suspend fun wakeFromPhone(route: LanRoute, ip: String, address: MacAddress): WakeResult {
        if (!aim(route)) {
            publish()
            return WakeResult.HELD_BY_VPN
        }
        return withContext(Dispatchers.IO) {
            val everyone = route.subnet.broadcastAddress?.let(::inet4)
            val alone = inet4(ip)
            val packet = WakeOnLan.packet(address)
            var toEveryone = false
            var toOne = false
            try {
                DatagramSocket().use { socket ->
                    if (!bindToRoute(socket)) return@use
                    socket.broadcast = true
                    fun send(target: InetAddress?): Boolean = target != null && runCatching {
                        socket.send(DatagramPacket(packet, packet.size, target, WakeOnLan.PORT))
                    }.isSuccess
                    repeat(WakeOnLan.REPEATS) { round ->
                        if (round > 0) delay(WakeOnLan.REPEAT_AFTER_MS)
                        if (send(everyone)) toEveryone = true
                        if (send(alone)) toOne = true
                    }
                }
            } catch (_: java.io.IOException) {
                // Said below: nothing was sent.
            }
            when {
                toEveryone -> WakeResult.SENT
                toOne -> WakeResult.DIRECT
                else -> WakeResult.FAILED
            }
        }
    }

    /** Keeps the address the user gave to wake [device] by, and redraws. */
    fun setWakeAddress(device: LanDevice, address: MacAddress) {
        labels.setWakeAddress(address, device)
        publish()
    }

    /**
     * The scan of a hotel check: see [StayScan] for all it does. It shares nothing with [scan] but the sockets: the list
     * of devices, its date, the known hosts and the History stay as they are. [isSame] says whether the phone is still on
     * the network the user has agreed about, null when the system does not say. Null when it has reached its end, otherwise why it has not.
     */
    suspend fun lookGently(isSame: suspend () -> Boolean?, found: (StaySweep) -> Unit): StayReason? {
        val route = lanRoute() ?: return if (ipv6OnlyNetwork() != null) StayReason.IPV6_ONLY else StayReason.NO_WIFI
        val lock = multicastLock()
        try {
            // Android 8 lets an app have only a thousand sockets and files open.
            val atOnce = if (android.os.Build.VERSION.SDK_INT < 28) StayScan.AT_ONCE / 2 else StayScan.AT_ONCE
            return lookGently(route.subnet, GentleLine(isSame), atOnce, found)
        } finally {
            lock?.release()
        }
    }

    /** With [line] in place of the network in a test. */
    internal suspend fun lookGently(subnet: SubnetInfo, line: StayScan.Line, atOnce: Int, found: (StaySweep) -> Unit): StayReason? =
        StayScan(line, atOnce, found).run(subnet)

    private inner class GentleLine(isSame: suspend () -> Boolean?) : StayScan.Line {
        private val began = StayLine(isSame)

        override suspend fun trouble(): StayReason? {
            val route = lanRoute()
            began.trouble(route?.network, route?.subnet?.networkLabel)?.let { return it }
            if (route == null) return StayReason.NO_ANSWER
            val path = pathTo(route)
            routeNetwork = route.network.takeUnless { path is VpnGuard.Path.Around }
            return if (path == VpnGuard.Path.Held) StayReason.VPN else null
        }

        override suspend fun connect(targets: List<Pair<String, Int>>): List<Boolean?> = withContext(Dispatchers.IO) {
            probeTcp(targets, StayScan.PATIENCE).map {
                when (it) {
                    HostProbe.OPEN -> true
                    HostProbe.REFUSED -> false
                    HostProbe.SILENT -> null
                }
            }
        }

        override suspend fun searchEverybody(): Map<String, List<LanIdentity.Ssdp>> = halting { halt ->
            // Not tied to the network because of a VPN that leaves it alone: a question to everybody could still go into the tunnel.
            if (routeNetwork == null) return@halting emptyMap()
            val found = linkedMapOf<String, MutableList<LanIdentity.Ssdp>>()
            runCatching {
                DatagramSocket().use { socket ->
                    if (!halt.watch(socket) || !bindToRoute(socket)) return@use
                    val everybody = "239.255.255.250"
                    val question = LanIdentity.ssdpSearch(everybody)
                    socket.send(DatagramPacket(question, question.size, InetAddress.getByName(everybody), 1900))
                    val buffer = ByteArray(2048)
                    val end = System.nanoTime() + StayScan.PATIENCE * 1_000_000L
                    while (true) {
                        val left = (end - System.nanoTime()) / 1_000_000
                        if (left <= 0) break
                        socket.soTimeout = left.toInt()
                        val packet = DatagramPacket(buffer, buffer.size)
                        socket.receive(packet)
                        val ip = packet.address?.hostAddress ?: continue
                        val reply = LanIdentity.parseSsdp(packet.data.copyOf(packet.length)) ?: continue
                        found.getOrPut(ip) { mutableListOf() }.add(reply)
                    }
                }
            }
            found
        }

        override suspend fun search(ip: String): List<LanIdentity.Ssdp> = halting { halt ->
            exchangeUdp(ip, 1900, LanIdentity.ssdpSearch(ip), 800, halt).mapNotNull(LanIdentity::parseSsdp)
        }

        override suspend fun description(location: String): String? = halting { fetchUrl(location, it) }

        override suspend fun announced(): Announced = discoverMdns()

        override suspend fun rtsp(ip: String, port: Int): RtspService? =
            halting { rtsp(ip, setOf(port), it, StayScan.RTSP_PATIENCE).firstOrNull() }

        override suspend fun page(ip: String, port: Int): HttpBanner? =
            halting { httpBanners(ip, setOf(port), it).firstOrNull() }

        override suspend fun hardwareAddresses(): Map<String, MacAddress> = withContext(Dispatchers.IO) {
            runCatching { readArp() }.getOrDefault(emptyMap()).mapNotNull { (ip, mac) -> MacAddress.parse(mac)?.let { ip to it } }.toMap()
        }
    }

    private suspend fun publishOnMain() {
        withContext(Dispatchers.Main.immediate) { publish() }
    }

    private fun apply(info: SubnetInfo, found: Assembled) {
        val next = linkedMapOf<String, LanDevice>()
        for ((ip, ports, profile) in found.profiles) {
            val previous = known[ip]
            val mac = found.arp[ip]?.let { MacAddress.parse(it) } ?: profile.windows?.hardwareAddress ?: found.addresses[ip]
            val names = found.mdns[ip].orEmpty()
            val announcedServices = found.services[ip].orEmpty().ifEmpty { previous?.services.orEmpty() }
            val services = if (ports.any { it.number == Miio.PORT } && announcedServices.none { it.type.contains("miio") }) {
                announcedServices + ServiceAdvertisement(Miio.SERVICE_TYPE, "Mi Home")
            } else {
                announcedServices
            }
            val described = describedHosts[ip]
            val withUpnp = if (described == null) {
                profile
            } else {
                profile.copy(upnp = described.copy(server = found.ssdp[ip]?.server ?: described.server).filled(profile.upnp))
            }
            val mergedProfile = withUpnp
            val device = LanDevice(
                ipAddress = ip,
                macAddress = mac ?: previous?.macAddress,
                hostnames = names.ifEmpty { previous?.hostnames.orEmpty() },
                openPorts = ports,
                services = services,
                portsScanned = true,
                isGateway = ip == info.gateway,
                isLocalDevice = ip == info.localIp,
                profile = if (previous != null) mergedProfile.filled(previous.profile.kept(ports.ports())) else mergedProfile,
                firstSeen = previous?.firstSeen ?: System.currentTimeMillis(),
                lastSeen = System.currentTimeMillis(),
            )
            device.preservePinnedName(previous)
            // A rescan of the network only tries the common ports: a recent full scan still stands, with what it found.
            val full = previous?.allPortsScannedAt?.takeIf { System.currentTimeMillis() - it < FULL_SCAN_KEEP_MS }
            if (full != null) {
                device.allPortsScannedAt = full
                device.openPorts = (ports + previous.openPorts).distinctBy { it.number }.sortedBy { it.number }
            }
            device.isNew = previous?.isNew == true
            next[ip] = device
        }
        labels.apply(next.values)
        known.clear()
        known.putAll(next)
        devices = next.values.toList()
        // The gateway's address keys the network, so the list is in place first.
        lastVerdict = networkKey?.let { knownHosts.classify(next.values, it) }
        datesChanged()
        labels.apply(next.values)
        // This phone, the gateway, then newcomers, then everything else by address.
        devices = next.values.sortedWith(
            compareBy<LanDevice> { !it.isLocalDevice }.thenBy { !it.isGateway }.thenBy { !it.isNew }.thenBy { ipv4(it.ipAddress) ?: 0L },
        )
    }

    private data class SubnetCandidate(
        val wifi: Boolean,
        val hasGateway: Boolean,
        val info: SubnetInfo,
        val network: Network,
        val validated: Boolean,
        val captive: Boolean,
    )

    /** A Wi-Fi or Ethernet link with a global IPv6 address and no IPv4 one. */
    @Suppress("DEPRECATION")
    fun ipv6OnlyNetwork(): Network? {
        val manager = app.getSystemService(ConnectivityManager::class.java) ?: return null
        return manager.allNetworks.firstOrNull { network ->
            val caps = manager.getNetworkCapabilities(network) ?: return@firstOrNull false
            if (caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) return@firstOrNull false
            if (!caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) && !caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)) return@firstOrNull false
            val addresses = manager.getLinkProperties(network)?.linkAddresses?.map { it.address } ?: return@firstOrNull false
            addresses.none { it is Inet4Address } &&
                addresses.any { it is java.net.Inet6Address && !it.isLinkLocalAddress && !it.isLoopbackAddress }
        }
    }

    /**
     * The Wi-Fi or Ethernet network the phone is on, for probes that should not escape through a VPN.
     *
     * The phone often carries extra virtual interfaces: a VPN, or a local
     * tunnel app (ad blocker, private DNS, proxy) that assigns a tiny
     * `/30` such as `26.26.26.0/30` with a `0.0.0.0` gateway. `activeNetwork`
     * can point at one of those, so the real network is never walked. Every
     * network is considered instead: VPN transports are dropped, and the one
     * with a real default gateway and the widest subnet wins.
     */
    @Suppress("DEPRECATION")
    fun lanRoute(): LanRoute? {
        val manager = app.getSystemService(ConnectivityManager::class.java) ?: return null
        val candidates = buildList {
            for (network in manager.allNetworks) {
                val caps = manager.getNetworkCapabilities(network) ?: continue
                if (caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) continue
                val wifi = caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)
                val ethernet = caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)
                if (!wifi && !ethernet) continue
                val properties = manager.getLinkProperties(network) ?: continue
                val gateway = properties.routes
                    .firstOrNull { it.isDefaultRoute && it.gateway is Inet4Address }
                    ?.gateway?.hostAddress
                    ?.takeIf { it != "0.0.0.0" }
                val ipv4 = properties.linkAddresses.filter {
                    val host = it.address
                    host is Inet4Address && !host.isLoopbackAddress && !host.isLinkLocalAddress
                }
                if (ipv4.isEmpty()) continue
                // With two addresses on one interface, keep the one on the gateway's subnet.
                val chosen = gateway?.let { gw -> ipv4.firstOrNull { sameSubnet(it, gw) } } ?: ipv4.first()
                val ip = chosen.address.hostAddress ?: continue
                add(
                    SubnetCandidate(
                        wifi,
                        gateway != null,
                        SubnetInfo(
                            localIp = ip,
                            prefixLength = chosen.prefixLength,
                            gateway = gateway,
                            interfaceName = properties.interfaceName,
                        ),
                        network,
                        caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED),
                        caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_CAPTIVE_PORTAL),
                    ),
                )
            }
        }
        // A real default gateway first, then Wi-Fi, then the widest subnet —
        // a tunnel's /30 with no gateway sinks to the bottom.
        val chosen = candidates
            .sortedWith(
                compareByDescending<SubnetCandidate> { it.hasGateway }
                    .thenByDescending { it.wifi }
                    .thenBy { it.info.prefixLength },
            )
            .firstOrNull() ?: return null
        return LanRoute(chosen.network, chosen.info, chosen.validated, chosen.captive)
    }

    private fun sameSubnet(address: android.net.LinkAddress, gateway: String): Boolean {
        val ip = ipv4(address.address.hostAddress ?: return false) ?: return false
        val gw = ipv4(gateway) ?: return false
        val prefix = address.prefixLength
        if (prefix <= 0 || prefix > 32) return false
        val mask = (-1L shl (32 - prefix)) and 0xFFFF_FFFFL
        return (ip and mask) == (gw and mask)
    }

    private fun hostAddresses(info: SubnetInfo): List<String> {
        val local = ipv4(info.localIp) ?: return emptyList()
        var prefix = info.prefixLength
        // iOS walks any subnet up to /20 (4094 addresses). Wider than that is
        // almost never the LAN — a tunnel or a carrier net — so stay on the
        // phone's own /24 instead of pretending the whole range is local.
        if (prefix < 20) {
            prefix = 24
            widePrefix = true
        }
        if (prefix > 30) return emptyList()
        val mask = (-1L shl (32 - prefix)) and 0xFFFF_FFFFL
        val network = local and mask
        val broadcast = network or mask.inv() and 0xFFFF_FFFFL
        val hosts = mutableListOf<String>()
        var cursor = network + 1
        while (cursor < broadcast && hosts.size < 4094) {
            hosts.add(formatIp(cursor))
            cursor += 1
        }
        return hosts
    }

    /**
     * Same discovery ports as iOS. A reset counts: the host is there, the port
     * is closed. The old probe only kept a successful connect to 80, 443 or
     * 445, and gave up after about 120 ms, so a phone or a printer that
     * refuses those ports never appeared.
     */
    private suspend fun poke(hosts: List<String>): Set<String> = withContext(Dispatchers.IO) {
        primeArp(hosts)
        delay(300)
        val targets = hosts.flatMap { ip -> discoveryPorts.map { port -> ip to port } }
        val alive = linkedSetOf<String>()
        var done = 0
        for (start in targets.indices step probeBatch) {
            if (!isActive) break
            val slice = targets.subList(start, minOf(start + probeBatch, targets.size))
            val outcomes = probeTcp(slice, discoveryTimeoutMs)
            for (index in slice.indices) {
                if (outcomes[index] != HostProbe.SILENT) alive.add(slice[index].first)
            }
            done += slice.size
            withContext(Dispatchers.Main.immediate) {
                fraction = 0.05f + 0.5f * done / targets.size.coerceAtLeast(1)
                publish()
            }
        }
        alive
    }

    /** One UDP datagram per address, so the kernel ARPs hosts that drop TCP. */
    private fun primeArp(hosts: List<String>) {
        val socket = try {
            DatagramSocket()
        } catch (_: Exception) {
            return
        }
        socket.use {
            if (!bindToRoute(it)) return
            val payload = byteArrayOf(0)
            for (ip in hosts) {
                val address = inet4(ip) ?: continue
                try {
                    it.send(DatagramPacket(payload, payload.size, address, 7))
                } catch (_: Exception) {
                }
            }
        }
    }

    private enum class HostProbe { OPEN, REFUSED, SILENT }

    /**
     * Non-blocking connects, one timeout for the whole batch, matching the
     * iOS `poll`. A refused connection is [HostProbe.REFUSED]: the host answered.
     */
    private fun probeTcp(targets: List<Pair<String, Int>>, timeoutMs: Int): List<HostProbe> {
        val results = MutableList(targets.size) { HostProbe.SILENT }
        val selector = try {
            Selector.open()
        } catch (_: Exception) {
            return results
        }
        selector.use { sel ->
            var pending = 0
            for ((index, target) in targets.withIndex()) {
                val address = inet4(target.first) ?: continue
                val channel = try {
                    SocketChannel.open()
                } catch (_: Exception) {
                    continue
                }
                try {
                    channel.configureBlocking(false)
                    try {
                        channel.socket().setSoLinger(true, 0)
                    } catch (_: Exception) {
                    }
                    bindToRoute(channel.socket())
                    val connected = channel.connect(InetSocketAddress(address, target.second))
                    if (connected) {
                        results[index] = HostProbe.OPEN
                        channel.close()
                    } else {
                        channel.register(sel, SelectionKey.OP_CONNECT, index)
                        pending += 1
                    }
                } catch (error: Exception) {
                    if (hostAnswered(error)) results[index] = HostProbe.REFUSED
                    try {
                        channel.close()
                    } catch (_: Exception) {
                    }
                }
            }
            val deadline = System.nanoTime() + timeoutMs * 1_000_000L
            while (pending > 0 && System.nanoTime() < deadline) {
                val leftMs = ((deadline - System.nanoTime()) / 1_000_000L).coerceAtLeast(1)
                val ready = try {
                    sel.select(leftMs)
                } catch (_: Exception) {
                    break
                }
                if (ready == 0) continue
                val keys = sel.selectedKeys().iterator()
                while (keys.hasNext()) {
                    val key = keys.next()
                    keys.remove()
                    if (!key.isValid || !key.isConnectable) continue
                    val index = key.attachment() as Int
                    val channel = key.channel() as SocketChannel
                    var finished = true
                    try {
                        if (channel.finishConnect()) results[index] = HostProbe.OPEN else finished = false
                    } catch (error: Exception) {
                        if (hostAnswered(error)) results[index] = HostProbe.REFUSED
                    }
                    if (!finished) continue
                    pending -= 1
                    key.cancel()
                    try {
                        channel.close()
                    } catch (_: Exception) {
                    }
                }
            }
            sel.keys().toList().forEach { key ->
                try {
                    key.channel().close()
                } catch (_: Exception) {
                }
            }
        }
        return results
    }

    /** The host sent a reset or closed the socket. Timeouts and "no route" do not count. */
    private fun hostAnswered(error: Throwable): Boolean {
        var current: Throwable? = error
        while (current != null) {
            val message = current.message.orEmpty()
            if (message.contains("ECONNREFUSED", ignoreCase = true) ||
                message.contains("Connection refused", ignoreCase = true) ||
                message.contains("ECONNRESET", ignoreCase = true)
            ) {
                return true
            }
            current = current.cause
        }
        return false
    }

    private fun inet4(ip: String): InetAddress? {
        val value = ipv4(ip) ?: return null
        val bytes = ByteArray(4) { shift -> ((value shr (24 - shift * 8)) and 0xFF).toByte() }
        return InetAddress.getByAddress(bytes)
    }

    /**
     * Throws when the network refuses the socket: an unbound one would go into a VPN's tunnel, and what answers there
     * is not the local network.
     */
    private fun bindToRoute(socket: Socket) {
        routeNetwork?.bindSocket(socket)
    }

    /** False when the network refuses the socket; see the TCP one. */
    private fun bindToRoute(socket: DatagramSocket): Boolean = try {
        routeNetwork?.bindSocket(socket)
        true
    } catch (_: Exception) {
        false
    }

    private suspend fun scanPorts(ip: String): List<DiscoveredPort> = coroutineScope {
        val gate = Semaphore(24)
        DiscoveredPort.commonPorts.map { (port, name) ->
            async(Dispatchers.IO) {
                gate.withPermit {
                    if (probePort(ip, port, 200)) DiscoveredPort(port, name) else null
                }
            }
        }.awaitAll().filterNotNull()
    }

    private fun identify(ip: String, ports: List<DiscoveredPort>): LanProfile {
        val numbers = ports.map { it.number }.toSet()
        val banners = httpBanners(ip, numbers)
        val rtsp = rtsp(ip, numbers)
        var upnp: UPnPIdentity? = null
        val windows = if (139 in numbers || 445 in numbers || 137 in numbers) windows(ip, 445 in numbers) else null
        return LanProfile(upnp = upnp, banners = banners, rtsp = rtsp, windows = windows)
    }

    private fun httpBanners(ip: String, ports: Set<Int>, halt: Halt? = null): List<HttpBanner> {
        val plain = setOf(80, 81, 8000, 8001, 8080, 8081, 8888, 5000)
        val secure = setOf(443, 8443, 5001)
        return ports.sorted().mapNotNull { port ->
            val https = port in secure
            if (!https && port !in plain) return@mapNotNull null
            val head = if (https) exchangeTls(ip, port, LanIdentity.httpRequest(ip, "HEAD"), halt, ::endsHeaders)
            else exchangeTcp(ip, port, LanIdentity.httpRequest(ip, "HEAD"), 2000, halt = halt, isWhole = ::endsHeaders)
            val body = head ?: return@mapNotNull null
            var parsed = LanIdentity.parseHttp(body) ?: return@mapNotNull null
            for (version in listOf("1.0", "1.1")) {
                val rejected = LanIdentity.httpMethodRejected(parsed.status)
                val empty = parsed.server == null && parsed.title == null
                if (if (version == "1.1") !rejected else !(rejected || empty)) continue
                val get = if (https) exchangeTls(ip, port, LanIdentity.httpRequest(ip, "GET", version), halt, ::endsHttp)
                else exchangeTcp(ip, port, LanIdentity.httpRequest(ip, "GET", version), 2000, 65_536, halt, ::endsHttp)
                val richer = get?.let { LanIdentity.parseHttp(it) } ?: continue
                if (LanIdentity.httpPrefers(richer.status, richer.title, parsed.status, parsed.title)) parsed = richer
                if (!LanIdentity.httpMethodRejected(parsed.status)) break
            }
            val full = parsed
            HttpBanner(port, https, full.status, full.server, full.poweredBy, full.title, full.realm)
        }
    }

    /** Waits for an answer up to [most] ms, or as long as any other exchange does. */
    private fun rtsp(ip: String, ports: Set<Int>, halt: Halt? = null, most: Int? = null): List<RtspService> =
        listOf(554, 8554).filter { it in ports }.mapNotNull { port ->
            val data = connect(ip, port, 2000, halt)?.use {
                exchange(it, LanIdentity.rtspOptions(), most ?: 2000, 4096, ::endsHeaders, most ?: 6000)
            } ?: return@mapNotNull null
            val parsed = LanIdentity.parseRtsp(data) ?: return@mapNotNull null
            RtspService(port, parsed.server, parsed.methods)
        }

    private fun windows(ip: String, smb: Boolean): WindowsHost? {
        var computer: String? = null
        var domain: String? = null
        val replies = exchangeUdp(ip, 137, LanIdentity.netbiosNodeStatusRequest(), 800)
        var address: MacAddress? = null
        for (reply in replies) {
            address = address ?: LanIdentity.netbiosAddress(reply)
            for (entry in LanIdentity.parseNetBios(reply)) {
                if (entry.suffix == 0x00 && !entry.group && computer == null) computer = entry.name
                else if (entry.group && (entry.suffix == 0x00 || entry.suffix == 0x1E) && domain == null) domain = entry.name
            }
        }
        var shares = emptyList<String>()
        var guest = false
        var certain = false
        if (smb) {
            val session = readSmb(ip)
            if (session != null) {
                computer = session.computer ?: computer
                domain = session.domain ?: domain
                shares = session.shares
                guest = session.guest
                certain = session.certain
            }
        }
        if (computer == null && domain == null && shares.isEmpty() && !guest && address == null && !certain) return null
        return WindowsHost(computer, domain, shares, guest, address, certain)
    }

    /** [certain]: the talk went to its end, so that guests or shares it does not name are not there. */
    private data class SmbResult(
        val computer: String?,
        val domain: String?,
        val shares: List<String>,
        val guest: Boolean,
        val certain: Boolean = true,
    )

    private fun readSmb(ip: String): SmbResult? {
        val socket = connect(ip, 445, 2000) ?: return null
        socket.use { raw ->
            if (!writeAll(raw, LanIdentity.smbNegotiate())) return null
            val negotiate = readFrame(raw, 2000) ?: return null
            if (LanIdentity.smbStatus(LanIdentity.smbPayload(negotiate)) != LanIdentity.SMB_SUCCESS) return null
            if (!writeAll(raw, LanIdentity.smbSessionSetup(LanIdentity.ntlmType1(), 1))) return null
            val setup = readFrame(raw, 2000) ?: return null
            val payload = LanIdentity.smbPayload(setup)
            val names = LanIdentity.parseNtlmChallenge(payload)
            val session = LanIdentity.smbSessionId(payload) ?: 0L
            val status = LanIdentity.smbStatus(payload)
            var established = status == LanIdentity.SMB_SUCCESS && session != 0L
            if (status == LanIdentity.SMB_MORE_PROCESSING && session != 0L) {
                if (!writeAll(raw, LanIdentity.smbSessionSetup(LanIdentity.ntlmType3(), 2, session))) return null
                val second = readFrame(raw, 2000) ?: return null
                established = LanIdentity.smbStatus(LanIdentity.smbPayload(second)) == LanIdentity.SMB_SUCCESS
            }
            if (!established) return SmbResult(names?.computer, names?.domain, emptyList(), false)
            val shares = mutableListOf<String>()
            var message = 3L
            var whole = true
            for (share in listOf("Users", "Public", "share", "Shared", "media", "video", "photos", "backup", "homes")) {
                val request = LanIdentity.smbTreeConnect(share, ip, message, session)
                message += 1
                val response = if (writeAll(raw, request)) readFrame(raw, 2000) else null
                if (response == null) {
                    whole = false
                    break
                }
                if (LanIdentity.smbStatus(LanIdentity.smbPayload(response)) == LanIdentity.SMB_SUCCESS) shares.add(share)
            }
            return SmbResult(names?.computer, names?.domain, shares, true, whole)
        }
    }

    private fun ssdpSearch(): Map<String, LanIdentity.Ssdp> {
        val found = linkedMapOf<String, LanIdentity.Ssdp>()
        val socket = DatagramSocket()
        socket.soTimeout = 1200
        try {
            if (!bindToRoute(socket)) return found
            val payload = LanIdentity.ssdpSearch("239.255.255.250")
            val packet = DatagramPacket(payload, payload.size, InetAddress.getByName("239.255.255.250"), 1900)
            socket.send(packet)
            val buffer = ByteArray(2048)
            val end = System.currentTimeMillis() + 1200
            while (System.currentTimeMillis() < end) {
                try {
                    val incoming = DatagramPacket(buffer, buffer.size)
                    socket.receive(incoming)
                    val bytes = incoming.data.copyOf(incoming.length)
                    val parsed = LanIdentity.parseSsdp(bytes) ?: continue
                    val ip = incoming.address?.hostAddress ?: continue
                    found[ip] = parsed
                    val location = parsed.location
                    if (location != null && LanIdentity.locationIsOnHost(location, ip)) {
                        val xml = fetchUrl(location)
                        if (xml != null) {
                            val described = LanIdentity.parseUpnpDescription(xml)
                            found[ip] = parsed.copy(server = parsed.server)
                            describedHosts[ip] = described
                        }
                    }
                } catch (_: Exception) {
                    break
                }
            }
        } catch (_: Exception) {
        } finally {
            socket.close()
        }
        return found
    }

    private val describedHosts = linkedMapOf<String, UPnPIdentity>()

    /**
     * One type at a time, then one resolve at a time. Samsung's NsdManager
     * drops every discovery when several run together, so a phone that only
     * answers mDNS never appeared.
     */
    private suspend fun discoverMdns(): Announced = withContext(Dispatchers.Main.immediate) {
        val manager = app.getSystemService(NsdManager::class.java) ?: return@withContext Announced()
        val names = linkedMapOf<String, MutableList<String>>()
        val services = linkedMapOf<String, MutableList<ServiceAdvertisement>>()
        val addresses = linkedMapOf<String, MacAddress>()
        val types = listOf(
            "_googlecast._tcp", "_device-info._tcp", "_companion-link._tcp", "_apple-mobdev2._tcp",
            "_airplay._tcp", "_raop._tcp", "_hap._tcp", "_spotify-connect._tcp", "_ipp._tcp",
            "_printer._tcp", "_smb._tcp", "_ssh._tcp", "_http._tcp", Miio.SERVICE_TYPE,
            WORKSTATION_TYPE,
        )
        var resolved = 0
        for (type in types) {
            if (resolved >= 24) break
            for (info in discoverType(manager, type)) {
                if (resolved >= 24) break
                val found = resolveOne(manager, info) ?: continue
                resolved += 1
                val machine = if (type == WORKSTATION_TYPE) LanIdentity.workstation(info.serviceName) else null
                val host = found.host?.hostAddress
                when {
                    type != WORKSTATION_TYPE -> rememberResolved(found, names, services)
                    // Says nothing but the name and the hardware address, so it is no service to list.
                    machine != null && host != null -> {
                        addresses[host] = machine.second
                        val list = names.getOrPut(host) { mutableListOf() }
                        if (list.none { it.equals(machine.first, ignoreCase = true) }) list.add(machine.first)
                    }
                }
            }
        }
        Announced(names, services, addresses)
    }

    private suspend fun discoverType(manager: NsdManager, type: String): List<NsdServiceInfo> =
        suspendCancellableCoroutine { cont ->
            val found = mutableListOf<NsdServiceInfo>()
            var resumed = false
            fun finish(rows: List<NsdServiceInfo>) {
                if (resumed || !cont.isActive) return
                resumed = true
                cont.resume(rows)
            }
            val listener = object : NsdManager.DiscoveryListener {
                override fun onDiscoveryStarted(serviceType: String) = Unit
                override fun onServiceLost(serviceInfo: NsdServiceInfo) = Unit
                override fun onDiscoveryStopped(serviceType: String) = finish(found.toList())
                override fun onStartDiscoveryFailed(serviceType: String, errorCode: Int) = finish(emptyList())
                override fun onStopDiscoveryFailed(serviceType: String, errorCode: Int) = finish(found.toList())
                override fun onServiceFound(serviceInfo: NsdServiceInfo) {
                    found.add(serviceInfo)
                }
            }
            try {
                manager.discoverServices(type, NsdManager.PROTOCOL_DNS_SD, listener)
            } catch (_: Exception) {
                finish(emptyList())
                return@suspendCancellableCoroutine
            }
            val stop = Runnable {
                try {
                    manager.stopServiceDiscovery(listener)
                } catch (_: Exception) {
                    finish(found.toList())
                }
            }
            val handler = android.os.Handler(android.os.Looper.getMainLooper())
            handler.postDelayed(stop, 1000)
            handler.postDelayed({ finish(found.toList()) }, 1500)
            cont.invokeOnCancellation {
                handler.removeCallbacks(stop)
                try {
                    manager.stopServiceDiscovery(listener)
                } catch (_: Exception) {
                }
            }
        }

    private suspend fun resolveOne(manager: NsdManager, info: NsdServiceInfo): NsdServiceInfo? =
        suspendCancellableCoroutine { cont ->
            var resumed = false
            fun finish(resolved: NsdServiceInfo?) {
                if (resumed || !cont.isActive) return
                resumed = true
                cont.resume(resolved)
            }
            val listener = object : NsdManager.ResolveListener {
                override fun onResolveFailed(serviceInfo: NsdServiceInfo, errorCode: Int) = finish(null)
                override fun onServiceResolved(resolved: NsdServiceInfo) = finish(resolved)
            }
            try {
                manager.resolveService(info, listener)
            } catch (_: Exception) {
                finish(null)
                return@suspendCancellableCoroutine
            }
            val handler = android.os.Handler(android.os.Looper.getMainLooper())
            val giveUp = Runnable { finish(null) }
            handler.postDelayed(giveUp, 1000)
            cont.invokeOnCancellation { handler.removeCallbacks(giveUp) }
        }

    private fun rememberResolved(
        resolved: NsdServiceInfo,
        names: MutableMap<String, MutableList<String>>,
        services: MutableMap<String, MutableList<ServiceAdvertisement>>,
    ) {
        val host = resolved.host?.hostAddress ?: return
        Miio.modelFromInstance(resolved.serviceName)?.let { model ->
            val list = services.getOrPut(host) { mutableListOf() }
            if (list.none { it.type.contains("miio") }) list.add(ServiceAdvertisement(Miio.SERVICE_TYPE, "Mi Home", model))
            return
        }
        val tidy = LanIdentity.tidyInstanceName(resolved.serviceName).ifBlank { return }
        val name = LanDevice.usefulHostname(resolved.serviceName, host)
        fun keep(value: String?) {
            val shown = value?.let { LanDevice.usefulHostname(it, host) } ?: return
            val list = names.getOrPut(host) { mutableListOf() }
            if (list.none { it.equals(shown, ignoreCase = true) }) list.add(shown)
        }
        keep(name)
        keep(attribute(resolved, "fn"))
        // AirPlay audio keeps the model in "am"; its "md" lists metadata types ("0,1,2").
        val model = if (resolved.serviceType.contains("raop")) {
            attribute(resolved, "am")
        } else {
            attribute(resolved, "model") ?: attribute(resolved, "md")
        }
        val shown = name ?: tidy
        val list = services.getOrPut(host) { mutableListOf() }
        if (list.none { it.type == resolved.serviceType && it.name == shown }) {
            list.add(ServiceAdvertisement(resolved.serviceType, shown, model))
        }
    }

    private fun attribute(info: NsdServiceInfo, key: String): String? {
        val bytes = info.attributes[key] ?: return null
        return bytes.toString(Charsets.UTF_8).trim().ifBlank { null }
    }

    private fun readArp(): Map<String, String> {
        val file = java.io.File("/proc/net/arp")
        if (!file.canRead()) return emptyMap()
        val map = linkedMapOf<String, String>()
        file.readLines().drop(1).forEach { line ->
            val parts = line.split(Regex("\\s+"))
            if (parts.size < 4) return@forEach
            val mac = parts[3]
            if (mac == "00:00:00:00:00:00") return@forEach
            map[parts[0]] = mac
        }
        return map
    }

    private fun multicastLock(): WifiManager.MulticastLock? {
        val wifi = app.getSystemService(WifiManager::class.java) ?: return null
        return wifi.createMulticastLock("spectra").apply {
            setReferenceCounted(false)
            acquire()
        }
    }

    private fun fetchUrl(location: String, halt: Halt? = null): String? {
        val uri = try {
            java.net.URI(location)
        } catch (_: Exception) {
            return null
        }
        val host = uri.host ?: return null
        val https = uri.scheme.equals("https", true)
        val port = if (uri.port > 0) uri.port else if (https) 443 else 80
        val path = uri.rawPath?.ifEmpty { "/" } ?: "/"
        val request = "GET $path HTTP/1.0\r\nHost: $host\r\nUser-Agent: Spectra\r\nConnection: close\r\n\r\n".encodeToByteArray()
        val data = if (https) exchangeTls(host, port, request, halt, ::endsHttp)
        else exchangeTcp(host, port, request, 2000, 65_536, halt, ::endsHttp)
        val text = data?.toString(Charsets.UTF_8) ?: return null
        val split = text.indexOf("\r\n\r\n")
        return if (split >= 0) text.substring(split + 4) else text
    }

    private fun probePort(ip: String, port: Int, timeoutMs: Int): Boolean {
        return try {
            Socket().use { socket ->
                bindToRoute(socket)
                socket.connect(InetSocketAddress(ip, port), timeoutMs)
                true
            }
        } catch (_: Exception) {
            false
        }
    }

    private fun connect(ip: String, port: Int, timeoutMs: Int, halt: Halt? = null): Socket? {
        val socket = Socket()
        if (halt?.watch(socket) == false) return null
        return try {
            bindToRoute(socket)
            socket.apply { connect(InetSocketAddress(ip, port), timeoutMs) }
        } catch (_: Exception) {
            runCatching { socket.close() }
            null
        }
    }

    private fun exchangeTcp(
        ip: String, port: Int, payload: ByteArray, timeoutMs: Int, limit: Int = 4096, halt: Halt? = null, isWhole: (ByteArray) -> Boolean = { false },
    ): ByteArray? = connect(ip, port, timeoutMs, halt)?.use { exchange(it, payload, timeoutMs, limit, isWhole) }

    private fun exchangeTls(
        ip: String, port: Int, payload: ByteArray, halt: Halt? = null, isWhole: (ByteArray) -> Boolean = { false },
    ): ByteArray? = try {
        // Over a socket bound like every other one: a fresh SSL socket would go into the VPN.
        val plain = connect(ip, port, 2000, halt) ?: return null
        plain.soTimeout = 2000
        val socket = (SSLSocketFactory.getDefault() as SSLSocketFactory).createSocket(plain, ip, port, true) as SSLSocket
        socket.use {
            it.startHandshake()
            exchange(it, payload, 2000, 65_536, isWhole)
        }
    } catch (_: Exception) {
        null
    }

    private fun exchangeUdp(ip: String, port: Int, payload: ByteArray, timeoutMs: Int, halt: Halt? = null): List<ByteArray> {
        val replies = mutableListOf<ByteArray>()
        try {
            DatagramSocket().use { socket ->
                if (halt?.watch(socket) == false) return replies
                // From here on the socket may be closed at any moment, and then every call throws.
                socket.soTimeout = timeoutMs
                if (!bindToRoute(socket)) return replies
                socket.send(DatagramPacket(payload, payload.size, InetAddress.getByName(ip), port))
                val buffer = ByteArray(1024)
                val end = System.currentTimeMillis() + timeoutMs
                while (System.currentTimeMillis() < end) {
                    val packet = DatagramPacket(buffer, buffer.size)
                    socket.receive(packet)
                    replies.add(packet.data.copyOf(packet.length))
                }
            }
        } catch (_: Exception) {
        }
        return replies
    }

    private fun writeAll(socket: Socket, payload: ByteArray): Boolean = try {
        socket.getOutputStream().write(payload)
        socket.getOutputStream().flush()
        true
    } catch (_: Exception) {
        false
    }

    private fun publish() {
        listeners.toList().forEach { it() }
    }

    /** What announced itself over mDNS, by address. */
    data class Announced(
        val names: Map<String, List<String>> = emptyMap(),
        val services: Map<String, List<ServiceAdvertisement>> = emptyMap(),
        val addresses: Map<String, MacAddress> = emptyMap(),
    )

    private data class Assembled(
        val arp: Map<String, String>,
        val mdns: Map<String, List<String>>,
        val services: Map<String, List<ServiceAdvertisement>>,
        val addresses: Map<String, MacAddress>,
        val ssdp: Map<String, LanIdentity.Ssdp>,
        val profiles: List<Triple<String, List<DiscoveredPort>, LanProfile>>,
    )

    /**
     * The miIO hello to every address and to the subnet's broadcast; the addresses that answered.
     * [info] null: unicast only, for one host's port scan.
     */
    private fun miioHello(hosts: List<String>, info: SubnetInfo?): Set<String> {
        val socket = try {
            DatagramSocket()
        } catch (_: Exception) {
            return emptySet()
        }
        val found = linkedSetOf<String>()
        socket.use {
            if (!bindToRoute(it)) return found
            try {
                it.broadcast = true
            } catch (_: Exception) {
            }
            val targets = hosts.mapNotNull(::inet4).toMutableList()
            info?.broadcastAddress?.let(::inet4)?.let(targets::add)
            for (address in targets) {
                try {
                    it.send(DatagramPacket(Miio.HELLO, Miio.HELLO.size, address, Miio.PORT))
                } catch (_: Exception) {
                }
            }
            val buffer = ByteArray(256)
            val end = System.currentTimeMillis() + MIIO_WAIT_MS
            while (true) {
                val left = end - System.currentTimeMillis()
                if (left <= 0) break
                try {
                    it.soTimeout = left.toInt().coerceAtLeast(1)
                    val incoming = DatagramPacket(buffer, buffer.size)
                    it.receive(incoming)
                    if (Miio.parseHello(incoming.data.copyOf(incoming.length)) == null) continue
                    incoming.address?.hostAddress?.let(found::add)
                } catch (_: java.net.SocketTimeoutException) {
                    break
                } catch (_: Exception) {
                    break
                }
            }
        }
        return found
    }

    companion object {
        private const val MIIO_WAIT_MS = 1500L
        private const val WORKSTATION_TYPE = "_workstation._tcp"

        /** How long a full port scan of a host outlives a rescan of the network. */
        private const val FULL_SCAN_KEEP_MS = 30 * 60 * 1000L

        /** Ports tried on every address. Kept in step with iOS `discoveryPorts`. */
        private val discoveryPorts = intArrayOf(80, 443, 22, 445, 62078, 7000, 554, 8080, 9100)
        private const val discoveryTimeoutMs = 1200
        private const val probeBatch = 256

        /** For a look at a few hosts: longer than in a scan, there are few of them. */
        private const val LOOK_TIMEOUT_MS = 1500

        private fun ipv4(text: String): Long? {
            val parts = text.split(".")
            if (parts.size != 4) return null
            var value = 0L
            for (part in parts) {
                val octet = part.toIntOrNull() ?: return null
                if (octet !in 0..255) return null
                value = (value shl 8) or octet.toLong()
            }
            return value
        }

        private fun formatIp(value: Long): String =
            listOf(24, 16, 8, 0).joinToString(".") { ((value shr it) and 0xFF).toString() }
    }
}
