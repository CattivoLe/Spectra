package cattivole.spectra.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.rounded.Public
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Stop
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.FilledTonalIconButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import cattivole.spectra.SpectraModel
import cattivole.spectra.core.AbroadView
import cattivole.spectra.core.ExternalAddress
import cattivole.spectra.core.FindingSign
import cattivole.spectra.core.InternetAccess
import cattivole.spectra.core.InternetPath
import cattivole.spectra.core.LinkParse
import cattivole.spectra.core.LinkReport
import cattivole.spectra.core.LinkStatus
import cattivole.spectra.core.LocalTrace
import cattivole.spectra.core.ProbeResult
import cattivole.spectra.core.RegionReach
import cattivole.spectra.core.RemoteNote
import cattivole.spectra.core.RemoteTrace
import cattivole.spectra.core.TraceHop
import cattivole.spectra.core.sign
import cattivole.spectra.platform.LinkProbe
import java.util.Locale

/** The way out and what the last check found of it. */
fun LazyListScope.connectionEntry(model: SpectraModel, nav: Navigator) {
    val link = model.connection
    val path = InternetPath(link.report, link.running, if (link.report == null) link.route else link.reportRoute)
    item(key = "way", contentType = "scene") { InternetPathView(path, routerName(model)) }
    card(
        footer = tr("The check contacts Cloudflare, ipwho.is and check-host.net. They see your public IP address."),
        key = "connection",
        rows = buildList {
            add { VerdictRow(link, path.access, onOpen = { nav.connection() }) }
            val down = model.speed.result?.downBps ?: link.report?.speed?.downBps
            val up = model.speed.result?.upBps ?: link.report?.speed?.upBps
            if (link.running) {
                add { ProgressRow(tr(link.phase.ifEmpty { "Checking…" }), link.fraction) }
            } else if (down != null || up != null) {
                add { SpeedNumbers(down, up) }
            }
            add { RouteRow(link, model.wifiJoiner.onWifi) }
        },
    )
}

/** The router's name from the LAN tab, unless its scan is of another network or knew only the address. */
private fun routerName(model: SpectraModel): String? {
    val router = model.lan.devices.firstOrNull { it.isGateway } ?: return null
    val asked = model.connection.report?.gateway?.name
    return router.knownName.takeIf { asked == null || asked == router.ipAddress }
}

/** What the last check found, which opens the whole report, and the button that checks. */
@Composable
private fun VerdictRow(link: LinkProbe, access: InternetAccess?, onOpen: () -> Unit) {
    val report = link.report
    val words = @Composable { modifier: Modifier ->
        Column(modifier.then(if (report != null) Modifier.clickable(onClick = onOpen) else Modifier).padding(vertical = 4.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(
                    if (report == null) tr("Not checked yet") else report.access?.verdict?.title() ?: statusLabel(report.status),
                    style = MaterialTheme.typography.titleMedium,
                    modifier = Modifier.weight(1f, fill = false),
                )
                if (report != null) {
                    Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, null, Modifier.size(18.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
            if (!link.running) {
                Text(verdictDetail(report), style = MaterialTheme.typography.bodySmall.merge(Tabular), color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
    }
    val button = @Composable {
        if (link.running) {
            FilledTonalButton(onClick = link::stop) { Text(tr("Stop"), maxLines = 1, softWrap = false) }
        } else if (report == null) {
            Button(onClick = link::check) { Text(tr("Check"), maxLines = 1, softWrap = false) }
        } else {
            // An arrow leaves the verdict its room: "Check again" is long in Russian.
            FilledTonalIconButton(onClick = { link.check() }) {
                Icon(Icons.Rounded.Refresh, contentDescription = tr("Check again"))
            }
        }
    }
    val outer = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp)
    if (LocalDensity.current.fontScale > 1.3f) {
        Column(outer, verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                FindingMark(access?.sign ?: FindingSign.UNKNOWN, size = 30.dp)
                words(Modifier.weight(1f))
            }
            button()
        }
    } else {
        Row(outer, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            FindingMark(access?.sign ?: FindingSign.UNKNOWN, size = 30.dp)
            words(Modifier.weight(1f))
            button()
        }
    }
}

private fun verdictDetail(report: LinkReport?): String = when {
    report == null -> tr("Internet, speed, countries and the path out of this network.")
    report.external != null -> "${report.external?.ip} · ${ago(report.checkedAt)}"
    else -> report.detail?.let { tr(it) } ?: tr("Checked %s", ago(report.checkedAt))
}

/** The line's speed each way: a large number with its unit. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun SpeedNumbers(down: Double?, up: Double?) {
    FlowRow(
        Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp),
        horizontalArrangement = Arrangement.spacedBy(36.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        for ((title, bps) in listOf(tr("Download") to down, tr("Upload") to up)) {
            if (bps == null) continue
            // "312.4 Mbit/s": the unit is set smaller than the number.
            val parts = rate(bps).split(" ", limit = 2)
            Column(Modifier.semantics(mergeDescendants = true) {}) {
                Text(title, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(parts[0], Modifier.alignByBaseline(), style = MaterialTheme.typography.headlineSmall.merge(Tabular), fontWeight = FontWeight.SemiBold)
                    if (parts.size > 1) {
                        Text(parts[1], Modifier.alignByBaseline(), style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
            }
        }
    }
}

@Composable
fun LinkScreen(model: SpectraModel, nav: Navigator) {
    model.generation
    val link = model.connection
    val report = link.report
    SpectraScreen(
        title = tr("Connection"),
        subtitle = report?.external?.ip,
        onBack = nav::back,
        top = rememberScreenTop(if (link.running) 1 else 0),
        actions = {
            AskAssistantButton(model, nav, subject = { cattivole.spectra.assistant.CardSubject.Internet })
            IconButton(onClick = { if (link.running) link.stop() else link.check() }) {
                Icon(
                    if (link.running) Icons.Rounded.Stop else Icons.Rounded.Refresh,
                    contentDescription = if (link.running) tr("Stop") else tr("Check again"),
                )
            }
        },
    ) {
        card(key = "route", rows = listOf { RouteRow(link, model.wifiJoiner.onWifi) })
        if (link.running) {
            card(key = "progress", rows = listOf { ProgressRow(tr(link.phase.ifEmpty { "Checking…" }), link.fraction) })
        }
        if (report == null && !link.running) {
            freeCard(
                key = "start",
                footer = tr("Run a check to see whether this network reaches the internet, how fast it is, which countries answer, and the path out."),
            ) {
                Button(onClick = link::check, Modifier.fillMaxWidth()) { Text(tr("Check connection")) }
            }
        }
        report?.access?.let { accessCard(it) }
        if (report != null && report.status != null) {
            connectionCards(report, link.recheckingRegions, link::recheckRegion, link)
        }
    }
}

@Composable
fun SavedLinkScreen(model: SpectraModel, nav: Navigator, entryId: String, checkedAt: Long) {
    model.generation
    val saved = model.history.entry(entryId)?.connections?.firstOrNull { it.checkedAt == checkedAt }
    if (saved == null) {
        SpectraScreen(tr("Connection"), onBack = nav::back, overlay = {
            EmptyState(Icons.Rounded.Public, tr("Gone"), tr("This saved scan is no longer here."))
        }) {}
        return
    }
    val report = saved.toReport()
    SpectraScreen(
        title = tr("Connection"),
        subtitle = report.external?.ip,
        onBack = nav::back,
    ) {
        card(key = "route", rows = listOf {
            NoteRow(
                routeText(
                    when {
                        saved.viaVpn -> cattivole.spectra.core.ProbeRoute.VPN
                        saved.viaCellular -> cattivole.spectra.core.ProbeRoute.CELLULAR
                        else -> cattivole.spectra.core.ProbeRoute.WIFI
                    },
                ),
                warning = false,
            )
        })
        report.access?.let { accessCard(it) }
        connectionCards(report)
    }
}

private fun LazyListScope.connectionCards(
    report: LinkReport,
    rechecking: Set<String> = emptySet(),
    onRecheck: ((String) -> Unit)? = null,
    link: cattivole.spectra.platform.LinkProbe? = null,
) {
    internetCard(report)
    report.external?.let { externalCard(it) }
    exposureCard(report, link)
    report.tls?.let { tlsCard(it) }
    report.resolver?.let { resolverCard(it, report.external?.ip) }
    if (report.speed != null || report.speedFailed) speedCard(report)
    if (report.regions.isNotEmpty()) {
        cardSection(
            report.regions,
            header = tr("Countries"),
            footer = if (onRecheck != null) {
                tr("A connection to port 443. Tap a country to ping it again. A miss can be this network filtering the site, or the site being down.")
            } else {
                tr("A connection to port 443. A miss can be this network filtering the site, or the site being down.")
            },
            key = { it.code },
            sectionKey = "regions",
        ) { region ->
            RegionRow(
                region,
                pinging = region.code in rechecking,
                onClick = onRecheck?.let { recheck -> { recheck(region.code) } },
            )
        }
    }
    if (report.abroad.isNotEmpty() || report.abroadNote != RemoteNote.NONE) abroadCard(report)
    report.localTrace?.let { localCard(it) }
    if (report.remoteTraces.isNotEmpty() || report.traceNote != RemoteNote.NONE) remoteCard(report)
}

private fun LazyListScope.internetCard(report: LinkReport) {
    card(
        header = tr("Internet"),
        footer = tr("Checked %s", ago(report.checkedAt)),
        key = "internet",
        rows = buildList {
            add {
                InfoRow(
                    tr("Internet"),
                    statusLabel(report.status),
                    valueColor = statusColor(report.status),
                )
            }
            report.gateway?.let { add { ProbeInfo(tr("Gateway"), it, tr("Unreachable")) } }
            report.dns?.let { add { ProbeInfo(tr("DNS"), it, tr("No reply")) } }
            report.web?.let { add { ProbeInfo(tr("Secure web"), it, tr("No reply")) } }
            report.detail?.let { add { NoteRow(tr(it), warning = report.status != LinkStatus.ONLINE) } }
        },
    )
}

private fun LazyListScope.externalCard(address: ExternalAddress) {
    val place = listOfNotNull(
        address.city?.takeIf { it.isNotBlank() },
        address.countryCode?.let { countryName(it) }?.takeIf { it.isNotBlank() },
    ).joinToString(", ")
    val provider = listOfNotNull(address.asn, address.isp).joinToString(" ")
    card(
        header = tr("External address"),
        key = "external",
        rows = buildList {
            add { InfoRow(tr("External address"), address.ip, mono = true, copyable = true) }
            if (place.isNotEmpty()) add { InfoRow(tr("Place"), place) }
            if (provider.isNotEmpty()) add { InfoRow(tr("Provider"), provider) }
            address.colo?.let { add { InfoRow(tr("Edge"), it, mono = true) } }
            if (address.warp) add { NoteRow(tr("WARP is on"), warning = false) }
        },
    )
}

private fun LazyListScope.speedCard(report: LinkReport) {
    val speed = report.speed
    card(
        header = tr("Speed"),
        footer = tr("A few seconds of traffic to Cloudflare. It is a snapshot, not a full test."),
        key = "speed",
        rows = buildList {
            speed?.latencyMs?.let { add { InfoRow(tr("Latency"), tr("%d ms", it)) } }
            speed?.downBps?.let { add { InfoRow(tr("Download"), rate(it)) } }
            speed?.upBps?.let { add { InfoRow(tr("Upload"), rate(it)) } }
            if (report.speedFailed) add { NoteRow(tr("Could not measure the speed."), warning = true) }
        },
    )
}

private fun LazyListScope.abroadCard(report: LinkReport) {
    card(
        header = tr("From abroad"),
        footer = tr("A phone behind a router usually does not answer pings from the internet. A reply means the public address answered."),
        key = "abroad",
        rows = buildList {
            report.abroad.forEach { view -> add { AbroadRow(view) } }
            note(report.abroadNote)?.let { text -> add { NoteRow(text, warning = true) } }
        },
    )
}

private fun LazyListScope.localCard(trace: LocalTrace) {
    card(
        header = tr("Path from this phone"),
        footer = if (trace.unavailable) null else tr("To 1.1.1.1, one probe per hop."),
        key = "local-trace",
        rows = buildList {
            if (trace.unavailable) {
                add { NoteRow(tr("This phone blocked the probes a traceroute needs."), warning = true) }
            } else {
                trace.hops.forEachIndexed { index, hop -> add { HopRow(index + 1, hop) } }
                if (trace.hops.isEmpty()) add { NoteRow(tr("No hops came back"), warning = true) }
            }
        },
    )
}

private fun LazyListScope.remoteCard(report: LinkReport) {
    card(
        header = tr("Paths toward this address"),
        footer = tr("Measured by servers in other countries, toward this network's public address."),
        key = "remote-trace",
        rows = buildList {
            report.remoteTraces.forEach { trace -> add { RemoteRow(trace) } }
            note(report.traceNote)?.let { text -> add { NoteRow(text, warning = true) } }
        },
    )
}

@Composable
private fun ProbeInfo(label: String, result: ProbeResult, down: String) {
    val value = when {
        result.ok && result.millis != null -> tr("%s · %d ms", result.name, result.millis)
        result.ok -> result.name
        else -> down
    }
    InfoRow(label, value, mono = result.ok, valueColor = if (result.ok) MaterialTheme.colorScheme.onSurfaceVariant else Spectra.colors.warning)
}

@Composable
private fun RegionRow(region: RegionReach, pinging: Boolean = false, onClick: (() -> Unit)? = null) {
    ListRow(
        title = countryName(region.code),
        subtitle = region.host,
        onClick = onClick,
        trailing = {
            if (pinging) {
                CircularProgressIndicator(modifier = Modifier.size(18.dp), strokeWidth = 2.dp)
            } else {
                Text(
                    if (region.ok && region.millis != null) tr("%d ms", region.millis) else tr("No route"),
                    style = MaterialTheme.typography.bodyMedium.merge(Tabular),
                    color = if (region.ok) Spectra.colors.success else MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        },
    )
}

@Composable
private fun AbroadRow(view: AbroadView) {
    val place = listOfNotNull(countryName(view.code).takeIf { it.isNotBlank() }, view.city.takeIf { it.isNotBlank() })
        .joinToString(" · ")
    ListRow(
        title = place.ifEmpty { view.code.uppercase() },
        trailing = {
            Text(
                if (view.ok && view.millis != null) tr("%d ms", view.millis) else tr("No reply"),
                style = MaterialTheme.typography.bodyMedium.merge(Tabular),
                color = if (view.ok) Spectra.colors.success else MaterialTheme.colorScheme.onSurfaceVariant,
            )
        },
    )
}

@Composable
private fun HopRow(number: Int, hop: TraceHop) {
    val address = hop.address
    if (address == null) {
        InfoRow("$number", "*", mono = true)
        return
    }
    ListRow(
        title = address,
        subtitle = hop.name,
        detail = hop.millis?.let { tr("%d ms", it) },
        leading = { Text("$number", style = MaterialTheme.typography.titleSmall.merge(Tabular), color = MaterialTheme.colorScheme.onSurfaceVariant) },
    )
}

@Composable
private fun RemoteRow(trace: RemoteTrace) {
    val place = listOfNotNull(countryName(trace.code).takeIf { it.isNotBlank() }, trace.city.takeIf { it.isNotBlank() })
        .joinToString(" · ")
    val outcome = if (trace.reached) {
        tr("Reaches the address")
    } else {
        val last = trace.hops.lastOrNull { it.address != null }?.address
        if (last != null) tr("Stops at %s", last) else tr("No hops came back")
    }
    val path = LinkParse.compactPath(trace.hops)
    ListRow(
        title = place.ifEmpty { trace.code.uppercase() },
        subtitle = listOf(outcome, path).filter { it.isNotEmpty() }.joinToString("\n"),
        subtitleLines = 4,
        monoSubtitle = true,
    )
}

internal fun connectionSummary(report: LinkReport, viaVpn: Boolean): String {
    val bits = listOfNotNull(
        report.external?.ip,
        report.speed?.downBps?.let { rate(it) },
        if (viaVpn) tr("Through VPN") else null,
    )
    if (bits.isNotEmpty()) return bits.joinToString(" · ")
    return report.detail?.let { tr(it) } ?: tr("Checked %s", ago(report.checkedAt))
}

internal fun statusLabel(status: LinkStatus?): String = when (status) {
    LinkStatus.ONLINE -> tr("Online")
    LinkStatus.CAPTIVE -> tr("Sign-in required")
    LinkStatus.LAN -> tr("Local only")
    LinkStatus.OFFLINE -> tr("Offline")
    LinkStatus.NO_NETWORK -> tr("No Wi-Fi")
    LinkStatus.VPN_ONLY -> tr("Held by the VPN")
    null -> tr("Checking…")
}

@Composable
internal fun statusColor(status: LinkStatus?): Color = when (status) {
    LinkStatus.ONLINE -> Spectra.colors.success
    // Something does not work; nobody is in danger. Red is for that.
    LinkStatus.CAPTIVE, LinkStatus.LAN, LinkStatus.VPN_ONLY, LinkStatus.OFFLINE, LinkStatus.NO_NETWORK -> Spectra.colors.warning
    null -> MaterialTheme.colorScheme.onSurfaceVariant
}

private fun note(note: RemoteNote): String? = when (note) {
    RemoteNote.BUSY -> tr("The lookup service is busy. Try again in a minute.")
    RemoteNote.FAILED -> tr("Could not ask the other countries.")
    RemoteNote.NONE -> null
}

private fun countryName(code: String): String {
    if (code.isBlank()) return ""
    return Locale("", code.uppercase()).getDisplayCountry(Locale.getDefault()).ifBlank { code.uppercase() }
}

private fun rate(bps: Double): String = when {
    bps >= 1_000_000 -> tr("%.1f Mbit/s", bps / 1_000_000.0)
    bps >= 1_000 -> tr("%.0f kbit/s", bps / 1_000.0)
    else -> tr("%.0f bit/s", bps)
}
