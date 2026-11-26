package cattivole.spectra

import cattivole.spectra.core.AppLock
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.yield
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class AppLockTest {
    private class Memory(
        override var enabled: Boolean = false,
        override var graceSeconds: Int? = null,
        override var hideInRecents: Boolean? = null,
    ) : AppLock.Settings

    private class Owner(var accepts: Boolean = true, var available: Boolean = true) : AppLock.Authenticator {
        val reasons = mutableListOf<String>()

        override fun isAvailable() = available

        override suspend fun authenticate(reason: String): Boolean {
            reasons += reason
            return accepts
        }
    }

    private var clock = 1_000_000L

    private fun lock(settings: Memory = Memory()) = AppLock(settings) { clock }

    private fun leaveFor(lock: AppLock, seconds: Int) {
        lock.appDidEnterBackground()
        clock += seconds * 1000L
        lock.appDidBecomeActive()
    }

    @Test
    fun offUntilTurnedOnAndTheOwnerIsAskedFirst() = runBlocking {
        val settings = Memory()
        val lock = lock(settings)
        assertFalse(lock.state.value.enabled)
        assertFalse(lock.state.value.locked)

        assertFalse(lock.enable(Owner(accepts = false), "on"))
        assertFalse(settings.enabled)
        // Without a screen lock there is nothing to open it with, so it does not turn on, and nobody is asked.
        val bare = Owner(available = false)
        assertFalse(lock.enable(bare, "on"))
        assertTrue(bare.reasons.isEmpty())

        val owner = Owner()
        assertTrue(lock.enable(owner, "on"))
        assertEquals(listOf("on"), owner.reasons)
        assertTrue(settings.enabled)
        assertTrue(lock.state.value.enabled)
        // Turning it on does not lock the app under the user's hands.
        assertFalse(lock.state.value.locked)
    }

    @Test
    fun aColdStartWithTheLockOnOpensLocked() = runBlocking {
        val lock = lock(Memory(enabled = true))
        assertTrue(lock.state.value.locked)
        lock.unlock(Owner(accepts = false), "open")
        assertTrue(lock.state.value.locked)
        lock.unlock(Owner(), "open")
        assertFalse(lock.state.value.locked)
        assertFalse(lock.state.value.authenticating)
    }

    @Test
    fun itLocksAgainOnlyAfterTheGraceTime() {
        val lock = lock(Memory(enabled = true))
        runBlocking { lock.unlock(Owner(), "open") }
        assertEquals(AppLock.Grace.ONE_MINUTE, lock.state.value.grace)
        leaveFor(lock, 59)
        assertFalse(lock.state.value.locked)
        leaveFor(lock, 60)
        assertTrue(lock.state.value.locked)

        runBlocking { lock.unlock(Owner(), "open") }
        lock.setGrace(AppLock.Grace.IMMEDIATELY)
        leaveFor(lock, 0)
        assertTrue(lock.state.value.locked)
    }

    @Test
    fun comingBackWithoutHavingLeftDoesNotLock() {
        val lock = lock(Memory(enabled = true, graceSeconds = 0))
        runBlocking { lock.unlock(Owner(), "open") }
        // A rotation rebuilds the screen: it is shown again, but the app was never told it left.
        lock.appDidBecomeActive()
        assertFalse(lock.state.value.locked)
        // And one leave counts once.
        leaveFor(lock, 5)
        runBlocking { lock.unlock(Owner(), "open") }
        lock.appDidBecomeActive()
        assertFalse(lock.state.value.locked)
    }

    @Test
    fun aLockThatIsOffNeverLocks() {
        val lock = lock(Memory(graceSeconds = 0))
        leaveFor(lock, 600)
        assertFalse(lock.state.value.locked)
        assertEquals(0, lock.state.value.asks)
    }

    @Test
    fun eachReturnToALockedAppAsksAgain() {
        val lock = lock(Memory(enabled = true, graceSeconds = 0))
        assertEquals(0, lock.state.value.asks)
        leaveFor(lock, 3)
        assertEquals(1, lock.state.value.asks)
        runBlocking { lock.unlock(Owner(), "open") }
        leaveFor(lock, 3)
        assertTrue(lock.state.value.locked)
        assertEquals(2, lock.state.value.asks)
    }

    @Test
    fun theOwnerCheckTakingTheScreenIsNotALeave() = runBlocking {
        val lock = lock(Memory(enabled = true, graceSeconds = 0))
        lock.unlock(Owner(), "open")
        // Turning the lock off on an old Android opens the system's own screen over the app.
        val answer = CompletableDeferred<Boolean>()
        val owner = object : AppLock.Authenticator {
            override fun isAvailable() = true
            override suspend fun authenticate(reason: String) = answer.await()
        }
        val turningOff = async { lock.disable(owner, "off") }
        yield()
        assertTrue(lock.state.value.authenticating)
        leaveFor(lock, 20)
        assertFalse(lock.state.value.locked)
        assertEquals(0, lock.state.value.asks)
        // A second check cannot start over the first.
        assertFalse(lock.enable(Owner(), "on"))
        answer.complete(true)
        assertTrue(turningOff.await())
        assertFalse(lock.state.value.enabled)
        assertFalse(lock.state.value.authenticating)
    }

    @Test
    fun onlyTheOwnerTurnsItOff() = runBlocking {
        val settings = Memory(enabled = true)
        val lock = lock(settings)
        assertFalse(lock.disable(Owner(accepts = false), "off"))
        assertTrue(settings.enabled)
        assertTrue(lock.state.value.locked)
        assertTrue(lock.disable(Owner(), "off"))
        assertFalse(settings.enabled)
        assertFalse(lock.state.value.locked)
        // The next start is open.
        assertFalse(lock(settings).state.value.locked)
    }

    @Test
    fun aPhoneWithoutAScreenLockIsNotShutForGood() = runBlocking {
        // The lock was on, then the screen lock was taken off the phone (or the settings came from another phone).
        val settings = Memory(enabled = true)
        val lock = lock(settings)
        val bare = Owner(accepts = false, available = false)
        lock.unlock(bare, "open")
        assertFalse(lock.state.value.locked)
        assertTrue(lock.disable(bare, "off"))
        assertFalse(settings.enabled)
        assertTrue(bare.reasons.isEmpty())
    }

    @Test
    fun choicesAreKept() {
        val settings = Memory()
        val lock = lock(settings)
        assertTrue(lock.state.value.hideInRecents)
        lock.setGrace(AppLock.Grace.FIVE_MINUTES)
        lock.setHideInRecents(false)
        assertEquals(300, settings.graceSeconds)
        assertEquals(false, settings.hideInRecents)
        val again = lock(settings)
        assertEquals(AppLock.Grace.FIVE_MINUTES, again.state.value.grace)
        assertFalse(again.state.value.hideInRecents)
        // A number no choice stands for falls back to the default.
        assertEquals(AppLock.DEFAULT_GRACE, lock(Memory(graceSeconds = 17)).state.value.grace)
    }

    @Test
    fun aCheckThatBreaksOffLeavesNoCheckBehind() = runBlocking {
        val lock = lock(Memory(enabled = true))
        val broken = object : AppLock.Authenticator {
            override fun isAvailable() = true
            override suspend fun authenticate(reason: String): Boolean = error("the prompt went away")
        }
        runCatching { lock.unlock(broken, "open") }
        assertFalse(lock.state.value.authenticating)
        assertTrue(lock.state.value.locked)
        lock.unlock(Owner(), "open")
        assertFalse(lock.state.value.locked)
    }
}
