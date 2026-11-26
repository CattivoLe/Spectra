package cattivole.spectra.platform

import android.app.Activity
import android.app.KeyguardManager
import android.content.Context
import android.content.SharedPreferences
import android.hardware.biometrics.BiometricManager
import android.hardware.biometrics.BiometricPrompt
import android.os.Build
import android.os.CancellationSignal
import androidx.activity.ComponentActivity
import androidx.activity.result.contract.ActivityResultContracts
import androidx.annotation.RequiresApi
import cattivole.spectra.core.AppLock
import kotlin.coroutines.resume
import kotlinx.coroutines.CancellableContinuation
import kotlinx.coroutines.suspendCancellableCoroutine

/**
 * Asks for the phone's owner with the system's own prompt: fingerprint or
 * face, with the screen lock (PIN, pattern, password) as the way in when those
 * fail or are not set up. Android 10 and newer show it over the app; older
 * versions have no such prompt with a screen-lock fallback, so they open the
 * system's "confirm your screen lock" screen instead.
 *
 * Create it in `onCreate`: the older path registers for an activity result.
 */
class OwnerCheck(private val activity: ComponentActivity) : AppLock.Authenticator {
    private val keyguard = activity.getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager
    private var waiting: CancellableContinuation<Boolean>? = null
    private val screenLock = activity.registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        val asked = waiting
        waiting = null
        if (asked?.isActive == true) asked.resume(result.resultCode == Activity.RESULT_OK)
    }

    override fun isAvailable(): Boolean = keyguard.isDeviceSecure

    override suspend fun authenticate(reason: String): Boolean {
        if (!isAvailable()) return false
        return if (Build.VERSION.SDK_INT >= 29) prompt(reason) else confirmScreenLock(reason)
    }

    @RequiresApi(29)
    private suspend fun prompt(reason: String): Boolean = suspendCancellableCoroutine { asked ->
        val cancel = CancellationSignal()
        val builder = BiometricPrompt.Builder(activity).setTitle(reason)
        if (Build.VERSION.SDK_INT >= 30) {
            builder.setAllowedAuthenticators(BiometricManager.Authenticators.BIOMETRIC_WEAK or BiometricManager.Authenticators.DEVICE_CREDENTIAL)
        } else {
            @Suppress("DEPRECATION")
            builder.setDeviceCredentialAllowed(true)
        }
        asked.invokeOnCancellation { cancel.cancel() }
        runCatching {
            builder.build().authenticate(cancel, activity.mainExecutor, object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult?) {
                    if (asked.isActive) asked.resume(true)
                }

                // Closed by the user, too many tries, or taken away by the system. A single finger that did not
                // match is `onAuthenticationFailed`, and the prompt stays up for another try.
                override fun onAuthenticationError(errorCode: Int, errString: CharSequence?) {
                    if (asked.isActive) asked.resume(false)
                }
            })
        }.onFailure { if (asked.isActive) asked.resume(false) }
    }

    private suspend fun confirmScreenLock(reason: String): Boolean = suspendCancellableCoroutine { asked ->
        @Suppress("DEPRECATION")
        val intent = keyguard.createConfirmDeviceCredentialIntent(reason, null)
        if (intent == null || waiting != null) {
            asked.resume(false)
            return@suspendCancellableCoroutine
        }
        waiting = asked
        runCatching { screenLock.launch(intent) }.onFailure {
            waiting = null
            if (asked.isActive) asked.resume(false)
        }
    }
}

/** The lock's choices, in the app's own settings file. */
class AppLockPrefs(private val prefs: SharedPreferences) : AppLock.Settings {
    override var enabled: Boolean
        get() = prefs.getBoolean(ENABLED, false)
        set(value) = prefs.edit().putBoolean(ENABLED, value).apply()

    override var graceSeconds: Int?
        get() = if (prefs.contains(GRACE)) prefs.getInt(GRACE, 0) else null
        set(value) = prefs.edit().apply { if (value == null) remove(GRACE) else putInt(GRACE, value) }.apply()

    /**
     * Before Android 13 the only way to keep the app out of the recent apps is the flag that also forbids
     * screenshots, so there it is off until the user asks for it.
     */
    override var hideInRecents: Boolean?
        get() = if (prefs.contains(HIDE)) prefs.getBoolean(HIDE, false) else if (Build.VERSION.SDK_INT >= 33) null else false
        set(value) = prefs.edit().apply { if (value == null) remove(HIDE) else putBoolean(HIDE, value) }.apply()

    private companion object {
        const val ENABLED = "lock.enabled"
        const val GRACE = "lock.grace"
        const val HIDE = "lock.hideInRecents"
    }
}
