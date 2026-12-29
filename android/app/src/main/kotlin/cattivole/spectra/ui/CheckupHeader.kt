package cattivole.spectra.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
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
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.History
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Report
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.Warning
import androidx.compose.material3.Button
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.FilledTonalIconButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.withResumed
import cattivole.spectra.SpectraModel
import cattivole.spectra.assistant.ui.AssistantNav
import cattivole.spectra.core.CheckupBlock
import cattivole.spectra.core.CheckupRecord
import cattivole.spectra.core.CheckupRules
import cattivole.spectra.core.CheckupSceneLayout
import cattivole.spectra.core.CheckupVerdict

/** The checkup at the top of the Checkup tab: the scene and the card under it. */
fun LazyListScope.checkupHeader(model: SpectraModel, nav: AssistantNav) {
    val running = model.checkup.running
    val latest = model.checkups.latest
    item(key = "checkup-scene", contentType = "scene") {
        val shown = if (running) model.checkup.soFar?.let { model.checkups.marked(it, model.checkup.hosts) } else latest
        CheckupScene(
            CheckupSceneLayout.of(shown, running),
            running,
            state = latest?.let { tr(CheckupRules.verdict(it).text) } ?: tr("No checkup yet"),
            opens = if (latest == null) tr("Opens the preparation") else tr("Opens the last result"),
            onOpen = when {
                latest != null -> nav::checkupResult
                running -> null
                else -> nav::checkupPreparation
            },
        )
    }
    card(
        key = "checkup",
        rows = buildList {
            add { StateRow(model, latest, nav) }
            if (running) {
                add { ProgressRow(tr(model.checkup.step.text), model.checkup.fraction) }
            } else {
                val line = latest?.let(::lastLine)
                if (line != null) add { LastLine(line, nav::checkupResult) }
            }
        },
    )
    stayRow(model, nav)
}

/** The clock in the tab's top bar: the checkups made before. */
@Composable
fun PastCheckupsButton(nav: AssistantNav) {
    IconButton(onClick = nav::pastCheckups) { Icon(Icons.Rounded.History, contentDescription = tr("Past checkups")) }
}

/**
 * A checkup asked for from an old result has ended: the new one opens, as the old one was open. Only when it ends in
 * front of the user: who has gone elsewhere meanwhile, or has a window of the tab open ([covered]), finds it at the top
 * of the tab.
 */
@Composable
fun OpenAwaitedResult(model: SpectraModel, nav: AssistantNav, covered: Boolean) {
    val running = model.checkup.running
    var watched by remember { mutableStateOf(false) }
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    LaunchedEffect(running, model.checkups.latest?.id, lifecycle) {
        if (running) watched = true
        // Only once the tab is in front: under the preparation, or on the way to it, nothing is decided.
        lifecycle.withResumed { if (model.settleAwaitedResult(watched && !covered)) nav.checkupResult() }
    }
}

/** What becomes of the wait for a result that was asked for from an old one. */
internal enum class AwaitedResult {
    /** Nothing was asked for, or it is still on its way. */
    WAIT,

    /** It is here and opens. */
    OPEN,

    /** It will not open any more: it came while the user was elsewhere, or it will not come. */
    DROP,
}

/**
 * Asked while the tab is in front. [before] are the checkups there were when the new one was asked for, null when none
 * was: by them the new one is told even if the newest was deleted meanwhile. [underway] is a checkup that runs or is
 * about to; [watched] is that the tab has shown it running and is not covered by a window now.
 */
internal fun awaitedResult(before: Set<String>?, underway: Boolean, watched: Boolean, latest: String?): AwaitedResult = when {
    before == null || underway -> AwaitedResult.WAIT
    // Back from the preparation, or nothing came of it.
    latest == null || latest in before -> AwaitedResult.DROP
    watched -> AwaitedResult.OPEN
    else -> AwaitedResult.DROP
}

/** The screen stays on while a checkup or a hotel check runs, whatever tab is open: a dark one would end the checkup. */
@Composable
fun CheckupKeepsScreenOn(model: SpectraModel) {
    model.generation
    val on = model.checkup.running || model.stay.running
    val view = LocalView.current
    DisposableEffect(on) {
        view.keepScreenOn = on
        onDispose { view.keepScreenOn = false }
    }
}

/** What the last checkup came to, which opens the result, and the button that starts one. */
@Composable
private fun StateRow(model: SpectraModel, latest: CheckupRecord?, nav: AssistantNav) {
    val running = model.checkup.running
    val sign = @Composable {
        if (running || latest == null) {
            Icon(Icons.Rounded.Search, null, Modifier.size(SIGN), tint = MaterialTheme.colorScheme.primary)
        } else {
            VerdictSign(CheckupRules.verdict(latest))
        }
    }
    val words = @Composable { modifier: Modifier ->
        val opens = !running && latest != null
        Column(modifier.then(if (opens) Modifier.clickable(onClick = nav::checkupResult) else Modifier).padding(vertical = 4.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(
                    when {
                        running -> tr("Checking…##checkup")
                        latest == null -> tr("No checkup yet")
                        else -> tr(CheckupRules.verdict(latest).text)
                    },
                    style = MaterialTheme.typography.titleMedium,
                    modifier = Modifier.weight(1f, fill = false),
                )
                if (opens) Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, null, Modifier.size(18.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            if (!running) {
                Text(
                    latest?.let(::detail) ?: tr("Your network, connection, Bluetooth and this phone in one go"),
                    style = MaterialTheme.typography.bodySmall.merge(Tabular),
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        }
    }
    val button = @Composable {
        val start = { model.beginCheckup(prepare = nav::checkupPreparation) }
        when {
            running -> {
                val label = tr("Stop the checkup")
                FilledTonalButton(onClick = { model.checkup.stop() }, Modifier.semantics { contentDescription = label }) {
                    Text(tr("Stop"), maxLines = 1, softWrap = false)
                }
            }
            latest == null -> Button(onClick = start, enabled = !model.stay.running) { Text(tr("Start##checkup"), maxLines = 1, softWrap = false) }
            else -> FilledTonalIconButton(onClick = start, enabled = !model.stay.running) { Icon(Icons.Rounded.Refresh, contentDescription = tr("Repeat the checkup")) }
        }
    }
    val outer = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp)
    if (LocalDensity.current.fontScale > 1.3f) {
        Column(outer, verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                sign()
                words(Modifier.weight(1f))
            }
            button()
        }
    } else {
        Row(outer, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            sign()
            words(Modifier.weight(1f))
            button()
        }
    }
}

@Composable
private fun LastLine(text: String, onOpen: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().clickable(onClick = onOpen).heightIn(min = 48.dp).padding(horizontal = 16.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(text, style = MaterialTheme.typography.bodyMedium)
    }
}

private fun detail(record: CheckupRecord): String = when (CheckupRules.verdict(record)) {
    CheckupVerdict.ACT, CheckupVerdict.IMPROVE -> tr("%s · to fix: %d", dayTime(record.finishedAt), CheckupRules.fixes(record).size)
    CheckupVerdict.INCOMPLETE, CheckupVerdict.CLEAR ->
        tr("%s · checked %d of %d", dayTime(record.finishedAt), record.doneCount, CheckupBlock.entries.size)
}

/** The first thing to do, or what was not checked. */
private fun lastLine(record: CheckupRecord): String? = when (CheckupRules.verdict(record)) {
    CheckupVerdict.ACT, CheckupVerdict.IMPROVE -> {
        val fixes = CheckupRules.fixes(record)
        val first = fixes.first().title()
        if (fixes.size == 1) first else tr("%s · %d more", first, fixes.size - 1)
    }
    CheckupVerdict.INCOMPLETE -> record.missedWords()
    CheckupVerdict.CLEAR -> null
}

private val SIGN = 30.dp

/** The verdict's sign: a shape as well as a colour, and never green. */
@Composable
internal fun VerdictSign(verdict: CheckupVerdict, size: Dp = SIGN) {
    val quiet = MaterialTheme.colorScheme.onSurfaceVariant
    val (icon, tint) = when (verdict) {
        CheckupVerdict.ACT -> Icons.Rounded.Report to Spectra.colors.danger
        CheckupVerdict.IMPROVE -> Icons.Rounded.Warning to Spectra.colors.warning
        CheckupVerdict.INCOMPLETE -> Icons.AutoMirrored.Rounded.Help to quiet
        CheckupVerdict.CLEAR -> Icons.Rounded.CheckCircle to MaterialTheme.colorScheme.primary
    }
    Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(size))
}
