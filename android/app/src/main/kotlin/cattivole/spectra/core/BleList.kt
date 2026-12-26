package cattivole.spectra.core

/**
 * What the radio hears and what the Bluetooth tab shows of it. The two are the same devices, except while a list the
 * user paused is on the screen and the checkup listens: that list is not to change before one's eyes, so it stands as it
 * was, and what is heard joins it once it is out of sight or scans again.
 */
class BleList {
    /** Everything the radio hears, for whomever. */
    val heard = linkedMapOf<String, BleDevice>()

    /** What the tab shows. */
    var shown: Map<String, BleDevice> = emptyMap()
        private set
    private var stands = false

    /** Whether the tab is showing, whether the user paused it there, and whether the checkup listens, whenever one of them changes. */
    fun settle(onTab: Boolean, paused: Boolean, checkupListens: Boolean) {
        if (!onTab || !paused) {
            if (!stands) return
            stands = false
            refresh()
        } else if (checkupListens && !stands) {
            stands = true
            shown = heard.mapValues { it.value.copy() }
        }
    }

    /** Shows what was heard, unless the list stands still. */
    fun refresh() {
        if (!stands) shown = heard.toMap()
    }

    fun clear() {
        heard.clear()
        shown = emptyMap()
    }
}
