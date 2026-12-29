package cattivole.spectra.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Delete
import androidx.compose.material.icons.rounded.Edit
import androidx.compose.material.icons.rounded.MoreVert
import androidx.compose.material.icons.rounded.SettingsInputAntenna
import androidx.compose.material.icons.rounded.Shield
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import cattivole.spectra.SpectraModel
import cattivole.spectra.core.DeviceArt
import cattivole.spectra.core.RememberedSensor
import cattivole.spectra.core.SensorProtocol
import cattivole.spectra.platform.SensorLink

/** Every sensor the phone knows, and the search for one more. A single scanner is what the rest of the screen is about, and is not listed. */
internal fun LazyListScope.sensorList(
    model: SpectraModel,
    onTrap: (String) -> Unit,
    onRename: (RememberedSensor) -> Unit,
    onRemove: (RememberedSensor) -> Unit,
) {
    val link = model.link
    val roster = link.roster
    val busy = link.firmwareUpdate?.isRunning == true
    val shown = roster.sensors.size > 1 || roster.traps.isNotEmpty()
    // "Find sensor" above does the same.
    if (!shown && link.sensorId == null) return
    val found = if (link.isLookingForMore) link.discovered.filter { roster[it.address] == null } else emptyList()
    card(
        header = if (shown) tr("My sensors") else null,
        key = "sensors",
        footer = if (roster.scanners.size > 1) tr("One sensor scans at a time. Tap another one to scan with it.") else null,
        rows = buildList {
            if (shown) {
                roster.sensors.forEach { sensor ->
                    add {
                        if (sensor.isTrap) {
                            // A trap has more to it than its place on the list: it is removed on its own page.
                            TrapRow(model, sensor, onOpen = { onTrap(sensor.id) }, onRename = { onRename(sensor) })
                        } else {
                            ScannerRow(link, sensor, busy, onRename = { onRename(sensor) }, onRemove = { onRemove(sensor) })
                        }
                    }
                }
            }
            found.forEach { sensor ->
                add {
                    ListRow(
                        title = sensor.name,
                        subtitle = sensor.address,
                        monoSubtitle = true,
                        leading = { DeviceArtView(DeviceArt.BOARD, size = 40.dp) },
                        trailing = { SignalBars(sensor.rssi + 20, size = 20.dp) },
                        onClick = { link.switchTo(sensor.address, sensor.name) },
                    )
                }
            }
            add {
                if (link.isLookingForMore) {
                    Row(
                        Modifier.fillMaxWidth().padding(start = 16.dp, end = 8.dp, top = 4.dp, bottom = 4.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(14.dp),
                    ) {
                        CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
                        Text(tr("Looking for sensors nearby…"), Modifier.weight(1f), color = MaterialTheme.colorScheme.onSurfaceVariant)
                        TextButton(onClick = link::stopSearching) { Text(tr("Stop")) }
                    }
                } else {
                    ActionRow(tr("Add another sensor"), Icons.Rounded.Add, onClick = link::lookForMore, enabled = !busy)
                }
            }
        },
    )
}

@Composable
private fun ScannerRow(link: SensorLink, sensor: RememberedSensor, busy: Boolean, onRename: () -> Unit, onRemove: () -> Unit) {
    val current = sensor.id == link.sensorId
    ListRow(
        title = link.roster.name(sensor.id),
        subtitle = when {
            current && link.isConnected -> tr("Scans")
            current -> tr("Connecting…")
            else -> tr("Not connected")
        },
        leading = { IconTile(Icons.Rounded.SettingsInputAntenna, MaterialTheme.colorScheme.onSurfaceVariant) },
        trailing = {
            Row(verticalAlignment = Alignment.CenterVertically) {
                if (current) Icon(Icons.Rounded.Check, contentDescription = tr("Selected"), tint = MaterialTheme.colorScheme.primary)
                SensorMenu(onRename, onRemove = onRemove.takeUnless { current })
            }
        },
        onClick = { if (!current) link.switchTo(sensor.id, sensor.board.ifEmpty { "Spectra" }) }.takeUnless { busy },
    )
}

@Composable
private fun TrapRow(model: SpectraModel, sensor: RememberedSensor, onOpen: () -> Unit, onRename: () -> Unit) {
    val guests = model.traps.journal.visitors(sensor.id).count { !it.isOwn }
    ListRow(
        title = model.link.roster.name(sensor.id),
        subtitle = TrapState.of(model.traps, sensor.id).short,
        detail = if (guests > 0) tr("Guests: %d", guests) else null,
        leading = { IconTile(Icons.Rounded.Shield, MaterialTheme.colorScheme.primary) },
        trailing = { SensorMenu(onRename, onRemove = null) },
        onClick = onOpen,
    )
}

@Composable
private fun SensorMenu(onRename: () -> Unit, onRemove: (() -> Unit)?) {
    var open by remember { mutableStateOf(false) }
    Box {
        IconButton(onClick = { open = true }) { Icon(Icons.Rounded.MoreVert, contentDescription = tr("More")) }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            DropdownMenuItem(
                text = { Text(tr("Rename sensor…")) },
                leadingIcon = { Icon(Icons.Rounded.Edit, null) },
                onClick = {
                    open = false
                    onRename()
                },
            )
            if (onRemove != null) {
                DropdownMenuItem(
                    text = { Text(tr("Remove sensor"), color = MaterialTheme.colorScheme.error) },
                    leadingIcon = { Icon(Icons.Rounded.Delete, null, tint = MaterialTheme.colorScheme.error) },
                    onClick = {
                        open = false
                        onRemove()
                    },
                )
            }
        }
    }
}

@Composable
internal fun RenameSensorDialog(sensor: RememberedSensor, onDismiss: () -> Unit, onSave: (String) -> Unit) {
    var name by remember { mutableStateOf(sensor.title.orEmpty()) }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(tr("Sensor name")) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(tr("Boards of a kind have the same name. Give this one its own, such as the place where it lies."))
                OutlinedTextField(
                    value = name,
                    onValueChange = { name = it },
                    placeholder = { Text(sensor.board) },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        },
        confirmButton = { TextButton(onClick = { onSave(name) }) { Text(tr("Save")) } },
        dismissButton = { TextButton(onClick = onDismiss) { Text(tr("Cancel")) } },
    )
}

/** Offered to a scanner: the same board can stand guard instead. */
internal fun LazyListScope.trapOffer(link: SensorLink, isRefused: (String) -> Boolean, onSetup: (String) -> Unit) {
    val info = link.info ?: return
    val id = link.sensorId ?: return
    if (link.state !is SensorLink.State.Connected || link.firmwareUpdate?.isRunning == true) return
    val able = info.proto >= SensorProtocol.ROLE_VERSION
    card(
        header = tr("Trap"),
        key = "trap-offer",
        footer = if (able && isRefused(id)) {
            tr("The sensor did not take the settings and goes on scanning.")
        } else if (able) {
            tr("The sensor pretends to be a storage, a camera or a server on your network and tells you who tries to get in. It does not scan meanwhile: it has one radio.")
        } else {
            tr("Needs firmware 1.15.0 or newer on the sensor.")
        },
        rows = listOf { ActionRow(tr("Set as a trap…"), Icons.Rounded.Shield, onClick = { onSetup(id) }, enabled = able) },
    )
}
