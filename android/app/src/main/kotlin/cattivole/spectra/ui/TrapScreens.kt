package cattivole.spectra.ui

import android.Manifest
import android.content.Context
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.selection.toggleable
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.Chat
import androidx.compose.material.icons.rounded.Badge
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.CleaningServices
import androidx.compose.material.icons.rounded.Delete
import androidx.compose.material.icons.rounded.Key
import androidx.compose.material.icons.rounded.Lan
import androidx.compose.material.icons.rounded.Password
import androidx.compose.material.icons.rounded.Radar
import androidx.compose.material.icons.rounded.SettingsInputAntenna
import androidx.compose.material.icons.rounded.Share
import androidx.compose.material.icons.rounded.Shield
import androidx.compose.material.icons.rounded.TouchApp
import androidx.compose.material.icons.rounded.Tune
import androidx.compose.material.icons.rounded.Visibility
import androidx.compose.material.icons.rounded.VisibilityOff
import androidx.compose.material.icons.rounded.Warning
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.unit.dp
import cattivole.spectra.SpectraModel
import cattivole.spectra.assistant.CardSubject
import cattivole.spectra.core.LanDevice
import cattivole.spectra.core.TrapExport
import cattivole.spectra.core.TrapFind
import cattivole.spectra.core.TrapJournal
import cattivole.spectra.core.TrapLevel
import cattivole.spectra.core.TrapMask
import cattivole.spectra.core.TrapNames
import cattivole.spectra.core.TrapRequest
import cattivole.spectra.core.TrapScan
import cattivole.spectra.core.TrapSetup
import cattivole.spectra.core.TrapStatus
import cattivole.spectra.core.TrapTry
import cattivole.spectra.core.TrapVisit
import cattivole.spectra.core.TrapVisitor
import cattivole.spectra.platform.NewDeviceNotifier
import cattivole.spectra.platform.TrapGuard
import cattivole.spectra.platform.TrapService
import cattivole.spectra.platform.phoneName

/** What to say about a trap now. */
internal class TrapState(val short: String, val isGood: Boolean = false, val isBad: Boolean = false) {
    /** What the Wi‑Fi tab says of the traps while no sensor scans. */
    data class Summary(val title: String, val detail: String, val isBad: Boolean)

    companion object {
        /** All traps in two lines: the one that needs a look speaks for the rest, then one on guard. Null without traps. */
        fun summary(traps: List<Pair<TrapState, String>>, guests: Int): Summary? {
            val (state, name) = traps.firstOrNull { it.first.isBad } ?: traps.firstOrNull { it.first.isGood } ?: traps.firstOrNull() ?: return null
            return Summary(state.short, if (guests > 0) tr("Guests: %d", guests) else name, state.isBad)
        }

        fun summary(traps: TrapGuard): Summary? {
            val ids = traps.roster.traps.map { it.id }
            return summary(ids.map { of(traps, it) to traps.roster.name(it) }, ids.sumOf { id -> traps.journal.visitors(id).count { !it.isOwn } })
        }

        fun of(traps: TrapGuard, id: String): TrapState = when (traps.reach(id)) {
            TrapGuard.Reach.BLUETOOTH_OFF -> TrapState(tr("Bluetooth is off"))
            TrapGuard.Reach.NO_PERMISSION -> TrapState(tr("Bluetooth permission is off"), isBad = true)
            TrapGuard.Reach.WAITING -> TrapState(tr("Trap · Not in range"))
            TrapGuard.Reach.REFUSED -> TrapState(tr("Trap · Not connected"), isBad = true)
            TrapGuard.Reach.ADDING_PHONE -> TrapState(tr("Trap · Waits for another phone"))
            TrapGuard.Reach.CONNECTED -> traps.journal.status(id)?.let { status ->
                TrapState(
                    tr("Trap · %s", TrapTexts.state(status)),
                    isGood = status.state == TrapStatus.State.ON_GUARD,
                    isBad = status.state == TrapStatus.State.NO_NETWORK || status.state == TrapStatus.State.BAD_PASSWORD,
                )
            } ?: TrapState(tr("Trap · Being set up"))
        }
    }
}

private fun TrapLevel.icon(): ImageVector = when (this) {
    TrapLevel.TOUCH -> Icons.Rounded.TouchApp
    TrapLevel.TALK -> Icons.AutoMirrored.Rounded.Chat
    TrapLevel.SCAN -> Icons.Rounded.Radar
    TrapLevel.LOGIN -> Icons.Rounded.Key
}

/** What the trap pretends to be, and the network it stands on. */
@Composable
fun TrapSetupScreen(model: SpectraModel, nav: Navigator, id: String) {
    model.generation
    val context = LocalContext.current
    val known = remember { model.traps.journal.status(id) }
    // The network the sensor has already, with its password.
    val kept = known?.ssid.orEmpty()
    val joined = remember { if (known == null) model.wifiJoiner.currentSsid.orEmpty() else "" }
    // The password is not kept over a rebuilding of the screen: Android would write it down.
    var mask by remember { mutableStateOf(known?.mask ?: TrapMask.CAMERA) }
    var name by remember { mutableStateOf(known?.name?.takeIf { it != known.mask.usualName }.orEmpty()) }
    var ssid by remember { mutableStateOf(kept.ifEmpty { joined }) }
    var password by remember { mutableStateOf(joined.takeIf { it.isNotEmpty() }?.let(model.link::knownPassword).orEmpty()) }
    var visible by remember { mutableStateOf(false) }

    val network = ssid.trim()
    val keepsNetwork = kept.isNotEmpty() && network == kept && password.isEmpty()
    val setup = TrapSetup(mask, name, if (keepsNetwork) "" else network, if (keepsNetwork) "" else password)
    val ask = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) {
        TrapService.showAgain()
        nav.back()
    }
    val set = {
        // The scanner's link lets go first: a sensor belongs to one of the two.
        model.link.letGo(id)
        if (model.traps.set(id, setup)) {
            if (Build.VERSION.SDK_INT >= 33 && !NewDeviceNotifier.allowed(context)) ask.launch(Manifest.permission.POST_NOTIFICATIONS) else nav.back()
        }
    }
    SpectraScreen(
        title = tr("Trap"),
        onBack = nav::back,
        actions = {
            TextButton(onClick = set, enabled = network.isNotEmpty() && setup.command != null) { Text(tr("Set##trap")) }
        },
    ) {
        card(
            key = "mask",
            footer = tr("A camera is the most believable: many of them are built on the same chips as the sensor."),
            rows = listOf(
                { MaskRow(mask) { mask = it } },
                {
                    OutlinedTextField(
                        value = name,
                        onValueChange = { name = it },
                        label = { Text(tr("Name on the network")) },
                        placeholder = { Text(mask.usualName) },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp),
                    )
                },
                { InfoRow(tr("Open ports"), TrapTexts.ports(mask.ports)) },
            ),
        )
        card(
            header = tr("Network"),
            key = "network",
            footer = tr("Only on a network of your own. The sensor keeps the password in its memory, not encrypted. An ESP32-C5 joins both bands, other boards 2.4 GHz only."),
            rows = buildList {
                add {
                    Column(Modifier.padding(horizontal = 16.dp, vertical = 10.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        OutlinedTextField(
                            value = ssid,
                            onValueChange = { ssid = it },
                            label = { Text(tr("Network name")) },
                            singleLine = true,
                            modifier = Modifier.fillMaxWidth(),
                        )
                        OutlinedTextField(
                            value = password,
                            onValueChange = { password = it },
                            label = { Text(tr("Password")) },
                            placeholder = { Text(if (keepsNetwork) tr("Unchanged") else tr("Empty for an open network")) },
                            singleLine = true,
                            visualTransformation = if (visible) VisualTransformation.None else PasswordVisualTransformation(),
                            trailingIcon = {
                                IconButton(onClick = { visible = !visible }) {
                                    Icon(
                                        if (visible) Icons.Rounded.VisibilityOff else Icons.Rounded.Visibility,
                                        contentDescription = if (visible) tr("Hide password") else tr("Show password"),
                                    )
                                }
                            },
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                }
                val saved = model.link.savedNetworks()
                if (saved.isNotEmpty()) {
                    add {
                        SavedNetworkChoice(saved.map { it.first }) { chosen ->
                            ssid = chosen
                            password = saved.first { it.first == chosen }.second
                        }
                    }
                }
            },
        )
        card(
            key = "how",
            rows = listOf(
                { NoteRow(tr("Guests cannot get anywhere: the services only pretend, and every sign-in is refused. The passwords they try are shown to you."), warning = false) },
                { NoteRow(tr("The sensor tells this phone over Bluetooth. When the phone is away, it remembers the last 48 guests and tells about them later."), warning = false) },
            ),
        )
    }
}

@Composable
private fun MaskRow(mask: TrapMask, onChoose: (TrapMask) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box {
        InfoRow(tr("Pretends to be"), TrapTexts.mask(mask), valueColor = MaterialTheme.colorScheme.primary, onClick = { open = true })
        DropdownMenu(expanded = open, onDismissRequest = { open = false }, modifier = Modifier.align(Alignment.CenterEnd)) {
            TrapMask.entries.forEach { one ->
                DropdownMenuItem(
                    text = { Text(TrapTexts.mask(one)) },
                    leadingIcon = { if (one == mask) Icon(Icons.Rounded.Check, null) else Spacer(Modifier.size(24.dp)) },
                    onClick = {
                        onChoose(one)
                        open = false
                    },
                )
            }
        }
    }
}

@Composable
private fun SavedNetworkChoice(names: List<String>, onChoose: (String) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box {
        ActionRow(tr("Choose a saved network"), Icons.Rounded.Password, onClick = { open = true })
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            names.forEach { name ->
                DropdownMenuItem(
                    text = { Text(name) },
                    onClick = {
                        onChoose(name)
                        open = false
                    },
                )
            }
        }
    }
}

private enum class TrapQuestion { SCAN, EXPORT, CLEAR, REMOVE }

/**
 * The notices of a trap go once its page is looked at, and so does the number on the app's icon. One that comes while
 * the page is open stays until the person comes back to the page or leaves it: the phone may lie there with nobody near.
 */
@Composable
private fun SeenNotices(model: SpectraModel, id: String) {
    val lock by model.lock.state.collectAsState()
    val inFront = LocalWindowInfo.current.isWindowFocused
    fun isLocked() = model.lock.state.value.locked && !model.demo
    LaunchedEffect(id, inFront, lock.locked) { if (inFront && !isLocked()) model.traps.seen(id) }
    DisposableEffect(id) { onDispose { if (!isLocked()) model.traps.seen(id) } }
}

/** One trap: how it stands and who has been there. */
@Composable
fun TrapScreen(model: SpectraModel, nav: Navigator, id: String) {
    model.generation
    val traps = model.traps
    // It scans again, or is not on the list any more: the page has nothing more to say.
    val isTrap = traps.roster[id]?.isTrap == true
    LaunchedEffect(isTrap) { if (!isTrap) nav.back() }
    SeenNotices(model, id)
    val context = LocalContext.current
    var asked by remember { mutableStateOf<TrapQuestion?>(null) }
    asked?.let { question ->
        TrapDialog(question, onDismiss = { asked = null }) {
            asked = null
            when (question) {
                TrapQuestion.SCAN -> traps.backToScanning(id)
                TrapQuestion.EXPORT -> exportGuests(context, model, id)
                TrapQuestion.CLEAR -> traps.clear(id)
                TrapQuestion.REMOVE -> traps.remove(id)
            }
        }
    }
    var phonesAsk by remember { mutableStateOf<PhonesQuestion?>(null) }
    phonesAsk?.let { question ->
        PhonesDialog(question, onDismiss = { phonesAsk = null }) {
            phonesAsk = null
            when (question) {
                PhonesQuestion.ADD -> traps.addPhone(id)
                PhonesQuestion.FORGET -> traps.forgetOtherPhones(id)
                PhonesQuestion.ERASE -> traps.erase(id)
            }
        }
    }
    val status = traps.journal.status(id)
    val state = TrapState.of(traps, id)
    val connected = traps.reach(id) == TrapGuard.Reach.CONNECTED
    val visitors = traps.journal.visitors(id)
    val secrets = remember(model.generation) { traps.secrets() }
    val names = remember(model.generation) { TrapNames(model.lan.labels, model.lan.knownHosts) }
    var namesBait by remember { mutableStateOf(false) }
    if (namesBait) {
        NewBaitDialog(onDismiss = { namesBait = false }) { place ->
            namesBait = false
            nav.trapBait(id, traps.addBait(place).id)
        }
    }
    // An old result of the check says nothing about today.
    DisposableEffect(id) { onDispose { traps.forgetCheck(id) } }
    val now = rememberNow(30_000)
    SpectraScreen(
        title = traps.roster.name(id),
        onBack = nav::back,
        actions = {
            // One guest has a card of its own that says as much.
            if (visitors.count { !it.isOwn } > 1) AskAssistantButton(model, nav, subject = { CardSubject.Guests(id) })
        },
    ) {
        card(
            key = "state",
            footer = when {
                !connected -> tr("The trap works without the phone. It tells about its guests once the phone is near.")
                status != null && status.dropped > 0 -> tr("Guests the sensor had no room to remember: %d.", status.dropped)
                else -> null
            },
            rows = buildList {
                add {
                    val tint = when {
                        state.isBad -> Spectra.colors.warning
                        state.isGood -> MaterialTheme.colorScheme.primary
                        else -> MaterialTheme.colorScheme.onSurfaceVariant
                    }
                    ListRow(
                        title = state.short,
                        titleLines = 3,
                        leading = { IconTile(if (state.isBad) Icons.Rounded.Warning else Icons.Rounded.Shield, tint) },
                    )
                }
                if (traps.hasOrder(id)) {
                    add {
                        Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                            Text(
                                tr("The new settings wait for the sensor to come into range."),
                                Modifier.weight(1f).padding(vertical = 12.dp),
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                            TextButton(onClick = { traps.cancelOrder(id) }) { Text(tr("Cancel")) }
                        }
                    }
                }
                if (status != null) {
                    add { InfoRow(tr("Pretends to be"), TrapTexts.mask(status.mask)) }
                    add { InfoRow(tr("Name on the network"), status.name) }
                    add { InfoRow(tr("Network"), status.ssid) }
                    if (connected && status.state == TrapStatus.State.ON_GUARD) {
                        status.ip?.let { ip -> add { InfoRow(tr("IP address"), ip, copyable = true) } }
                        add { InfoRow(tr("Open ports"), TrapTexts.ports(status.ports)) }
                    }
                }
            },
        )
        traps.refusal(id)?.let { reason -> refusalCard(traps.roster.name(id), reason, retry = { traps.retry(id) }, pairAnew = { traps.pairAnew(id) }) }
        traps.addingUntil(id)?.let { until -> addingCard(until) { traps.retry(id) } }
        val about = tr("Nothing on a home network has to go to the trap, so any guest is worth a look. A TV, a router or an app that scans the network can be one too.")
        // Above the guests: this phone joins them, and the result stays in its place.
        if (connected && status?.state == TrapStatus.State.ON_GUARD) trapCheck(context, status, traps.checkOf(id)) { traps.check(id) }
        if (visitors.isEmpty()) {
            card(header = tr("Guests"), key = "guests-none", footer = about, rows = listOf { QuietRow(tr("Nobody has knocked yet.")) })
        }
        cardSection(visitors, header = tr("Guests"), footer = about, key = { "guest-${it.id}" }, sectionKey = "guests", dividerInset = 70.dp) { visitor ->
            TrapVisitorRow(visitor, visitor.name(model.lan.devices, names, traps.journal), TrapTexts.sorted(secrets.finds(visitor.tries)).firstOrNull(), now) { nav.trapGuest(id, visitor.id) }
        }
        trapNtfy(traps.ntfy(id), traps.isTooOldForNtfy(id)) { nav.trapNtfy(id) }
        if (status != null) trapBaits(traps.journal.baits, onNew = { namesBait = true }) { nav.trapBait(id, it.id) }
        traps.phones(id)?.takeIf { connected }?.let { known -> phonesCard(known) { phonesAsk = it } }
        card(
            key = "actions",
            footer = tr("The firmware is updated while the sensor scans."),
            rows = buildList {
                add { ActionRow(tr("Settings…##trap"), Icons.Rounded.Tune, onClick = { nav.trapSetup(id) }) }
                add { ActionRow(tr("Back to scanning"), Icons.Rounded.SettingsInputAntenna, onClick = { asked = TrapQuestion.SCAN }) }
                if (visitors.any { !it.isOwn }) {
                    add { ActionRow(tr("Export guests…"), Icons.Rounded.Share, onClick = { asked = TrapQuestion.EXPORT }) }
                }
                if (visitors.isNotEmpty()) {
                    add { ActionRow(tr("Clear guests"), Icons.Rounded.CleaningServices, onClick = { asked = TrapQuestion.CLEAR }) }
                }
                add {
                    ActionRow(tr("Remove sensor"), Icons.Rounded.Delete, onClick = { asked = TrapQuestion.REMOVE }, tint = MaterialTheme.colorScheme.error)
                }
            },
        )
    }
}

private fun exportGuests(context: Context, model: SpectraModel, id: String) {
    val traps = model.traps
    val names = TrapNames(model.lan.labels, model.lan.knownHosts)
    val guests = traps.journal.visitors(id).map { TrapExport.Guest(it, it.ownName(model.lan.devices, names, traps.journal)) }
    TrapExport.file(traps.journal.exported(id), guests, traps.secrets(), from = phoneName(context), source = "This phone")
        ?.let { shareTextFile(context, it.name, it.text, mime = "application/json") }
}

@Composable
private fun TrapDialog(question: TrapQuestion, onDismiss: () -> Unit, onConfirm: () -> Unit) {
    val (title, text, action) = when (question) {
        TrapQuestion.SCAN -> Triple(
            tr("Switch the trap off?"),
            tr("The sensor leaves the network and scans again. Its guests stay here if you set the trap again."),
            tr("Back to scanning"),
        )
        TrapQuestion.EXPORT -> Triple(
            tr("Export the guests of this trap?"),
            tr("The file will have addresses, device names, the names tried and times. It has no passwords."),
            tr("Export"),
        )
        TrapQuestion.CLEAR -> Triple(tr("Clear the guests of this trap?"), null, tr("Clear guests"))
        TrapQuestion.REMOVE -> Triple(
            tr("Remove this sensor?"),
            tr("Its guests go too. The sensor itself stays on guard: to end that, switch it back to scanning first."),
            tr("Remove sensor"),
        )
    }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(title) },
        text = text?.let { { Text(it) } },
        confirmButton = {
            TextButton(onClick = onConfirm) {
                Text(action, color = if (question == TrapQuestion.SCAN || question == TrapQuestion.EXPORT) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.error)
            }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(tr("Cancel")) } },
    )
}

@Composable
private fun QuietRow(text: String) {
    Text(text, Modifier.fillMaxWidth().padding(16.dp), color = MaterialTheme.colorScheme.onSurfaceVariant)
}

@Composable
private fun TrapVisitorRow(visitor: TrapVisitor, name: String, find: TrapFind?, now: Long, onOpen: () -> Unit) {
    val scan = if (visitor.isOwn) null else remember(visitor) { TrapScan.of(visitor.visits) }
    ListRow(
        title = if (visitor.isOwn) tr("This phone") else name,
        subtitle = listOfNotNull(
            find?.let(TrapTexts::title) ?: TrapTexts.title(visitor.level).takeIf { scan == null || visitor.level > TrapLevel.SCAN },
            scan?.let(TrapTexts::title),
        ).joinToString("\n"),
        alert = find != null,
        detail = "${tr("Ports: %s", TrapTexts.ports(visitor.ports))} · ${ago(visitor.last, now)}",
        leading = {
            IconTile(
                visitor.level.icon(),
                when {
                    visitor.isOwn -> MaterialTheme.colorScheme.onSurfaceVariant
                    visitor.level >= TrapLevel.SCAN -> Spectra.colors.danger
                    else -> Spectra.colors.warning
                },
            )
        },
        onClick = onOpen,
    )
}

/** The device of the last scan of the network, when it is that one. */
internal fun TrapVisitor.device(devices: List<LanDevice>): LanDevice? {
    if (mac != null) devices.firstOrNull { it.macAddress?.text == mac }?.let { return it }
    return devices.firstOrNull { it.ipAddress == ip && (mac == null || it.macAddress == null) }
}

/** The person's own name for it first, then what the device is called, and only then who made it. */
internal fun TrapVisitor.name(devices: List<LanDevice>, names: TrapNames, journal: TrapJournal): String =
    ownName(devices, names, journal) ?: device(devices)?.displayName?.takeIf { it != ip } ?: TrapTexts.maker(mac) ?: ip

/** Null when only its maker or address is known. */
internal fun TrapVisitor.ownName(devices: List<LanDevice>, names: TrapNames, journal: TrapJournal): String? =
    knownName(devices, names, journal) ?: journal.name(id) ?: names.host(ip, mac)

/** The person named it, or a scan of the network has seen it. What it answered when asked for its name does not count. */
internal fun TrapVisitor.isKnown(devices: List<LanDevice>, names: TrapNames, journal: TrapJournal): Boolean =
    knownName(devices, names, journal) != null || names.host(ip, mac) != null

private fun TrapVisitor.knownName(devices: List<LanDevice>, names: TrapNames, journal: TrapJournal): String? {
    val device = device(devices)
    return device?.customName
        ?: names.label(ip, mac, journal.name(id))
        ?: device?.displayName?.takeIf { it !in setOf(ip, device.identity.manufacturer, device.manufacturer) }
}

/** One guest: what it is and all it did. */
@Composable
fun TrapGuestScreen(model: SpectraModel, nav: Navigator, id: String, visitor: String) {
    model.generation
    val journal = model.traps.journal
    val guest = journal.visitors(id).firstOrNull { it.id == visitor }
    val secrets = remember(model.generation) { model.traps.secrets() }
    var showsPasswords by remember { mutableStateOf(false) }
    val names = remember(model.generation) { TrapNames(model.lan.labels, model.lan.knownHosts) }
    // An old answer says nothing about today.
    DisposableEffect(visitor) { onDispose { model.traps.forgetAsking(visitor) } }
    val title = when {
        guest == null -> visitor
        guest.isOwn -> tr("This phone")
        else -> guest.name(model.lan.devices, names, journal)
    }
    SpectraScreen(
        title = title,
        onBack = nav::back,
        actions = {
            if (guest?.isOwn == false) AskAssistantButton(model, nav, subject = { CardSubject.Guest(id, visitor) })
        },
    ) {
        if (guest == null) {
            card(key = "gone", rows = listOf { QuietRow(tr("Nobody has knocked yet.")) })
            return@SpectraScreen
        }
        val scan = if (guest.isOwn) null else TrapScan.of(guest.visits)
        if (scan != null) {
            card(
                key = "scan",
                footer = TrapTexts.explain(scan),
                rows = listOf { ListRow(title = TrapTexts.title(scan), leading = { IconTile(Icons.Rounded.Radar, Spectra.colors.danger) }) },
            )
        }
        card(
            key = "who",
            footer = if (guest.mac == null) tr("The sensor could not see its hardware address: the guest may come from behind the router.") else null,
            rows = buildList {
                add { InfoRow(tr("IP address"), guest.ip, copyable = true) }
                guest.mac?.let { mac -> add { InfoRow(tr("MAC address"), mac, copyable = true) } }
                TrapTexts.maker(guest.mac)?.let { maker -> add { InfoRow(tr("Maker"), maker) } }
                guest.device(model.lan.devices)?.let { device ->
                    add { ActionRow(tr("Open its card"), Icons.Rounded.Lan, onClick = { nav.host(device.ipAddress) }) }
                }
            },
        )
        if (!guest.isOwn && guest.ownName(model.lan.devices, names, journal) == null && model.traps.reach(id) == TrapGuard.Reach.CONNECTED) {
            val asking = model.traps.isAsking(visitor)
            card(
                key = "name",
                footer = if (asking == false) {
                    tr("Nobody told the name. The device may be gone, or it keeps its name to itself.")
                } else {
                    tr("The app asks the router and the device itself, so its owner may notice. The device chooses the name by itself, and it can be made up.")
                },
                rows = listOf {
                    if (asking == true) {
                        QuietRow(tr("Asking…"))
                    } else {
                        ActionRow(tr("Find out its name"), Icons.Rounded.Badge, onClick = { model.traps.askName(guest) })
                    }
                },
            )
        }
        val tries = guest.tries
        if (tries.isNotEmpty()) {
            card(
                header = tr("Passwords it tried"),
                key = "passwords",
                footer = if (secrets.finds(tries).isNotEmpty()) {
                    tr("The app compares them with your baits and saved networks on this phone. A password of yours is known to somebody: change it everywhere you use it.")
                } else {
                    tr("None of them is a bait or the password of a saved network. If you know one as yours from elsewhere, change it everywhere you use it.")
                },
                rows = buildList {
                    tries.forEach { one -> add { TryRow(one, secrets.find(one.password), showsPasswords) } }
                    add {
                        ActionRow(
                            if (showsPasswords) tr("Hide passwords") else tr("Show passwords"),
                            if (showsPasswords) Icons.Rounded.VisibilityOff else Icons.Rounded.Visibility,
                            onClick = { showsPasswords = !showsPasswords },
                        )
                    }
                },
            )
        }
        card(key = "mute", rows = listOf { SwitchRow(tr("Don't alert about this device"), journal.isMuted(visitor)) { model.traps.mute(visitor, it) } })
        cardSection(guest.visits, header = tr("What it did"), key = { it.id }, sectionKey = "visits") { TrapVisitRow(it) }
    }
}

@Composable
private fun TryRow(one: TrapTry, find: TrapFind?, shown: Boolean) {
    val hidden = tr("Password hidden")
    InfoRow(
        one.user.ifEmpty { tr("No name") },
        if (shown) one.password else "••••••",
        if (shown) Modifier else Modifier.semantics { contentDescription = hidden },
        mono = true,
        copyable = shown,
    )
    if (find != null) {
        Text(
            TrapTexts.mark(find),
            Modifier.padding(start = 16.dp, end = 16.dp, bottom = 12.dp),
            color = Spectra.colors.danger,
            style = MaterialTheme.typography.bodySmall,
        )
    }
}

@Composable
internal fun SwitchRow(text: String, checked: Boolean, onChange: (Boolean) -> Unit) {
    Row(
        Modifier.fillMaxWidth().toggleable(checked, role = Role.Switch, onValueChange = onChange).heightIn(min = 52.dp).padding(horizontal = 16.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(text, Modifier.weight(1f).padding(end = 16.dp), style = MaterialTheme.typography.bodyLarge)
        Switch(checked = checked, onCheckedChange = null)
    }
}

@Composable
private fun TrapVisitRow(visit: TrapVisit) {
    val lines = listOfNotNull(
        if (visit.knocks > 1) tr("Knocks: %d", visit.knocks) else null,
        if (visit.logins > 0) tr("Sign-in attempts: %d", visit.logins) else null,
        if (visit.users.isNotEmpty()) tr("Names tried: %s", visit.users) else null,
        if (visit.sentPassword && visit.tries.isEmpty()) {
            tr("Sent a password this phone does not have: the sensor could not read it or told another phone.")
        } else {
            null
        },
        when (visit.request) {
            "" -> null
            "?" -> tr("Asked for something the service does not know")
            else -> tr("Asked for: %s", TrapRequest.hidingPassword(visit.request))
        },
        if (visit.client.isNotEmpty()) tr("Calls itself: %s", visit.client) else null,
        if (visit.last == null) tr("The sensor did not know the time.") else null,
    )
    Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(3.dp)) {
        SideOrUnder(
            main = { Text(TrapTexts.service(visit.service, visit.port), style = MaterialTheme.typography.bodyLarge, fontWeight = FontWeight.Medium) },
            aside = { Text(dayTime(visit.time), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant) },
        )
        Text(TrapTexts.title(visit.level), style = MaterialTheme.typography.bodyMedium)
        lines.forEach { Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant) }
    }
}
