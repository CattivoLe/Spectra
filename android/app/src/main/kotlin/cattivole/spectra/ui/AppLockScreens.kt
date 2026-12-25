package cattivole.spectra.ui

import android.app.Activity
import android.os.Build
import android.view.WindowManager
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.clickable
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Fingerprint
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import cattivole.spectra.SpectraModel
import cattivole.spectra.core.AppLock
import kotlinx.coroutines.launch

/** The owner check of the activity on screen; the lock itself lives in the model and outlives it. */
val LocalOwnerCheck = staticCompositionLocalOf<AppLock.Authenticator> {
    object : AppLock.Authenticator {
        override fun isAvailable() = false
        override suspend fun authenticate(reason: String) = false
    }
}

/**
 * Puts the lock around the app: the cover while it is locked, the owner's
 * prompt each time the app comes back locked, and the app's picture kept out of
 * the recent apps when asked. The screenshot demo is never locked.
 */
@Composable
fun AppLockGate(model: SpectraModel, owner: AppLock.Authenticator, activity: Activity, content: @Composable () -> Unit) {
    val lock = model.lock
    val state by lock.state.collectAsState()
    val locked = state.locked && !model.demo
    val hide = state.enabled && state.hideInRecents && !model.demo
    LaunchedEffect(hide) { hideFromRecents(activity, hide) }
    LaunchedEffect(locked, state.asks) {
        if (locked) lock.unlock(owner, tr("Unlock Spectra"))
    }
    CompositionLocalProvider(LocalOwnerCheck provides owner) {
        content()
        if (locked) {
            // A window of its own, above the app's dialogs and menus: one left open must not show through.
            Dialog(
                onDismissRequest = { activity.moveTaskToBack(true) },
                properties = DialogProperties(dismissOnClickOutside = false, usePlatformDefaultWidth = false, decorFitsSystemWindows = false),
            ) {
                val scope = rememberCoroutineScope()
                AppLockCover(busy = state.authenticating) { scope.launch { lock.unlock(owner, tr("Unlock Spectra")) } }
            }
        }
    }
}

/**
 * Android 13 and newer can leave the app out of the recent apps' pictures and nothing else. Older versions only
 * have the flag that forbids screenshots and screen recording too.
 */
private fun hideFromRecents(activity: Activity, hide: Boolean) {
    if (Build.VERSION.SDK_INT >= 33) {
        activity.setRecentsScreenshotEnabled(!hide)
    } else if (hide) {
        activity.window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
    } else {
        activity.window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
    }
}

@Composable
private fun AppLockCover(busy: Boolean, onUnlock: () -> Unit) {
    Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
        Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(16.dp)) {
                Icon(Icons.Rounded.Lock, contentDescription = null, modifier = Modifier.size(56.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                Text(tr("Spectra is locked"), style = MaterialTheme.typography.titleLarge)
                FilledTonalButton(onClick = onUnlock, enabled = !busy) {
                    Icon(Icons.Rounded.Fingerprint, contentDescription = null, modifier = Modifier.padding(end = 8.dp))
                    Text(tr("Unlock"))
                }
            }
        }
    }
}

/** The lock's settings: on or off, how soon it locks again, and the recent apps. */
@Composable
fun AppLockScreen(model: SpectraModel, onBack: () -> Unit) {
    val lock = model.lock
    val state by lock.state.collectAsState()
    val owner = LocalOwnerCheck.current
    val scope = rememberCoroutineScope()
    val available = owner.isAvailable()
    SpectraScreen(tr("App lock"), onBack = onBack) {
        card(
            key = "lock",
            footer = if (available || state.enabled) {
                tr("The lock covers the whole of Spectra. It opens with your fingerprint or face, or with the phone's screen lock.")
            } else {
                tr("No screen lock is set on this phone, so the app lock cannot be turned on.")
            },
            rows = listOf {
                LockSwitch(tr("Lock Spectra"), state.enabled, enabled = (available || state.enabled) && !state.authenticating) { wanted ->
                    scope.launch {
                        if (wanted) lock.enable(owner, tr("Turn on the app lock")) else lock.disable(owner, tr("Turn off the app lock"))
                    }
                }
            },
        )
        if (state.enabled) {
            card(
                header = tr("Lock again"),
                key = "grace",
                footer = tr("How long Spectra may stay out of sight before it asks again. A file picker, the QR scanner and the system's Wi‑Fi sheet take it off the screen too."),
                rows = AppLock.Grace.entries.map { grace ->
                    {
                        ListRow(
                            title = graceTitle(grace),
                            leading = {
                                if (state.grace == grace) Icon(Icons.Rounded.Check, null, tint = MaterialTheme.colorScheme.primary) else Box(Modifier.size(24.dp))
                            },
                            onClick = { lock.setGrace(grace) },
                        )
                    }
                },
            )
            card(
                key = "recents",
                footer = if (Build.VERSION.SDK_INT >= 33) null else tr("On this version of Android that also forbids screenshots of Spectra."),
                rows = listOf {
                    LockSwitch(tr("Hide Spectra in the recent apps"), state.hideInRecents, enabled = true) { lock.setHideInRecents(it) }
                },
            )
        }
    }
}

private fun graceTitle(grace: AppLock.Grace): String = when (grace) {
    AppLock.Grace.IMMEDIATELY -> tr("Immediately")
    AppLock.Grace.ONE_MINUTE -> tr("After a minute")
    AppLock.Grace.FIVE_MINUTES -> tr("After 5 minutes")
}

@Composable
private fun LockSwitch(title: String, checked: Boolean, enabled: Boolean, onChange: (Boolean) -> Unit) {
    Row(
        Modifier.fillMaxWidth().clickable(enabled = enabled) { onChange(!checked) }.padding(horizontal = 16.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(title, Modifier.weight(1f), style = MaterialTheme.typography.bodyLarge)
        Switch(checked = checked, onCheckedChange = onChange, enabled = enabled)
    }
}
