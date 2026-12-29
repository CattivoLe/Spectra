package cattivole.spectra.ui

import android.Manifest
import android.content.Context
import android.content.Intent
import android.os.Build
import android.provider.Settings
import android.view.HapticFeedbackConstants
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.rounded.Bluetooth
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.Delete
import androidx.compose.material.icons.rounded.ExpandLess
import androidx.compose.material.icons.rounded.ExpandMore
import androidx.compose.material.icons.rounded.History
import androidx.compose.material.icons.rounded.IosShare
import androidx.compose.material.icons.rounded.LocationOn
import androidx.compose.material.icons.rounded.MoreVert
import androidx.compose.material.icons.rounded.RadioButtonUnchecked
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.RemoveCircleOutline
import androidx.compose.material.icons.rounded.Settings
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import cattivole.spectra.SpectraModel
import cattivole.spectra.core.CheckupAction
import cattivole.spectra.core.CheckupAdvice
import cattivole.spectra.core.CheckupBlock
import cattivole.spectra.core.CheckupChange
import cattivole.spectra.core.CheckupChecklist
import cattivole.spectra.core.CheckupMark
import cattivole.spectra.core.CheckupNetwork
import cattivole.spectra.core.CheckupPlace
import cattivole.spectra.core.CheckupProgress
import cattivole.spectra.core.CheckupReason
import cattivole.spectra.core.CheckupRecheck
import cattivole.spectra.core.CheckupRecord
import cattivole.spectra.core.CheckupRule
import cattivole.spectra.core.CheckupRules
import cattivole.spectra.core.CheckupStore
import cattivole.spectra.core.CheckupTarget
import cattivole.spectra.core.CheckupWeight
import cattivole.spectra.core.DeviceArt
import cattivole.spectra.core.FindingSign
import cattivole.spectra.core.TrackerAssessment
import cattivole.spectra.core.TrackerDetector
import cattivole.spectra.core.code
import cattivole.spectra.core.fingerprints
import cattivole.spectra.core.sentences
import cattivole.spectra.core.sign
import cattivole.spectra.platform.CheckupLink
import cattivole.spectra.platform.LanScanner
import cattivole.spectra.platform.Permissions
import cattivole.spectra.platform.device
import cattivole.spectra.platform.isStillOn
import kotlinx.coroutines.delay

// Preparation

/** What the checkup lacks and whose network this is. Opened only while something of it is not settled. */
@Composable
fun CheckupPreparationScreen(model: SpectraModel, nav: Navigator) {
    model.generation
    val context = LocalContext.current
    val request = LocalRequestPermissions.current
    var link by remember { mutableStateOf<CheckupLink?>(null) }
    /** The accesses have been asked for, or none was missing: what is left is the question about the network. */
    var asked by rememberSaveable { mutableStateOf(model.checkupAccessSettled || Permissions.missing(context).isEmpty()) }
    var asking by rememberSaveable { mutableStateOf(false) }
    /** "Continue" was pressed here: only then the checkup may begin by itself. */
    var agreed by rememberSaveable { mutableStateOf(false) }
    /** What is remembered about the network of [link]. */
    var owned by remember { mutableStateOf<Boolean?>(null) }
    /** What the app lacks; it changes when something is allowed in the settings. */
    var missing by remember { mutableStateOf(Permissions.missing(context)) }
    /** The question has been on the screen: losing the network then is the user's to answer too. */
    var questioned by rememberSaveable { mutableStateOf(false) }
    val start = { found: CheckupLink, own: Boolean? ->
        model.startCheckup(found, own)
        // The checkup shows itself at the top of the tab.
        nav.checkupHeader()
    }
    // The network's name comes a moment after the access to it, and the phone may move to another one meanwhile.
    // Only while the screen is in front: a checkup must not begin behind the user's back.
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    LaunchedEffect(asked, lifecycle) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            while (!model.checkup.running) {
                val (found, own) = model.checkupNetwork()
                link = found
                owned = own
                when (preparation(asked, agreed, questioned, found, own)) {
                    Preparation.START -> return@repeatOnLifecycle start(found, own)
                    Preparation.QUESTION -> questioned = true
                    else -> Unit
                }
                delay(1000)
            }
        }
    }
    // Back from the system's question, or from the app's settings when the system does not ask any more.
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) {
        val left = Permissions.missing(context)
        if (left != missing) {
            // Allowed in the settings: nothing but this tells the app.
            model.permissionsChanged()
            missing = left
        }
        if (goesOn(asking, left)) asked = true
    }
    val now = link
    SpectraScreen(title = tr("Before the checkup"), onBack = nav::back) {
        when (preparation(asked, agreed, questioned, now, owned)) {
            Preparation.ACCESS -> access(context, missing, model.accessAsked, now) {
                agreed = true
                // Nothing may be missing any more. The system then has nothing to ask, and the screen would not come back.
                if (goesOn(asking = false, Permissions.missing(context))) asked = true
                asking = true
                request()
            }
            Preparation.QUESTION -> question(now?.network, context, missing) { own ->
                if (now != null) {
                    model.answerCheckup(now, own)
                    start(now, own)
                }
            }
            Preparation.READY -> {
                if (now?.isLocal == false) freeCard(key = "no-network") {
                    Text(tr(NO_NETWORK), style = MaterialTheme.typography.bodyMedium)
                }
                proceed { now?.let { start(it, owned) } }
                keepOpen()
            }
            Preparation.START, Preparation.WAIT -> Unit
        }
    }
}

/** What the screen before a checkup shows. */
internal enum class Preparation {
    ACCESS, QUESTION,

    /** Nothing is missing: only "Continue" is left. */
    READY,

    /** Nothing is left to ask, and "Continue" was pressed already. */
    START,

    /** The network is not known yet. */
    WAIT,
}

/** [own] is what is remembered about the network of [link]. */
internal fun preparation(asked: Boolean, agreed: Boolean, questioned: Boolean, link: CheckupLink?, own: Boolean?): Preparation = when {
    !asked -> Preparation.ACCESS
    link == null -> Preparation.WAIT
    link.isLocal && own == null -> Preparation.QUESTION
    agreed && (link.isLocal || !questioned) -> Preparation.START
    else -> Preparation.READY
}

/** Whether the accesses are done with: they have been asked for, or none is [missing]. */
internal fun goesOn(asking: Boolean, missing: List<String>): Boolean = asking || missing.isEmpty()

private fun LazyListScope.access(context: Context, missing: List<String>, askedBefore: Boolean, link: CheckupLink?, onContinue: () -> Unit) {
    val refused = isRefused(askedBefore, mayAskAgain = Permissions.mayAskAgain(context, missing))
    card(
        key = "access",
        footer = if (link != null && !link.isLocal) tr(NO_NETWORK) else null,
        dividerInset = 70.dp,
        rows = buildList {
            add { Words(tr("Spectra needs access to a few things. The phone will ask about them. Whatever you do not allow stays unchecked.")) }
            if (!Permissions.hasLocation(context)) add {
                AccessRow(
                    Icons.Rounded.LocationOn, tr("Location"),
                    tr("Android gives apps the network's name and protection only with precise location. The checkup does not store where you are."),
                    refused,
                )
            }
            if (!Permissions.hasNearby(context)) add {
                AccessRow(Icons.Rounded.Bluetooth, tr("Nearby devices"), tr("To notice tracking tags near you and to see the Wi‑Fi around."), refused)
            }
        },
    )
    proceed(onContinue)
    keepOpen()
}

private fun LazyListScope.keepOpen() = item(key = "keep-open") {
    SectionFooter(tr("Keep Spectra open until the checkup ends: it stops when the app goes to the background."))
}

private const val NO_NETWORK = "There is no Wi‑Fi now, so only Bluetooth and the phone itself will be checked."

private fun LazyListScope.proceed(onContinue: () -> Unit) = item(key = "continue") {
    Button(onClick = onContinue, Modifier.fillMaxWidth().padding(start = 16.dp, end = 16.dp, top = 20.dp).heightIn(min = 48.dp)) {
        Text(tr("Continue"))
    }
}

/**
 * Whether an access that is missing was refused, or has not been asked for yet: Android does not say. [mayAskAgain] is
 * its word that one was refused and the question can still be shown.
 */
internal fun isRefused(askedBefore: Boolean, mayAskAgain: Boolean): Boolean = askedBefore || mayAskAgain

/** An access the app misses. Once [refused], the settings are the sure way: Android stops asking after the second "no". */
@Composable
private fun AccessRow(icon: ImageVector, title: String, text: String, refused: Boolean) {
    ListRow(
        title = title,
        subtitle = text,
        subtitleLines = 10,
        detail = if (refused) null else tr("Not asked yet"),
        detailContent = if (refused) ({ Refused() }) else null,
        leading = { IconTile(icon, MaterialTheme.colorScheme.primary) },
    )
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun Refused() {
    FlowRow(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(tr("Not allowed"), Modifier.align(Alignment.CenterVertically), style = MaterialTheme.typography.bodySmall, color = Spectra.colors.warning)
        SettingsButton()
    }
}

@Composable
private fun SettingsButton() {
    val context = LocalContext.current
    FilledTonalButton(onClick = { Permissions.openSettings(context) }) { Text(tr("Open Settings")) }
}

@OptIn(ExperimentalLayoutApi::class)
private fun LazyListScope.question(network: CheckupNetwork?, context: Context, missing: List<String>, onAnswer: (own: Boolean) -> Unit) {
    val hasLocation = Manifest.permission.ACCESS_FINE_LOCATION !in missing
    freeCard(key = "question") {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Text(tr("Is this your network?"), style = MaterialTheme.typography.headlineSmall, modifier = Modifier.semantics { heading() })
            network?.ssid?.let { Text(tr("Wi‑Fi “%s”", it), style = MaterialTheme.typography.titleMedium) }
            Text(tr("In your own network the checkup looks for devices and open ports. It does not scan other people's networks: for a hotel or a rental there is a separate check."), style = MaterialTheme.typography.bodyMedium)
            Quiet(OWN_HINT)
            if (network?.isRecognisable != true) {
                Quiet(nameless(hasLocation, Permissions.isLocationOn(context)))
                if (!hasLocation) SettingsButton()
            }
            // Both look the same: a filled one would suggest the answer, and only the person knows it.
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                FilledTonalButton(onClick = { onAnswer(true) }) { Text(tr("Yes, it is mine")) }
                FilledTonalButton(onClick = { onAnswer(false) }) { Text(tr("No, someone else's")) }
            }
        }
    }
}

private const val OWN_HINT =
    "Your own is the one you look after: at home or in your office. In a hotel, a café or at friends' it is someone else's."

// Result

/**
 * What a checkup came to: what to do, what was not checked and why, what changed. Without [id] it is the last one. An
 * older one, opened from the list, is only for reading: the devices may have other addresses by now, and the checklist is about today.
 */
@Composable
fun CheckupResultScreen(model: SpectraModel, nav: Navigator, id: String? = null) {
    model.generation
    val checkups = model.checkups
    /** Deleted here: it stays as it was while the list comes in. */
    var deleted by remember { mutableStateOf<Pair<CheckupRecord, Boolean>?>(null) }
    val record = deleted?.first ?: if (id == null) checkups.latest else checkups.find(id)
    val old = deleted?.second ?: (record != null && !checkups.isCurrent(record.id))
    LaunchedEffect(checkups.loaded, record == null) {
        if (checkups.loaded && record == null) if (id == null) nav.checkupHeader() else nav.leaveDeletedCheckup()
    }
    val context = LocalContext.current
    var all by rememberSaveable { mutableStateOf(false) }
    var showsHidden by rememberSaveable { mutableStateOf(false) }
    var showsChanges by rememberSaveable { mutableStateOf(false) }
    var menu by remember { mutableStateOf(false) }
    // What each question is about: another checkup may end and take the place of this one on the screen meanwhile.
    var hiding by rememberSaveable { mutableStateOf<HideQuestion?>(null) }
    var deleting by rememberSaveable { mutableStateOf<String?>(null) }
    var answering by rememberSaveable { mutableStateOf<CheckupNetwork?>(null) }
    var reporting by rememberSaveable { mutableStateOf<String?>(null) }
    /** One that was not saved is gone from the store once the next one ends. */
    var reported by remember { mutableStateOf<CheckupRecord?>(null) }

    reporting?.let { asked ->
        val subject = checkups.reported(asked, reported)
        if (subject == null) {
            LaunchedEffect(asked, checkups.loaded) { if (checkups.loaded) reporting = null }
            return@let
        }
        CheckupReportSheet(subject, comparison = { checkups.comparison(subject) }, onDismiss = { reporting = null })
    }
    hiding?.let { asked ->
        val rule = asked.rule(checkups)
        if (rule == null) {
            // Not to come back if this checkup becomes the newest again.
            LaunchedEffect(asked, checkups.loaded) { if (checkups.loaded) hiding = null }
            return@let
        }
        Confirm(
            title = tr("Hide this action?"),
            text = if (rule.hiddenEverywhere) {
                tr("It will not affect the result on any network. It returns by itself if it becomes more urgent.")
            } else {
                tr("It will not affect the result on this network. It returns by itself if it becomes more urgent or another device gets the same problem.")
            },
            yes = tr("Hide"),
            onDismiss = { hiding = null },
        ) { checkups.hide(rule, asked.id) }
    }
    deleting?.let { asked ->
        DeleteCheckup(onDismiss = { deleting = null }) {
            deleted = record?.let { it to old }
            nav.leaveDeletedCheckup()
            model.deleteCheckup(asked)
        }
    }
    val network = record?.network
    answering?.let { asked ->
        AlertDialog(
            onDismissRequest = { answering = null },
            title = { Text(tr("Is this your network?")) },
            text = { Text(tr(OWN_HINT)) },
            confirmButton = {
                TextButton(onClick = {
                    answering = null
                    checkups.answer(asked, own = true)
                }) { Text(tr("Yes, it is mine")) }
            },
            dismissButton = {
                TextButton(onClick = {
                    answering = null
                    checkups.answer(asked, own = false)
                }) { Text(tr("No, someone else's")) }
            },
        )
    }

    // A finding was put right: its row is gone, so the word of it comes from the screen.
    val fixes = model.recheck.fixes
    var told by remember(model.recheck) { mutableStateOf(fixes) }
    val view = LocalView.current
    LaunchedEffect(fixes) {
        if (fixes == told) return@LaunchedEffect
        told = fixes
        if (Build.VERSION.SDK_INT >= 30) view.performHapticFeedback(HapticFeedbackConstants.CONFIRM)
        @Suppress("DEPRECATION")
        view.announceForAccessibility(tr("Fixed"))
    }

    SpectraScreen(
        title = tr("Checkup"),
        onBack = nav::back,
        actions = {
            if (record != null && deleted == null) {
                IconButton(onClick = {
                    reporting = record.id
                    reported = record
                }) { Icon(Icons.Rounded.IosShare, contentDescription = tr("Share report")) }
            }
            // One that was not saved has nothing to delete.
            if (record != null && deleted == null && checkups.isSaved(record.id)) Box {
                IconButton(onClick = { menu = true }) { Icon(Icons.Rounded.MoreVert, contentDescription = tr("Checkup menu")) }
                DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                    DeleteItem(tr("Delete this checkup")) {
                        menu = false
                        deleting = record.id
                    }
                }
            }
        },
    ) {
        if (record == null) return@SpectraScreen
        if (old) freeCard(key = "old") {
            Text(record.oldNote(), style = MaterialTheme.typography.bodyMedium)
            Button(
                onClick = {
                    nav.checkupHeader()
                    model.beginCheckup(opensResult = true, prepare = nav::checkupPreparation)
                },
                Modifier.padding(top = 10.dp),
                enabled = !model.checkup.running && !model.stay.running,
            ) { Text(tr("Check up now")) }
        }
        verdict(record, checkups.progress(record))
        checkups.comparison(record)?.takeIf { it.isWorthShowing }?.let { comparison ->
            card(
                header = tr("Since the last checkup"),
                key = "comparison",
                rows = buildList {
                    if (comparison.hasNoChanges) {
                        add { Words(comparison.title()) }
                    } else {
                        // Folded, so that a long list does not push the actions off the screen.
                        add { FoldRow(comparison.title(), showsChanges) { showsChanges = !showsChanges } }
                        if (showsChanges) {
                            changes(tr("Fixed"), comparison.fixed)
                            changes(tr("New##checkup"), comparison.new)
                            changes(goneTitle(old), comparison.gone)
                        }
                    }
                },
            )
        }
        val pick = CheckupRules.pick(CheckupRules.visible(record))
        card(
            header = tr("What to fix"),
            key = "actions",
            rows = buildList {
                for (action in if (all) pick.shown + pick.more else pick.shown) {
                    add { ActionCell(model, nav, record, action, onHide = if (old) null else ({ hiding = HideQuestion(record.id, action.rule) })) }
                }
                if (pick.more.isNotEmpty()) add {
                    ActionRow(
                        if (all) tr("Show fewer") else tr("%d more", pick.more.size),
                        if (all) Icons.Rounded.ExpandLess else Icons.Rounded.ExpandMore,
                        onClick = { all = !all },
                    )
                }
            },
        )
        // What another look at one finding has found put right.
        val fixed = record.fixed.filter { CheckupRule.of(it.rule) != null }
        if (fixed.isNotEmpty()) card(
            header = tr("Fixed"),
            key = "fixed",
            rows = fixed.map { fix ->
                {
                    ListRow(
                        title = fix.action.title(),
                        subtitle = tr("Checked: %s", dayTime(fix.at)),
                        titleLines = 4,
                        leading = { Icon(Icons.Rounded.CheckCircle, null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(22.dp)) },
                    )
                }
            },
        )
        missed(record, context, old, busy = model.checkup.running || model.stay.running) {
            nav.checkupHeader()
            model.beginCheckup(prepare = nav::checkupPreparation)
        }
        val hidden = CheckupRules.hidden(record)
        if (hidden.isNotEmpty()) card(
            key = "hidden",
            rows = buildList {
                add { FoldRow(tr("Hidden by you: %d", hidden.size), showsHidden) { showsHidden = !showsHidden } }
                if (showsHidden) for (action in hidden) add {
                    Column(Modifier.fillMaxWidth().padding(start = 16.dp, end = 16.dp, top = 12.dp, bottom = if (old) 12.dp else 4.dp)) {
                        Text(action.title(), style = MaterialTheme.typography.bodyLarge)
                        if (!old) TextButton(onClick = { CheckupRule.of(action.rule)?.let { checkups.restore(it, record.id) } }) {
                            Text(tr("Show again"))
                        }
                    }
                }
            },
        )
        if (!old) checklist(model, record)
        val done = CheckupBlock.entries.filter(record::isDone)
        card(
            header = tr("What was checked"),
            key = "checked",
            rows = done.map { block ->
                {
                    val words = tr("%s: checked", block.title())
                    ListRow(
                        title = block.title(),
                        subtitle = block.note(),
                        subtitleLines = 6,
                        titleLines = 3,
                        leading = { Icon(Icons.Rounded.Check, null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(22.dp)) },
                        modifier = Modifier.clearAndSetSemantics { contentDescription = sentences(listOfNotNull(words, block.note())) },
                    )
                }
            },
        )
        if (network != null) network(context, model, record, network, old) { answering = network }
        card(
            key = "past",
            dividerInset = 52.dp,
            rows = buildList {
                // From the list, "Back" leads there.
                if (id == null) add { ListRow(
                    title = tr("Past checkups"),
                    titleLines = 2,
                    leading = { Icon(Icons.Rounded.History, null, Modifier.size(22.dp), tint = MaterialTheme.colorScheme.primary) },
                    trailing = { Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, null, tint = MaterialTheme.colorScheme.onSurfaceVariant) },
                    onClick = nav::pastCheckups,
                ) }
                if (!old) add { RemindersRow(model, nav) }
            },
        )
    }
}

/** "Hide this action?" about the checkup [id]. Saved with the screen. */
internal data class HideQuestion(val id: String, val rule: String) : java.io.Serializable {
    /** What to hide; null, and the question closes, once that checkup is old: nothing can be hidden in it any more. */
    fun rule(checkups: CheckupStore): CheckupRule? = CheckupRule.of(rule)?.takeIf { checkups.isCurrent(id) }
}

/** Asks before one checkup is erased. */
@Composable
internal fun DeleteCheckup(onDismiss: () -> Unit, onYes: () -> Unit) = Confirm(
    title = tr("Delete this checkup?"),
    text = tr("Only this result is erased. The known devices and the answers about your networks stay."),
    yes = tr("Delete"),
    danger = true,
    onDismiss = onDismiss,
    onYes = onYes,
)

/** A red item of a menu. */
@Composable
internal fun DeleteItem(text: String, onClick: () -> Unit) = DropdownMenuItem(
    text = { Text(text, color = MaterialTheme.colorScheme.error) },
    leadingIcon = { Icon(Icons.Rounded.Delete, null, tint = MaterialTheme.colorScheme.error) },
    onClick = onClick,
)

/** A question with "Cancel" and [yes], which is red for what cannot be undone. */
@Composable
internal fun Confirm(title: String, text: String, yes: String, danger: Boolean = false, onDismiss: () -> Unit, onYes: () -> Unit) {
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(title) },
        text = { Text(text) },
        confirmButton = {
            TextButton(onClick = {
                onDismiss()
                onYes()
            }) { Text(yes, color = if (danger) MaterialTheme.colorScheme.error else Color.Unspecified) }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(tr("Cancel")) } },
    )
}

/** Plain words inside a card. */
@Composable
private fun Words(text: String) {
    Text(text, Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 12.dp), style = MaterialTheme.typography.bodyMedium)
}

/** The smaller, grey words under something. Takes the English key. */
@Composable
private fun Quiet(text: String, modifier: Modifier = Modifier) {
    Text(tr(text), modifier, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
}

private fun LazyListScope.verdict(record: CheckupRecord, progress: CheckupProgress?) = card(
    key = "verdict",
    rows = buildList {
        add {
            val verdict = CheckupRules.verdict(record)
            Row(
                Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}.padding(16.dp),
                horizontalArrangement = Arrangement.spacedBy(14.dp),
            ) {
                VerdictSign(verdict)
                Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    Text(tr(verdict.text), style = MaterialTheme.typography.titleLarge)
                    Text(dayTime(record.finishedAt), style = MaterialTheme.typography.bodySmall.merge(Tabular), color = MaterialTheme.colorScheme.onSurfaceVariant)
                    // What was left out is named once, with its reason, in its own card.
                    Text(tr("Checked %d of %d", record.doneCount, CheckupBlock.entries.size), style = MaterialTheme.typography.bodyMedium)
                }
            }
        }
        if (progress != null) add {
            Column(
                Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}.padding(horizontal = 16.dp, vertical = 12.dp),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Text(progress.title(), style = MaterialTheme.typography.bodyMedium)
                LinearProgressIndicator(
                    progress = { progress.fixed.toFloat() / progress.found },
                    modifier = Modifier.fillMaxWidth().clearAndSetSemantics {},
                )
                progress.sinceWords()?.let {
                    Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
        }
        if (record.place == CheckupPlace.FOREIGN.code) add {
            Words(tr("On someone else's network the usual checkup looks only at your connection, Bluetooth and the phone itself. To look for cameras, choose “Hotel or rental”."))
        }
        if (!record.isWorthSaving) add {
            Words(tr("Nothing could be checked except the phone itself, so this checkup was not saved."))
        }
    },
)

private fun MutableList<@Composable () -> Unit>.changes(title: String, changes: List<CheckupChange>) {
    if (changes.isEmpty()) return
    add {
        Column(
            Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}.padding(horizontal = 16.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            Text(title, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            for (change in changes) Text(change.title(), style = MaterialTheme.typography.bodyMedium)
        }
    }
}

/** A row that opens and closes what is under it. */
@Composable
private fun FoldRow(text: String, open: Boolean, onClick: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().clickable(onClick = onClick).heightIn(min = 52.dp).padding(horizontal = 16.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(text, Modifier.weight(1f), style = MaterialTheme.typography.bodyLarge)
        Icon(if (open) Icons.Rounded.ExpandLess else Icons.Rounded.ExpandMore, null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

/**
 * Title and urgency; opened, it says why and how, and leads to the place where it is done. Without [onHide] it is of an
 * old checkup, which leads nowhere: the address may be another device's by now.
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun ActionCell(model: SpectraModel, nav: Navigator, record: CheckupRecord, action: CheckupAction, onHide: (() -> Unit)?) {
    val rule = CheckupRule.of(action.rule) ?: return
    val weight = CheckupWeight.of(action.weight) ?: return
    val context = LocalContext.current
    var open by rememberSaveable(record.id, action.rule) { mutableStateOf(false) }
    val quiet = MaterialTheme.colorScheme.onSurfaceVariant
    val icon = weight.sign.icon
    val tint = weight.color()
    val title = action.title()
    val spoken = tr("%s. %s", weight.title(), title)
    Row(
        Modifier.fillMaxWidth().clickable { open = !open }.padding(horizontal = 16.dp, vertical = 11.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Column(Modifier.weight(1f).clearAndSetSemantics { contentDescription = spoken }, verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                Icon(icon, null, Modifier.size(16.dp), tint = tint)
                Text(weight.title(), style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.SemiBold, color = tint)
            }
            Text(title, style = MaterialTheme.typography.bodyLarge)
        }
        Icon(if (open) Icons.Rounded.ExpandLess else Icons.Rounded.ExpandMore, null, tint = quiet)
    }
    if (!open) return
    Column(Modifier.fillMaxWidth().padding(start = 16.dp, end = 16.dp, bottom = 8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        val heading = Modifier.semantics { heading() }
        Text(tr("Why it matters"), heading, style = MaterialTheme.typography.titleSmall)
        Text(tr(CheckupAdvice.why(rule, action)), style = MaterialTheme.typography.bodyMedium)
        Text(tr("How to fix"), heading, style = MaterialTheme.typography.titleSmall)
        val place = CheckupPlace.of(record.place) ?: CheckupPlace.NONE
        CheckupAdvice.steps(rule, action, place).forEachIndexed { index, step ->
            Row(Modifier.semantics(mergeDescendants = true) {}, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Text("${index + 1}.", style = MaterialTheme.typography.bodyMedium.merge(Tabular), color = quiet)
                Text(tr(step), style = MaterialTheme.typography.bodyMedium)
            }
        }
        if (onHide != null && CheckupRecheck.isPossible(rule)) Again(model, record, rule)
        if (onHide != null) FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            way(model, nav, context, record, rule, action)?.let { (label, go) -> FilledTonalButton(onClick = go) { Text(label) } }
            TextButton(onClick = onHide) { Text(tr("Hide")) }
        }
    }
}

/** Looks at this finding alone. What came of it stays under the steps; once fixed, the action leaves the list. */
@Composable
private fun Again(model: SpectraModel, record: CheckupRecord, rule: CheckupRule) {
    val recheck = model.recheck
    val quiet = MaterialTheme.colorScheme.onSurfaceVariant
    val running = recheck.isRunning(rule, record.id)
    val note = recheck.note(rule, record.id)
    Column(Modifier.fillMaxWidth().semantics { liveRegion = LiveRegionMode.Polite }, verticalArrangement = Arrangement.spacedBy(2.dp)) {
        if (running) {
            Row(
                Modifier.heightIn(min = 48.dp).semantics(mergeDescendants = true) {},
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
                Text(tr("Checking…"), style = MaterialTheme.typography.bodyMedium, color = quiet)
            }
        } else if (note != null) {
            Text(note.outcome.words(rule), style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.Medium)
            Text(tr("Checked: %s", dayTime(note.at)), style = MaterialTheme.typography.bodySmall.merge(Tabular), color = quiet)
        }
    }
    if (!running) FilledTonalButton(
        onClick = { recheck.check(rule, record.id) },
        enabled = recheck.running == null && !model.checkupUnderway && !model.stay.running,
    ) {
        Icon(Icons.Rounded.Refresh, null, Modifier.size(18.dp))
        Spacer(Modifier.width(8.dp))
        Text(tr("Check again"))
    }
}

/** The button of an action: its words and where it leads. */
private fun way(
    model: SpectraModel,
    nav: Navigator,
    context: Context,
    record: CheckupRecord,
    rule: CheckupRule,
    action: CheckupAction,
): Pair<String, () -> Unit>? {
    val lan = model.lan
    val toLan = tr("Open LAN") to nav::openLan
    return when (rule.target) {
        CheckupTarget.DEVICE -> {
            val device = action.subjects.singleOrNull()?.let { lan.device(it, record.network) }
            when {
                action.subjects.size > 1 -> tr("Show devices") to { nav.checkupDevices(record.id, rule.code) }
                device != null -> tr("Open the device") to { nav.host(device.ipAddress) }
                else -> toLan
            }
        }
        CheckupTarget.ROUTER -> {
            val router = lan.devices.firstOrNull { it.isGateway }?.takeIf { lan.isStillOn(record.network) }
            if (router == null) toLan else tr("Open the router") to { nav.host(router.ipAddress) }
        }
        CheckupTarget.CONNECTION -> tr("Open Connection") to { nav.connection() }
        CheckupTarget.TAG -> {
            val prints = action.subjects.flatMap { it.prints }
            val tag = TrackerDetector.trackers(model.ble.devices.values, System.currentTimeMillis())
                .firstOrNull { (_, found) -> found.level == TrackerAssessment.Level.ALERT && "kind:${found.kind.code}" in prints }
            if (tag == null) tr("Open Bluetooth") to nav::openBluetooth else tr("Open the tag") to { nav.ble(tag.first.address) }
        }
        CheckupTarget.BLUETOOTH -> tr("Open Bluetooth") to nav::openBluetooth
        CheckupTarget.LAN -> toLan
        CheckupTarget.SETTINGS -> tr("Open Settings") to { context.openSettings(rule) }
        CheckupTarget.NONE -> null
    }
}

/** The page of the system's settings where [rule] is put right, or their first page when this phone has no such one. */
private fun Context.openSettings(rule: CheckupRule) {
    val page = when (rule) {
        CheckupRule.OLD_PATCH -> "android.settings.SYSTEM_UPDATE_SETTINGS"
        CheckupRule.USB_DEBUGGING -> Settings.ACTION_APPLICATION_DEVELOPMENT_SETTINGS
        else -> Settings.ACTION_SECURITY_SETTINGS
    }
    runCatching { startActivity(Intent(page)) }.onFailure { runCatching { startActivity(Intent(Settings.ACTION_SETTINGS)) } }
}

/** A scan of [network] has ended since the app was opened. */
private fun LanScanner.hasScanned(network: CheckupNetwork?): Boolean =
    network != null && lastScanned?.mayBe(network) == true && isStillOn(network)

/** An [old] one says only why: what the phone allows now is not what it allowed then. */
private fun LazyListScope.missed(record: CheckupRecord, context: Context, old: Boolean, busy: Boolean, onAgain: () -> Unit) {
    val reasons = record.missed.mapNotNull(record::reason)
    card(
        header = tr("Not checked"),
        key = "missed",
        rows = buildList {
            for (block in record.missed) add {
                val reason = record.reason(block)
                val why = reason?.let { tr(it.text) }.orEmpty()
                val hint = if (reason == CheckupReason.NO_PERMISSION && !old) hint(block, context) else null
                val spoken = tr("%s: not checked. %s", block.title(), sentences(listOfNotNull(why, hint)))
                ListRow(
                    title = block.title(),
                    subtitle = why,
                    detailContent = hint?.let { { Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant) } },
                    titleLines = 3,
                    subtitleLines = 4,
                    modifier = Modifier.clearAndSetSemantics { contentDescription = spoken },
                )
            }
            if (old) return@buildList
            if (CheckupReason.NO_PERMISSION in reasons) add {
                ActionRow(tr("Open Settings"), Icons.Rounded.Settings, onClick = { Permissions.openSettings(context) })
            }
            if (reasons.any(::isWorthRetrying)) add {
                ActionRow(tr("Check again"), Icons.Rounded.Refresh, onClick = onAgain, enabled = !busy)
            }
        },
    )
}

/** Another run may get further. Without access, on someone else's network or on a cable it would not. */
private fun isWorthRetrying(reason: CheckupReason): Boolean = when (reason) {
    CheckupReason.NO_PERMISSION, CheckupReason.FOREIGN_NETWORK, CheckupReason.WIRED, CheckupReason.UNSUPPORTED -> false
    else -> true
}

/** Which access to allow for [block]. Up to Android 11 Bluetooth is heard only with the location. */
internal fun hint(block: CheckupBlock, context: Context): String? = when {
    !Permissions.hasLocation(context) && (block == CheckupBlock.WIFI || Build.VERSION.SDK_INT < 31) ->
        tr("Allow precise location in the app's settings: without it the system does not share Wi‑Fi details.")
    block == CheckupBlock.TRACKERS && !Permissions.hasNearby(context) ->
        tr("Allow “Nearby devices” in the app's settings: without it tags cannot be heard.")
    else -> null
}

/** Whose network it is; for an [old] checkup, whose it was called then. */
private fun LazyListScope.network(context: Context, model: SpectraModel, record: CheckupRecord, network: CheckupNetwork, old: Boolean, onChange: () -> Unit) {
    val was = record.place == CheckupPlace.OWN.code
    val own = if (old) was else model.checkups.known(network)?.own ?: was
    card(
        header = tr("Network"),
        key = "network",
        footer = when {
            old -> null
            !network.isRecognisable -> tr(nameless(Permissions.hasLocation(context), Permissions.isLocationOn(context)))
            own != was -> tr("The new answer applies from the next checkup.")
            else -> null
        },
        rows = listOf {
            ListRow(
                title = if (own) tr("Your network") else tr("Someone else's network"),
                subtitle = network.ssid?.let { tr("Wi‑Fi “%s”", it) },
                titleLines = 2,
                trailing = if (network.isRecognisable && !old) ({ TextButton(onClick = onChange) { Text(tr("Change")) } }) else null,
            )
        },
    )
}

// Checklist

/** What the phone knows of its own protection, and what the user has to look at and mark. */
private fun LazyListScope.checklist(model: SpectraModel, record: CheckupRecord) {
    if (record.isDone(CheckupBlock.PHONE)) {
        val found = record.actions.associateBy { CheckupRule.of(it.rule) }
        val patch = found[CheckupRule.OLD_PATCH]?.value ?: Build.VERSION.SECURITY_PATCH
        card(
            header = tr("The phone knows by itself"),
            key = "phone-knows",
            rows = buildList {
                val locked = CheckupRule.SCREEN_LOCK_OFF !in found
                add { KnownRow(if (locked) tr("Screen lock is on") else tr("Screen lock is off"), if (locked) null else CheckupWeight.NOW) }
                if (patch.isNotEmpty()) add {
                    KnownRow(tr("Last security patch: %s", patchDate(patch)), CheckupWeight.SOON.takeIf { CheckupRule.OLD_PATCH in found })
                }
                val debugging = CheckupRule.USB_DEBUGGING in found
                add { KnownRow(if (debugging) tr("USB debugging is on") else tr("USB debugging is off"), CheckupWeight.TIP.takeIf { debugging }) }
            },
        )
    }
    val marks = model.checkups.document.checklist
    card(
        header = tr("Check for yourself"),
        key = "checklist",
        footer = tr("The app cannot see these. You set the marks yourself."),
        dividerInset = 54.dp,
        rows = CheckupChecklist.entries.map { item -> { MarkRow(item, marks[item.code]) { model.checkups.mark(item, it) } } },
    )
}

/** [trouble] is the urgency of the action it became; null when there is none. */
@Composable
private fun KnownRow(text: String, trouble: CheckupWeight?) {
    ListRow(title = text, titleLines = 3, leading = { FindingMark(trouble?.sign ?: FindingSign.FINE, size = 22.dp) })
}

@Composable
private fun MarkRow(item: CheckupChecklist, mark: CheckupMark?, onMark: (String?) -> Unit) {
    var menu by remember { mutableStateOf(false) }
    val quiet = MaterialTheme.colorScheme.onSurfaceVariant
    val (icon, tint) = when (mark?.state) {
        CheckupMark.DONE -> Icons.Rounded.CheckCircle to MaterialTheme.colorScheme.primary
        CheckupMark.SKIP -> Icons.Rounded.RemoveCircleOutline to quiet
        else -> Icons.Rounded.RadioButtonUnchecked to quiet
    }
    Box {
        ListRow(
            title = tr(item.text),
            subtitle = tr(item.where),
            detail = when (mark?.state) {
                CheckupMark.DONE -> tr("Done · %s", date(mark.at))
                CheckupMark.SKIP -> tr("Not for me")
                else -> tr("Not marked")
            },
            titleLines = 4,
            subtitleLines = 3,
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
            if (mark?.state != CheckupMark.DONE) choose(tr("Mark as done"), Icons.Rounded.CheckCircle, CheckupMark.DONE)
            if (mark?.state != CheckupMark.SKIP) choose(tr("Not for me"), Icons.Rounded.RemoveCircleOutline, CheckupMark.SKIP)
            if (mark != null) choose(tr("Remove the mark"), Icons.Rounded.RadioButtonUnchecked, null)
        }
    }
}

// The devices of one action

/**
 * One that is gone from the list leads to the LAN tab. Once another checkup has ended, this one is old and only for
 * reading: the address may be another device's by now.
 */
@Composable
fun CheckupDevicesScreen(model: SpectraModel, nav: Navigator, id: String, rule: String) {
    model.generation
    val record = model.checkups.find(id)
    val old = !model.checkups.isCurrent(id)
    val subjects = record?.actions?.firstOrNull { it.rule == rule }?.subjects.orEmpty()
    SpectraScreen(title = tr("Devices on the network"), onBack = nav::back) {
        card(
            key = "devices",
            dividerInset = 74.dp,
            rows = subjects.map { subject ->
                {
                    val device = model.lan.device(subject, record?.network)
                    ListRow(
                        title = subject.title,
                        subtitle = subject.whereabouts(device != null, model.lan.hasScanned(record?.network), old),
                        leading = { DeviceArtView(DeviceArt.entries.firstOrNull { it.name.equals(subject.kind, ignoreCase = true) } ?: DeviceArt.UNKNOWN) },
                        trailing = if (old) null else ({ Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, null, tint = MaterialTheme.colorScheme.onSurfaceVariant) }),
                        onClick = if (old) null else ({ if (device == null) nav.openLan() else nav.host(device.ipAddress) }),
                    )
                }
            },
        )
    }
}
