package cattivole.spectra.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.SheetValue
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import cattivole.spectra.core.CheckupComparison
import cattivole.spectra.core.CheckupRecord
import cattivole.spectra.core.CheckupStore
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch

/**
 * The checkup [id] the report was asked about, though another may have ended since; null, and the sheet closes, once it
 * is deleted. [kept] is the record as it was then: one that was not saved is not in the store any more.
 */
internal fun CheckupStore.reported(id: String, kept: CheckupRecord?): CheckupRecord? =
    find(id) ?: kept?.takeIf { it.id == id && !it.isWorthSaving }

/**
 * Waits while [isClosing]. A sheet lets go of its content only when it is out of sight: a report made on the way there
 * must not be shared, though one the finger brought back still may.
 */
internal suspend fun whileClosing(isClosing: () -> Boolean) {
    snapshotFlow(isClosing).first { !it }
}

/** Asks whether the report has names in it, makes it and hands it to the system's share sheet. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun CheckupReportSheet(record: CheckupRecord, comparison: () -> CheckupComparison?, onDismiss: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val sheet = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    /** Off each time the sheet opens: a report with names must be asked for. */
    var names by rememberSaveable { mutableStateOf(false) }
    var creating by remember { mutableStateOf(false) }
    var failed by remember { mutableStateOf(false) }
    val create = {
        creating = true
        failed = false
        val changes = comparison()
        // Ends with the sheet: a report nobody waits for is not shared.
        scope.launch {
            try {
                val report = createCheckupReport(context, record, changes, names) { whileClosing { sheet.targetValue == SheetValue.Hidden } }
                shareCheckupReport(context, report)
                onDismiss()
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                failed = true
            } finally {
                creating = false
            }
        }
        Unit
    }
    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = sheet) {
        Column(
            Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).navigationBarsPadding().padding(start = 24.dp, end = 24.dp, bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text(tr("Checkup report"), Modifier.semantics { heading() }, style = MaterialTheme.typography.headlineSmall)
            Row(
                // Not while the report is made: it would not follow.
                Modifier.fillMaxWidth().toggleable(names, enabled = !creating, role = Role.Switch) { names = it }.heightIn(min = 48.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(16.dp),
            ) {
                Text(tr("Show network and device names"), Modifier.weight(1f), style = MaterialTheme.typography.bodyLarge)
                Switch(checked = names, onCheckedChange = null, enabled = !creating)
            }
            Text(
                tr("Without names you can send the report to a technician or your provider"),
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            if (failed) {
                Text(
                    tr("Could not create the report"),
                    Modifier.semantics { liveRegion = LiveRegionMode.Polite },
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.error,
                )
            }
            Button(onClick = create, Modifier.fillMaxWidth().heightIn(min = 48.dp), enabled = !creating) { Text(tr("Create report")) }
        }
    }
}
