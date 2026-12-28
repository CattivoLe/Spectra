package cattivole.spectra.platform

import cattivole.spectra.core.CheckupBlockState
import cattivole.spectra.core.CheckupReason
import cattivole.spectra.core.ClientTraffic
import cattivole.spectra.core.MacAddress
import cattivole.spectra.core.StayBlock
import cattivole.spectra.core.StayFacts
import cattivole.spectra.core.StayNetwork
import cattivole.spectra.core.StayReason
import cattivole.spectra.core.StayRecord
import cattivole.spectra.core.StayRules
import cattivole.spectra.core.StaySender
import cattivole.spectra.core.StayTag
import cattivole.spectra.core.TrackedSender
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.util.UUID

/** What the runner asks the phone, so that a test can answer in its place. Called on the main thread. */
interface StayProbes {
    /** The network the phone is on. Asks only Android, sends nothing. */
    suspend fun link(): CheckupLink

    /** Whether a VPN is on, in the way or not. */
    fun hasVpn(): Boolean

    /** Null when the page of 1.1.1.1 answered, otherwise what is in the way. */
    suspend fun page(): CheckupReason?

    /**
     * Scans the network, once a scan of the LAN tab that is on has ended; see [StayScan]. Sends nothing unless [isSame].
     * [found] is told of every step. Null when the scan has reached its end.
     */
    suspend fun scan(isSame: suspend () -> Boolean?, found: (StaySweep) -> Unit): StayReason?

    /** Turns the check's own listening for Bluetooth on or off. */
    fun listen(on: Boolean)

    /** Why Bluetooth is not heard now; null when it is. */
    fun bluetoothTrouble(): CheckupReason?

    /**
     * The tags heard since [start], Unix milliseconds, by their radio addresses. The signal is the strongest of the last
     * [StayRunner.HEAR] at least.
     */
    fun tags(start: Long): Map<String, StayTag>

    val sensor: StaySensor
}

/** The sensor, as far as a hotel check uses it: it listens to the air and joins no network. */
interface StaySensor {
    val isConnected: Boolean

    /** A scan is on now. */
    val isScanning: Boolean

    /** Grows by one with every scan that was heard from its start to its end. */
    val scans: Int

    /** What each client sent in the last of them; null when the firmware does not count that. */
    val traffic: List<ClientTraffic>?

    /** Asks for one more scan (`0x01`). */
    fun scan()
}

/** What a check is busy with; [text] is the English key. */
enum class StayStep(val text: String) {
    NETWORK("Looking at who is on the network"),
    AIR("Listening to the air"),
    TAGS("Looking for tags nearby"),
}

/**
 * One hotel check. Bluetooth and the sensor listen all along; the network is touched only when the user has agreed, and
 * only the one they agreed about. Lives on the main thread. Mirrors the iOS `StayRunner`.
 */
class StayRunner(
    private val scope: CoroutineScope,
    private val probes: StayProbes,
    /** Unix milliseconds, for the record. */
    private val clock: () -> Long = System::currentTimeMillis,
    /** Milliseconds that only grow, for the limits. */
    private val time: () -> Long,
    private val finished: (StayRecord) -> Unit,
    /** The usual checkup is on: one thing runs at a time. */
    private val isBusy: () -> Boolean = { false },
) {
    private class Run(val asked: CheckupLink, val agreed: Boolean, val hasSensor: Boolean, val startedAt: Long, val began: Long) {
        val id = UUID.randomUUID().toString()
        val blocks = HashMap<StayBlock, CheckupBlockState>()
        var network: StayNetwork? = null
        var sweep: StaySweep? = null

        /** How long Bluetooth was really heard. */
        var heard = 0L

        /** By the radio address, which tells them apart here and goes no further; each with its strongest signal. */
        val tags = linkedMapOf<String, StayTag>()

        /** The sensor's scans of this check, and who sent steadily in them. Counted anew: the app's own list remembers the last place. */
        var scans = 0
        var senders: Map<MacAddress, TrackedSender> = emptyMap()
        val streams = linkedMapOf<MacAddress, ClientTraffic>()
        val strongest = HashMap<MacAddress, Int>()

        fun miss(block: StayBlock, reason: StayReason) {
            blocks[block] = reason.missed
        }

        fun done(block: StayBlock) {
            blocks[block] = CheckupBlockState.done
        }

        /** Whatever was found belongs to a network the user was not asked about, or may. */
        fun lose() {
            sweep = null
            miss(StayBlock.NETWORK, StayReason.NETWORK_CHANGED)
        }
    }

    private var run: Run? = null
    private var job: Job? = null
    private val listeners = mutableListOf<() -> Unit>()

    val running: Boolean get() = run != null

    private var runs = 0

    /** The number of the check that is on, 0 when none is. */
    val current: Int get() = if (running) runs else 0

    private var busy = setOf<StayStep>()
    val step: StayStep get() = StayStep.entries.firstOrNull { it in busy } ?: StayStep.TAGS

    /** 0..1 over what this check does. */
    val fraction: Float
        get() {
            val run = run ?: return 0f
            val parts = buildList {
                if (run.agreed) add(3f to if (StayStep.NETWORK in busy) run.sweep?.let { SWEPT * it.swept / maxOf(it.planned, 1) } ?: 0f else 1f)
                if (run.hasSensor) add(1f to if (StayStep.AIR in busy) run.scans.toFloat() / SCANS_MOST else 1f)
                add(1f to if (StayStep.TAGS in busy) (run.heard.toFloat() / LISTEN).coerceAtMost(1f) else 1f)
            }
            return parts.fold(0f) { sum, (share, done) -> sum + share * done } / parts.fold(0f) { sum, (share, _) -> sum + share }
        }

    fun observe(listener: () -> Unit) {
        listeners.add(listener)
    }

    private fun publish() = listeners.toList().forEach { it() }

    /** [asked] is the network the user was shown; without [agreed] nothing is sent to it. False when something else is on. */
    fun start(asked: CheckupLink, agreed: Boolean): Boolean {
        if (running || isBusy()) return false
        val mine = Run(asked, agreed && asked.isWifi, probes.sensor.isConnected, clock(), time())
        run = mine
        runs++
        busy = StayStep.entries.toSet()
        job = scope.launch {
            go(mine)
            finish(mine, StayReason.TIMED_OUT)
        }
        publish()
        return true
    }

    /** The user had enough: what is found is kept. */
    fun stop() = end(StayReason.STOPPED)

    /** The app left the screen, where scans and Bluetooth do not work. */
    fun interrupt() = end(StayReason.INTERRUPTED)

    private fun end(reason: StayReason) {
        val mine = run ?: return
        job?.cancel()
        finish(mine, reason)
    }

    private fun left(mine: Run): Long = TOTAL - (time() - mine.began)

    /** What [work] gives within [limit] and within the time of the whole check, or null. */
    private suspend fun <T : Any> within(mine: Run, limit: Long, work: suspend () -> T): T? {
        val most = minOf(limit, left(mine))
        return if (most <= 0) null else atMost(most, work)
    }

    private class Answer<T>(val value: T?)

    private suspend fun go(mine: Run) {
        probes.listen(true)
        coroutineScope {
            val keeping = launch {
                while (true) {
                    keepTags(mine)
                    delay(HEAR)
                }
            }
            coroutineScope {
                during(StayStep.TAGS) { hearTags(mine) }
                during(StayStep.AIR) { hearAir(mine) }
                during(StayStep.NETWORK) { lookAtNetwork(mine) }
            }
            keeping.cancel()
        }
        lookBack(mine)
    }

    private fun CoroutineScope.during(step: StayStep, work: suspend () -> Unit) = launch {
        work()
        busy = busy - step
        publish()
    }

    // Bluetooth

    private fun keepTags(mine: Run) {
        for ((address, tag) in probes.tags(mine.startedAt)) {
            mine.tags[address] = tag.copy(rssi = maxOf(tag.rssi, mine.tags[address]?.rssi ?: tag.rssi))
        }
    }

    /**
     * Waits until Bluetooth was heard long enough in all: what is in the way stops the count, and it goes on afterwards.
     * Only when nothing else is left to do is that not waited for. The listening itself goes on until the whole check ends.
     */
    private suspend fun hearTags(mine: Run) {
        var last = time()
        var silentFor = 0L
        // The last look at the network needs its time too.
        while (mine.heard < LISTEN && left(mine) > LINK) {
            delay(TICK)
            val now = time()
            val trouble = probes.bluetoothTrouble()
            if (trouble == null) mine.heard += now - last
            silentFor = if (trouble == null) 0 else silentFor + now - last
            last = now
            publish()
            // The radio takes a moment to start.
            val isStuck = trouble != null && (trouble != CheckupReason.NO_ANSWER || silentFor >= LINK)
            if (isStuck && busy == setOf(StayStep.TAGS)) return
        }
    }

    // The sensor

    private suspend fun hearAir(mine: Run) {
        val sensor = probes.sensor
        if (!mine.hasSensor) return mine.miss(StayBlock.AIR, StayReason.NO_SENSOR)
        val began = time()
        var last = sensor.scans
        // One that is on already may have begun in another place.
        var isForeign = sensor.isScanning
        var wasScanning = isForeign
        var asked = 0
        val ask = {
            asked += 1
            sensor.scan()
        }
        if (!isForeign) ask()
        while (true) {
            if (time() - began >= SENSOR || left(mine) <= LINK) return missAir(mine, StayReason.TIMED_OUT)
            delay(TICK)
            if (!sensor.isConnected) return missAir(mine, StayReason.NO_ANSWER)
            val isWhole = sensor.scans != last
            // One that was cut short does not count, but the next has to be asked for all the same.
            val hasEnded = isWhole || (wasScanning && !sensor.isScanning)
            wasScanning = sensor.isScanning
            if (!hasEnded) continue
            last = sensor.scans
            if (isWhole) {
                val traffic = sensor.traffic ?: return missAir(mine, StayReason.SENSOR_OLD)
                if (!isForeign) count(mine, traffic)
                publish()
            }
            isForeign = false
            val remaining = SCANS_MOST - asked
            if (mine.scans >= SCANS && !mayTurnOut(mine, remaining)) return
            // The scans that are left would not make the air checked, so there is nothing to wait for.
            if (mine.scans + remaining < SCANS) return missAir(mine, StayReason.TIMED_OUT)
            ask()
        }
    }

    private fun missAir(mine: Run, reason: StayReason) {
        if (mine.blocks[StayBlock.AIR]?.isDone != true) mine.miss(StayBlock.AIR, reason)
    }

    private fun count(mine: Run, traffic: List<ClientTraffic>) {
        mine.scans += 1
        mine.senders = TrackedSender.next(mine.senders, traffic)
        for (client in traffic) mine.strongest[client.mac] = maxOf(client.rssi, mine.strongest[client.mac] ?: client.rssi)
        // Once named, a sender stays named: a camera may fall silent.
        for (sender in mine.senders.values) if (sender.isSteady) mine.streams[sender.id] = sender.traffic
        if (mine.scans >= SCANS) mine.done(StayBlock.AIR)
    }

    /** Someone who is not named yet can still be, in the [remaining] scans that may be asked for. */
    private fun mayTurnOut(mine: Run, remaining: Int): Boolean = mine.senders.values.any {
        it.id !in mine.streams && it.score + remaining >= SCANS
    }

    // The network

    private fun isSame(asked: CheckupLink, now: CheckupLink): Boolean {
        if (asked.kind != now.kind) return false
        if (asked.handle != null && asked.handle == now.handle) return true
        return asked.stayNetwork().isSame(now.stayNetwork())
    }

    /** Whether the phone is still on the network the user was asked about; null when it cannot be told. */
    private suspend fun isStillThere(mine: Run): Boolean? = within(mine, LINK) { probes.link() }?.let { isSame(mine.asked, it) }

    private suspend fun lookAtNetwork(mine: Run) {
        if (!mine.agreed) {
            val reason = when {
                mine.asked.isWifi -> StayReason.NOT_AGREED
                mine.asked.kind == CheckupLink.Kind.MOBILE -> StayReason.MOBILE_ONLY
                // A cable is no Wi‑Fi.
                else -> StayReason.NO_WIFI
            }
            return mine.miss(StayBlock.NETWORK, reason)
        }
        // The one that was agreed about, whether it comes to a scan or not.
        val asked = mine.asked.stayNetwork()
        mine.network = asked
        val now = within(mine, LINK) { probes.link() } ?: return mine.miss(StayBlock.NETWORK, StayReason.NO_ANSWER)
        if (!isSame(mine.asked, now)) return mine.lose()
        mine.network = now.stayNetwork().let { StayNetwork(asked.ssid ?: it.ssid, asked.subnet ?: it.subnet) }
        if (now.ipv6Only) return mine.miss(StayBlock.NETWORK, StayReason.IPV6_ONLY)
        val hadVpn = probes.hasVpn()
        val page = within(mine, PAGE) { Answer(probes.page()) }
        val trouble = if (page == null) StayReason.NO_INTERNET else page.value?.let { StayReason.of(it) }
        val scan = within(mine, minOf(SCAN, left(mine) - LINK)) {
            Answer(
                probes.scan(isSame = { isStillThere(mine) }) {
                    // One that was cut short may still have a word to say.
                    if (run === mine && StayBlock.NETWORK !in mine.blocks) {
                        mine.sweep = it
                        publish()
                    }
                },
            )
        }
        val sweep = mine.sweep ?: StaySweep()
        val hasVpn = hadVpn || probes.hasVpn()
        val reason = when {
            scan?.value == StayReason.NETWORK_CHANGED -> StayReason.NETWORK_CHANGED
            // It may be what kept the devices out of sight or the scan from its end.
            hasVpn -> StayReason.VPN
            // Everybody answers: who else is there cannot be told, even when the time ran out after that.
            scan == null -> if (sweep.isWhole && StayRules.isAnsweredForAll(sweep.asked, sweep.hosts)) StayReason.ANSWERS_FOR_ALL else StayReason.TIMED_OUT
            else -> scan.value ?: StayRules.missed(sweep.asked, sweep.hosts, vpn = false, trouble)
        }
        when (reason) {
            null -> mine.done(StayBlock.NETWORK)
            StayReason.NETWORK_CHANGED -> mine.lose()
            else -> mine.miss(StayBlock.NETWORK, reason)
        }
    }

    /** What was found is about the network the user has agreed to only if the phone has stayed on it. */
    private suspend fun lookBack(mine: Run) {
        if (mine.sweep == null) return
        when (isStillThere(mine)) {
            true -> Unit
            false -> mine.lose()
            // It cannot be told whose network it was in the end, so it was not checked.
            null -> if (mine.blocks[StayBlock.NETWORK]?.isDone == true) mine.miss(StayBlock.NETWORK, StayReason.NO_ANSWER)
        }
    }

    // The end

    /** Ends the run once. [rest] is why the blocks that have no answer yet do not have one. */
    private fun finish(mine: Run, rest: StayReason) {
        if (run !== mine) return
        if (mine.heard >= LISTEN) mine.done(StayBlock.TRACKERS)
        else mine.miss(StayBlock.TRACKERS, probes.bluetoothTrouble()?.let { StayReason.of(it) } ?: rest)
        for (block in StayBlock.entries) if (block !in mine.blocks) mine.miss(block, rest)
        val record = record(mine)
        probes.listen(false)
        run = null
        job = null
        finished(record)
        publish()
    }

    /** What was found stays even where the block did not get to its end: a camera that was noticed must not be hidden. */
    private fun record(mine: Run): StayRecord {
        val sweep = mine.sweep
        keepTags(mine)
        val senders = mine.streams.values.map {
            StaySender(if (it.mac.isLocallyAdministered) null else it.mac.vendor(), mine.strongest[it.mac] ?: it.rssi, it.upBytesPerSecond)
        }
        return StayRecord(
            id = mine.id,
            startedAt = mine.startedAt,
            finishedAt = clock(),
            rules = StayRules.VERSION,
            network = mine.network?.let { it.copy(ssid = StayRules.withoutMac(it.ssid)) },
            blocks = StayBlock.entries.mapNotNull { block -> mine.blocks[block]?.let { block.code to it } }.toMap(),
            swept = sweep?.swept,
            total = sweep?.total,
            // When something answers for every address, the number says nothing.
            seen = sweep?.takeUnless { mine.blocks[StayBlock.NETWORK] == StayReason.ANSWERS_FOR_ALL.missed }?.let { StayRules.neighbours(it.hosts) },
            findings = StayRules.findings(StayFacts(sweep?.hosts.orEmpty(), senders, mine.tags.values.toList())),
        )
    }

    companion object {
        const val PAGE = 8_000L
        const val SCAN = 120_000L

        /** How long Bluetooth is listened to. */
        const val LISTEN = 30_000L

        /** How long the sensor is waited for. A scan with 5 GHz takes half a minute, and one may be on already. */
        const val SENSOR = 125_000L

        /** So many of its scans make the air checked; a few more may be made to be sure of a sender. */
        const val SCANS = 3
        const val SCANS_MOST = 5

        /** For the phone's own answers: which network it is on, whether Bluetooth works. */
        const val LINK = 5_000L

        /** How often the tags are looked at. */
        const val HEAR = 5_000L

        /** No check is longer, whatever its steps are allowed. */
        const val TOTAL = 150_000L
        private const val TICK = 250L

        /** The part of the network's bar that is over once every address was tried. */
        private const val SWEPT = 0.8f
    }
}

/** Whether there is a network that a hotel check may ask: a cable is not the one of the room's cameras. */
val CheckupLink.isWifi: Boolean get() = kind == CheckupLink.Kind.WIFI

/** The network of this link, without the router's hardware address. */
fun CheckupLink.stayNetwork() = StayNetwork(network?.ssid, network?.subnet)
