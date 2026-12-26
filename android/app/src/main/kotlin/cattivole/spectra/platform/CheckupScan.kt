package cattivole.spectra.platform

import cattivole.spectra.core.CheckupReason
import kotlinx.coroutines.delay

/**
 * The scan of the LAN tab, as a checkup of one network uses it: starts one, or waits for the one that is running. It
 * never starts one on a network other than the checkup's, since only about that one the user has answered.
 */
class CheckupScan(private val scanner: Scanner, private val current: suspend () -> CheckupLink) {
    interface Scanner {
        val scanning: Boolean

        /** When the last scan ended by itself; null once the list was cleared. */
        val finishedAt: Long?

        /** The subnet the last scan was of; null once the list was cleared. */
        val subnet: String?
        fun scan()
        fun stop()
    }

    private var own = false

    /** Null when a scan of [link]'s network has ended, otherwise why there is none. */
    suspend fun run(link: CheckupLink): CheckupReason? {
        // Only the subnet tells which network the scanner went to.
        val subnet = link.network?.subnet ?: return CheckupReason.NO_ANSWER
        while (true) {
            when (link.match(now())) {
                CheckupLink.Match.SAME -> Unit
                CheckupLink.Match.OTHER -> return CheckupReason.NETWORK_CHANGED
                CheckupLink.Match.UNSURE -> return CheckupReason.NO_ANSWER
            }
            val before = scanner.finishedAt
            val mine = !scanner.scanning
            own = mine
            if (mine) scanner.scan()
            // The scan may begin only after this call has given way. It looks at the network for itself, and the phone
            // may have moved since it was asked.
            var seen = false
            do {
                if (scanner.scanning && scanner.subnet != null) seen = true
                if (mine && scanner.scanning && scanner.subnet != subnet) {
                    stop()
                    return CheckupReason.NETWORK_CHANGED
                }
                delay(POLL)
            } while (scanner.scanning)
            own = false
            // The list of devices outlives a scan that was stopped; only this tells that one has ended.
            val ended = scanner.finishedAt.let { it != null && it != before }
            // The user cleared the list meanwhile, which ends the scan too.
            val cleared = seen && scanner.subnet == null
            if (!cleared && scanner.subnet != subnet) {
                // One that was already running may have begun on the network the phone was on before.
                if (!mine) continue
                if (ended) return CheckupReason.NETWORK_CHANGED
            }
            if (link.match(now()) == CheckupLink.Match.OTHER) return CheckupReason.NETWORK_CHANGED
            return if (ended) null else if (cleared) CheckupReason.NO_ANSWER else CheckupReason.STOPPED
        }
    }

    private suspend fun now(): CheckupLink? = atMost(CheckupRunner.LINK) { current() }

    /** Ends the scan [run] has started. One it only waited for goes on. */
    fun stop() {
        if (own) scanner.stop()
        own = false
    }

    private companion object {
        const val POLL = 100L
    }
}
