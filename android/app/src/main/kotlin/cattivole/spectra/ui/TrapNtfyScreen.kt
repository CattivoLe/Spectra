package cattivole.spectra.ui

import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.Send
import androidx.compose.material.icons.rounded.Autorenew
import androidx.compose.material.icons.rounded.Download
import androidx.compose.material.icons.rounded.NotificationsActive
import androidx.compose.material.icons.rounded.Save
import androidx.compose.material3.AlertDialog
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
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import cattivole.spectra.SpectraModel
import cattivole.spectra.core.TrapNtfy

private const val NTFY_PACKAGE = "io.heckel.ntfy"
private const val NTFY_APP = "https://play.google.com/store/apps/details?id=$NTFY_PACKAGE"

/** The way to the notices through ntfy, on the page of a trap. */
internal fun LazyListScope.trapNtfy(ntfy: TrapNtfy?, isTooOld: Boolean, onOpen: () -> Unit) {
    if (ntfy == null && !isTooOld) return
    card(
        key = "ntfy",
        footer = if (ntfy == null) tr("Needs firmware 1.16.0 or newer on the sensor.") else ntfy.takeIf { it.isOn }?.let(::ntfyProblem),
        rows = listOf { InfoRow(tr("Notices away from home"), if (ntfy?.isOn == true) tr("On") else tr("Off"), onClick = if (ntfy == null) null else onOpen) },
    )
}

private fun ntfyProblem(ntfy: TrapNtfy): String? = when (ntfy.result) {
    TrapNtfy.Result.NEVER, TrapNtfy.Result.SENDING, TrapNtfy.Result.SENT -> null
    TrapNtfy.Result.NO_SERVER -> tr("The sensor got no answer from the ntfy server. Is there internet on the trap's network?")
    TrapNtfy.Result.REFUSED -> when (ntfy.http) {
        401, 403 -> tr("The ntfy server asks for an access token or does not accept this one.")
        429 -> tr("The ntfy server takes no more messages for now: its limit is used up. The sensor will try again.")
        else -> tr("The ntfy server refused the message: HTTP %d.", ntfy.http)
    }
}

private fun open(context: Context, address: String): Boolean =
    runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(address)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }.isSuccess

/** The manifest names the package under queries: without that the system says no about an app that is there. */
private fun hasNtfy(context: Context): Boolean = runCatching { context.packageManager.getPackageInfo(NTFY_PACKAGE, 0) }.isSuccess

/** Notices through ntfy: how they are set, and what to do on the phone that should hear them. */
@Composable
fun TrapNtfyScreen(model: SpectraModel, nav: Navigator, id: String) {
    model.generation
    val context = LocalContext.current
    val traps = model.traps
    // Out of range there is nobody to change it at.
    val ntfy = traps.ntfy(id)
    LaunchedEffect(ntfy == null) { if (ntfy == null) nav.back() }
    if (ntfy == null) return
    var server by remember(ntfy.server) { mutableStateOf(ntfy.server) }
    var token by remember { mutableStateOf("") }
    var asked by remember { mutableStateOf(false) }
    var isInstalled by remember { mutableStateOf(hasNtfy(context)) }
    // Back from the store the app may be there.
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { isInstalled = hasNtfy(context) }
    if (asked) {
        AlertDialog(
            onDismissRequest = { asked = false },
            title = { Text(tr("Take a new topic?")) },
            text = { Text(tr("The old one hears nothing more. Subscribe to the new one in ntfy on every phone.")) },
            confirmButton = {
                TextButton(onClick = {
                    asked = false
                    traps.setNtfy(id, ntfy.setup().copy(topic = TrapNtfy.newTopic()))
                }) { Text(tr("New topic")) }
            },
            dismissButton = { TextButton(onClick = { asked = false }) { Text(tr("Cancel")) } },
        )
    }
    val address = TrapNtfy.server(server)
    SpectraScreen(title = tr("Notices away from home"), onBack = nav::back) {
        card(
            key = "on",
            footer = tr("ntfy is a free open service. When somebody comes to the trap and no phone of yours is near, the sensor sends a message through the internet, and the ntfy app shows it."),
            rows = listOf { SwitchRow(tr("Notices through ntfy"), ntfy.isOn) { traps.setNtfy(id, ntfy.setup().copy(isOn = it)) } },
        )
        if (ntfy.isOn) {
            card(
                header = tr("On the phone that should hear"),
                key = "subscribe",
                footer = if (isInstalled) {
                    tr("Allow ntfy notifications and subscribe to this topic. The name works like a password: whoever knows it can read the messages and send their own.")
                } else {
                    tr("Install ntfy, allow it notifications and subscribe to this topic. The name works like a password: whoever knows it can read the messages and send their own.")
                },
                rows = buildList {
                    if (!isInstalled) add { ActionRow(tr("Get the ntfy app"), Icons.Rounded.Download, onClick = { open(context, NTFY_APP) }) }
                    add { InfoRow(tr("Topic"), ntfy.topic, copyable = true) }
                    if (isInstalled) {
                        add {
                            // An app that is switched off in the settings does not open the link.
                            ActionRow(tr("Subscribe in ntfy on this phone"), Icons.Rounded.NotificationsActive, onClick = { if (!open(context, ntfy.appLink)) open(context, NTFY_APP) })
                        }
                    }
                    add { ActionRow(tr("New topic…"), Icons.Rounded.Autorenew, onClick = { asked = true }) }
                },
            )
            card(
                key = "test",
                footer = if (ntfy.waiting > 0) tr("Guests waiting to be told about: %d.", ntfy.waiting) else null,
                rows = buildList {
                    val isSending = ntfy.result == TrapNtfy.Result.SENDING
                    add { ActionRow(if (isSending) tr("Sending…") else tr("Send a test message"), Icons.AutoMirrored.Rounded.Send, onClick = { traps.testNtfy(id) }, enabled = !isSending) }
                    val problem = ntfyProblem(ntfy)
                    if (problem != null) add { NoteRow(problem, warning = true) }
                    if (ntfy.result == TrapNtfy.Result.SENT && ntfy.lastSent != null) {
                        add { NoteRow(tr("The server took the last message: %s.", dayTime(ntfy.lastSent)), warning = false) }
                    }
                },
            )
            card(
                key = "always",
                footer = tr("For two phones: one stays at home and hears the sensor, the other is away. At home you will hear about a guest twice."),
                rows = listOf { SwitchRow(tr("Also when a phone is near"), ntfy.isAlways) { traps.setNtfy(id, ntfy.setup().copy(isAlways = it)) } },
            )
            card(
                header = tr("Server"),
                key = "server",
                footer = listOfNotNull(
                    tr("Your own ntfy server fits too. For an iPhone it needs the upstream-base-url setting, or notices come hours late. The sensor keeps the topic and the token in its memory, not encrypted."),
                    if (address?.startsWith("http://") == true) tr("Without https anyone on the way can read the messages and the token.") else null,
                ).joinToString("\n"),
                rows = listOf(
                    {
                        Column(Modifier.padding(horizontal = 16.dp, vertical = 10.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                            OutlinedTextField(
                                value = server,
                                onValueChange = { server = it },
                                label = { Text(tr("Server")) },
                                placeholder = { Text(TrapNtfy.PUBLIC_SERVER) },
                                singleLine = true,
                                isError = address == null,
                                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri),
                                modifier = Modifier.fillMaxWidth(),
                            )
                            OutlinedTextField(
                                value = token,
                                onValueChange = { token = it },
                                label = { Text(tr("Access token")) },
                                placeholder = { Text(if (ntfy.hasToken && address == ntfy.server) tr("Unchanged") else tr("Not needed on ntfy.sh")) },
                                singleLine = true,
                                visualTransformation = PasswordVisualTransformation(),
                                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password),
                                modifier = Modifier.fillMaxWidth(),
                            )
                        }
                    },
                    {
                        ActionRow(
                            tr("Save"),
                            Icons.Rounded.Save,
                            onClick = {
                                if (address != null) traps.setNtfy(id, ntfy.setup().copy(server = address, token = token.trim().ifEmpty { null }))
                                token = ""
                            },
                            enabled = address != null && (address != ntfy.server || token.isNotBlank()),
                        )
                    },
                ),
            )
        }
        card(
            header = tr("What goes out"),
            key = "out",
            rows = listOf(
                { NoteRow(tr("The server sees the trap's name on the network, what the guest did, its address on your network and the port. It gets no passwords, no names tried and not the name of your Wi‑Fi."), warning = false) },
                { NoteRow(tr("ntfy does not encrypt messages end to end: its server can read them."), warning = false) },
            ),
        )
    }
}
