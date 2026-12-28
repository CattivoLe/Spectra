package cattivole.spectra.ui

import androidx.compose.foundation.layout.Box
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.rounded.History
import androidx.compose.material.icons.rounded.MoreVert
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.unit.dp
import cattivole.spectra.SpectraModel
import cattivole.spectra.core.CheckupRecord
import cattivole.spectra.core.CheckupRules

private const val KEPT = "Checkups stay on this phone, the last 100"

/** The checkups made on this phone, day by day. The newest opens as the current one, the others only for reading. */
@Composable
fun CheckupHistoryScreen(model: SpectraModel, nav: Navigator) {
    model.generation
    val checkups = model.checkups
    val saved = checkups.document.checkups
    val days = remember(saved) { saved.byDay() }
    var menu by remember { mutableStateOf(false) }
    var deletingAll by rememberSaveable { mutableStateOf(false) }
    /** The checkup the user is asked about. */
    var deleting by rememberSaveable { mutableStateOf<String?>(null) }

    if (deletingAll) {
        Confirm(
            title = tr("Delete all checkups?"),
            text = listOfNotNull(
                tr("The results, the known devices and the answers about your networks are erased. The checklist and hidden actions stay."),
                if (model.stays.hasSomethingToDelete) tr("The check of a hotel or a rental is erased too.") else null,
            ).joinToString(" "),
            yes = tr("Delete"),
            danger = true,
            onDismiss = { deletingAll = false },
        ) { model.deleteAllCheckups() }
    }
    deleting?.let { id -> DeleteCheckup(onDismiss = { deleting = null }) { model.deleteCheckup(id) } }

    SpectraScreen(
        title = tr("Past checkups"),
        onBack = nav::back,
        actions = {
            // With an empty list too, while the known devices and the answers about networks are still there.
            if (checkups.hasSomethingToDelete || model.stays.hasSomethingToDelete) Box {
                IconButton(onClick = { menu = true }) { Icon(Icons.Rounded.MoreVert, contentDescription = tr("Checkup menu")) }
                DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                    DeleteItem(tr("Delete all checkups")) {
                        menu = false
                        deletingAll = true
                    }
                }
            }
        },
        overlay = {
            if (checkups.loaded && saved.isEmpty()) EmptyState(Icons.Rounded.History, tr("Your checkups will appear here"), tr(KEPT))
        },
    ) {
        for ((day, made) in days) {
            cardSection(
                made,
                header = day.heading(),
                key = { it.id },
                sectionKey = "$day",
                dividerInset = 60.dp,
            ) { record -> CheckupRow(model, record, onOpen = { nav.pastCheckup(record.id) }, onDelete = { deleting = record.id }) }
        }
        // Without a checkup there is no result to turn it off from.
        if (checkups.loaded && saved.isEmpty() && model.reminders.setting.on) card(key = "reminders", rows = listOf { RemindersRow(model, nav) })
        if (saved.isNotEmpty()) item(key = "kept") { SectionFooter(tr(KEPT)) }
    }
}

/** Verdict, time and network, and what changed. A long press asks what to do with it. */
@Composable
private fun CheckupRow(model: SpectraModel, record: CheckupRecord, onOpen: () -> Unit, onDelete: () -> Unit) {
    val checkups = model.checkups
    val verdict = CheckupRules.verdict(record)
    // Only the rows on the screen are compared, and again only when something was saved or deleted.
    val counts = remember(record, checkups.document) { record.counts(checkups.comparison(record)) }
    var menu by remember { mutableStateOf(false) }
    Box {
        ListRow(
            title = tr(verdict.text),
            subtitle = listOfNotNull(clockTime(record.finishedAt), record.where()).joinToString(" · "),
            detailContent = { Text(counts, style = MaterialTheme.typography.bodySmall.merge(Tabular), color = MaterialTheme.colorScheme.onSurfaceVariant) },
            titleLines = 3,
            leading = { VerdictSign(verdict) },
            trailing = { Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, null, tint = MaterialTheme.colorScheme.onSurfaceVariant) },
            onClick = onOpen,
            onLongClick = { menu = true },
        )
        DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
            DeleteItem(tr("Delete this checkup")) {
                menu = false
                onDelete()
            }
        }
    }
}
