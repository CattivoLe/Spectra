package cattivole.spectra.ui

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.provider.Settings
import android.text.format.DateFormat
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.NotificationsNone
import androidx.compose.material.icons.rounded.Settings
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TimeInput
import androidx.compose.material3.TimePicker
import androidx.compose.material3.TimePickerLayoutType
import androidx.compose.material3.rememberTimePickerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import cattivole.spectra.SpectraModel
import cattivole.spectra.core.CheckupReminder
import cattivole.spectra.platform.CheckupReminderDesk

/** The reminder that it is time for a checkup: on or off, how often and at what time. */
@Composable
fun CheckupRemindersScreen(model: SpectraModel, nav: Navigator) {
    model.generation
    val context = LocalContext.current
    val setting = model.reminders.setting
    var allowed by remember { mutableStateOf(CheckupReminderDesk.allowed(context)) }
    /** The user has just tried to turn it on, and it would not be seen. */
    var refused by rememberSaveable { mutableStateOf(false) }
    var choosingTime by rememberSaveable { mutableStateOf(false) }
    // Back from the system's settings.
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { allowed = CheckupReminderDesk.allowed(context) }
    val decide = {
        allowed = CheckupReminderDesk.allowed(context)
        refused = !allowed
        if (allowed) model.remind(true)
    }
    val ask = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { decide() }
    val turn = { on: Boolean ->
        when {
            !on -> {
                refused = false
                model.remind(false)
            }
            Build.VERSION.SDK_INT >= 33 && !context.maySend() -> ask.launch(Manifest.permission.POST_NOTIFICATIONS)
            else -> decide()
        }
    }
    if (choosingTime) {
        TimeDialog(setting, onDismiss = { choosingTime = false }) { hour, minute -> model.changeReminder(hour = hour, minute = minute) }
    }
    SpectraScreen(title = tr("Reminders"), onBack = nav::back) {
        card(
            key = "switch",
            footer = tr("A notification on this phone. It opens the app; a checkup does not start by itself. After a checkup the time is counted anew. After three reminders in a row without a checkup they stop until you open the app."),
            rows = buildList {
                add { ReminderSwitch(setting.on, turn) }
                if (!allowed && (setting.on || refused)) {
                    add { NoteRow(tr("Notifications are off in Settings"), warning = true) }
                    add { ActionRow(tr("Open Settings"), Icons.Rounded.Settings, onClick = { context.openNotificationSettings() }) }
                }
            },
        )
        if (!setting.on) return@SpectraScreen
        card(
            header = tr("How often"),
            key = "period",
            rows = CheckupReminder.Period.entries.map { period ->
                { PeriodRow(tr(period.text), period == setting.period) { model.changeReminder(period = period) } }
            },
        )
        card(
            key = "time",
            footer = model.reminders.next?.let { nextReminder(it.at) },
            rows = listOf { InfoRow(tr("Time"), setting.time(), valueColor = MaterialTheme.colorScheme.primary, onClick = { choosingTime = true }) },
        )
    }
}

private fun Context.maySend(): Boolean =
    ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED

private fun Context.openNotificationSettings() {
    runCatching { startActivity(CheckupReminderDesk.settings(this)) }.onFailure { runCatching { startActivity(Intent(Settings.ACTION_SETTINGS)) } }
}

@Composable
private fun ReminderSwitch(on: Boolean, onChange: (Boolean) -> Unit) {
    Row(
        Modifier.fillMaxWidth().toggleable(on, role = Role.Switch, onValueChange = onChange).heightIn(min = 52.dp).padding(horizontal = 16.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(tr("Remind me about a checkup"), Modifier.weight(1f).padding(end = 16.dp), style = MaterialTheme.typography.bodyLarge)
        Switch(checked = on, onCheckedChange = null)
    }
}

@Composable
private fun PeriodRow(text: String, chosen: Boolean, onChoose: () -> Unit) {
    ListRow(
        title = text,
        modifier = Modifier.selectable(chosen, role = Role.RadioButton, onClick = onChoose),
        titleLines = 2,
        leading = {
            if (chosen) Icon(Icons.Rounded.Check, null, tint = MaterialTheme.colorScheme.primary) else Box(Modifier.size(24.dp))
        },
    )
}

/** The system's own clock face, with 12 or 24 hours as the phone shows them. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun TimeDialog(setting: CheckupReminder, onDismiss: () -> Unit, onChoose: (hour: Int, minute: Int) -> Unit) {
    val state = rememberTimePickerState(setting.hour, setting.minute, DateFormat.is24HourFormat(LocalContext.current))
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(tr("Time")) },
        text = {
            Box(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()), contentAlignment = Alignment.Center) {
                // On its own the clock lies on its side in landscape and is wider than a dialog; a low screen has no room for it upright.
                if (LocalConfiguration.current.screenHeightDp < 480) TimeInput(state) else TimePicker(state, layoutType = TimePickerLayoutType.Vertical)
            }
        },
        confirmButton = {
            TextButton(onClick = {
                onDismiss()
                onChoose(state.hour, state.minute)
            }) { Text(tr("Done")) }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(tr("Cancel")) } },
    )
}

/** The way to the reminders, with what they are set to. */
@Composable
internal fun RemindersRow(model: SpectraModel, nav: Navigator) {
    model.generation
    ListRow(
        title = tr("Reminders"),
        subtitle = model.reminders.setting.summary(),
        titleLines = 2,
        leading = { Icon(Icons.Rounded.NotificationsNone, null, Modifier.size(22.dp), tint = MaterialTheme.colorScheme.primary) },
        trailing = { Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, null, tint = MaterialTheme.colorScheme.onSurfaceVariant) },
        onClick = nav::checkupReminders,
    )
}
