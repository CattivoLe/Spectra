package cattivole.spectra.ui

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.Help
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.rounded.ExpandLess
import androidx.compose.material.icons.rounded.ExpandMore
import androidx.compose.material.icons.rounded.Hotel
import androidx.compose.material.icons.rounded.Info
import androidx.compose.material.icons.rounded.MoreVert
import androidx.compose.material.icons.rounded.Place
import androidx.compose.material.icons.rounded.RadioButtonUnchecked
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.Settings
import androidx.compose.material.icons.rounded.Stop
import androidx.compose.material.icons.rounded.Visibility
import androidx.compose.material.icons.rounded.VisibilityOff
import androidx.compose.material.icons.rounded.Warning
import androidx.compose.material3.Button
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import cattivole.spectra.SpectraModel
import cattivole.spectra.assistant.ui.AssistantNav
import cattivole.spectra.core.CheckupBlock
import cattivole.spectra.core.CheckupMark
import cattivole.spectra.core.DeviceArt
import cattivole.spectra.core.StayAdvice
import cattivole.spectra.core.StayBlock
import cattivole.spectra.core.StayFinding
import cattivole.spectra.core.StayReason
import cattivole.spectra.core.StayRecord
import cattivole.spectra.core.StayRoom
import cattivole.spectra.core.StayRules
import cattivole.spectra.core.StaySign
import cattivole.spectra.core.StayVerdict
import cattivole.spectra.core.StayWeight
import cattivole.spectra.core.TrackerAssessment
import cattivole.spectra.core.code
import cattivole.spectra.platform.CheckupLink
import cattivole.spectra.platform.Permissions
import kotlinx.coroutines.delay

/** The way to the hotel check, under the checkup at the top of the Assistant tab. */
fun LazyListScope.stayRow(model: SpectraModel, nav: AssistantNav) = card(
    key = "stay",
    dividerInset = 58.dp,
    rows = listOf {
        val running = model.stay.running
        val latest = model.stays.latest
        ListRow(
            title = tr(StayAdvice.TITLE),
            subtitle = when {
                running -> tr(model.stay.step.text)
                latest != null -> "${tr(StayRules.verdict(latest).text)} · ${dayTime(latest.finishedAt)}"
                else -> tr(StayAdvice.ROW)
            },
            titleLines = 2,
            subtitleLines = 3,
            leading = { Icon(Icons.Rounded.Hotel, null, Modifier.size(30.dp), tint = MaterialTheme.colorScheme.primary) },
            trailing = { Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, null, tint = MaterialTheme.colorScheme.onSurfaceVariant) },
            onClick = { if (running || latest != null) nav.stay() else nav.stayPreparation(newPlace = true) },
        )
    },
)

// Before the check

/**
 * What is going to be checked, what cannot be, and the consent. It is asked for every time and is about the network named
 * here; until it is given nothing is sent there. It says nothing about whose network it is.
 */
@Composable
fun StayPreparationScreen(model: SpectraModel, nav: Navigator, newPlace: Boolean) {
    model.generation
    val context = LocalContext.current
    var link by remember { mutableStateOf<CheckupLink?>(null) }
    /** What was chosen, while Android asks about Bluetooth. */
    var chosen by remember { mutableStateOf<Pair<CheckupLink, Boolean>?>(null) }
    val start = { asked: CheckupLink, agreed: Boolean -> if (model.startStay(asked, agreed, newPlace)) nav.stayStarted() }
    val permissions = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {
        model.permissionsChanged()
        chosen?.let { (asked, agreed) -> start(asked, agreed) }
        chosen = null
    }
    val choose = { asked: CheckupLink, agreed: Boolean ->
        val missing = Permissions.missingForTags(context)
        if (missing.isEmpty()) {
            start(asked, agreed)
        } else {
            chosen = asked to agreed
            permissions.launch(missing.toTypedArray())
        }
    }
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    LaunchedEffect(lifecycle) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            while (true) {
                link = model.stayNetwork()
                delay(1000)
            }
        }
    }
    SpectraScreen(title = tr(StayAdvice.TITLE), onBack = nav::back) {
        val now = link
        freeCard(key = "intro") {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text(tr(StayAdvice.INTRO), style = MaterialTheme.typography.bodyMedium)
                now?.network?.ssid?.let { Text(tr("Wi‑Fi “%s”", it), style = MaterialTheme.typography.titleMedium) }
            }
        }
        if (now != null) item(key = "choice") {
            val busy = model.checkupUnderway || model.stay.running
            Choice(
                isLocal = now.isLocal,
                hasSensor = model.link.isConnected,
                enabled = !busy && chosen == null,
                onChoose = { agreed -> choose(now, agreed) },
            )
            if (model.checkupUnderway) SectionFooter(tr("Checking…##checkup"))
        }
        limits(model.hearsOnly24)
        item(key = "keep-open") {
            SectionFooter(tr("Keep Spectra open until the checkup ends: it stops when the app goes to the background."))
        }
    }
}

@Composable
private fun Choice(isLocal: Boolean, hasSensor: Boolean, enabled: Boolean, onChoose: (agreed: Boolean) -> Unit) {
    val wide = Modifier.fillMaxWidth().heightIn(min = 48.dp)
    Column(Modifier.fillMaxWidth().padding(start = 16.dp, end = 16.dp, top = 20.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (isLocal) {
            Button(onClick = { onChoose(true) }, wide, enabled = enabled) { Text(tr(StayAdvice.AGREE)) }
            Hint(StayAdvice.AGREE_WHY)
        } else {
            Hint(StayAdvice.JOIN)
        }
        FilledTonalButton(onClick = { onChoose(false) }, wide.padding(top = 8.dp), enabled = enabled) {
            Text(tr(if (hasSensor) StayAdvice.ONLY_SENSOR else StayAdvice.ONLY))
        }
        if (hasSensor) Hint(StayAdvice.SENSOR)
    }
}

/** The grey words under a button. */
@Composable
private fun Hint(text: String) {
    Text(
        tr(text), Modifier.padding(horizontal = 16.dp),
        style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant,
    )
}

/** The connected sensor says which bands it hears, and 5 GHz is not among them. */
private val SpectraModel.hearsOnly24: Boolean
    get() = link.isConnected && link.info?.bands?.let { it.isNotEmpty() && "5" !in it } == true

// The check and what it came to

/** The check while it runs, and then its result. The room can be looked through all along. */
@Composable
fun StayScreen(model: SpectraModel, nav: Navigator) {
    model.generation
    val running = model.stay.running
    val record = model.stays.latest.takeUnless { running }
    LaunchedEffect(model.stays.loaded, running, record == null) {
        if (model.stays.loaded && !running && record == null) nav.checkupHeader()
    }
    val context = LocalContext.current
    var menu by remember { mutableStateOf(false) }
    var deleting by rememberSaveable { mutableStateOf(false) }
    if (deleting) {
        Confirm(
            title = tr("Delete this check?"),
            text = tr("The result and the marks of the room are erased."),
            yes = tr("Delete"),
            danger = true,
            onDismiss = { deleting = false },
        ) { model.stays.delete() }
    }
    SpectraScreen(
        title = tr(StayAdvice.TITLE),
        onBack = nav::back,
        actions = {
            if (record != null) Box {
                IconButton(onClick = { menu = true }) { Icon(Icons.Rounded.MoreVert, contentDescription = tr("Checkup menu")) }
                DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                    DeleteItem(tr(StayAdvice.DELETE)) {
                        menu = false
                        deleting = true
                    }
                }
            }
        },
    ) {
        if (running) {
            card(
                key = "progress",
                footer = tr("Keep Spectra open until the checkup ends: it stops when the app goes to the background."),
                rows = listOf(
                    { ProgressRow(tr(model.stay.step.text), model.stay.fraction) },
                    { ActionRow(tr("Stop"), Icons.Rounded.Stop, onClick = { model.stay.stop() }) },
                ),
            )
            room(model)
            return@SpectraScreen
        }
        if (record == null) return@SpectraScreen
        verdict(record)
        card(
            key = "findings",
            // What is sorted out stays in its place: the row must not jump from under the finger.
            rows = record.findings.filter { StayWeight.of(it.weight) != null }.map { finding ->
                { FindingCell(record.id, finding) { model.stays.explain(finding.id, it) } }
            },
        )
        room(model)
        missed(record, context)
        limits(model.hearsOnly24 && record.isDone(StayBlock.AIR))
        card(
            key = "next",
            dividerInset = 52.dp,
            rows = listOf(
                { ActionRow(tr(StayAdvice.AGAIN), Icons.Rounded.Refresh, onClick = { nav.stayPreparation(newPlace = false) }) },
                { ActionRow(tr(StayAdvice.NEW_PLACE), Icons.Rounded.Place, onClick = { nav.stayPreparation(newPlace = true) }) },
                { ActionRow(tr(StayAdvice.CHECKUP), Icons.Rounded.Search, onClick = nav::checkupHeader) },
            ),
        )
    }
}

/** A triangle, a question or a magnifier; never a tick, and nothing red or green: a phone cannot tell that a room is safe. */
private val StayVerdict.icon: ImageVector
    get() = when (this) {
        StayVerdict.LOOK, StayVerdict.CHECK -> Icons.Rounded.Warning
        StayVerdict.PARTIAL -> Icons.AutoMirrored.Rounded.Help
        StayVerdict.QUIET -> Icons.Rounded.Search
    }

private fun LazyListScope.verdict(record: StayRecord) = card(
    key = "verdict",
    rows = listOf {
        val verdict = StayRules.verdict(record)
        val quiet = MaterialTheme.colorScheme.onSurfaceVariant
        Row(
            Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}.padding(16.dp),
            horizontalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            Icon(verdict.icon, null, Modifier.size(30.dp), tint = if (verdict.foundNothing) quiet else Spectra.colors.warning)
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(tr(verdict.text), style = MaterialTheme.typography.titleLarge)
                Text(dayTime(record.finishedAt), style = MaterialTheme.typography.bodySmall.merge(Tabular), color = quiet)
                if (verdict.foundNothing) Text(tr(StayAdvice.VERDICT_REST), style = MaterialTheme.typography.bodyMedium)
                if (StayRules.hasMany(record)) Text(tr(StayAdvice.MANY), style = MaterialTheme.typography.bodyMedium)
                record.seen?.let { Text(tr(StayAdvice.SEEN, it), style = MaterialTheme.typography.bodyMedium, color = quiet) }
                if (record.isPartOfNetwork) {
                    Text(tr(StayAdvice.PART, record.swept ?: 0, record.total ?: 0), style = MaterialTheme.typography.bodyMedium, color = quiet)
                }
            }
        }
    },
)

/** What it is called: by itself, by its maker, or by what it is. */
internal fun StayFinding.title(): String {
    val tag = TrackerAssessment.Kind.entries.firstOrNull { it.code == value }
    return when {
        tag != null -> tr(tag.label).let { if ((count ?: 1) > 1) "$it × $count" else it }
        name != null -> name
        maker != null -> maker
        has(StaySign.STREAM) -> tr("A device keeps sending data")
        else -> ip.orEmpty()
    }
}

/**
 * What was noticed, why, and what else it may be. The steps open under it. It leads nowhere: the address, the ports and
 * the picture of someone else's camera are not the user's to open.
 */
@Composable
private fun FindingCell(check: String, finding: StayFinding, onExplain: (Boolean) -> Unit) {
    val weight = StayWeight.of(finding.weight) ?: return
    var open by rememberSaveable(check, finding.id) { mutableStateOf(false) }
    val quiet = MaterialTheme.colorScheme.onSurfaceVariant
    val tint = if (weight == StayWeight.NOTE || finding.explained) quiet else Spectra.colors.warning
    val title = finding.title()
    val label = tr(weight.text)
    val where = listOfNotNull(
        finding.maker?.takeIf { it != title }, finding.ip?.takeIf { it != title },
        finding.rate?.let { bitrate(it * 8.0) }, finding.rssi?.let { "$it dBm" },
    ).joinToString(" · ")
    val lines = StayAdvice.about(finding).map { line -> line.label?.let { tr(line.text, tr(it)) } ?: tr(line.text) }
    val spoken = (listOf(label, title, where) + lines).filter { it.isNotEmpty() }.joinToString(". ")
    Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(Modifier.clearAndSetSemantics { contentDescription = spoken }, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            val art = DeviceArt.entries.firstOrNull { it.name.equals(finding.kind, ignoreCase = true) }
            if (art != null) DeviceArtView(art)
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                    Icon(if (weight == StayWeight.NOTE) Icons.Rounded.Info else Icons.Rounded.Warning, null, Modifier.size(16.dp), tint = tint)
                    Text(label, style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.SemiBold, color = tint)
                }
                Text(title, style = MaterialTheme.typography.bodyLarge)
                if (where.isNotEmpty()) Text(where, style = MaterialTheme.typography.bodySmall.merge(Tabular), color = quiet)
                for (line in lines) Text(line, style = MaterialTheme.typography.bodyMedium)
            }
        }
        FilterChip(selected = finding.explained, onClick = { onExplain(!finding.explained) }, label = { Text(tr(StayAdvice.EXPLAINED)) })
        WhatToDo(open, StayAdvice.steps(finding)) { open = !open }
    }
}

/** "What to do", which opens the steps. */
@Composable
private fun WhatToDo(open: Boolean, steps: List<String>, onClick: () -> Unit) {
    val quiet = MaterialTheme.colorScheme.onSurfaceVariant
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(
            Modifier.fillMaxWidth().clickable(onClick = onClick).heightIn(min = 48.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(tr(StayAdvice.DO), Modifier.weight(1f).semantics { heading() }, style = MaterialTheme.typography.titleSmall)
            Icon(if (open) Icons.Rounded.ExpandLess else Icons.Rounded.ExpandMore, null, tint = quiet)
        }
        if (open) steps.forEachIndexed { index, step ->
            Row(Modifier.semantics(mergeDescendants = true) {}, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Text("${index + 1}.", style = MaterialTheme.typography.bodyMedium.merge(Tabular), color = quiet)
                Text(tr(step), style = MaterialTheme.typography.bodyMedium)
            }
        }
    }
}

// The room

private fun LazyListScope.room(model: SpectraModel) = card(
    header = tr(StayAdvice.ROOM),
    key = "room",
    dividerInset = 54.dp,
    rows = StayRoom.entries.map { item -> { RoomRow(item, model.stays.room[item.code]) { model.stays.mark(item, it) } } },
)

@Composable
private fun RoomRow(item: StayRoom, mark: CheckupMark?, onMark: (String?) -> Unit) {
    var menu by remember { mutableStateOf(false) }
    // The steps open with the mark; who has read them can fold them away.
    var open by rememberSaveable(item, mark?.state) { mutableStateOf(true) }
    val (icon, tint) = when (mark?.state) {
        StayRoom.OK -> Icons.Rounded.Visibility to MaterialTheme.colorScheme.primary
        StayRoom.ODD -> Icons.AutoMirrored.Rounded.Help to Spectra.colors.warning
        else -> Icons.Rounded.RadioButtonUnchecked to MaterialTheme.colorScheme.onSurfaceVariant
    }
    Column {
        Box {
            ListRow(
                title = tr(item.text),
                detail = when (mark?.state) {
                    StayRoom.OK -> tr(StayAdvice.LOOKED)
                    StayRoom.ODD -> tr(StayAdvice.ODD)
                    else -> tr("Not marked")
                },
                titleLines = 6,
                leading = { Icon(icon, null, Modifier.size(24.dp), tint = tint) },
                onClick = { menu = true },
            )
            DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                val choose = @Composable { text: String, sign: ImageVector, state: String? ->
                    DropdownMenuItem(text = { Text(text) }, leadingIcon = { Icon(sign, null) }, onClick = {
                        menu = false
                        onMark(state)
                    })
                }
                if (mark?.state != StayRoom.OK) choose(tr(StayAdvice.LOOKED), Icons.Rounded.Visibility, StayRoom.OK)
                if (mark?.state != StayRoom.ODD) choose(tr(StayAdvice.ODD), Icons.AutoMirrored.Rounded.Help, StayRoom.ODD)
                if (mark != null) choose(tr("Remove the mark"), Icons.Rounded.RadioButtonUnchecked, null)
            }
        }
        if (mark?.state == StayRoom.ODD) Box(Modifier.padding(start = 54.dp, end = 16.dp, bottom = 12.dp)) {
            WhatToDo(open, StayAdvice.steps(item)) { open = !open }
        }
    }
}

// What was not checked, and what cannot be

private fun LazyListScope.missed(record: StayRecord, context: Context) = card(
    header = tr("Not checked"),
    key = "missed",
    rows = buildList {
        for (block in record.missed) add {
            val reason = record.reason(block)
            val why = reason?.let { tr(it.text) }.orEmpty()
            val hint = if (reason == StayReason.NO_PERMISSION) hint(CheckupBlock.TRACKERS, context) else null
            val spoken = tr("%s: not checked. %s", tr(block.text), listOfNotNull(why, hint).joinToString(". "))
            ListRow(
                title = tr(block.text),
                subtitle = why,
                detailContent = hint?.let { { Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant) } },
                titleLines = 3,
                subtitleLines = 6,
                modifier = Modifier.clearAndSetSemantics { contentDescription = spoken },
            )
        }
        if (record.missed.any { record.reason(it) == StayReason.NO_PERMISSION }) add {
            ActionRow(tr("Open Settings"), Icons.Rounded.Settings, onClick = {
                context.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", context.packageName, null)))
            })
        }
    },
)

/** Always open, before the check and under every result. */
private fun LazyListScope.limits(hearsOnly24: Boolean) = card(
    header = tr(StayAdvice.LIMITS),
    key = "limits",
    dividerInset = 52.dp,
    rows = StayAdvice.limits(hearsOnly24, StayAdvice.hidesGoogleTags(Build.VERSION.SDK_INT)).map { limit ->
        {
            ListRow(
                title = tr(limit),
                titleLines = 5,
                leading = { Icon(Icons.Rounded.VisibilityOff, null, Modifier.size(22.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant) },
            )
        }
    },
)
