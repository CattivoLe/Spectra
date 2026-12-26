package cattivole.spectra.platform

import android.app.KeyguardManager
import android.content.Context
import android.os.Build
import android.provider.Settings
import cattivole.spectra.core.PhoneFacts
import java.time.LocalDate
import java.time.temporal.ChronoUnit

/** What Android tells any app about the phone's own protection. */
object PhoneSelfCheck {
    fun read(context: Context, today: LocalDate = LocalDate.now()): PhoneFacts {
        val patch = Build.VERSION.SECURITY_PATCH.ifEmpty { null }
        return PhoneFacts(
            screenLock = context.getSystemService(KeyguardManager::class.java)?.isDeviceSecure ?: true,
            patch = patch,
            patchIsOld = patch != null && isOld(patch, today),
            usbDebugging = runCatching { Settings.Global.getInt(context.contentResolver, Settings.Global.ADB_ENABLED, 0) != 0 }.getOrDefault(false),
        )
    }

    /** Older than 183 days. A date that cannot be read is not called old. */
    fun isOld(patch: String, today: LocalDate): Boolean {
        val date = runCatching { LocalDate.parse(patch) }.getOrNull() ?: return false
        return ChronoUnit.DAYS.between(date, today) > 183
    }
}
