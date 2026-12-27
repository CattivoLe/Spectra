package cattivole.spectra.platform

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.net.Network
import android.util.Log
import cattivole.spectra.core.DeviceLabels
import cattivole.spectra.core.KnownHosts
import cattivole.spectra.core.LanIdentity
import cattivole.spectra.core.NetworkWatch
import cattivole.spectra.core.TextStore
import cattivole.spectra.ui.tr
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetAddress
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

/**
 * The background watch of the user's own network (rules in [NetworkWatch]): the
 * switch, the hourly job, and what is read from a router to know it again.
 */
object NetworkWatcher {
    private const val TAG = "SpectraWatch"
    private const val JOB_ID = 4301
    private const val PREFS = "spectra-watch"
    private const val HOME = "home"
    private const val TOLD = "told"
    private const val PERIOD_MS = 60 * 60 * 1000L

    /** The app is on the screen: the user is looking, the watch stays out of the way. */
    @Volatile
    var inForeground = false

    private fun prefs(context: Context) = context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun home(context: Context): NetworkWatch.Home? = NetworkWatch.decode(prefs(context).getString(HOME, null))

    fun isOn(context: Context): Boolean = home(context) != null

    /**
     * Starts watching the network the phone is on. Null when it did; otherwise why not, for the user. [scanned]:
     * the network has been scanned before, so there is something to compare with. Blocking lookups inside: call
     * it off the main thread.
     */
    fun turnOn(context: Context, lan: LanScanner, scanned: Boolean): String? {
        val route = lan.lanRoute() ?: return tr("Join the Wi‑Fi network you want watched first.")
        val gateway = route.subnet.gateway ?: return tr("This network has no router to recognise it by.")
        if (!scanned) return tr("Scan this network once first: the watch compares with what that scan found.")
        val marks = routerMarks(route.network, gateway)
        if (marks.isEmpty()) {
            return tr("This router gives nothing to tell it from another one (no UPnP name, no certificate of its own), so its network cannot be watched in the background.")
        }
        prefs(context).edit()
            .putString(HOME, NetworkWatch.encode(NetworkWatch.Home(route.subnet.networkLabel, gateway, marks)))
            .remove(TOLD)
            .apply()
        schedule(context)
        return null
    }

    fun turnOff(context: Context) {
        prefs(context).edit().remove(HOME).remove(TOLD).apply()
        context.getSystemService(JobScheduler::class.java)?.cancel(JOB_ID)
    }

    /** Puts the hourly job in place when the watch is on and the system has lost it (an update, a cleared schedule). */
    fun ensureScheduled(context: Context) {
        if (!isOn(context)) return
        val scheduler = context.getSystemService(JobScheduler::class.java) ?: return
        if (scheduler.getPendingJob(JOB_ID) == null) schedule(context)
    }

    private fun schedule(context: Context) {
        val job = JobInfo.Builder(JOB_ID, ComponentName(context, NetworkWatchService::class.java))
            // Wi‑Fi or Ethernet: there is no local network to watch on mobile data.
            .setRequiredNetworkType(JobInfo.NETWORK_TYPE_UNMETERED)
            .setPeriodic(PERIOD_MS)
            .setPersisted(true)
            .build()
        context.getSystemService(JobScheduler::class.java)?.schedule(job)
    }

    /**
     * What the router at [gateway] is known by: the identifier in its answer to a UPnP search sent to it alone, and
     * the fingerprint of the certificate on its web page. Two short requests to the router, nothing to the rest of
     * the network.
     */
    fun routerMarks(network: Network, gateway: String): Set<String> {
        val marks = linkedSetOf<String>()
        runCatching {
            DatagramSocket().use { socket ->
                network.bindSocket(socket)
                socket.soTimeout = 1500
                val payload = LanIdentity.ssdpSearch("239.255.255.250")
                socket.send(DatagramPacket(payload, payload.size, InetAddress.getByName(gateway), 1900))
                val buffer = ByteArray(2048)
                val end = System.currentTimeMillis() + 1500
                while (System.currentTimeMillis() < end) {
                    val answer = DatagramPacket(buffer, buffer.size)
                    socket.receive(answer)
                    if (answer.address?.hostAddress != gateway) continue
                    NetworkWatch.usnMark(String(answer.data, 0, answer.length, Charsets.ISO_8859_1))?.let(marks::add)
                }
            }
        }
        CertificateProbe.fetch(gateway, 443, network, 2500).getOrNull()?.fingerprint?.let(NetworkWatch::certMark)?.let(marks::add)
        return marks
    }

    /** One turn of the watch: is this the watched network, what is on it, is anything new. */
    internal suspend fun check(context: Context) {
        val home = home(context) ?: return
        // The saved hosts are read, never written: what the watch finds stays "new" until the user's own scan.
        val saved = context.applicationContext.getSharedPreferences("spectra-hosts", Context.MODE_PRIVATE)
        val readOnly = object : TextStore {
            override fun read(key: String): String? = saved.getString(key, null)
            override fun write(key: String, value: String) = Unit
        }
        val lan = LanScanner(context.applicationContext, KnownHosts(readOnly), DeviceLabels(readOnly))
        val route = lan.lanRoute() ?: return Unit.also { Log.i(TAG, "no Wi-Fi network") }
        val marks = withContext(Dispatchers.IO) { route.subnet.gateway?.let { routerMarks(route.network, it) }.orEmpty() }
        if (!NetworkWatch.isHome(home, route.subnet.networkLabel, route.subnet.gateway, marks)) {
            Log.i(TAG, "another network, or its router did not answer: not scanned")
            return
        }
        lan.scan()
        withTimeoutOrNull(4 * 60_000L) { while (lan.scanning) delay(300) } ?: lan.stop()
        val verdict = lan.lastVerdict
        val newcomers = verdict?.newIps.orEmpty().mapNotNull { ip -> lan.devices.firstOrNull { it.ipAddress == ip } }
        val told = prefs(context).getStringSet(TOLD, emptySet()).orEmpty()
        val fresh = if (verdict == null || verdict.isBaseline) emptyList() else NetworkWatch.fresh(newcomers, told, lan.devices)
        Log.i(TAG, "scanned ${lan.devices.size} devices, new ${newcomers.size}, to tell ${fresh.size}")
        if (fresh.isEmpty()) return
        NewDeviceNotifier.notify(context, fresh, lan.networkLabel)
        prefs(context).edit().putStringSet(TOLD, NetworkWatch.remember(told, fresh)).apply()
    }
}

/** The hourly job of the watch. Does nothing while the app is on the screen or the watch is off. */
class NetworkWatchService : JobService() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var running: Job? = null

    override fun onStartJob(params: JobParameters): Boolean {
        if (NetworkWatcher.inForeground || !NetworkWatcher.isOn(this)) return false
        running = scope.launch {
            try {
                NetworkWatcher.check(this@NetworkWatchService)
            } finally {
                jobFinished(params, false)
            }
        }
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean {
        running?.cancel()
        return false
    }

    override fun onDestroy() {
        scope.cancel()
        super.onDestroy()
    }
}
