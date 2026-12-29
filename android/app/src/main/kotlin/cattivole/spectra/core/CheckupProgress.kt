package cattivole.spectra.core

/**
 * How far the person has come with this network since its first checkup. Pure, and in step with the iOS
 * `CheckupProgress`.
 */
data class CheckupProgress(
    val fixed: Int = 0,
    /** As many as there are to fix in the checkup. */
    val left: Int = 0,
    /** Nobody can say now: the block was not checked, or the device is away. */
    val unknown: Int = 0,
    /** When the first of them was found. Null: in this very checkup. */
    val since: Long? = null,
) {
    val found: Int get() = fixed + left + unknown

    /** Without anything put right there is no progress to speak of. */
    val isWorthShowing: Boolean get() = fixed > 0

    private enum class State { LEFT, FIXED, UNKNOWN }

    private data class Problem(
        val state: State,
        val weight: CheckupWeight,
        /** Those not yet seen without it. */
        val devices: List<List<String>>,
        val foundIn: CheckupRecord,
    )

    companion object {
        /**
         * The same trouble in its several shapes: one that gave way to another no milder is not put right. Some hide the
         * others: a folder open to guests is not also said to be open without a password.
         */
        private val families = listOf(
            setOf(CheckupRule.INTERNET_DANGER, CheckupRule.INTERNET_OPEN, CheckupRule.PORT_FORWARDS),
            setOf(CheckupRule.GUEST_SHARES, CheckupRule.DATA_SERVICES),
            setOf(CheckupRule.WIFI_OPEN, CheckupRule.WIFI_WEP, CheckupRule.WIFI_WPA1),
            setOf(CheckupRule.SUSPICIOUS_DEVICE, CheckupRule.NEW_DEVICE),
            setOf(CheckupRule.DNS_SUBSTITUTED, CheckupRule.DNS_LOCAL),
        )

        /**
         * [all] are the checkups that are kept, [current] may be among them. [isSeen] tells whether a device was on the
         * network during a checkup. A problem is one rule, whatever the number of its devices, as in the list on screen.
         */
        fun of(current: CheckupRecord, all: List<CheckupRecord>, isSeen: (CheckupRecord, List<String>) -> Boolean): CheckupProgress {
            val network = current.network?.takeIf { it.isRecognisable } ?: return CheckupProgress()
            val earlier = all.filter { old ->
                old.id != current.id && old.startedAt < current.startedAt && old.network?.let(network::isSame) == true
            }
            val problems = HashMap<CheckupRule, Problem>()
            for (record in earlier.sortedBy { it.startedAt } + current) go(record, problems) { isSeen(record, it) }
            val first = problems.values.map { it.foundIn }.minByOrNull { it.startedAt }
            fun count(state: State) = problems.values.count { it.state == state }
            return CheckupProgress(
                count(State.FIXED), count(State.LEFT), count(State.UNKNOWN),
                since = first?.takeIf { it.id != current.id }?.finishedAt,
            )
        }

        private fun go(record: CheckupRecord, problems: MutableMap<CheckupRule, Problem>, isSeen: (List<String>) -> Boolean) {
            // The devices that had the problem and are away: nobody knows about them, whatever the others show.
            val away = problems.mapValues { (_, problem) -> problem.devices.filterNot(isSeen) }
            // Put right by another look at it alone: it was there when the checkup ended.
            for (fix in record.fixed) {
                val rule = CheckupRule.of(fix.rule) ?: continue
                val weight = CheckupWeight.of(fix.weight)?.takeIf { it != CheckupWeight.TIP } ?: continue
                val rest = away[rule].orEmpty()
                problems[rule] = Problem(if (rest.isEmpty()) State.FIXED else State.UNKNOWN, weight, rest, problems[rule]?.foundIn ?: record)
            }
            val now = HashMap<CheckupRule, CheckupWeight>()
            for (action in record.actions) {
                val rule = CheckupRule.of(action.rule) ?: continue
                val weight = CheckupWeight.of(action.weight) ?: continue
                now[rule] = weight
                // Hidden, or milder because the device is trusted: it has not gone, and it is not counted either.
                if (action.hidden || weight == CheckupWeight.TIP) {
                    problems.remove(rule)
                } else {
                    val devices = action.subjects.map { it.prints } + away[rule].orEmpty()
                    problems[rule] = Problem(State.LEFT, weight, devices, problems[rule]?.foundIn ?: record)
                }
            }
            for ((rule, problem) in problems.toMap()) {
                if (problem.state == State.FIXED || rule in now) continue
                val family = families.firstOrNull { rule in it }.orEmpty()
                val rest = away[rule].orEmpty()
                when {
                    // A tag that is not heard may just have left.
                    rule.block == CheckupBlock.TRACKERS -> problems.remove(rule)
                    !record.isDone(rule.block) -> problems[rule] = problem.copy(state = State.UNKNOWN)
                    rest.isNotEmpty() -> problems[rule] = problem.copy(state = State.UNKNOWN, devices = rest)
                    // The most urgent weight is the first.
                    now.any { (other, weight) -> other in family && weight <= problem.weight } -> problems.remove(rule)
                    else -> problems[rule] = problem.copy(state = State.FIXED, devices = emptyList())
                }
            }
        }
    }
}
