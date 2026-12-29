package cattivole.spectra.core

/**
 * What a Bluetooth link has still to do, one step at a time: Android drops an operation that is asked for while another
 * is under way. Each step has a [K] by which its end is told from other events: the system also reports what nobody asked
 * for, such as a new MTU.
 */
class SerialQueue<K>(
    /** A step could not even begin: the link is not worth keeping. */
    private val onFailure: () -> Unit,
) {
    private class Step<K>(val kind: K, val start: () -> Boolean)

    private val steps = ArrayDeque<Step<K>>()

    /** What is under way now. */
    var running: K? = null
        private set

    fun add(kind: K, start: () -> Boolean) {
        steps.addLast(Step(kind, start))
        next()
    }

    /** The end of a step. False when it was not the one under way. */
    fun finished(kind: K): Boolean {
        if (running != kind) return false
        running = null
        next()
        return true
    }

    fun clear() {
        steps.clear()
        running = null
    }

    private fun next() {
        if (running != null) return
        val step = steps.removeFirstOrNull() ?: return
        running = step.kind
        if (!step.start()) {
            clear()
            onFailure()
        }
    }
}
