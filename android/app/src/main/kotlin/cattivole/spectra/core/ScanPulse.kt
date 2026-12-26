package cattivole.spectra.core

/** Whether a scan handed over to the system really runs: Android may refuse it at once or a moment later. */
class ScanPulse {
    private var current: Any? = null

    val isRunning: Boolean get() = current != null

    /** The scan known by [token] was accepted, for now. */
    fun started(token: Any) {
        current = token
    }

    /** The system refused the scan of [token]. News about an earlier one do not matter. */
    fun refused(token: Any) {
        if (current === token) current = null
    }

    fun stopped() {
        current = null
    }
}
