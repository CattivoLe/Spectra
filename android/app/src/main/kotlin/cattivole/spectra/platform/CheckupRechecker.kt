package cattivole.spectra.platform

import cattivole.spectra.core.CheckupBlock
import cattivole.spectra.core.CheckupBlockState
import cattivole.spectra.core.CheckupFacts
import cattivole.spectra.core.CheckupPlace
import cattivole.spectra.core.CheckupReason
import cattivole.spectra.core.CheckupRecheck
import cattivole.spectra.core.CheckupRecheck.Outcome
import cattivole.spectra.core.CheckupRecord
import cattivole.spectra.core.CheckupRule
import cattivole.spectra.core.CheckupStore
import cattivole.spectra.core.DnsSubstitution
import cattivole.spectra.core.TlsCheck
import cattivole.spectra.core.TlsObservation
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import java.util.Collections

/**
 * Looks once more at what one finding of the last checkup is about, and nothing else. Lives on the main thread. Mirrors
 * the iOS `CheckupRechecker`.
 */
class CheckupRechecker(
    private val scope: CoroutineScope,
    private val store: CheckupStore,
    private val probes: CheckupProbes,
    private val clock: () -> Long = System::currentTimeMillis,
    /** Whether a checkup of any kind is on its way: it looks at everything anyway. */
    private val isBusy: () -> Boolean = { false },
) {
    /** What the last look at a finding came to, for as long as the app is open. */
    data class Note(val outcome: Outcome, val at: Long)

    /** The finding being looked at. */
    var running: CheckupRule? = null
        private set

    /** How many findings were put right: the screen answers each with a tap. */
    var fixes = 0
        private set
    private val notes = HashMap<CheckupRule, Note>()

    /** The checkup the notes and [running] are about. */
    private var id: String? = null
    private var job: Job? = null
    private val listeners = mutableListOf<() -> Unit>()

    fun observe(listener: () -> Unit) {
        listeners.add(listener)
    }

    private fun publish() = listeners.toList().forEach { it() }

    fun isRunning(rule: CheckupRule, id: String): Boolean = running == rule && this.id == id

    fun note(rule: CheckupRule, id: String): Note? = if (this.id == id) notes[rule] else null

    fun check(rule: CheckupRule, id: String) {
        if (running != null || isBusy() || !CheckupRecheck.isPossible(rule) || !store.isCurrent(id)) return
        val record = store.find(id) ?: return
        CheckupRecheck.action(rule, record) ?: return
        if (this.id != id) notes.clear()
        this.id = id
        notes.remove(rule)
        running = rule
        job = scope.launch {
            finish(rule, id, atMost(TOTAL) { look(rule, record) } ?: Finding.None(Outcome.Unchecked(CheckupReason.TIMED_OUT)))
        }
        publish()
    }

    /** A checkup has begun, or the app has left the screen, where nothing on the network answers. */
    fun stop() {
        if (running == null) return
        job?.cancel()
        job = null
        running = null
        publish()
    }

    private fun finish(rule: CheckupRule, id: String, found: Finding) {
        job = null
        running = null
        val before = store.find(id)?.takeIf { store.isCurrent(id) }
        // Another checkup, or the person's own hand, may have been quicker.
        if (before != null && CheckupRecheck.action(rule, before) != null) {
            val outcome = when (found) {
                is Finding.None -> found.why
                is Finding.Found -> {
                    store.settle(found.look, id, clock())
                    CheckupRecheck.outcome(rule, before, store.find(id) ?: before, found.silent)
                }
            }
            notes[rule] = Note(outcome, clock())
            if (outcome == Outcome.Fixed) fixes++
        }
        publish()
    }

    // The look

    private sealed interface Finding {
        data class Found(val look: CheckupRecheck.Look, val silent: Int = 0) : Finding
        data class None(val why: Outcome) : Finding
    }

    private fun missed(reason: CheckupReason) = Finding.None(Outcome.Unchecked(reason))

    private suspend fun look(rule: CheckupRule, record: CheckupRecord): Finding {
        val facts = CheckupFacts(CheckupPlace.of(record.place) ?: CheckupPlace.NONE, record.network)
        if (rule.block == CheckupBlock.PHONE) return settled(CheckupBlock.PHONE, facts.copy(phone = probes.phone()))
        val subjects = CheckupRecheck.action(rule, record)?.subjects.orEmpty()
        // The person's own word needs no network.
        if (rule in CheckupRecheck.byMark) {
            val marked = facts.copy(
                hosts = subjects.map { CheckupRecheck.host(it, probes.trust(it, record.network)) },
                blocks = mapOf(CheckupBlock.DEVICES to CheckupBlockState.done),
            )
            val look = CheckupRecheck.Look(marked, CheckupRecheck.byMark, subjects.map { it.prints }.toSet())
            val after = CheckupRecheck.settle(look, record, store.known(record.network), 0)
            if (CheckupRecheck.action(rule, after)?.subjects?.size != subjects.size) return Finding.Found(look)
        }
        trouble(record)?.let { return Finding.None(it) }
        val found = when (rule.block) {
            CheckupBlock.WIFI -> probes.wifi().let { (protection, reason) ->
                if (protection == null) missed(reason ?: CheckupReason.NAME_HIDDEN) else settled(CheckupBlock.WIFI, facts.copy(protection = protection))
            }
            CheckupBlock.CONNECTION -> lookAtConnection(facts)
            CheckupBlock.DNS -> lookAtNames(facts)
            CheckupBlock.DEVICES, CheckupBlock.FORWARDING -> {
                val own = store.known(record.network)?.own ?: (record.place == CheckupPlace.OWN.code)
                val trouble = if (own) probes.localTrouble() else CheckupReason.FOREIGN_NETWORK
                when {
                    trouble != null -> missed(trouble)
                    rule.block == CheckupBlock.DEVICES -> lookAtDevices(rule, record, facts)
                    else -> lookAtForwardings(rule, record, facts)
                }
            }
            CheckupBlock.PHONE, CheckupBlock.TRACKERS -> Finding.None(Outcome.Still)
        }
        // What was learned is about that network only if the phone has stayed on it.
        return trouble(record)?.let { Finding.None(it) } ?: found
    }

    /** Why this is not surely the network of the checkup. */
    private suspend fun trouble(record: CheckupRecord): Outcome? {
        val link = atMost(CheckupRunner.LINK) { probes.link() } ?: return Outcome.Unchecked(CheckupReason.NO_ANSWER)
        when (link.kind) {
            CheckupLink.Kind.NONE -> return Outcome.Unchecked(CheckupReason.NO_WIFI)
            CheckupLink.Kind.MOBILE -> return Outcome.Unchecked(CheckupReason.MOBILE_ONLY)
            CheckupLink.Kind.WIFI, CheckupLink.Kind.CABLE -> Unit
        }
        return when (CheckupLink(link.kind, record.network).match(link)) {
            CheckupLink.Match.SAME -> null
            CheckupLink.Match.OTHER -> Outcome.OtherNetwork
            CheckupLink.Match.UNSURE -> {
                val (then, now) = record.network to link.network
                // Neither had a name: the subnet is all there is to go by.
                val alike = then?.ssid == null && now?.ssid == null && then?.subnet != null && then.subnet == now?.subnet
                if (alike) null else Outcome.Unchecked(probes.wifi().second ?: CheckupReason.NO_ANSWER)
            }
        }
    }

    private fun settled(block: CheckupBlock, facts: CheckupFacts): Finding =
        Finding.Found(CheckupRecheck.Look(facts.copy(blocks = mapOf(block to CheckupBlockState.done)), CheckupRecheck.rules(block)))

    private suspend fun lookAtConnection(facts: CheckupFacts): Finding {
        probes.page()?.let { return missed(it) }
        val seen: MutableList<TlsObservation> = Collections.synchronizedList(mutableListOf())
        atMost(CheckupRunner.CERTIFICATES) { probes.certificates { seen.add(it) } }
        val check = TlsCheck(synchronized(seen) { seen.toList() })
        return if (check.reachable >= 2) settled(CheckupBlock.CONNECTION, facts.copy(intercepted = check.intercepted)) else missed(CheckupReason.NO_ANSWER)
    }

    private suspend fun lookAtNames(facts: CheckupFacts): Finding {
        probes.page()?.let { return missed(it) }
        val seen: MutableList<DnsSubstitution?> = Collections.synchronizedList(mutableListOf())
        var invents: Boolean? = null
        val whole = atMost(CheckupRunner.NAMES) {
            coroutineScope {
                launch { invents = probes.inventsNames() }
                probes.names { seen.add(it) }
            }
        } != null
        // Half of the names may be the half that is answered rightly.
        if (!whole) return missed(CheckupReason.TIMED_OUT)
        val compared = synchronized(seen) { seen.toList() }
        if (compared.isEmpty()) return missed(CheckupReason.NO_ANSWER)
        return settled(CheckupBlock.DNS, facts.copy(substituted = compared.filterNotNull(), inventsNames = invents == true))
    }

    private suspend fun lookAtDevices(rule: CheckupRule, record: CheckupRecord, facts: CheckupFacts): Finding {
        val subjects = CheckupRecheck.action(rule, record)?.subjects.orEmpty()
        val hosts = if (rule in CheckupRecheck.ofRouter) {
            val router = probes.router(record.network) ?: return Finding.None(Outcome.Silent)
            CheckupRecheck.adopt(listOf(router), subjects(record, CheckupBlock.DEVICES))
        } else {
            subjects.zip(probes.look(subjects, record.network)).mapNotNull { (subject, host) -> host?.let { CheckupRecheck.adopt(it, subject) } }
        }
        if (hosts.isEmpty()) return Finding.None(Outcome.Silent)
        val rules = CheckupRecheck.rules(hosts)
        if (rule !in rules) return missed(CheckupReason.NO_ANSWER)
        val look = CheckupRecheck.Look(
            facts.copy(hosts = hosts, blocks = mapOf(CheckupBlock.DEVICES to CheckupBlockState.done)),
            rules,
            hosts.map { it.prints }.toSet(),
        )
        return Finding.Found(look, silent = (subjects.size - hosts.size).coerceAtLeast(0))
    }

    private suspend fun lookAtForwardings(rule: CheckupRule, record: CheckupRecord, facts: CheckupFacts): Finding {
        val found = probes.forwardings(record.network)
        if (found == null) {
            // The router is there and no longer offers to open ports: that is what turning UPnP off does. What it
            // forwards is another matter, which nobody tells now.
            if (rule != CheckupRule.ROUTER_UPNP) return missed(CheckupReason.ROUTER_SILENT)
            probes.router(record.network) ?: return Finding.None(Outcome.Silent)
            return Finding.Found(CheckupRecheck.Look(facts, setOf(CheckupRule.ROUTER_UPNP)))
        }
        val hosts = found.hosts?.let { CheckupRecheck.adopt(it, subjects(record, CheckupBlock.FORWARDING)) }
            ?: CheckupRecheck.reached(found.mappings, record)
        return settled(CheckupBlock.FORWARDING, facts.copy(forwardings = found.mappings, hosts = hosts))
    }

    private fun subjects(record: CheckupRecord, block: CheckupBlock) =
        record.actions.filter { CheckupRule.of(it.rule)?.block == block }.flatMap { it.subjects }

    companion object {
        const val TOTAL = 30_000L
    }
}
