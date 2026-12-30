package cattivole.spectra.ui

import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.CleaningServices
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Link
import androidx.compose.material.icons.rounded.PhonelinkErase
import androidx.compose.material.icons.rounded.PhonelinkSetup
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import cattivole.spectra.core.SensorHandshake
import cattivole.spectra.core.SensorPhones

/** What is asked before the phones of a sensor are changed. */
internal enum class PhonesQuestion { ADD, FORGET, ERASE }

/** Who may connect to the sensor, for a sensor that chooses (protocol v14). */
internal fun LazyListScope.phonesCard(phones: SensorPhones, ask: (PhonesQuestion) -> Unit) = card(
    header = tr("Phones"),
    key = "phones",
    footer = tr("The sensor obeys only paired phones. If you lose the phone, hold the BOOT button on the board (G0 on a Cardputer) for 5 seconds and let go: that erases the sensor."),
    rows = buildList {
        add { InfoRow(tr("Paired phones"), "${phones.count}") }
        add { ActionRow(tr("Add a phone…"), Icons.Rounded.PhonelinkSetup, onClick = { ask(PhonesQuestion.ADD) }, enabled = phones.count < phones.max) }
        if (phones.count > 1) {
            add { ActionRow(tr("Forget the other phones"), Icons.Rounded.PhonelinkErase, onClick = { ask(PhonesQuestion.FORGET) }) }
        }
        add {
            ActionRow(tr("Erase sensor…"), Icons.Rounded.CleaningServices, onClick = { ask(PhonesQuestion.ERASE) }, tint = MaterialTheme.colorScheme.error)
        }
    },
)

@Composable
internal fun PhonesDialog(question: PhonesQuestion, onDismiss: () -> Unit, onConfirm: () -> Unit) {
    val (title, text, action) = when (question) {
        PhonesQuestion.ADD -> Triple(
            tr("Add a phone?"),
            tr("For two minutes this phone leaves the sensor alone. On the other one open Spectra, tap Find sensor and choose it."),
            tr("Wait for another phone"),
        )
        PhonesQuestion.FORGET -> Triple(tr("Forget the other phones?"), null, tr("Forget the other phones"))
        PhonesQuestion.ERASE -> Triple(
            tr("Erase this sensor?"),
            tr("It forgets all phones, passwords and records, and the next phone to connect owns it. To use it with this phone again, unpair it in the Bluetooth settings first."),
            tr("Erase sensor"),
        )
    }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(title) },
        text = text?.let { { Text(it) } },
        confirmButton = {
            TextButton(onClick = onConfirm) {
                Text(action, color = if (question == PhonesQuestion.ADD) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.error)
            }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(tr("Cancel")) } },
    )
}

/** The sensor waits for another phone, and this one keeps away from it. */
internal fun LazyListScope.addingCard(until: Long, stop: () -> Unit) = card(
    key = "adding-phone",
    footer = tr("On the other phone open Spectra, tap Find sensor and choose this one. When it is paired, disconnect it there: the sensor talks to one phone at a time."),
    rows = listOf(
        {
            val left = ((until - rememberNow(1_000)) / 1000).coerceAtLeast(0)
            InfoRow(tr("Waiting for another phone"), "%d:%02d".format(left / 60, left % 60))
        },
        { ActionRow(tr("Stop waiting"), Icons.Rounded.Close, onClick = stop) },
    ),
)

/** Why the sensor was let go of, and what to do. */
internal fun LazyListScope.refusalCard(name: String, reason: SensorHandshake.Refusal, retry: () -> Unit, pairAnew: () -> Unit) = card(
    header = name,
    key = "refusal",
    rows = listOf(
        { NoteRow(refusalText(reason), warning = true) },
        {
            if (reason.asksToPairAnew) {
                ActionRow(tr("Pair anew"), Icons.Rounded.Link, onClick = pairAnew)
            } else {
                ActionRow(tr("Try again"), Icons.Rounded.Refresh, onClick = retry)
            }
        },
    ),
)

internal fun refusalText(reason: SensorHandshake.Refusal): String = when (reason) {
    SensorHandshake.Refusal.FOREIGN ->
        tr("This sensor belongs to another phone. On that phone open the sensor and tap Add a phone. If it is your sensor and that phone is gone, hold the BOOT button on the board (G0 on a Cardputer) for 5 seconds and let go: that erases the sensor.")
    SensorHandshake.Refusal.CHANGED ->
        tr("This is not the sensor the phone was paired with, or it was erased since. If you erased or flashed it yourself, tap Pair anew.")
    SensorHandshake.Refusal.NOT_PAIRED ->
        tr("The phone and the sensor did not pair. Try again and agree when the phone asks. If the sensor has a screen, type in the code it shows.")
    SensorHandshake.Refusal.FORGOTTEN ->
        tr("The sensor does not know this phone any more. If you erased it yourself, unpair it in the Bluetooth settings, then tap Pair anew.")
}
