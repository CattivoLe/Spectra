package cattivole.spectra.core

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update

/**
 * The lock of the whole app: fingerprint, face or the phone's screen lock. It
 * guards against someone who picked up the unlocked phone; what is sensitive on
 * disk is sealed apart from it (see [KeyGuard]). Mirrors the iOS `AppLock`.
 *
 * The owner is checked by an [Authenticator] handed to each call, because the
 * check needs the screen the user is looking at and the lock outlives it.
 */
class AppLock(private val settings: Settings, private val now: () -> Long = System::currentTimeMillis) {
    /** How long the app may stay out of sight before it locks again. */
    enum class Grace(val seconds: Int) { IMMEDIATELY(0), ONE_MINUTE(60), FIVE_MINUTES(300) }

    /** Kept between launches: a settings file in the app, plain fields in tests. */
    interface Settings {
        var enabled: Boolean

        /** Null until the user picked one. */
        var graceSeconds: Int?

        /** Null until the user chose. */
        var hideInRecents: Boolean?
    }

    /** Asks the phone's owner to prove it is them. */
    interface Authenticator {
        /** False when the phone has no screen lock, so there is nothing to check against. */
        fun isAvailable(): Boolean

        suspend fun authenticate(reason: String): Boolean
    }

    data class State(
        val enabled: Boolean,
        val locked: Boolean,
        val authenticating: Boolean,
        val grace: Grace,
        /** Keep the app's picture out of the list of recent apps. */
        val hideInRecents: Boolean,
        /** Goes up each time the app comes back locked: the moment to ask for the owner again. */
        val asks: Int,
    )

    private val _state = MutableStateFlow(
        State(
            enabled = settings.enabled,
            locked = settings.enabled, // a cold start with the lock on opens locked
            authenticating = false,
            grace = Grace.entries.firstOrNull { it.seconds == settings.graceSeconds } ?: DEFAULT_GRACE,
            hideInRecents = settings.hideInRecents ?: true,
            asks = 0,
        ),
    )
    val state: StateFlow<State> = _state.asStateFlow()

    private var backgroundedAt: Long? = null

    fun setGrace(grace: Grace) {
        settings.graceSeconds = grace.seconds
        _state.update { it.copy(grace = grace) }
    }

    fun setHideInRecents(hide: Boolean) {
        settings.hideInRecents = hide
        _state.update { it.copy(hideInRecents = hide) }
    }

    /** The app left the screen. Not for a rotation or a fold: the screen is rebuilt then, nobody left. */
    fun appDidEnterBackground() {
        backgroundedAt = now()
    }

    fun appDidBecomeActive() {
        val left = backgroundedAt
        backgroundedAt = null
        val current = _state.value
        // The owner check itself may take the app off the screen for a moment; that is not a leave.
        if (!current.enabled || current.authenticating) return
        if (current.locked) {
            _state.update { it.copy(asks = it.asks + 1) }
        } else if (left != null && now() - left >= current.grace.seconds * 1000L) {
            _state.update { it.copy(locked = true, asks = it.asks + 1) }
        }
    }

    /**
     * A phone whose screen lock was taken off has nothing to check the owner against, and taking it off needed
     * the screen lock itself; the app opens there instead of staying shut for good.
     */
    suspend fun unlock(owner: Authenticator, reason: String) {
        if (!_state.value.locked) return
        if (!owner.isAvailable() || checked(owner, reason)) _state.update { it.copy(locked = false) }
    }

    /** Turns the lock on. The owner is checked first, so that what is turned on can be opened again. */
    suspend fun enable(owner: Authenticator, reason: String): Boolean {
        if (!owner.isAvailable() || !checked(owner, reason)) return false
        settings.enabled = true
        _state.update { it.copy(enabled = true) }
        return true
    }

    /** Only the owner turns the lock off. */
    suspend fun disable(owner: Authenticator, reason: String): Boolean {
        if (owner.isAvailable() && !checked(owner, reason)) return false
        settings.enabled = false
        _state.update { it.copy(enabled = false, locked = false) }
        return true
    }

    /** One check at a time; a second request while one is on the screen is refused. */
    private suspend fun checked(owner: Authenticator, reason: String): Boolean {
        if (_state.value.authenticating) return false
        _state.update { it.copy(authenticating = true) }
        return try {
            owner.authenticate(reason)
        } finally {
            _state.update { it.copy(authenticating = false) }
        }
    }

    companion object {
        /**
         * A minute, where the iPhone app locks at once: on Android a file picker, the QR scanner, the share sheet
         * and the system's Wi-Fi sheet each take the app off the screen, and coming back from one would ask again.
         */
        val DEFAULT_GRACE = Grace.ONE_MINUTE
    }
}
