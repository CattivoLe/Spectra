package cattivole.spectra

import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner
import cattivole.spectra.platform.CheckupReminderDesk
import cattivole.spectra.platform.OwnerCheck
import cattivole.spectra.platform.TrapNotices
import cattivole.spectra.ui.AppLockGate
import cattivole.spectra.ui.SpectraApp
import cattivole.spectra.ui.SpectraTheme

class MainActivity : ComponentActivity() {
    private val model: SpectraModel by viewModels()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        val ownerCheck = OwnerCheck(this)
        model.reminderTap.arrived(
            fromReminder = intent.isFromReminder,
            restored = savedInstanceState != null,
            fromRecents = intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0,
        )
        model.sensorTap.arrived(
            fromReminder = intent.has(TrapNotices.OPENED),
            restored = savedInstanceState != null,
            fromRecents = intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0,
        )
        cattivole.spectra.platform.NetworkWatcher.ensureScheduled(this)
        lifecycle.addObserver(object : DefaultLifecycleObserver {
            override fun onStart(owner: LifecycleOwner) {
                model.lock.appDidBecomeActive()
                cattivole.spectra.platform.NetworkWatcher.inForeground = true
                model.onForeground()
            }

            override fun onStop(owner: LifecycleOwner) {
                // A rotation or a fold rebuilds the screen; nobody left the app.
                if (!isChangingConfigurations) model.lock.appDidEnterBackground()
                cattivole.spectra.platform.NetworkWatcher.inForeground = false
                model.onBackground(leaving = !isChangingConfigurations)
            }
        })
        // `--ez demo true` on a debuggable build: made-up data for screenshots, see DemoMode.
        if (intent.has("demo") && applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE != 0) {
            model.startDemo()
        }
        setContent {
            SpectraTheme {
                AppLockGate(model, ownerCheck, this) {
                    SpectraApp(model)
                }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        model.reminderTap.arrived(intent.isFromReminder)
        model.sensorTap.arrived(intent.has(TrapNotices.OPENED))
        model.usb.refresh()
    }

    private val Intent.isFromReminder: Boolean get() = has(CheckupReminderDesk.OPENED)

    /** Any app may start this one, and reading extras that are broken throws; such are dropped, for whoever reads them next. */
    private fun Intent.has(mark: String): Boolean =
        runCatching { getBooleanExtra(mark, false) }.getOrElse { replaceExtras(null as Bundle?); false }
}
