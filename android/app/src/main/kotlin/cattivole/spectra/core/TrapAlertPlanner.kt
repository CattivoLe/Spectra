package cattivole.spectra.core

/**
 * Decides when to tell about a guest: soon after the first knock, then not more than once a minute about the same one,
 * unless it goes further than before or tries a password that means something to the person. Mirrors the planner in the iOS TrapAlerts.swift.
 */
class TrapAlertPlanner {
    /** What the guest did since the last notice. Older deeds were told already. */
    data class News(val level: TrapLevel, val ports: Set<Int>, val users: Set<String> = emptySet(), val finds: Set<TrapFind> = emptySet())

    /** A plan for the same guest replaces the one before. */
    data class Plan(val due: Long, val news: News)

    private class Record(var shown: Long? = null, var level: TrapLevel? = null, var plan: Plan? = null, var finds: Set<TrapFind> = emptySet())

    private val records = HashMap<String, Record>()

    fun note(
        guest: String, level: TrapLevel, port: Int, users: Set<String> = emptySet(), finds: Set<TrapFind> = emptySet(), now: Long,
    ): Plan {
        val record = records.getOrPut(guest) { Record() }
        record.plan?.takeIf { it.due <= now }?.let { told ->
            record.shown = told.due
            record.level = maxOf(told.news.level, record.level ?: TrapLevel.TOUCH)
            record.finds += told.news.finds
            record.plan = null
        }
        val waiting = record.plan
        val news = News(
            level = maxOf(waiting?.news?.level ?: level, level),
            ports = waiting?.news?.ports.orEmpty() + port,
            users = waiting?.news?.users.orEmpty() + users,
            finds = waiting?.news?.finds.orEmpty() + finds,
        )
        var due = now + GATHER
        val shown = record.shown
        val known = record.level
        if (shown != null && known != null && level <= known && record.finds.containsAll(finds)) due = maxOf(due, shown + PAUSE)
        if (waiting != null) due = minOf(due, waiting.due)
        return Plan(due, news).also { record.plan = it }
    }

    companion object {
        /** Long enough for a scan or the client's first words. */
        const val GATHER = 2_000L
        const val PAUSE = 60_000L
    }
}
