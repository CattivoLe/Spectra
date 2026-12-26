package cattivole.spectra.platform

import cattivole.spectra.core.CheckupBlock
import cattivole.spectra.core.CheckupBlockState
import cattivole.spectra.core.CheckupFacts
import cattivole.spectra.core.CheckupHost
import cattivole.spectra.core.CheckupKnownNetwork
import cattivole.spectra.core.CheckupNetwork
import cattivole.spectra.core.CheckupPlace
import cattivole.spectra.core.CheckupReason
import cattivole.spectra.core.CheckupRecord
import cattivole.spectra.core.CheckupRule
import cattivole.spectra.core.CheckupRules
import cattivole.spectra.core.CheckupTag
import cattivole.spectra.core.DnsSubstitution
import cattivole.spectra.core.PhoneFacts
import cattivole.spectra.core.PortMapping
import cattivole.spectra.core.TlsCheck
import cattivole.spectra.core.TlsObservation
import cattivole.spectra.core.WifiProtection
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import java.util.Collections
import java.util.UUID

/** The network the phone is on, as far as the checkup cares. */
data class CheckupLink(
    val kind: Kind,
    val network: CheckupNetwork? = null,
    /** Android's own number of the connection: tells two unnamed networks apart. */
    val handle: Long? = null,
    val ipv6Only: Boolean = false,
) {
    enum class Kind { WIFI, CABLE, MOBILE, NONE }

    /** Whether there is a network to look at. */
    val isLocal: Boolean get() = kind == Kind.WIFI || kind == Kind.CABLE

    /** A name that only now became known, or a reconnection to the same network, is not a change. */
    fun isStill(other: CheckupLink): Boolean {
        if (kind != other.kind) return false
        val mine = network ?: return other.network == null
        val theirs = other.network ?: return false
        if (mine.subnet != theirs.subnet) return false
        return if (mine.ssid != null && theirs.ssid != null) mine.ssid == theirs.ssid else handle == other.handle
    }
}

/** What the runner asks the phone, so that a test can answer in its place. Called on the main thread. */
interface CheckupProbes {
    suspend fun link(): CheckupLink
    fun phone(): PhoneFacts

    /** How the Wi‑Fi is protected, or why that is not known. */
    fun wifi(): Pair<WifiProtection?, CheckupReason?>

    /** Null when the page of 1.1.1.1 answered, otherwise what is in the way. */
    suspend fun page(): CheckupReason?

    /** Gives each certificate as it comes, from any thread. */
    suspend fun certificates(found: (TlsObservation) -> Unit)

    /** Gives each name that could be compared, from any thread: the wrong answer, or null when it is right. */
    suspend fun names(found: (DnsSubstitution?) -> Unit)

    /** Whether names that do not exist get an address; null when nobody answered. */
    suspend fun inventsNames(): Boolean?

    /** Scans the network of [link] and no other, or waits for the scan of it that is already running. */
    suspend fun scan(link: CheckupLink): Scan

    /** Ends the scan the checkup started. One it only waited for goes on. */
    fun stopScan()

    /** 0..1 through the scan. */
    val scanFraction: Float
    val askingRouter: Boolean

    /** Turns the checkup's own listening on or off, whatever the Bluetooth tab does. */
    fun listen(on: Boolean)

    /** Why Bluetooth is not heard now; null when it is. */
    fun bluetoothTrouble(): CheckupReason?
    fun tags(): List<CheckupTag>

    sealed interface Scan {
        /** [forwardings] is null when the router does not tell its forwards. */
        data class Done(val hosts: List<CheckupHost>, val forwardings: List<PortMapping>?) : Scan
        data class Missed(val reason: CheckupReason) : Scan
    }
}

/** What the checkup is busy with; [text] is the English key. */
enum class CheckupStep(val text: String) {
    WIFI("Looking at the Wi‑Fi"),
    CONNECTION("Checking the connection"),
    DNS("Comparing DNS"),
    DEVICES("Finding devices"),
    ROUTER("Asking the router##checkup"),
    BLUETOOTH("Listening for Bluetooth"),
}

/**
 * One checkup: runs the app's own checks in turn, each within its time, and hands over what they came to. Lives on the
 * main thread. Mirrors the iOS `CheckupRunner`.
 *
 * Every probe is started apart from the run and only waited for: a socket that hangs cannot hold back "Stop" or a limit.
 */
class CheckupRunner(
    private val scope: CoroutineScope,
    private val probes: CheckupProbes,
    /** What is remembered about a network. */
    private val known: (CheckupNetwork?) -> CheckupKnownNetwork?,
    /** Unix milliseconds, for the record. */
    private val clock: () -> Long = System::currentTimeMillis,
    /** Milliseconds that only grow, for the limits. */
    private val time: () -> Long,
    private val finished: (CheckupRecord, List<CheckupHost>) -> Unit,
) {
    private class Run(place: CheckupPlace, val asked: CheckupLink?, val startedAt: Long, val began: Long) {
        val id = UUID.randomUUID().toString()
        val blocks = HashMap<CheckupBlock, CheckupBlockState>()
        var facts = CheckupFacts(place = place)
        var link: CheckupLink? = null
        var heard = 0L
        val certificates: MutableList<TlsObservation> = Collections.synchronizedList(mutableListOf())
        val names: MutableList<DnsSubstitution?> = Collections.synchronizedList(mutableListOf())

        fun done(vararg which: CheckupBlock) = which.forEach { blocks[it] = CheckupBlockState.done }
        fun miss(reason: CheckupReason, vararg which: CheckupBlock) = which.forEach { blocks[it] = CheckupBlockState.missed(reason) }
    }

    private var run: Run? = null
    private var job: Job? = null
    private val listeners = mutableListOf<() -> Unit>()

    val running: Boolean get() = run != null

    /** A checkup of the user's own network is running: only then it looks for devices. */
    val runsAtHome: Boolean get() = run?.facts?.place == CheckupPlace.OWN

    private var stage = CheckupStep.WIFI
    val step: CheckupStep get() = if (stage == CheckupStep.DEVICES && probes.askingRouter) CheckupStep.ROUTER else stage

    /** 0..1, by the usual length of each step. */
    val fraction: Float
        get() {
            val run = run ?: return 0f
            val listened = (run.heard.toFloat() / LISTEN).coerceAtMost(1f)
            return when (stage) {
                CheckupStep.WIFI -> 0.02f
                CheckupStep.CONNECTION -> 0.06f
                CheckupStep.DNS -> 0.12f
                CheckupStep.DEVICES, CheckupStep.ROUTER -> 0.2f + 0.7f * probes.scanFraction
                CheckupStep.BLUETOOTH -> if (run.blocks[CheckupBlock.DEVICES]?.isDone == true) 0.9f + 0.1f * listened else 0.2f + 0.8f * listened
            }
        }

    fun observe(listener: () -> Unit) {
        listeners.add(listener)
    }

    private fun publish() = listeners.toList().forEach { it() }

    /**
     * [place] is the user's answer about the network of [asked]; it does not matter when the phone is on no network.
     * Another network by now is someone else's until the user has said otherwise.
     */
    fun start(place: CheckupPlace, asked: CheckupLink? = null) {
        if (running) return
        val mine = Run(place, asked, clock(), time())
        run = mine
        stage = CheckupStep.WIFI
        job = scope.launch {
            val ticker = launch { listenOn(mine) }
            try {
                go(mine)
            } finally {
                ticker.cancel()
            }
            finish(mine, CheckupReason.TIMED_OUT)
        }
        publish()
    }

    /** The user had enough: what is ready is kept. */
    fun stop() = end(CheckupReason.STOPPED)

    /** The app left the screen, where scans and Bluetooth do not work. */
    fun interrupt() = end(CheckupReason.INTERRUPTED)

    private fun end(reason: CheckupReason) {
        val mine = run ?: return
        job?.cancel()
        finish(mine, reason)
    }

    /** Counts the time Bluetooth was really heard, and moves the bar. */
    private suspend fun listenOn(mine: Run) {
        var last = time()
        while (true) {
            delay(TICK)
            val now = time()
            if (probes.bluetoothTrouble() == null) mine.heard += now - last
            last = now
            publish()
        }
    }

    private fun enter(next: CheckupStep) {
        stage = next
        publish()
    }

    private fun left(mine: Run): Long = TOTAL - (time() - mine.began)

    /** What [work] gives within [limit], or null. Work that fails says nothing, like work that is late. */
    private suspend fun <T : Any> within(mine: Run, limit: Long, work: suspend () -> T): T? {
        val time = minOf(limit, left(mine))
        if (time <= 0) return null
        // Not a child of the run: its end does not wait for a blocked thread.
        val task = CoroutineScope(scope.coroutineContext + Job()).async { runCatching { work() } }
        try {
            return withTimeoutOrNull(time) { task.await() }?.getOrNull()
        } finally {
            task.cancel()
        }
    }

    private suspend fun go(mine: Run) {
        mine.facts = mine.facts.copy(phone = probes.phone())
        mine.done(CheckupBlock.PHONE)
        probes.listen(true)
        val link = probes.link()
        mine.link = link
        mine.facts = mine.facts.copy(network = link.network)
        if (!link.isLocal) {
            mine.facts = mine.facts.copy(place = CheckupPlace.NONE)
            mine.miss(if (link.kind == CheckupLink.Kind.MOBILE) CheckupReason.MOBILE_ONLY else CheckupReason.NO_WIFI, *ofNetwork)
        } else {
            if (mine.asked?.isStill(link) == false) {
                val own = known(link.network)?.own == true
                mine.facts = mine.facts.copy(place = if (own) CheckupPlace.OWN else CheckupPlace.FOREIGN)
            }
            lookAtWifi(mine, link)
            checkConnection(mine)
            if (!changed(mine, link)) lookForDevices(mine, link)
        }
        enter(CheckupStep.BLUETOOTH)
        while (mine.heard < LISTEN && probes.bluetoothTrouble() == null && left(mine) > 0) delay(minOf(TICK, left(mine)))
        if (link.isLocal && !changed(mine, link) && mine.blocks[CheckupBlock.WIFI]?.reason == CheckupReason.NAME_HIDDEN.code) {
            // The readings of the air may have come meanwhile.
            lookAtWifi(mine, link)
        }
    }

    private fun lookAtWifi(mine: Run, link: CheckupLink) {
        if (link.kind == CheckupLink.Kind.CABLE) return mine.miss(CheckupReason.WIRED, CheckupBlock.WIFI)
        val (protection, reason) = probes.wifi()
        if (protection == null) return mine.miss(reason ?: CheckupReason.NAME_HIDDEN, CheckupBlock.WIFI)
        mine.facts = mine.facts.copy(protection = protection)
        mine.done(CheckupBlock.WIFI)
    }

    private suspend fun checkConnection(mine: Run) {
        enter(CheckupStep.CONNECTION)
        val page = within(mine, PAGE) { Answer(probes.page()) }
        val trouble = if (page == null) CheckupReason.NO_INTERNET else page.reason
        // A sign-in page replaces answers by right, and without the internet there is nothing to compare with.
        if (trouble != null) return mine.miss(trouble, CheckupBlock.CONNECTION, CheckupBlock.DNS)
        enter(CheckupStep.DNS)
        coroutineScope {
            launch {
                val whole = within(mine, CERTIFICATES) { probes.certificates { mine.certificates.add(it) } } != null
                val check = TlsCheck(mine.certificates.snapshot())
                if (check.reachable >= 2) {
                    mine.facts = mine.facts.copy(intercepted = check.intercepted)
                    mine.done(CheckupBlock.CONNECTION)
                } else {
                    mine.miss(if (whole) CheckupReason.NO_ANSWER else CheckupReason.TIMED_OUT, CheckupBlock.CONNECTION)
                }
            }
            launch {
                var invents: Boolean? = null
                val whole = within(mine, NAMES) {
                    coroutineScope {
                        launch { invents = probes.inventsNames() }
                        probes.names { mine.names.add(it) }
                    }
                } != null
                val compared = mine.names.snapshot()
                if (compared.isNotEmpty()) {
                    mine.facts = mine.facts.copy(substituted = compared.filterNotNull(), inventsNames = invents == true)
                    mine.done(CheckupBlock.DNS)
                } else {
                    mine.miss(if (whole) CheckupReason.NO_ANSWER else CheckupReason.TIMED_OUT, CheckupBlock.DNS)
                }
            }
        }
    }

    private suspend fun lookForDevices(mine: Run, link: CheckupLink) {
        val both = arrayOf(CheckupBlock.DEVICES, CheckupBlock.FORWARDING)
        if (mine.facts.place != CheckupPlace.OWN) return mine.miss(CheckupReason.FOREIGN_NETWORK, *both)
        if (link.ipv6Only) return mine.miss(CheckupReason.IPV6_ONLY, *both)
        enter(CheckupStep.DEVICES)
        when (val scan = within(mine, SCAN) { probes.scan(link) }) {
            null -> {
                probes.stopScan()
                mine.miss(CheckupReason.TIMED_OUT, *both)
            }
            is CheckupProbes.Scan.Missed -> mine.miss(scan.reason, *both)
            is CheckupProbes.Scan.Done -> {
                val router = scan.hosts.firstOrNull { it.isRouter }?.prints?.firstOrNull { it.startsWith("mac:") }?.removePrefix("mac:")
                mine.facts = mine.facts.copy(
                    hosts = scan.hosts,
                    forwardings = scan.forwardings.orEmpty(),
                    // The scan may have learned the router's address, which Android otherwise hides.
                    network = mine.facts.network?.let { it.copy(gateway = it.gateway ?: router) },
                )
                mine.done(CheckupBlock.DEVICES)
                if (scan.forwardings != null) mine.done(CheckupBlock.FORWARDING) else mine.miss(CheckupReason.ROUTER_SILENT, CheckupBlock.FORWARDING)
            }
        }
    }

    /** The phone moved to another network: what was learned is about neither. */
    private suspend fun changed(mine: Run, link: CheckupLink): Boolean {
        if (probes.link().isStill(link)) return false
        mine.miss(CheckupReason.NETWORK_CHANGED, *ofNetwork)
        return true
    }

    /** Ends the run once. [rest] is why the blocks that have no answer yet do not have one. */
    private fun finish(mine: Run, rest: CheckupReason) {
        if (run !== mine) return
        if (mine.heard >= LISTEN) {
            mine.facts = mine.facts.copy(tags = probes.tags())
            mine.done(CheckupBlock.TRACKERS)
        } else {
            mine.miss(probes.bluetoothTrouble() ?: rest, CheckupBlock.TRACKERS)
        }
        probes.listen(false)
        if (CheckupBlock.DEVICES !in mine.blocks) probes.stopScan()
        for (block in CheckupBlock.entries) if (block !in mine.blocks) mine.miss(rest, block)
        val record = record(mine)
        run = null
        job = null
        finished(record, mine.facts.hosts)
        publish()
    }

    /** What the run has come to so far; a block that is still ahead has no state in it. */
    val soFar: CheckupRecord? get() = run?.let(::record)

    private fun record(mine: Run): CheckupRecord {
        val facts = mine.facts.copy(blocks = mine.blocks.toMap())
        return CheckupRecord(
            id = mine.id,
            startedAt = mine.startedAt,
            finishedAt = clock(),
            rules = CheckupRule.VERSION,
            place = facts.place.code,
            network = facts.network,
            blocks = CheckupBlock.entries.mapNotNull { block -> facts.blocks[block]?.let { block.code to it } }.toMap(),
            actions = CheckupRules.actions(facts, known(facts.network)),
        )
    }

    private class Answer(val reason: CheckupReason?)

    private fun <T> MutableList<T>.snapshot(): List<T> = synchronized(this) { toList() }

    companion object {
        const val PAGE = 8_000L
        const val CERTIFICATES = 10_000L
        const val NAMES = 15_000L
        const val SCAN = 150_000L
        const val LISTEN = 30_000L

        /** No checkup is longer, whatever its steps are allowed. */
        const val TOTAL = 180_000L
        private const val TICK = 250L

        private val ofNetwork = CheckupBlock.entries.filter { it.ofNetwork }.toTypedArray()
    }
}
