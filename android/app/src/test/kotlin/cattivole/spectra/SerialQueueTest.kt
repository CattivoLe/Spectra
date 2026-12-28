package cattivole.spectra

import cattivole.spectra.core.SerialQueue
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SerialQueueTest {
    private val begun = mutableListOf<String>()
    private var failures = 0
    private val queue = SerialQueue<String> { failures += 1 }

    private fun add(kind: String, step: String, begins: Boolean = true) = queue.add(kind) {
        begun += step
        begins
    }

    @Test
    fun stepsWaitForEachOther() {
        add("write", "one")
        add("write", "two")
        add("mtu", "three")
        assertEquals(listOf("one"), begun)
        assertTrue(queue.finished("write"))
        assertEquals(listOf("one", "two"), begun)
        assertTrue(queue.finished("write"))
        assertTrue(queue.finished("mtu"))
        assertEquals(listOf("one", "two", "three"), begun)
        assertNull(queue.running)
    }

    @Test
    fun anEventNobodyAskedForMovesNothing() {
        assertFalse(queue.finished("mtu"))
        add("write", "one")
        add("write", "two")
        assertFalse(queue.finished("mtu"))
        assertEquals(listOf("one"), begun)
    }

    @Test
    fun aStepThatCannotBeginEndsAll() {
        add("write", "one")
        add("write", "two", begins = false)
        add("write", "three")
        queue.finished("write")
        assertEquals(listOf("one", "two"), begun)
        assertEquals(1, failures)
        assertNull(queue.running)
    }

    /** As with a request the system would not take but which is not needed. */
    @Test
    fun aStepMayEndWhileItBegins() {
        queue.add("mtu") { queue.finished("mtu") }
        add("write", "one")
        assertEquals(listOf("one"), begun)
        assertEquals("write", queue.running)
    }
}
