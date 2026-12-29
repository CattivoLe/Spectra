package cattivole.spectra.core

/**
 * Another look at one finding of the last checkup: only the device or the setting it is about. What the look says goes
 * into that checkup. Pure, and in step with the iOS `CheckupRecheck`.
 */
object CheckupRecheck {
    /** What one look has found. */
    data class Look(
        /** Only the block that was looked at is done. The devices keep the prints they have in the checkup. */
        val facts: CheckupFacts,
        /** What the look settles; every other action stays as it was. */
        val rules: Set<CheckupRule>,
        /** The prints of the devices that were looked at and answered. Null: it was not about single devices. */
        val devices: Set<List<String>>? = null,
    )

    sealed interface Outcome {
        data object Fixed : Outcome

        /** On so many of the devices. */
        data class Partly(val fixed: Int, val of: Int) : Outcome
        data object Still : Outcome

        /** The device did not answer. That is not the same as fixed: it may be asleep. */
        data object Silent : Outcome
        data object OtherNetwork : Outcome
        data class Unchecked(val reason: CheckupReason) : Outcome
    }

    /**
     * A tag that keeps silent for half a minute may still be there, the list of devices is for the person to look
     * through, and someone else's network is not theirs to put right.
     */
    fun isPossible(rule: CheckupRule): Boolean =
        rule.block != CheckupBlock.TRACKERS && rule != CheckupRule.REVIEW_DEVICES && rule != CheckupRule.WIFI_OPEN_FOREIGN

    /** Settled by the mark the person gives the device. */
    val byMark = setOf(CheckupRule.SUSPICIOUS_DEVICE, CheckupRule.NEW_DEVICE)

    /** These are about the router and name no device. */
    val ofRouter = setOf(CheckupRule.TR069, CheckupRule.ROUTER_HTTP)

    /** An open port is all that is seen: whether there is a password behind it is not. */
    val hidesPassword = setOf(CheckupRule.CAMERA, CheckupRule.REMOTE_ACCESS, CheckupRule.DATA_SERVICES, CheckupRule.REDIS)

    fun rules(block: CheckupBlock): Set<CheckupRule> = CheckupRule.entries.filter { it.block == block && isPossible(it) }.toSet()

    /** What a look at [hosts] alone settles. */
    fun rules(hosts: List<CheckupHost>): Set<CheckupRule> =
        rules(CheckupBlock.DEVICES).filterTo(HashSet()) { rule ->
            when (rule) {
                in ofRouter -> hosts.any { it.isRouter }
                CheckupRule.GUEST_SHARES -> hosts.none { it.guestsUnknown }
                else -> true
            }
        }

    /** The hosts under the prints and names the checkup has for them, so that what is said of both can be put together. */
    fun adopt(hosts: List<CheckupHost>, subjects: List<CheckupSubject>): List<CheckupHost> {
        val result = hosts.toMutableList()
        val taken = HashSet<Int>()
        for (subject in subjects) {
            val index = CheckupRules.indexOf(subject.prints, result.map { it.prints }) ?: continue
            if (taken.add(index)) result[index] = adopt(result[index], subject)
        }
        return result
    }

    fun adopt(host: CheckupHost, subject: CheckupSubject): CheckupHost = host.copy(prints = subject.prints, name = host.name ?: subject.name)

    /** What is known of a device without looking at it. */
    fun host(subject: CheckupSubject, trust: DeviceTrust = DeviceTrust.UNKNOWN) = CheckupHost(
        ip = subject.ip.orEmpty(),
        name = subject.name,
        kind = DeviceArt.entries.firstOrNull { it.name.equals(subject.kind, ignoreCase = true) } ?: DeviceArt.UNKNOWN,
        prints = subject.prints,
        trust = trust,
    )

    /**
     * The devices the forwardings lead to, when there is no list of the network's devices. Nothing else is known of
     * them, so what was a danger stays one for as long as anything leads there.
     */
    fun reached(forwardings: List<PortMapping>, record: CheckupRecord): List<CheckupHost> {
        val met = HashSet<List<String>>()
        return listOf(CheckupRule.INTERNET_DANGER, CheckupRule.INTERNET_OPEN).flatMap { rule ->
            action(rule, record)?.subjects.orEmpty().filter { met.add(it.prints) }.map { subject ->
                val inbound = forwardings.filter { it.internalClient == subject.ip }
                val pages = if (rule == CheckupRule.INTERNET_DANGER) inbound.map { it.internalPort }.toSet() else emptySet()
                host(subject).copy(inbound = inbound, webPorts = pages)
            }
        }
    }

    fun action(rule: CheckupRule, record: CheckupRecord): CheckupAction? = record.actions.firstOrNull { it.rule == rule.code }

    /** The checkup with what the look has found in it. [isHidden] says whether an action is one the person hid. */
    fun settle(
        look: Look,
        record: CheckupRecord,
        known: CheckupKnownNetwork?,
        now: Long,
        isHidden: (CheckupAction) -> Boolean = { false },
    ): CheckupRecord {
        val found = CheckupRules.actions(look.facts, known).filter { CheckupRule.of(it.rule) in look.rules }
        val actions = mutableListOf<CheckupAction>()
        val fixes = mutableListOf<CheckupFix>()
        for (old in record.actions) {
            val rule = CheckupRule.of(old.rule)
            if (rule == null || rule !in look.rules) {
                actions.add(old)
                continue
            }
            val new = found.firstOrNull { it.rule == old.rule }
            fun fix(subjects: List<CheckupSubject>) {
                if (!old.hidden) fixes.add(CheckupFix(old.rule, old.weight, subjects, old.value, now))
            }
            if (old.subjects.isEmpty()) {
                if (new == null) fix(emptyList()) else actions.add(new.copy(hidden = staysHidden(new, old) || isHidden(new)))
                continue
            }
            val still = new?.subjects.orEmpty()
            val looked = old.subjects.filter { look.devices?.contains(it.prints) ?: true }
            val gone = looked.filter { subject ->
                // It got worse: that is no fix.
                still.none { it.prints == subject.prints } &&
                    !(rule == CheckupRule.INTERNET_OPEN && isAbout(subject, CheckupRule.INTERNET_DANGER, found))
            }
            if (gone.isNotEmpty()) fix(gone)
            val left = CheckupRules.ordered(old.subjects.filter { it !in looked } + still)
            val worst = left.firstOrNull() ?: continue
            val action = CheckupAction(old.rule, worst.weight, left, value = new?.value ?: old.value)
            actions.add(action.copy(hidden = staysHidden(action, old) || isHidden(action)))
        }
        for (new in found) if (record.actions.none { it.rule == new.rule }) actions.add(new.copy(hidden = isHidden(new)))
        return record.copy(actions = actions.sortedWith(CheckupRules.order), fixed = merged(record.fixed + fixes, actions))
    }

    private fun isAbout(subject: CheckupSubject, rule: CheckupRule, actions: List<CheckupAction>): Boolean =
        actions.firstOrNull { it.rule == rule.code }?.subjects.orEmpty().any { it.prints == subject.prints }

    /** What was hidden stays so while it is no worse and about no other device. */
    private fun staysHidden(action: CheckupAction, old: CheckupAction): Boolean {
        val weight = CheckupWeight.of(action.weight) ?: return false
        val was = CheckupWeight.of(old.weight) ?: return false
        return old.hidden && weight >= was && action.subjects.all { subject -> old.subjects.any { it.prints == subject.prints } }
    }

    /** One entry for a rule, without what has come back since. */
    private fun merged(fixes: List<CheckupFix>, actions: List<CheckupAction>): List<CheckupFix> {
        val result = LinkedHashMap<String, CheckupFix>()
        for (fix in fixes) {
            val back = actions.firstOrNull { it.rule == fix.rule }
            val left = if (back == null) fix.subjects else fix.subjects.filter { subject -> back.subjects.none { it.prints == subject.prints } }
            if (back != null && left.isEmpty()) continue
            val before = result[fix.rule]?.subjects.orEmpty()
            result[fix.rule] = (result[fix.rule] ?: fix).copy(
                subjects = before + left.filter { subject -> before.none { it.prints == subject.prints } }, at = fix.at,
            )
        }
        return result.values.toList()
    }

    /** What the look came to for [rule]. [silent] is how many of its devices did not answer. */
    fun outcome(rule: CheckupRule, before: CheckupRecord, after: CheckupRecord, silent: Int = 0): Outcome {
        val old = action(rule, before) ?: return Outcome.Fixed
        val new = action(rule, after) ?: return Outcome.Fixed
        val gone = old.subjects.count { subject -> new.subjects.none { it.prints == subject.prints } }
        return when {
            gone > 0 -> Outcome.Partly(gone, old.subjects.size)
            silent > 0 && silent >= old.subjects.size -> Outcome.Silent
            else -> Outcome.Still
        }
    }
}
