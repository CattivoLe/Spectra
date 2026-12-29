package cattivole.spectra.ui

import android.content.Context
import android.content.Intent
import android.provider.Settings
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Delete
import androidx.compose.material.icons.rounded.Settings
import androidx.compose.material.icons.rounded.Share
import androidx.compose.material.icons.rounded.VerifiedUser
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import cattivole.spectra.SpectraModel
import cattivole.spectra.core.TrapBait
import cattivole.spectra.core.TrapCheck
import cattivole.spectra.core.TrapStatus

/** The check on the page of a trap: the phone knocks by itself. */
internal fun LazyListScope.trapCheck(context: Context, status: TrapStatus, check: TrapCheck?, onCheck: () -> Unit) = card(
    key = "check",
    footer = tr("This phone knocks at the trap itself, and a notice should come. It stays among the guests as this phone."),
    rows = buildList {
        add {
            ActionRow(tr("Check the trap"), Icons.Rounded.VerifiedUser, onClick = onCheck, enabled = check?.isRunning != true && TrapCheck.port(status) != null)
        }
        if (check != null) add { NoteRow(checkText(check, status.ssid), warning = check.ordinal > TrapCheck.PASSED.ordinal) }
        if (check == TrapCheck.PASSED_SILENT) {
            add {
                ActionRow(tr("Open Settings"), Icons.Rounded.Settings, onClick = {
                    context.startActivity(
                        Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                    )
                })
            }
        }
    },
)

private fun checkText(check: TrapCheck, ssid: String): String = when (check) {
    TrapCheck.KNOCKING -> tr("Knocking at the trap…")
    TrapCheck.WAITING -> tr("Waiting for the sensor to tell…")
    TrapCheck.PASSED -> tr("It works: the trap answered, the sensor told, and a notice was sent.")
    TrapCheck.PASSED_SILENT -> tr("The trap works, but notifications are off for Spectra: you will not hear about guests.")
    TrapCheck.NO_ANSWER -> tr("The trap did not answer. Is this phone on the network “%s”? Some routers also keep devices apart.", ssid)
    TrapCheck.NOT_TOLD -> tr("The trap answered, but the sensor did not tell over Bluetooth. Come closer to it and try again.")
}

internal fun LazyListScope.trapBaits(baits: List<TrapBait>, onNew: () -> Unit, onOpen: (TrapBait) -> Unit) = card(
    header = tr("Baits"),
    key = "baits",
    footer = tr("A file with a made-up password to this trap. Put it where nobody should look: on a computer, in a cloud, in notes. If somebody tries the password here, the file has been read."),
    rows = buildList {
        baits.forEach { bait -> add { ListRow(title = bait.place, subtitle = baitState(bait), alert = bait.taken != null, onClick = { onOpen(bait) }) } }
        add { ActionRow(tr("New bait…"), Icons.Rounded.Add, onClick = onNew) }
    },
)

private fun baitState(bait: TrapBait): String = bait.taken?.let { tr("Taken: %s", dayTime(it)) } ?: tr("Nobody has tried it")

@Composable
internal fun NewBaitDialog(onDismiss: () -> Unit, onCreate: (String) -> Unit) {
    var place by remember { mutableStateOf("") }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(tr("New bait")) },
        text = {
            OutlinedTextField(
                value = place,
                onValueChange = { place = it },
                placeholder = { Text(tr("Work laptop")) },
                supportingText = { Text(tr("Where will you put it? This is how you will tell which file was read.")) },
                singleLine = true,
                modifier = Modifier.fillMaxWidth(),
            )
        },
        confirmButton = { TextButton(onClick = { onCreate(place.trim()) }, enabled = place.isNotBlank()) { Text(tr("Create")) } },
        dismissButton = { TextButton(onClick = onDismiss) { Text(tr("Cancel")) } },
    )
}

/** One bait: the file to leave, and whether somebody has read it. */
@Composable
fun TrapBaitScreen(model: SpectraModel, nav: Navigator, id: String, baitId: String) {
    model.generation
    val context = LocalContext.current
    val bait = model.traps.journal.baits.firstOrNull { it.id == baitId }
    val status = model.traps.journal.status(id)
    var asked by remember { mutableStateOf(false) }
    LaunchedEffect(bait == null || status == null) { if (bait == null || status == null) nav.back() }
    if (bait == null || status == null) return
    if (asked) {
        AlertDialog(
            onDismissRequest = { asked = false },
            title = { Text(tr("Delete this bait?")) },
            text = { Text(tr("Its password will no longer be recognized. The file itself stays where you put it.")) },
            confirmButton = {
                TextButton(onClick = {
                    asked = false
                    model.traps.removeBait(baitId)
                }) { Text(tr("Delete bait"), color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = { TextButton(onClick = { asked = false }) { Text(tr("Cancel")) } },
        )
    }
    val file = bait.file(status)
    SpectraScreen(title = bait.place, onBack = nav::back) {
        card(key = "state", rows = listOf { ListRow(title = baitState(bait), alert = bait.taken != null) })
        card(
            header = file.name,
            key = "file",
            footer = tr("Give the sensor a fixed address in the router's settings: otherwise the address in the file may stop leading to the trap."),
            rows = listOf(
                {
                    SelectionContainer {
                        Text(file.text.trim(), Modifier.fillMaxWidth().padding(16.dp), fontFamily = FontFamily.Monospace, style = MaterialTheme.typography.bodyMedium)
                    }
                },
                { ActionRow(tr("Share the file"), Icons.Rounded.Share, onClick = { shareTextFile(context, file.name, file.text) }) },
            ),
        )
        card(
            key = "delete",
            rows = listOf { ActionRow(tr("Delete bait"), Icons.Rounded.Delete, onClick = { asked = true }, tint = MaterialTheme.colorScheme.error) },
        )
    }
}
