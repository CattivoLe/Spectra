package cattivole.spectra.ui

import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.draw.drawBehind
import androidx.compose.runtime.remember
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.ContentCopy
import androidx.compose.material.icons.rounded.ArrowOutward
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.border
import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.background
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.material.icons.rounded.PlayCircle
import cattivole.spectra.core.AuthMode
import cattivole.spectra.core.CheckupHost
import cattivole.spectra.core.CheckupWeight
import cattivole.spectra.core.DangerScale
import cattivole.spectra.core.asksForAction
import cattivole.spectra.core.riskWeight
import cattivole.spectra.core.standing
import cattivole.spectra.core.streamAddress
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Bookmark
import androidx.compose.material.icons.rounded.BookmarkBorder
import androidx.compose.material.icons.rounded.CheckBox
import androidx.compose.material.icons.rounded.CheckBoxOutlineBlank
import androidx.compose.material.icons.rounded.DeleteSweep
import androidx.compose.material.icons.rounded.Edit
import androidx.compose.material.icons.rounded.RestartAlt
import androidx.compose.material.icons.rounded.Verified
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.TextButton
import cattivole.spectra.core.DeviceLabel
import cattivole.spectra.core.KnownVulnerability
import cattivole.spectra.core.VulnAnswer
import cattivole.spectra.core.VulnFailure
import cattivole.spectra.core.DeviceTrust
import cattivole.spectra.core.RiskFinding
import cattivole.spectra.core.art
import cattivole.spectra.core.needsAttention
import cattivole.spectra.core.riskFindings
import cattivole.spectra.core.serviceName
import androidx.compose.material.icons.rounded.Lan
import androidx.compose.material.icons.automirrored.rounded.ManageSearch
import androidx.compose.material.icons.rounded.MoreVert
import androidx.compose.material.icons.rounded.OpenInBrowser
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.SearchOff
import androidx.compose.material.icons.rounded.Stop
import androidx.compose.material.icons.rounded.VpnLock
import androidx.compose.material.icons.rounded.WifiOff
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import cattivole.spectra.SpectraModel
import cattivole.spectra.core.DiscoveredPort
import cattivole.spectra.core.LanDevice
import cattivole.spectra.core.NotableDevice
import androidx.compose.material.icons.rounded.PowerSettingsNew
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.runtime.rememberCoroutineScope
import cattivole.spectra.core.FindingSign
import cattivole.spectra.core.weight
import cattivole.spectra.core.weightOfPort
import kotlinx.coroutines.launch
import cattivole.spectra.core.MacAddress
import cattivole.spectra.core.WakeOnLan
import cattivole.spectra.core.WakeResult
import cattivole.spectra.core.mayBeSamsungTv
import cattivole.spectra.core.LanHelp
import cattivole.spectra.core.VulnQuery
import cattivole.spectra.core.canWake
import cattivole.spectra.core.sign
import cattivole.spectra.core.webAddress

private const val LAN_HELD_BY_VPN = "The VPN that is on takes the local network into its tunnel and does not let apps go around it, so devices here cannot be reached. Turn the VPN off, let it bypass the local network, or leave Spectra out of it in the VPN app."

/** The finding's explanation in the reader's words, with its list filled in. */
internal fun RiskFinding.shownDetail(): String =
    if (detailArg == null) tr(detail) else tr(detail, detailArg)

/** The scanner reports its phase in English with numbers in it; this puts it in the reader's words. */
internal fun lanPhase(text: String): String {
    Regex("""Looking for (\d+) addresses""").matchEntire(text)?.let { return tr("Looking for %s addresses", it.groupValues[1]) }
    Regex("""Checking (\d+) hosts""").matchEntire(text)?.let { return tr("Checking %s hosts", it.groupValues[1]) }
    Regex("""(\d+) devices""").matchEntire(text)?.let { return tr("Devices: %s", it.groupValues[1]) }
    return tr(text)
}

@Composable
fun LanScreen(model: SpectraModel, nav: Navigator) {
    model.generation
    val lan = model.lan
    var query by rememberSaveable { mutableStateOf("") }
    var menu by rememberSaveable { mutableStateOf(false) }
    val context = LocalContext.current
    val watchNotice = LocalNotify.current
    val askNotifications = androidx.activity.compose.rememberLauncherForActivityResult(
        androidx.activity.result.contract.ActivityResultContracts.RequestPermission(),
    ) {}
    var confirmForget by rememberSaveable { mutableStateOf(false) }
    val hideTrusted = model.hideTrustedHosts
    val needle = query.trim()
    val visible = lan.devices.filter { device ->
        if (hideTrusted && needle.isEmpty() && device.trust == DeviceTrust.TRUSTED) return@filter false
        needle.isEmpty() || device.matches(needle, device.shownKinds())
    }
    val (atRisk, others) = visible.partition { it.needsAttention }
    val top = rememberScreenTop()
    // Not by watching the scan: one also begins by itself when the network changes.
    val scan = {
        top.raise()
        lan.scan()
    }
    SpectraScreen(
        title = "LAN",
        top = top,
        actions = {
            if (lan.devices.isNotEmpty()) {
                AskAssistantButton(model, nav, subject = { cattivole.spectra.assistant.CardSubject.Lan })
            }
            HistoryButton(nav, cattivole.spectra.core.HistoryArea.LAN)
            Box {
                IconButton(onClick = { menu = true }) { Icon(Icons.Rounded.MoreVert, contentDescription = tr("Options")) }
                DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                    DropdownMenuItem(
                        text = { Text(if (lan.scanning) tr("Stop") else tr("Scan now")) },
                        leadingIcon = { Icon(if (lan.scanning) Icons.Rounded.Stop else Icons.Rounded.Refresh, null) },
                        enabled = lan.scanning || !lan.noNetwork,
                        onClick = {
                            if (lan.scanning) lan.stop() else scan()
                            menu = false
                        },
                    )
                    DropdownMenuItem(
                        text = { Text(tr("Web interfaces")) },
                        leadingIcon = { Icon(Icons.Rounded.BookmarkBorder, null) },
                        onClick = {
                            menu = false
                            nav.webLinks()
                        },
                    )
                    DropdownMenuItem(
                        text = { Text(tr("Notify about new devices")) },
                        leadingIcon = { Icon(if (model.notifyNewDevices) Icons.Rounded.CheckBox else Icons.Rounded.CheckBoxOutlineBlank, null) },
                        onClick = {
                            model.notifyNewDevices = !model.notifyNewDevices
                            if (model.notifyNewDevices && android.os.Build.VERSION.SDK_INT >= 33 &&
                                !cattivole.spectra.platform.NewDeviceNotifier.allowed(context)
                            ) {
                                askNotifications.launch(android.Manifest.permission.POST_NOTIFICATIONS)
                            }
                        },
                    )
                    DropdownMenuItem(
                        text = { Text(tr("Watch this network in the background")) },
                        leadingIcon = { Icon(if (model.watchingNetwork) Icons.Rounded.CheckBox else Icons.Rounded.CheckBoxOutlineBlank, null) },
                        onClick = {
                            menu = false
                            val turningOn = !model.watchingNetwork
                            model.watchNetwork(turningOn) { problem ->
                                watchNotice(
                                    problem ?: if (turningOn) {
                                        tr("Watching this network: about once an hour it is scanned in the background, and a new device gets a notification.")
                                    } else {
                                        tr("The network is no longer watched.")
                                    },
                                )
                            }
                            if (turningOn && android.os.Build.VERSION.SDK_INT >= 33 &&
                                !cattivole.spectra.platform.NewDeviceNotifier.allowed(context)
                            ) {
                                askNotifications.launch(android.Manifest.permission.POST_NOTIFICATIONS)
                            }
                        },
                    )
                    DropdownMenuItem(
                        text = { Text(tr("Hide trusted devices")) },
                        leadingIcon = { Icon(if (hideTrusted) Icons.Rounded.CheckBox else Icons.Rounded.CheckBoxOutlineBlank, null) },
                        onClick = { model.hideTrustedHosts = !hideTrusted },
                    )
                    if (lan.hasBaseline) {
                        DropdownMenuItem(
                            text = { Text(tr("Forget known devices")) },
                            leadingIcon = { Icon(Icons.Rounded.RestartAlt, null) },
                            enabled = !lan.scanning,
                            onClick = {
                                confirmForget = true
                                menu = false
                            },
                        )
                    }
                    if (lan.devices.isNotEmpty()) {
                        HorizontalDivider()
                        DropdownMenuItem(
                            text = { Text(tr("Clear list")) },
                            leadingIcon = { Icon(Icons.Rounded.DeleteSweep, null) },
                            onClick = {
                                lan.clear()
                                menu = false
                            },
                        )
                    }
                }
            }
        },
        refreshing = false,
        onRefresh = { if (!lan.scanning) lan.scan() },
        searchQuery = query.takeIf { lan.devices.isNotEmpty() },
        onSearchChange = if (lan.devices.isNotEmpty()) {
            { query = it }
        } else {
            null
        },
        searchPlaceholder = tr("IP, name or MAC"),
        overlay = {
            when {
                lan.devices.isEmpty() && !lan.scanning && lan.noNetwork && lan.ipv6Only -> EmptyState(
                    Icons.Rounded.Lan,
                    tr("IPv6-only network"),
                    tr("This Wi-Fi gives the phone no IPv4 address. The device scan walks an IPv4 subnet, so there is nothing to sweep here. Connection, speed and link checks on the Internet tab still work."),
                    action = tr("Scan again"),
                    onAction = lan::scan,
                )
                lan.devices.isEmpty() && !lan.scanning && lan.noNetwork -> EmptyState(
                    Icons.Rounded.WifiOff,
                    tr("No Wi-Fi"),
                    tr("Connect to a Wi-Fi network to scan devices on it."),
                    action = tr("Try again"),
                    onAction = lan::scan,
                )
                lan.devices.isEmpty() && !lan.scanning && lan.heldByVpn -> EmptyState(
                    Icons.Rounded.VpnLock,
                    tr("Held by the VPN"),
                    tr(LAN_HELD_BY_VPN),
                    action = tr("Try again"),
                    onAction = lan::scan,
                )
                lan.devices.isEmpty() && !lan.scanning -> EmptyState(
                    Icons.Rounded.Lan,
                    tr("Local network"),
                    tr("Find devices, their hardware addresses and open ports on the network this phone is on."),
                    action = tr("Scan"),
                    onAction = lan::scan,
                )
                visible.isEmpty() && needle.isNotEmpty() -> EmptyState(Icons.Rounded.SearchOff, tr("No results"), tr("Nothing matches “%s”.", needle))
            }
        },
    ) {
        item(key = "status") {
            ChipRow(Modifier.padding(bottom = 4.dp)) {
                val info = lan.subnet
                StatusChip(
                    icon = Icons.Rounded.Lan,
                    title = when {
                        lan.scanning -> tr("Scanning…")
                        lan.noNetwork && lan.ipv6Only -> tr("IPv6 only")
                        lan.noNetwork -> tr("No Wi-Fi")
                        lan.heldByVpn -> tr("Held by the VPN")
                        info != null -> info.localIp
                        else -> "LAN"
                    },
                    detail = when {
                        lan.scanning -> lanPhase(lan.progress)
                        lan.noNetwork && lan.ipv6Only -> tr("No IPv4 to scan")
                        lan.noNetwork -> tr("Join a network")
                        lan.heldByVpn -> tr("Not scanned")
                        info != null -> listOfNotNull("/${info.prefixLength}", info.gateway?.let { tr("gateway %s", it) }, lan.lastScanDate?.let { ago(it) })
                            .joinToString(" · ")
                        else -> tr("Tap to scan")
                    },
                    busy = lan.scanning,
                    onClick = { if (lan.scanning) lan.stop() else scan() },
                )
            }
        }
        if ((lan.scanning || lan.devices.isNotEmpty()) && needle.isEmpty()) {
            item(key = "scene", contentType = "scene") {
                LanScene(lan.devices, lan.scanning, Modifier.padding(top = 4.dp)) { nav.host(it) }
            }
        }
        val webLinks = model.webLinks
        if (webLinks.links.isNotEmpty() && needle.isEmpty()) {
            // Shown before any scan, since opening a kept page needs none.
            card(key = "web-links", rows = listOf {
                ListRow(
                    title = tr("Web interfaces"),
                    subtitle = webLinks.titles.joinToString(", "),
                    subtitleLines = 1,
                    leading = { IconTile(Icons.Rounded.Bookmark, MaterialTheme.colorScheme.primary) },
                    trailing = {
                        Text("${webLinks.links.size}", style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    },
                    onClick = nav::webLinks,
                )
            })
        }
        if (lan.scanning) {
            card(key = "progress", rows = listOf { ProgressRow(lanPhase(lan.progress), lan.fraction) })
        }
        if (lan.heldByVpn && !lan.scanning && lan.devices.isNotEmpty()) {
            card(key = "held-by-vpn", rows = listOf { NoteRow(tr(LAN_HELD_BY_VPN), warning = true) })
        }
        if (model.onOpenWifi) {
            card(key = "open-wifi", header = tr("Open Wi-Fi"), rows = listOf {
                NoteRow(
                    tr("This network has no password. Anyone nearby can join it and read traffic that is not encrypted."),
                    DangerScale.wifi(AuthMode(0), model.isOwnCurrentWifi) ?: CheckupWeight.SOON,
                )
            })
        }
        if (lan.widePrefix) {
            card(key = "wide", rows = listOf { NoteRow(tr("The prefix is wider than /20, so only the local /24 is walked."), warning = false) })
        }
        if (!lan.scanning && lan.devices.isNotEmpty() && needle.isEmpty() && lan.devices.none { it.riskWeight.asksForAction }) {
            card(key = "risk", rows = listOf {
                ListRow(
                    title = tr("No risky services found"),
                    titleLines = 2,
                    subtitle = tr("Open ports were checked against known weak services."),
                    leading = { IconTile(FindingSign.FINE.icon, FindingSign.FINE.color()) },
                )
            })
        }
        val fresh = atRisk.count { it.isNew }
        cardSection(
            atRisk,
            header = tr("Need attention"),
            headerTrailing = if (fresh == 0) {
                null
            } else {
                { Text(tr("new: %d", fresh), style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.onSurfaceVariant) }
            },
            key = { it.ipAddress },
            sectionKey = "attention",
            dividerInset = 74.dp,
        ) { device -> DeviceRow(device, onClick = { nav.host(device.ipAddress) }) }
        cardSection(
            others,
            header = if (atRisk.isEmpty()) tr("Devices: %d", others.size) else tr("Other devices"),
            key = { it.ipAddress },
            sectionKey = "devices",
            dividerInset = 74.dp,
        ) { device -> DeviceRow(device, onClick = { nav.host(device.ipAddress) }) }
        if (visible.isNotEmpty() && lan.lastVerdict?.isBaseline == true) {
            item(key = "baseline") {
                SectionFooter(tr("First scan of this network. Devices that show up in later scans will be marked New."))
            }
        }
    }
    if (confirmForget) {
        AlertDialog(
            onDismissRequest = { confirmForget = false },
            title = { Text(tr("Forget known devices?")) },
            text = { Text(tr("The next scan of this network becomes the baseline: nothing in it is marked New.")) },
            confirmButton = {
                TextButton(onClick = {
                    lan.forgetKnownHosts()
                    confirmForget = false
                }) { Text(tr("Forget")) }
            },
            dismissButton = { TextButton(onClick = { confirmForget = false }) { Text(tr("Cancel")) } },
        )
    }
}

/** Name, verdict and note for one host. */
/** The stream address, editable, then opened in a player or copied. */
@Composable
private fun StreamAddressDialog(address: String, onChange: (String) -> Unit, onDismiss: () -> Unit) {
    val context = LocalContext.current
    val notify = LocalNotify.current
    val copy = rememberCopier()
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(tr("Stream address")) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text(tr("Edit the path if the camera needs one (e.g. /cam, /live)."))
                OutlinedTextField(
                    value = address,
                    onValueChange = onChange,
                    singleLine = true,
                    placeholder = { Text("rtsp://…") },
                    keyboardOptions = androidx.compose.foundation.text.KeyboardOptions(
                        keyboardType = androidx.compose.ui.text.input.KeyboardType.Uri,
                        autoCorrectEnabled = false,
                    ),
                    textStyle = MaterialTheme.typography.bodyMedium.copy(fontFamily = androidx.compose.ui.text.font.FontFamily.Monospace),
                )
            }
        },
        confirmButton = {
            TextButton(onClick = {
                onDismiss()
                try {
                    context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(address.trim())))
                } catch (_: android.content.ActivityNotFoundException) {
                    // Android has no player for rtsp:// or rtmp:// of its own.
                    copy(tr("Stream address"), address.trim())
                    notify(tr("No app here opens %s links. Install a player such as VLC; the address is copied.", address.substringBefore("://")))
                } catch (_: Exception) {
                }
            }) { Text(tr("Open stream")) }
        },
        dismissButton = {
            Row {
                TextButton(onClick = {
                    copy(tr("Stream address"), address.trim())
                    onDismiss()
                }) { Text(tr("Copy")) }
                TextButton(onClick = onDismiss) { Text(tr("Cancel")) }
            }
        },
    )
}

@Composable
private fun LabelDialog(device: LanDevice, wakeAddress: MacAddress?, onSave: (DeviceLabel) -> Unit, onDismiss: () -> Unit) {
    var name by rememberSaveable { mutableStateOf(device.customName.orEmpty()) }
    var note by rememberSaveable { mutableStateOf(device.note.orEmpty()) }
    var trust by rememberSaveable { mutableStateOf(device.trust) }
    var wake by rememberSaveable { mutableStateOf(wakeAddress?.text.orEmpty()) }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(tr("Name and trust")) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                OutlinedTextField(name, { name = it }, label = { Text(tr("Name")) }, singleLine = true, modifier = Modifier.fillMaxWidth())
                ChipRow(contentPadding = androidx.compose.foundation.layout.PaddingValues(0.dp)) {
                    DeviceTrust.entries.forEach { option ->
                        ToggleChip(tr(option.label), trust == option, { trust = option })
                    }
                }
                OutlinedTextField(note, { note = it }, label = { Text(tr("Note")) }, minLines = 2, modifier = Modifier.fillMaxWidth())
                if (!device.isGateway && !device.isLocalDevice) {
                    WakeAddressField(wake, { wake = it }, label = tr("MAC address to wake it by"))
                }
                Text(
                    tr("Kept on this phone. The device is found again by its hardware address or name."),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        },
        confirmButton = {
            val address = WakeOnLan.parse(wake)
            TextButton(onClick = { onSave(DeviceLabel(name, trust, note, address)) }, enabled = address != null || wake.isBlank()) { Text(tr("Save")) }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(tr("Cancel")) } },
    )
}

@Composable
private fun WakeAddressField(text: String, onChange: (String) -> Unit, label: String) {
    OutlinedTextField(
        text,
        onChange,
        label = { Text(label) },
        placeholder = { Text("AA:BB:CC:DD:EE:FF") },
        singleLine = true,
        // Not while it is still being typed.
        isError = text.length >= 17 && WakeOnLan.parse(text) == null,
        keyboardOptions = KeyboardOptions(
            capitalization = KeyboardCapitalization.Characters,
            autoCorrectEnabled = false,
            keyboardType = KeyboardType.Ascii,
        ),
        textStyle = MaterialTheme.typography.bodyLarge.copy(fontFamily = FontFamily.Monospace),
        modifier = Modifier.fillMaxWidth(),
    )
}

/** Asks for the address to wake a computer by: the phone is rarely allowed to learn it. */
@Composable
private fun WakeAddressDialog(known: MacAddress?, onWake: (MacAddress) -> Unit, onDismiss: () -> Unit) {
    var text by rememberSaveable { mutableStateOf(known?.text.orEmpty()) }
    val address = WakeOnLan.parse(text)
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(tr("Computer's MAC address")) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(tr("Phones are rarely allowed to read it. Look in the computer's network settings, and take the address of the cable connection if it has one."))
                WakeAddressField(text, { text = it }, label = tr("MAC address"))
            }
        },
        confirmButton = { TextButton(onClick = { address?.let(onWake) }, enabled = address != null) { Text(tr("Wake##device")) } },
        dismissButton = { TextButton(onClick = onDismiss) { Text(tr("Cancel")) } },
    )
}

/** Why the address is not there yet, and what would help the sensor find it. */
@Composable
private fun SensorHelpRow(help: LanHelp.Progress, onAsk: () -> Unit, onPassword: (String) -> Unit) {
    val trouble = (help as? LanHelp.Progress.Failed)?.trouble
    Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(tr("MAC address"))
        Text(help.words(), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        val network = when (trouble) {
            is LanHelp.Trouble.NeedsPassword -> trouble.ssid
            is LanHelp.Trouble.JoinFailed -> trouble.ssid
            else -> null
        }
        network?.let { name -> TextButton(onClick = { onPassword(name) }) { Text(tr("Give the sensor the password")) } }
        if (help != LanHelp.Progress.Asking) TextButton(onClick = onAsk) { Text(tr("Ask the sensor again")) }
    }
}

private fun LanHelp.Progress.words(): String = when (this) {
    LanHelp.Progress.Asking -> tr("The sensor is finding it…")
    LanHelp.Progress.Answered -> tr("The sensor asked, but got no address it could trust.")
    is LanHelp.Progress.Failed -> when (val why = trouble) {
        LanHelp.Trouble.OldFirmware -> tr("The sensor could find it, but its firmware is too old. Install the new one on the Sensor screen.")
        is LanHelp.Trouble.NeedsPassword -> if (why.ssid != null) {
            tr("The sensor could find it, but it is not on “%s” and does not have the password.", why.ssid)
        } else {
            tr("The sensor could find it, but it is not on this Wi-Fi, and the app does not know the network's name.")
        }
        is LanHelp.Trouble.JoinFailed -> tr("The sensor could not join “%s”. Check its password. A board without 5 GHz needs a 2.4 GHz network.", why.ssid)
        LanHelp.Trouble.Elsewhere -> tr("The sensor could find it, but it is on another network.")
        LanHelp.Trouble.NoSensor, LanHelp.Trouble.NoAnswer -> tr("The sensor did not answer. Ask it again in a minute.")
    }
}

/** Never says that the computer woke up: nothing answers the packet. */
private fun WakeResult.words(): String = when (this) {
    WakeResult.SENT -> tr("The wake-up packet is sent. There is never a reply to it, and the device wakes only if Wake-on-LAN is turned on in its settings. Scan the network in a minute to see whether it answers.")
    WakeResult.DIRECT -> tr("The wake-up packet went only to the device's last address: this phone may not send it to the whole network. It can wake a sleeping device, but hardly one that is switched off. There is never a reply, and Wake-on-LAN has to be turned on in the device's settings.")
    WakeResult.DIRECT_SENSOR_ELSEWHERE -> tr("The wake-up packet went only to the device's last address. The sensor can send it to the whole network, but it is not on this Wi-Fi. There is never a reply, and Wake-on-LAN has to be turned on in the device's settings.")
    WakeResult.SENSOR -> tr("The sensor sent the wake-up packet to the whole network. There is never a reply to it, and the device wakes only if Wake-on-LAN is turned on in its settings. Scan the network in a minute to see whether it answers.")
    WakeResult.AWAY -> tr("Not sent: this phone is not on the device's network. Join it and try again.")
    WakeResult.HELD_BY_VPN -> tr(LAN_HELD_BY_VPN)
    WakeResult.FAILED, WakeResult.NEEDS_ADDRESS -> tr("Not sent. Check the Wi-Fi connection and try again.")
    WakeResult.TV_TURNED_ON -> tr("The TV turned on.")
    WakeResult.TV_STAYS_OFF -> tr("The TV took the command but stayed off.")
    WakeResult.TV_IS_ON -> tr("The TV is already on.")
    WakeResult.TV_ALLOWED -> tr("Done. From now on this button turns the TV on.")
    WakeResult.TV_REFUSED -> tr("The TV did not give permission. Try again and choose Allow on its screen. If it does not ask, allow Spectra in the TV's list of connected devices.")
    WakeResult.TV_NEEDS_PERMISSION -> tr("The TV is on standby and does not know Spectra yet. Turn it on with its remote, press this button again and choose Allow on the TV's screen. This is needed once.")
}

private const val VULNERABILITIES_SHOWN = 3

private fun VulnFailure.words(): String = when (this) {
    VulnFailure.LIMITED -> tr("The database limits how often it is asked. Try again in half a minute.")
    VulnFailure.OFFLINE -> tr("No answer: check the internet connection.")
    VulnFailure.UNREADABLE -> tr("The database's answer could not be read.")
}

/** «Entries: 12 · used in real attacks: 1 · rated high: 7». */
internal fun vulnerabilityCount(answer: VulnAnswer): String {
    if (answer.total <= 0) return tr("No entries. That is not proof there are none.")
    return listOfNotNull(
        tr("Entries: %d", answer.total),
        if (answer.exploited > 0) tr("used in real attacks: %d", answer.exploited) else null,
        if (answer.serious > 0) tr("rated high: %d", answer.serious) else null,
    ).joinToString(" · ")
}

/** What was asked and how much there is. */
@Composable
private fun VulnerabilityAnswerRow(answer: VulnAnswer) {
    ListRow(
        title = answer.query.label,
        subtitleContent = {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                answer.weight?.let { FindingMark(it.sign, size = 15.dp, label = it.title()) }
                Text(
                    vulnerabilityCount(answer),
                    style = MaterialTheme.typography.bodyMedium,
                    color = answer.weight.color(),
                )
            }
        },
    )
}

/** One entry; a tap opens its page at the NVD. [ofModel]: found by the model's name, not by a program's version. */
@Composable
private fun VulnerabilityRow(item: KnownVulnerability, ofModel: Boolean, onOpen: () -> Unit) {
    val weight = DangerScale.vulnerability(item.severity, item.exploited, ofModel)
    val marks = listOfNotNull(item.rated ?: tr("not rated"), item.year, if (item.exploited) tr("used in real attacks") else null)
    ListRow(
        title = item.id,
        subtitleContent = {
            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                val words = marks.joinToString(" · ")
                val spoken = "${weight.title()}, $words"
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                    FindingMark(weight.sign, size = 14.dp)
                    Text(words, Modifier.semantics { contentDescription = spoken }, style = MaterialTheme.typography.labelMedium, color = weight.color())
                }
                Text(
                    item.summary,
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 4,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        },
        onClick = onOpen,
    )
}

/** The sign of its level, then the words. */
@Composable
private fun FindingRow(finding: RiskFinding) {
    val spoken = finding.weight.title()
    Row(
        Modifier.fillMaxWidth().semantics(mergeDescendants = true) { stateDescription = spoken }.padding(horizontal = 16.dp, vertical = 12.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        FindingMark(finding.weight.sign, Modifier.padding(top = 3.dp), size = 18.dp)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            SideOrUnder(
                main = { Text(tr(finding.title), style = MaterialTheme.typography.bodyLarge, fontWeight = FontWeight.SemiBold) },
                aside = finding.ports.joinToString(", ").takeIf { it.isNotEmpty() }?.let { ports ->
                    {
                        Text(
                            ports,
                            style = MaterialTheme.typography.bodyMedium.merge(Tabular),
                            fontWeight = FontWeight.Medium,
                            color = finding.weight.color(),
                        )
                    }
                },
            )
            Text(finding.shownDetail(), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

/**
 * One host: its drawing, its name and address, and the worst thing its open ports say. The hardware address
 * and the ports are on the device's own screen.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun DeviceRow(device: LanDevice, onClick: () -> Unit) {
    WithCopyMenu(
        listOfNotNull(
            CopyItem(tr("Copy IP"), "IP", device.ipAddress),
            device.macAddress?.let { CopyItem(tr("Copy MAC"), "MAC", it.text) },
        ),
    ) { open ->
        Row(
            Modifier
                .fillMaxWidth()
                .combinedClickable(onClick = onClick, onLongClick = open)
                .heightIn(min = 64.dp)
                .padding(horizontal = 16.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            DeviceArtView(device.art)
            val finding = device.riskFindings.firstOrNull()?.takeIf { it.weight.asksForAction }
            SideOrUnder(
                Modifier.weight(1f),
                main = { DeviceTitle(device) },
                aside = finding?.let { { RiskReason(tr(it.title), it.weight) } },
            )
        }
    }
}

/** One line each, unless the person reads at a large size: there text wraps instead of being cut. */
@Composable
internal fun rowLines(): Int = if (LocalDensity.current.fontScale >= 1.3f) Int.MAX_VALUE else 1

@Composable
private fun DeviceTitle(device: LanDevice) {
    val lines = rowLines()
    val name = @Composable { modifier: Modifier ->
        Text(
            device.displayName,
            style = MaterialTheme.typography.bodyLarge,
            fontWeight = FontWeight.SemiBold,
            maxLines = lines,
            overflow = TextOverflow.Ellipsis,
            modifier = modifier,
        )
    }
    Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
        if (lines == 1) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(7.dp)) {
                name(Modifier.weight(1f, fill = false))
                DeviceMarks(device)
            }
        } else {
            name(Modifier)
            DeviceMarks(device)
        }
        val subtitle = device.whatAndWhere()
        if (subtitle.isNotEmpty()) {
            Text(
                subtitle,
                style = MaterialTheme.typography.bodyMedium.merge(Tabular),
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = lines,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

@Composable
private fun DeviceMarks(device: LanDevice) {
    if (device.isLocalDevice) Mark(tr("This device"))
    if (device.isNew) Mark(tr("New"), device.standing.takeIf { device.trust == DeviceTrust.UNKNOWN })
    when (device.trust) {
        DeviceTrust.TRUSTED -> Icon(
            Icons.Rounded.Verified,
            contentDescription = tr("Trusted"),
            tint = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.size(14.dp),
        )
        DeviceTrust.SUSPICIOUS -> Mark(tr("Suspicious"), device.standing)
        DeviceTrust.UNKNOWN -> Unit
    }
}

/** What the screens call this kind of device, in the reader's language. */
private fun LanDevice.shownKinds(): List<String> = listOfNotNull(tr("Gateway").takeIf { isGateway }, notable?.let { tr(it.title) })

/** What a host is and where it is on the network. */
private fun LanDevice.whatAndWhere(): String = listOfNotNull(
    if (isGateway) {
        tr("Gateway")
    } else if (notable == NotableDevice.CAMERA) {
        tr("Camera")
    } else {
        (identity.manufacturer ?: manufacturer ?: identity.operatingSystem)?.takeUnless { displayName.contains(it, true) }
    },
    ipAddress.takeIf { it != displayName },
).joinToString(" · ")

@Composable
fun LanDetail(model: SpectraModel, nav: Navigator, ip: String, entryId: String?) {
    model.generation
    val lan = model.lan
    val entry = entryId?.let { model.history.entry(it) }
    val device = if (entryId != null) entry?.host(ip) else lan.devices.firstOrNull { it.ipAddress == ip }
    if (device == null) {
        SpectraScreen(ip, onBack = nav::back, overlay = {
            EmptyState(Icons.Rounded.Lan, tr("Device cleared"), tr("It is not in this scan. Run the LAN scan again."))
        }) {}
        return
    }
    val snapshot = entryId != null
    val context = LocalContext.current
    var editing by rememberSaveable { mutableStateOf(false) }
    /** The question whose every entry is shown, not only the worst few. */
    var allEntries by rememberSaveable { mutableStateOf<String?>(null) }
    /** A stream address shown for editing before it opens: cameras often want a path such as /live. */
    var editableStream by rememberSaveable { mutableStateOf<String?>(null) }
    editableStream?.let { address ->
        StreamAddressDialog(
            address,
            onChange = { editableStream = it },
            onDismiss = { editableStream = null },
        )
    }
    if (!snapshot) lan.labels.apply(device)
    val openPage = { address: String ->
        runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(address))) }
        Unit
    }
    /** The one the user typed goes first: it may be the address of the cable, which no scan over Wi-Fi shows. */
    val typedAddress = lan.labels.label(device)?.wakeAddress
    val wakeAddress = typedAddress ?: device.macAddress
    var askingAddress by rememberSaveable { mutableStateOf(false) }
    var waking by remember { mutableStateOf(false) }
    var woken by rememberSaveable { mutableStateOf<WakeResult?>(null) }
    val scope = rememberCoroutineScope()
    val wake = { address: MacAddress? ->
        waking = true
        woken = null
        scope.launch {
            try {
                val outcome = lan.wake(device, address)
                if (outcome == WakeResult.NEEDS_ADDRESS) askingAddress = true else woken = outcome
            } finally {
                waking = false
            }
        }
        Unit
    }
    /** The network the sensor is being given the password of. */
    var sensorPasswordFor by rememberSaveable { mutableStateOf<String?>(null) }
    sensorPasswordFor?.let { name ->
        NetworkEditor(
            initial = name to model.link.knownPassword(name).orEmpty(),
            onDismiss = { sensorPasswordFor = null },
            onSave = { ssid, password ->
                sensorPasswordFor = null
                model.link.saveNetwork(ssid, password)
                lan.askSensorAgain()
            },
        )
    }
    if (askingAddress) {
        WakeAddressDialog(
            wakeAddress,
            onWake = {
                askingAddress = false
                if (it != wakeAddress) lan.setWakeAddress(device, it)
                wake(it)
            },
            onDismiss = { askingAddress = false },
        )
    }
    if (editing) {
        LabelDialog(
            device,
            typedAddress,
            onSave = {
                lan.setLabel(device, it)
                model.followWebLinks()
                editing = false
            },
            onDismiss = { editing = false },
        )
    }
    val top = rememberScreenTop()
    SpectraScreen(
        title = device.ipAddress,
        top = top,
        subtitle = if (snapshot) entry?.let { tr("Saved %s", dateTime(it.savedAt)) } else null,
        onBack = nav::back,
        actions = {
            if (!snapshot) {
                AskAssistantButton(model, nav, subject = { cattivole.spectra.assistant.CardSubject.Host(device.ipAddress) })
                IconButton(onClick = { editing = true }) { Icon(Icons.Rounded.Edit, contentDescription = tr("Name and trust")) }
            }
        },
    ) {
        item(key = "hero") {
            DeviceHero(
                device,
                onOpenPage = device.mainPage()?.let { { openPage(it) } },
                onOpenStream = device.openPorts.firstNotNullOfOrNull { device.streamAddress(it.number) }?.let { { editableStream = it } },
                onScan = if (snapshot) null else ({ lan.scanHostPorts(ip) }),
                busy = lan.scanning || device.portScanFraction != null,
                onWake = if (device.canWake(typedAddress)) ({ if (wakeAddress != null || device.mayBeSamsungTv) wake(wakeAddress) else askingAddress = true }) else null,
                waking = waking,
                tvIsAsking = lan.tvIsAsking,
                woken = woken,
                onChangeAddress = { askingAddress = true },
            )
        }
        // Only once the ports were scanned: "nothing found" means little before that.
        if (device.portsScanned) {
            val findings = device.riskFindings
            cardSection(
                findings.ifEmpty { listOf(null) },
                header = tr("Security"),
                sectionKey = "risk",
                headerTrailing = device.riskWeight?.let {
                    {
                        Text(
                            it.title(),
                            style = MaterialTheme.typography.titleSmall,
                            color = it.color(),
                        )
                    }
                },
                footer = tr("Judged from the open ports alone. Nothing was logged in to or tested."),
                dividerInset = 46.dp,
            ) { finding ->
                if (finding != null) {
                    FindingRow(finding)
                } else {
                    ListRow(
                        title = if (device.openPorts.isEmpty()) tr("No open ports, nothing to assess.") else tr("No known risks on the open ports."),
                        titleLines = 2,
                        leading = { FindingMark(FindingSign.FINE, size = 22.dp) },
                    )
                }
            }
        }
        val table = device.profile.portForwarding
        if (device.isGateway && (table != null || !snapshot)) {
            card(
                header = tr("Port forwarding"),
                key = "forwarding",
                footer = tr("Read from the router over UPnP. Rules made in the router's own settings may not be listed."),
                rows = buildList {
                    when {
                        table == null -> Unit
                        !table.supported -> add { NoteRow(tr("The router does not answer UPnP, so its forwardings cannot be read from here."), FindingSign.UNKNOWN) }
                        table.mappings.isEmpty() -> add {
                            ListRow(
                                title = tr("No forwarded ports"),
                                titleLines = 2,
                                leading = { FindingMark(FindingSign.FINE, size = 22.dp) },
                            )
                        }
                        else -> table.mappings.forEach { rule ->
                            add {
                                val host = lan.devices.firstOrNull { it.ipAddress == rule.internalClient }
                                val target = host?.displayName ?: rule.internalClient
                                val weight = DangerScale.forward(rule, host?.let { CheckupHost.of(it, emptyMap()) }).takeIf { rule.enabled }
                                InfoRow(
                                    "${rule.proto} ${rule.externalPort}",
                                    listOfNotNull(
                                        "$target:${rule.internalPort}",
                                        rule.description,
                                        if (rule.enabled) null else tr("off"),
                                    ).joinToString(" · "),
                                    mono = false,
                                    weight = weight,
                                )
                            }
                        }
                    }
                    table?.externalIp?.let { ip -> add { InfoRow(tr("Public address"), ip, mono = true, copyable = true) } }
                    if (!snapshot) {
                        if (lan.checkingForwarding) {
                            add { ProgressRow(tr("Asking the router…"), null) }
                        } else {
                            add { ActionRow(tr("Check again"), Icons.Rounded.Refresh, onClick = { lan.checkPortForwarding() }, enabled = !lan.scanning) }
                        }
                    }
                },
            )
        }
        if (!snapshot || device.portsScanned) {
            cardSection(
                listOf(Unit),
                header = tr("Ports"),
                headerTrailing = if (device.openPorts.isEmpty()) {
                    null
                } else {
                    { Text(tr("open: %d", device.openPorts.size), style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.onSurfaceVariant) }
                },
                footer = if (snapshot) {
                    null
                } else {
                    listOfNotNull(
                        tr("Touch and hold a port with a web page to keep it in Web interfaces on the LAN tab.")
                            .takeIf { device.openPorts.any { port -> device.webAddress(port.number) != null } },
                        tr("Checks %d common TCP ports, or every TCP port from 1 to 65535.", DiscoveredPort.commonPorts.size),
                    ).joinToString("\n")
                },
            ) {
                Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    if (device.portsScanned && device.openPorts.isEmpty()) {
                        Text(tr("No open ports found"), color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(4.dp))
                    }
                    TileGrid(
                        minWidth = 80.dp,
                        tiles = buildList<@Composable () -> Unit> {
                            for (port in device.openPorts) {
                                add { PortTile(port, device, snapshot, model, onStream = { editableStream = it }, onPage = openPage) }
                            }
                            if (!snapshot) {
                                val idle = !lan.scanning && device.portScanFraction == null
                                add {
                                    AllPortsTile(enabled = idle) {
                                        // The progress is under the buttons at the top.
                                        top.raise()
                                        lan.scanHostPorts(ip, all = true)
                                    }
                                }
                            }
                        },
                    )
                }
            }
        }
        val profile = device.profile
        if (!profile.isEmpty || device.services.isNotEmpty()) {
            card(
                header = tr("Services"),
                key = "services",
                rows = buildList {
                    profile.upnp?.let { upnp ->
                        upnp.friendlyName?.let { add { InfoRow(tr("UPnP name"), it) } }
                        upnp.model?.let { add { InfoRow(tr("Model"), it) } }
                        upnp.manufacturer?.let { add { InfoRow(tr("Manufacturer"), it) } }
                        upnp.deviceType?.let { add { InfoRow(tr("Device type"), it) } }
                        upnp.server?.let { add { InfoRow(tr("Server"), it) } }
                    }
                    device.services.forEach { service ->
                        add {
                            val detail = listOfNotNull(service.name, service.model?.takeIf { !service.name.contains(it, true) }).joinToString(" · ")
                            InfoRow(tr(service.kind), detail)
                        }
                    }
                    profile.windows?.let { windows ->
                        windows.computerName?.let { add { InfoRow(tr("Network name"), it) } }
                        windows.domain?.let { add { InfoRow(tr("Domain"), it) } }
                        if (windows.shares.isEmpty() && windows.guestSession) {
                            add { NoteRow(tr("Guest connection found no shared folders."), warning = false) }
                        } else if (windows.shares.isNotEmpty()) {
                            add { InfoRow(tr("Guest shares"), windows.shares.joinToString(", ")) }
                        }
                    }
                    profile.banners.forEach { banner ->
                        add { InfoRow(if (banner.secure) "HTTPS ${banner.port}" else "HTTP ${banner.port}", banner.summary) }
                    }
                    profile.rtsp.forEach { service -> add { InfoRow("RTSP ${service.port}", service.summary.orEmpty()) } }
                },
            )
        }
        card(
            header = tr("Network"),
            key = "network",
            rows = buildList {
                add { InfoRow(tr("IP address"), device.ipAddress, mono = true, copyable = true) }
                device.macAddress?.let { mac ->
                    add { InfoRow(tr("MAC address"), mac.text, mono = true, copyable = true) }
                    add { InfoRow("OUI", mac.oui, mono = true) }
                    add {
                        InfoRow(
                            tr("Address type"),
                            when {
                                mac.isLocallyAdministered -> tr("Randomised")
                                device.manufacturer != null -> tr("Maker-assigned (%s)", device.manufacturer)
                                else -> tr("Maker-assigned")
                            },
                        )
                    }
                }
                if (device.macAddress == null && !snapshot && !device.isGateway && !device.isLocalDevice) {
                    lan.addressHelp?.let { help -> add { SensorHelpRow(help, lan::askSensorAgain, onPassword = { sensorPasswordFor = it }) } }
                }
                device.identity.manufacturer?.let { add { InfoRow(tr("Manufacturer"), it) } }
                device.identity.operatingSystem?.let { add { InfoRow(tr("System"), it) } }
                device.identity.model?.let { add { InfoRow(tr("Model"), it) } }
                device.hostnames.forEach { name -> add { InfoRow(tr("Hostname"), name, copyable = true) } }
                add { InfoRow(tr("First seen"), dateTime(device.firstSeen)) }
                add { InfoRow(tr("Last seen"), ago(device.lastSeen, entry?.savedAt ?: System.currentTimeMillis())) }
            },
        )
        val questions = cattivole.spectra.assistant.CardWeb.vulnerabilityQueries(device)
        if (questions.isNotEmpty()) {
            val shelf = model.vulnerabilities
            val answered = questions.any { it.key in shelf.answers }
            val busy = shelf.isAsking(questions)
            card(
                header = tr("Known vulnerabilities"),
                key = "vulnerabilities",
                footer = tr(
                    "Sent to nvd.nist.gov: %s. Nothing else about the device or your network goes out. A model is found by its name, so an entry may already be fixed in the firmware this device runs; a program is found by its version.",
                    questions.joinToString(", ") { "«${it.label}»" },
                ),
                rows = buildList {
                    questions.forEach { question ->
                        val answer = shelf.answers[question.key]
                        val failure = shelf.failed[question.key]
                        if (answer != null) {
                            val all = allEntries == question.key
                            add { VulnerabilityAnswerRow(answer) }
                            answer.items.take(if (all) answer.items.size else VULNERABILITIES_SHOWN).forEach { item ->
                                add { VulnerabilityRow(item, question.kind == VulnQuery.Kind.MODEL) { runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(item.page))) } } }
                            }
                            if (!all && answer.items.size > VULNERABILITIES_SHOWN) {
                                add {
                                    ActionRow(
                                        tr("All entries read (%d)", answer.items.size),
                                        Icons.AutoMirrored.Rounded.ManageSearch,
                                        onClick = { allEntries = question.key },
                                    )
                                }
                            }
                        } else if (failure != null && !busy) {
                            add { ListRow(title = question.label, subtitle = failure.words(), subtitleLines = 3) }
                        }
                    }
                    if (busy) {
                        add { ProgressRow(tr("Asking the database…"), null) }
                    } else {
                        add {
                            ActionRow(
                                if (answered) tr("Look up again") else tr("Look up in the NVD database"),
                                Icons.Rounded.Search,
                                onClick = { model.lookUpVulnerabilities(questions, again = answered) },
                            )
                        }
                    }
                },
            )
        }
    }
}

/** An encrypted page is offered before a plain one. */
private fun LanDevice.mainPage(): String? {
    val pages = openPorts.mapNotNull { webAddress(it.number) }
    return pages.firstOrNull { it.startsWith("https") } ?: pages.firstOrNull()
}

/** The device in the light, its name, and the things most often wanted from it. */
@Composable
private fun DeviceHero(
    device: LanDevice,
    onOpenPage: (() -> Unit)?,
    onOpenStream: (() -> Unit)?,
    onScan: (() -> Unit)?,
    busy: Boolean,
    onWake: (() -> Unit)?,
    waking: Boolean,
    tvIsAsking: Boolean,
    woken: WakeResult?,
    onChangeAddress: () -> Unit,
) {
    StageHeader(
        art = device.art,
        weight = device.weight,
        scanning = device.portScanFraction != null,
        title = device.displayName,
        about = device.identity.label.ifEmpty { device.manufacturer.orEmpty() },
        marks = listOfNotNull(
            (tr("This device") to null).takeIf { device.isLocalDevice },
            (tr("Gateway") to null).takeIf { device.isGateway },
            device.notable?.let { tr(it.title) to null },
            (tr("New") to device.standing.takeIf { device.trust == DeviceTrust.UNKNOWN }).takeIf { device.isNew },
            (tr("Trusted") to null).takeIf { device.trust == DeviceTrust.TRUSTED },
            (tr("Suspicious") to device.standing).takeIf { device.trust == DeviceTrust.SUSPICIOUS },
        ),
        note = device.note,
    ) {
        BigButtons(
            listOfNotNull(
                onOpenPage?.let { BigButton(tr("Open##device"), Icons.Rounded.OpenInBrowser, onClick = it) },
                onOpenStream?.let { BigButton(tr("Video"), Icons.Rounded.PlayCircle, onClick = it) },
                onScan?.let {
                    BigButton(tr("Scan"), Icons.Rounded.Search, enabled = !busy, spoken = if (device.portsScanned) tr("Rescan ports") else tr("Scan ports"), onClick = it)
                },
                onWake?.let { BigButton(tr("Wake##device"), Icons.Rounded.PowerSettingsNew, enabled = !waking, spoken = tr("Wake the device"), onClick = it) },
            ),
        )
        device.portScanFraction?.let { ProgressRow(tr("Scanning ports…"), it, "${(it * 100).toInt()}%") }
        val said = if (waking && tvIsAsking) tr("The TV is asking on its screen whether Spectra may control it. Choose Allow there.") else woken?.words()
        if (onWake != null && said != null) {
            Text(
                said,
                Modifier.padding(start = 24.dp, end = 24.dp, top = 12.dp).semantics { liveRegion = LiveRegionMode.Polite },
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                textAlign = TextAlign.Center,
            )
            if (woken?.isAboutPacket == true) TextButton(onClick = onChangeAddress) { Text(tr("Change the MAC address")) }
        }
    }
}

/** One open port. A tap opens its page or its stream; touch and hold has the rest. */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun PortTile(
    port: DiscoveredPort,
    device: LanDevice,
    snapshot: Boolean,
    model: SpectraModel,
    onStream: (String) -> Unit,
    onPage: (String) -> Unit,
) {
    val notify = LocalNotify.current
    val copy = rememberCopier()
    var menu by remember { mutableStateOf(false) }
    val page = device.webAddress(port.number)
    val stream = if (page == null) device.streamAddress(port.number) else null
    val address = page ?: stream
    val open = { if (page != null) onPage(page) else if (stream != null) onStream(stream) }
    val kept = page != null && !snapshot && model.webLinks.link(device, port.number, model.webLinkNetwork) != null
    // Only what asks for something is marked: a mark on every port would say nothing.
    val mark = device.weightOfPort(port.number)?.takeIf { it.asksForAction }
    val spokenMark = mark?.title()
    val service = tr(device.serviceName(port))
    val shape = RoundedCornerShape(12.dp)
    Box {
        Box(
            Modifier
                .fillMaxWidth()
                .clip(shape)
                .background(if (address == null) Color.Transparent else MaterialTheme.colorScheme.surfaceContainerHighest)
                .border(1.dp, if (mark != null) mark.markColor().copy(alpha = 0.55f) else MaterialTheme.colorScheme.outlineVariant, shape)
                .then(
                    if (address == null) {
                        Modifier
                    } else {
                        Modifier.combinedClickable(
                            onClickLabel = if (stream != null) tr("Open stream in a player") else tr("Open in browser"),
                            onClick = open,
                            onLongClick = { menu = true },
                        )
                    },
                )
                .semantics(mergeDescendants = true) { if (spokenMark != null) stateDescription = spokenMark }
                .heightIn(min = 56.dp)
                .padding(start = 11.dp, end = 7.dp, top = 7.dp, bottom = 7.dp),
        ) {
            Column(Modifier.align(Alignment.CenterStart)) {
                Text("${port.number}", style = MaterialTheme.typography.titleMedium.merge(Tabular), maxLines = 1, softWrap = false)
                Text(service, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            Column(
                Modifier.align(Alignment.TopEnd),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(3.dp),
            ) {
                val accent = MaterialTheme.colorScheme.primary
                if (page != null) Icon(Icons.Rounded.ArrowOutward, null, tint = accent, modifier = Modifier.size(12.dp))
                if (stream != null) Icon(Icons.Rounded.PlayArrow, null, tint = accent, modifier = Modifier.size(12.dp))
                if (mark != null) FindingMark(mark.sign, size = 14.dp)
                if (kept) Icon(Icons.Rounded.Bookmark, tr("Web interfaces"), tint = accent, modifier = Modifier.size(12.dp))
            }
        }
        DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
            DropdownMenuItem(
                text = { Text(if (stream != null) tr("Open stream in a player") else tr("Open in browser")) },
                leadingIcon = { Icon(if (stream != null) Icons.Rounded.PlayCircle else Icons.Rounded.OpenInBrowser, null) },
                onClick = {
                    menu = false
                    open()
                },
            )
            if (page != null && !snapshot) {
                DropdownMenuItem(
                    text = { Text(if (kept) tr("Remove from web interfaces") else tr("Add to web interfaces")) },
                    leadingIcon = { Icon(if (kept) Icons.Rounded.Bookmark else Icons.Rounded.BookmarkBorder, null) },
                    onClick = {
                        menu = false
                        val added = model.toggleWebLink(device, port.number)
                        notify(if (added) tr("Added to web interfaces") else tr("Removed from web interfaces"))
                    },
                )
            }
            DropdownMenuItem(
                text = { Text(tr("Copy address")) },
                leadingIcon = { Icon(Icons.Rounded.ContentCopy, null) },
                onClick = {
                    menu = false
                    if (address != null) copy(if (stream != null) tr("Stream address") else tr("Address"), address)
                },
            )
        }
    }
}

@Composable
private fun AllPortsTile(enabled: Boolean, onClick: () -> Unit) {
    val accent = MaterialTheme.colorScheme.primary
    val spoken = tr("Scan all ports")
    Box(
        Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .clickable(enabled = enabled, onClick = onClick)
            .graphicsLayer { alpha = if (enabled) 1f else 0.45f }
            .drawBehind {
                drawRoundRect(
                    accent.copy(alpha = 0.5f),
                    cornerRadius = CornerRadius(12.dp.toPx()),
                    style = Stroke(1.dp.toPx(), pathEffect = PathEffect.dashPathEffect(floatArrayOf(4.dp.toPx(), 3.dp.toPx()))),
                )
            }
            .semantics { contentDescription = spoken }
            .heightIn(min = 56.dp)
            .padding(6.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(tr("All ports"), style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.SemiBold, color = accent, textAlign = TextAlign.Center)
    }
}
