package cattivole.spectra.platform

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.os.Build
import cattivole.spectra.core.CheckupHost
import cattivole.spectra.core.CheckupNetwork
import cattivole.spectra.core.CheckupReason
import cattivole.spectra.core.CheckupRules
import cattivole.spectra.core.CheckupSubject
import cattivole.spectra.core.CheckupTag
import cattivole.spectra.core.DeviceTrust
import cattivole.spectra.core.DnsSubstitution
import cattivole.spectra.core.LanDevice
import cattivole.spectra.core.MacAddress
import cattivole.spectra.core.PhoneFacts
import cattivole.spectra.core.PortMapping
import cattivole.spectra.core.TlsObservation
import cattivole.spectra.core.TrackerAssessment
import cattivole.spectra.core.TrackerDetector
import cattivole.spectra.core.WifiProtection
import cattivole.spectra.core.fingerprints
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** The checks of the app's own tabs, as the checkup asks them. Main thread. */
class PhoneCheckupProbes(
    context: Context,
    private val lan: LanScanner,
    private val connection: LinkProbe,
    private val ble: DeviceBleScanner,
    private val joiner: WifiJoiner,
    private val protection: () -> WifiProtection?,
) : CheckupProbes {
    private val app = context.applicationContext

    /** The network the page answered through; the later checks go the same way. */
    private var open: Network? = null

    @Suppress("DEPRECATION")
    override suspend fun link(): CheckupLink {
        val manager = app.getSystemService(ConnectivityManager::class.java) ?: return CheckupLink(CheckupLink.Kind.NONE)
        val route = lan.lanRoute()
        val network = route?.network ?: lan.ipv6OnlyNetwork()
        if (network == null) {
            val mobile = manager.allNetworks.any {
                val caps = manager.getNetworkCapabilities(it)
                caps?.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) == true && caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            }
            return CheckupLink(if (mobile) CheckupLink.Kind.MOBILE else CheckupLink.Kind.NONE)
        }
        val wifi = manager.getNetworkCapabilities(network)?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) != false
        val gateway = route?.subnet?.gateway?.let { withContext(Dispatchers.IO) { lan.hardwareAddress(it) } }
        return CheckupLink(
            if (wifi) CheckupLink.Kind.WIFI else CheckupLink.Kind.CABLE,
            CheckupNetwork(if (wifi) joiner.ssid(network) else null, gateway?.text, route?.subnet?.networkLabel),
            network.networkHandle,
            ipv6Only = route == null,
        )
    }

    override fun phone(): PhoneFacts = PhoneSelfCheck.read(app)

    override fun wifi(): Pair<WifiProtection?, CheckupReason?> = when {
        !Permissions.canScanWifi(app) -> null to CheckupReason.NO_PERMISSION
        else -> protection().let { it to CheckupReason.NAME_HIDDEN.takeIf { _ -> it == null } }
    }

    override suspend fun page(): CheckupReason? {
        open = null
        val network = when (val answer = connection.localNetwork()) {
            is RouteAnswer.Open -> answer.network
            RouteAnswer.HeldByVpn -> return CheckupReason.VPN
            RouteAnswer.Missing -> return CheckupReason.NO_INTERNET
        }
        if (lan.lanRoute()?.captive == true) return CheckupReason.CAPTIVE_PORTAL
        if (!connection.opensTracePage(network)) {
            // Android may have found the sign-in page out meanwhile.
            return if (lan.lanRoute()?.captive == true) CheckupReason.CAPTIVE_PORTAL else CheckupReason.NO_INTERNET
        }
        open = network
        return null
    }

    override suspend fun certificates(found: (TlsObservation) -> Unit) {
        connection.inspectTls(open ?: return, found)
    }

    override suspend fun names(found: (DnsSubstitution?) -> Unit) {
        connection.compareAnswers(open ?: return, found)
    }

    override suspend fun inventsNames(): Boolean? = open?.let { connection.inventsNames(it) }

    private val scan = CheckupScan(
        object : CheckupScan.Scanner {
            override val scanning get() = lan.scanning
            override val finishedAt get() = lan.lastScanDate
            override val subnet get() = lan.subnet?.networkLabel
            override fun scan() = lan.scan()
            override fun stop() = lan.stop()
        },
        current = ::link,
    )

    override suspend fun scan(link: CheckupLink): CheckupProbes.Scan {
        val reason = scan.run(link)
        if (reason != null) {
            return CheckupProbes.Scan.Missed(
                when {
                    reason != CheckupReason.STOPPED -> reason
                    lan.heldByVpn -> CheckupReason.VPN
                    lan.ipv6Only -> CheckupReason.IPV6_ONLY
                    lan.noNetwork -> CheckupReason.NO_WIFI
                    else -> reason
                },
            )
        }
        val table = lan.devices.firstOrNull { it.isGateway }?.profile?.portForwarding
        val forwardings: List<PortMapping>? = table?.takeIf { it.supported }?.mappings?.filter { it.enabled }
        return CheckupProbes.Scan.Done(lan.devices.map(CheckupHost::of), forwardings)
    }

    override fun stopScan() = scan.stop()

    override val scanFraction: Float get() = lan.fraction
    override val askingRouter: Boolean get() = lan.scanning && lan.checkingForwarding

    override fun listen(on: Boolean) {
        ble.forCheckup = on
    }

    override fun bluetoothTrouble(): CheckupReason? =
        silence(ble.trouble, allowed = Build.VERSION.SDK_INT >= 31 || oldAndroidHears(), hears = ble.hearsForCheckup)

    /** Up to Android 11 a Bluetooth scan is silent without location, both the permission and the switch. */
    private fun oldAndroidHears(): Boolean = Permissions.canScanWifi(app) && Permissions.isLocationOn(app)

    override fun tags(): List<CheckupTag> =
        TrackerDetector.trackers(ble.heard.values, System.currentTimeMillis()).map { CheckupTag.of(it.second) }

    override suspend fun localTrouble(): CheckupReason? = if (lan.reachesLan()) null else CheckupReason.VPN

    override suspend fun look(subjects: List<CheckupSubject>, network: CheckupNetwork?): List<CheckupHost?> {
        val listed = subjects.map { lan.device(it, network) }
        val ips = subjects.zip(listed) { subject, device -> device?.ipAddress ?: subject.ip }
        val found = lan.look(ips.filterNotNull().toSet(), isListed = lan.isStillOn(network))
        return subjects.indices.map { index ->
            val device = ips[index]?.let(found::get) ?: return@map null
            // Not in the list: the address may be another device's by now.
            if (listed[index] == null && !CheckupRules.isSameDevice(subjects[index].prints, device.fingerprints)) return@map null
            CheckupHost.of(device).copy(trust = lan.trust(subjects[index], network))
        }
    }

    override suspend fun router(network: CheckupNetwork?): CheckupHost? {
        val listed = lan.gatewayOn(network)
        val ip = listed?.ipAddress ?: lan.lanRoute()?.subnet?.gateway ?: return null
        return lan.look(setOf(ip), isListed = listed != null)[ip]?.let(CheckupHost::of)
    }

    override suspend fun forwardings(network: CheckupNetwork?): CheckupProbes.Forwardings? {
        val isListed = lan.gatewayOn(network) != null
        val mappings = lan.forwardingsNow(isListed) ?: return null
        return CheckupProbes.Forwardings(mappings, if (isListed) lan.devices.map(CheckupHost::of) else null)
    }

    override fun trust(subject: CheckupSubject, network: CheckupNetwork?): DeviceTrust = lan.trust(subject, network)
}

/** The list may be of another network by now: the same address there is another device. */
internal fun LanScanner.isStillOn(network: CheckupNetwork?): Boolean {
    val router = devices.firstOrNull { it.isGateway }?.macAddress?.text
    return network != null && listed?.copy(gateway = router)?.mayBe(network) == true
}

internal fun LanScanner.device(subject: CheckupSubject, network: CheckupNetwork?): LanDevice? {
    if (!isStillOn(network)) return null
    val list = devices
    return CheckupRules.indexOf(subject.prints, list.map { it.fingerprints })?.let(list::get)
}

private fun LanScanner.gatewayOn(network: CheckupNetwork?): LanDevice? =
    if (isStillOn(network)) devices.firstOrNull { it.isGateway } else null

private fun LanScanner.trust(subject: CheckupSubject, network: CheckupNetwork?): DeviceTrust {
    device(subject, network)?.let { return it.trust }
    // Not in the list: the mark is kept by what the device was recognised by.
    fun prints(kind: String) = subject.prints.filter { it.startsWith(kind) }.map { it.removePrefix(kind) }
    val device = LanDevice(subject.ip.orEmpty(), prints("mac:").firstNotNullOfOrNull(MacAddress::parse), prints("name:"))
    return labels.label(device)?.trust ?: DeviceTrust.UNKNOWN
}

/** Why tags are not heard; null when they are. [hears] is whether the radio's scan really runs. */
internal fun silence(trouble: DeviceBleScanner.Availability?, allowed: Boolean, hears: Boolean): CheckupReason? = when (trouble) {
    DeviceBleScanner.Availability.UNSUPPORTED -> CheckupReason.UNSUPPORTED
    DeviceBleScanner.Availability.UNAUTHORIZED -> CheckupReason.NO_PERMISSION
    DeviceBleScanner.Availability.POWERED_OFF -> CheckupReason.BLUETOOTH_OFF
    DeviceBleScanner.Availability.STARTING, null -> when {
        !allowed -> CheckupReason.NO_PERMISSION
        !hears -> CheckupReason.NO_ANSWER
        else -> null
    }
}

/** Made-up answers for the screenshot demo ([cattivole.spectra.DemoMode]): nothing is sent, the devices are the demo's own. */
class DemoCheckupProbes(private val lan: LanScanner, private val scope: CoroutineScope) : CheckupProbes {
    override var scanFraction = 0f
        private set
    override var askingRouter = false
        private set

    override suspend fun link() = CheckupLink(
        CheckupLink.Kind.WIFI,
        CheckupNetwork("Home", lan.devices.firstOrNull { it.isGateway }?.macAddress?.text, lan.networkLabel),
        1,
    )

    override fun phone() = PhoneFacts(patch = "2026-11-05")
    override fun wifi() = WifiProtection.GOOD to null

    override suspend fun page(): CheckupReason? {
        delay(900)
        return null
    }

    override suspend fun certificates(found: (TlsObservation) -> Unit) {
        for (issuer in listOf("Apple", "Google Trust Services", "DigiCert")) {
            delay(300)
            found(TlsObservation(issuer, issuer, trusted = true, expected = true, error = null))
        }
    }

    override suspend fun names(found: (DnsSubstitution?) -> Unit) {
        delay(1500)
        repeat(4) { found(null) }
    }

    override suspend fun inventsNames() = false

    override suspend fun scan(link: CheckupLink): CheckupProbes.Scan {
        val drawing = scope.launch {
            while (isActive && scanFraction < 1) {
                delay(100)
                scanFraction += 0.02f
                askingRouter = scanFraction > 0.85f
            }
        }
        try {
            scanFraction = 0f
            drawing.join()
        } finally {
            drawing.cancel()
            askingRouter = false
        }
        return CheckupProbes.Scan.Done(lan.devices.map(CheckupHost::of), emptyList())
    }

    override fun stopScan() = Unit
    override fun listen(on: Boolean) = Unit
    override fun bluetoothTrouble(): CheckupReason? = null
    override fun tags(): List<CheckupTag> = listOf(CheckupTag(TrackerAssessment.Kind.TILE, TrackerAssessment.Level.INFO, false, 1))

    /** The camera has stopped taking Telnet commands; the rest is as it was. */
    override suspend fun look(subjects: List<CheckupSubject>, network: CheckupNetwork?): List<CheckupHost?> {
        delay(2000)
        return subjects.map { subject ->
            val device = lan.device(subject, network) ?: return@map null
            device.openPorts = device.openPorts.filter { it.number != 23 }
            CheckupHost.of(device)
        }
    }

    override suspend fun router(network: CheckupNetwork?): CheckupHost? {
        delay(2000)
        return lan.devices.firstOrNull { it.isGateway }?.let(CheckupHost::of)
    }

    override suspend fun forwardings(network: CheckupNetwork?): CheckupProbes.Forwardings {
        delay(2000)
        return CheckupProbes.Forwardings(emptyList(), lan.devices.map(CheckupHost::of))
    }

    override fun trust(subject: CheckupSubject, network: CheckupNetwork?): DeviceTrust =
        lan.device(subject, network)?.trust ?: DeviceTrust.UNKNOWN
}
