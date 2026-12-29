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
import cattivole.spectra.core.CheckupSubject
import cattivole.spectra.core.CheckupTag
import cattivole.spectra.core.DeviceTrust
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
import kotlinx.coroutines.currentCoroutineContext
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

    enum class Match { SAME, OTHER, UNSURE }

    /**
     * Whether [now] is the same network. A name that only now became known, or a reconnection to the same network, is
     * not a change. Without an answer, or when the name is gone and nothing else tells the networks apart, it is not sure.
     * What only one side knows is not compared.
     */
    fun match(now: CheckupLink?): Match {
        if (now == null) return Match.UNSURE
        if (kind != now.kind) return Match.OTHER
        if (network == null && now.network == null) return Match.SAME
        val mine = network ?: return Match.UNSURE
        val theirs = now.network ?: return Match.UNSURE
        fun same(yes: Boolean) = if (yes) Match.SAME else Match.OTHER
        val subnets = mine.subnet != null && theirs.subnet != null
        return when {
            subnets && mine.subnet != theirs.subnet -> Match.OTHER
            mine.ssid != null && theirs.ssid != null -> same(mine.ssid == theirs.ssid)
            handle != null && handle == now.handle -> Match.SAME
            mine.gateway != null && theirs.gateway != null -> same(mine.gateway == theirs.gateway)
            mine.ssid != null || handle == null || now.handle == null || !subnets -> Match.UNSURE
            else -> Match.OTHER
        }
    }

    /** This link after [now] turned out to be the same network, which may be better known by now. */
    fun confirmed(now: CheckupLink) = now.copy(
        network = network?.let { now.network?.filled(it) ?: it } ?: now.network,
        ipv6Only = ipv6Only && now.ipv6Only,
    )
}

/**
 * What [work] gives within [limit], or null. Work that fails says nothing, like work that is late. It is not a child of
 * the caller, whose end does not wait for a blocked thread.
 */
internal suspend fun <T : Any> atMost(limit: Long, work: suspend () -> T): T? {
    val task = CoroutineScope(currentCoroutineContext() + Job()).async { runCatching { work() } }
    try {
        return withTimeoutOrNull(limit) { task.await() }?.getOrNull()
    } finally {
        task.cancel()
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

    // For another look at one finding of a checkup of that network.

    /** Why hosts of the local network cannot be asked now; null when they can. */
    suspend fun localTrouble(): CheckupReason? = null

    /** These devices alone, in their order; null for one that does not answer, or whose address another device has now. */
    suspend fun look(subjects: List<CheckupSubject>, network: CheckupNetwork?): List<CheckupHost?> = subjects.map { null }

    /** The router alone; null when it does not answer. */
    suspend fun router(network: CheckupNetwork?): CheckupHost? = null

    /** The router's forwards that are on. Null: it does not tell. */
    suspend fun forwardings(network: CheckupNetwork?): Forwardings? = null

    /** What the person says of the device now. */
    fun trust(subject: CheckupSubject, network: CheckupNetwork?): DeviceTrust = DeviceTrust.UNKNOWN

    /** [hosts] are the devices of the network, when they are listed. */
    data class Forwardings(val mappings: List<PortMapping>, val hosts: List<CheckupHost>?)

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
    /** A hotel check is on: one thing runs at a time. */
    private val isBusy: () -> Boolean = { false },
) {
    private class Run(place: CheckupPlace, val asked: CheckupLink?, val startedAt: Long, val began: Long) {
        val id = UUID.randomUUID().toString()
        val blocks = HashMap<CheckupBlock, CheckupBlockState>()
        var facts = CheckupFacts(place = place)

        /** It cannot be told whether this is still the network the user has answered about. */
        var unsure = false

        /** That network, once it was told after all. */
        var recognised: CheckupLink? = null

        /** What the phone's network is compared with; [link] is the one the run began on. */
        fun network(link: CheckupLink): CheckupLink = recognised ?: asked?.takeIf { unsure } ?: link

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

    private var runs = 0

    /** The number of the checkup that is on, 0 when none is. */
    val current: Int get() = if (running) runs else 0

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
        if (running || isBusy()) return
        val mine = Run(place, asked, clock(), time())
        run = mine
        runs++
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

    /** What [work] gives within [limit] and within the time of the whole checkup, or null. */
    private suspend fun <T : Any> within(mine: Run, limit: Long, work: suspend () -> T): T? {
        val time = minOf(limit, left(mine))
        return if (time <= 0) null else atMost(time, work)
    }

    private suspend fun go(mine: Run) {
        mine.facts = mine.facts.copy(phone = probes.phone())
        mine.done(CheckupBlock.PHONE)
        probes.listen(true)
        val link = within(mine, LINK) { probes.link() }
        mine.facts = mine.facts.copy(network = link?.network)
        if (link?.isLocal != true) {
            mine.facts = mine.facts.copy(place = CheckupPlace.NONE)
            val reason = when (link?.kind) {
                null -> CheckupReason.NO_ANSWER
                CheckupLink.Kind.MOBILE -> CheckupReason.MOBILE_ONLY
                else -> CheckupReason.NO_WIFI
            }
            mine.miss(reason, *ofNetwork)
        } else {
            place(mine, link)
            lookAtWifi(mine, link)
            checkConnection(mine)
            val now = within(mine, LINK) { probes.link() }
            val network = mine.network(link)
            val match = network.match(now)
            if (match == CheckupLink.Match.SAME && now != null) recognise(mine, now)
            when {
                match == CheckupLink.Match.OTHER -> mine.miss(CheckupReason.NETWORK_CHANGED, *ofNetwork)
                // It would not be scanned in any case.
                mine.facts.place != CheckupPlace.OWN -> mine.miss(CheckupReason.FOREIGN_NETWORK, *ofScan)
                match == CheckupLink.Match.UNSURE || now == null -> mine.miss(CheckupReason.NO_ANSWER, *ofScan)
                else -> lookForDevices(mine, network.confirmed(now))
            }
        }
        enter(CheckupStep.BLUETOOTH)
        // The last look at the network needs its time too.
        while (mine.heard < LISTEN && probes.bluetoothTrouble() == null && left(mine) > LINK) delay(minOf(TICK, left(mine) - LINK))
        if (link?.isLocal == true) lookBack(mine, link)
    }

    /** [now] is the network the user has answered about after all, so what the start could not tell is known. */
    private fun recognise(mine: Run, now: CheckupLink) {
        if (!mine.unsure) return
        mine.unsure = false
        val network = mine.asked?.confirmed(now) ?: return
        mine.recognised = network
        mine.facts = mine.facts.copy(network = network.network)
        lookAtWifi(mine, network)
    }

    /** The user's answer counts for the network it was given about, unless what is remembered of this one says otherwise. */
    private fun place(mine: Run, link: CheckupLink) {
        val match = mine.asked?.match(link) ?: return
        if (match == CheckupLink.Match.SAME) return
        val own = known(link.network)?.own
        // Nothing says that it is another one: the answer stands, but is not enough for a scan.
        if (own == null && match == CheckupLink.Match.UNSURE) mine.unsure = true
        else mine.facts = mine.facts.copy(place = if (own == true) CheckupPlace.OWN else CheckupPlace.FOREIGN)
    }

    /**
     * What was learned is about the network of [link] only if the phone is known to have stayed on it, and of the
     * user's answer only if this is the network the answer was about.
     */
    private suspend fun lookBack(mine: Run, link: CheckupLink) {
        if (mine.blocks[CheckupBlock.DEVICES]?.reason == CheckupReason.NETWORK_CHANGED.code) return
        val now = within(mine, LINK) { probes.link() }
        val scanned = mine.blocks[CheckupBlock.DEVICES]?.isDone == true
        val subnet = mine.facts.network?.subnet
        when (mine.network(link).match(now)) {
            CheckupLink.Match.SAME -> when {
                mine.unsure && now != null -> recognise(mine, now)
                // The readings of the air may have come meanwhile.
                mine.blocks[CheckupBlock.WIFI]?.reason == CheckupReason.NAME_HIDDEN.code -> lookAtWifi(mine, link)
            }
            CheckupLink.Match.OTHER -> mine.miss(CheckupReason.NETWORK_CHANGED, *ofNetwork)
            // A name that is gone after the scan, on the same subnet, is no change.
            CheckupLink.Match.UNSURE -> if (!scanned || subnet == null || now?.network?.subnet != subnet) {
                // Someone else's network is not scanned, whichever it is.
                val foreign = mine.facts.place == CheckupPlace.FOREIGN
                mine.miss(CheckupReason.NO_ANSWER, *ofNetwork.filterNot { foreign && it in ofScan }.toTypedArray())
            }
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
        // The subnet may have become known only now.
        mine.facts = mine.facts.copy(network = mine.facts.network?.let { it.copy(subnet = it.subnet ?: link.network?.subnet) })
        if (link.ipv6Only) return mine.miss(CheckupReason.IPV6_ONLY, *ofScan)
        enter(CheckupStep.DEVICES)
        when (val scan = within(mine, minOf(SCAN, left(mine) - LINK)) { probes.scan(link) }) {
            null -> {
                probes.stopScan()
                mine.miss(CheckupReason.TIMED_OUT, *ofScan)
            }
            is CheckupProbes.Scan.Missed ->
                if (scan.reason == CheckupReason.NETWORK_CHANGED) mine.miss(scan.reason, *ofNetwork) else mine.miss(scan.reason, *ofScan)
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

    /** The devices the run has found up to now. */
    val hosts: List<CheckupHost> get() = run?.facts?.hosts.orEmpty()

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

        /** For saying which network the phone is on. */
        const val LINK = 3_000L

        /** No checkup is longer, whatever its steps are allowed. */
        const val TOTAL = 180_000L
        private const val TICK = 250L

        private val ofNetwork = CheckupBlock.entries.filter { it.ofNetwork }.toTypedArray()

        /** What only the scan of the network tells. */
        private val ofScan = arrayOf(CheckupBlock.DEVICES, CheckupBlock.FORWARDING)
    }
}
