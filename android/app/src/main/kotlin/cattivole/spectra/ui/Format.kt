package cattivole.spectra.ui

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Apps
import androidx.compose.material.icons.rounded.BatteryFull
import androidx.compose.material.icons.rounded.Bluetooth
import androidx.compose.material.icons.rounded.DesktopWindows
import androidx.compose.material.icons.automirrored.rounded.DirectionsBike
import androidx.compose.material.icons.automirrored.rounded.DirectionsRun
import androidx.compose.material.icons.rounded.Favorite
import androidx.compose.material.icons.rounded.Headphones
import androidx.compose.material.icons.rounded.Home
import androidx.compose.material.icons.rounded.Keyboard
import androidx.compose.material.icons.rounded.Language
import androidx.compose.material.icons.rounded.Laptop
import androidx.compose.material.icons.rounded.LocationOn
import androidx.compose.material.icons.rounded.Memory
import androidx.compose.material.icons.rounded.PhoneAndroid
import androidx.compose.material.icons.rounded.PhoneIphone
import androidx.compose.material.icons.rounded.Print
import androidx.compose.material.icons.rounded.QuestionMark
import androidx.compose.material.icons.rounded.Router
import androidx.compose.material.icons.rounded.Sensors
import androidx.compose.material.icons.rounded.SettingsInputAntenna
import androidx.compose.material.icons.rounded.Speaker
import androidx.compose.material.icons.rounded.SportsEsports
import androidx.compose.material.icons.rounded.Storage
import androidx.compose.material.icons.rounded.TabletAndroid
import androidx.compose.material.icons.rounded.Tv
import androidx.compose.material.icons.rounded.Videocam
import androidx.compose.material.icons.rounded.Watch
import androidx.compose.material.icons.rounded.Wifi
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathFillType
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.path
import androidx.compose.ui.unit.dp
import cattivole.spectra.core.AppleAdvertisement
import cattivole.spectra.core.AuthMode
import cattivole.spectra.core.BleAdvertisement
import cattivole.spectra.core.BleDevice
import cattivole.spectra.core.Catalog
import cattivole.spectra.core.HostKind
import cattivole.spectra.core.LanDevice
import cattivole.spectra.core.MacAddress
import cattivole.spectra.core.kind
import java.text.DateFormat
import java.util.Date

// Time

fun clockTime(millis: Long): String = DateFormat.getTimeInstance(DateFormat.SHORT).format(Date(millis))

fun dateTime(millis: Long): String =
    DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT).format(Date(millis))

/** "just now", "5 min ago", "2 h 10 min ago", or the date for anything older than a day. */
fun ago(millis: Long, now: Long = System.currentTimeMillis()): String {
    val seconds = ((now - millis) / 1000).coerceAtLeast(0)
    return when {
        seconds < 10 -> tr("just now")
        seconds < 60 -> tr("%d s ago", seconds)
        seconds < 3600 -> tr("%d min ago", seconds / 60)
        seconds < 86_400 -> tr("%d h %d min ago", seconds / 3600, (seconds % 3600) / 60)
        else -> dateTime(millis)
    }
}

/** m:ss under an hour, then hours and minutes. */
fun stopwatch(millis: Long): String {
    val seconds = (millis / 1000).coerceAtLeast(0)
    return if (seconds < 3600) "%d:%02d".format(seconds / 60, seconds % 60) else "%dh %02dm".format(seconds / 3600, (seconds % 3600) / 60)
}

fun byteSize(bytes: Long): String = when {
    bytes >= 1_000_000 -> tr("%.1f MB", bytes / 1_000_000.0)
    bytes >= 1_000 -> tr("%.0f KB", bytes / 1_000.0)
    else -> tr("%d B", bytes)
}

/** Bits per second over a capture window, in the reader's units. */
/** Null when nothing was listened to. */
fun bitrate(bytes: Long, durationMs: Int): String? = if (durationMs <= 0) null else bitrate(bytes * 8.0 / (durationMs / 1000.0))

fun bitrate(bits: Double): String = when {
    bits >= 1_000_000 -> tr("%.1f Mbit/s", bits / 1_000_000)
    bits >= 1_000 -> tr("%.0f kbit/s", bits / 1_000)
    else -> tr("%.0f bit/s", bits)
}

// Wi-Fi

/** The protection in the reader's language; the standards' own names stay as they are. */
fun AuthMode.shownName(): String = when (name) {
    "Open" -> tr("Open##security")
    "Other" -> tr("Other##security")
    else -> name
}

fun AuthMode.isOpen(): Boolean = strength == AuthMode.Strength.NONE

fun macKind(mac: MacAddress): String =
    if (mac.isLocallyAdministered) tr("Randomised") else tr("Maker-assigned (OUI %s)", mac.oui)

/** An icon guessed from the name a station or probe goes by. */
fun stationIcon(name: String, mac: MacAddress, associated: Boolean): ImageVector {
    val folded = name.lowercase()
    return when {
        "apple" in folded || "iphone" in folded -> Icons.Rounded.PhoneIphone
        "ipad" in folded -> Icons.Rounded.TabletAndroid
        "mac" in folded || "book" in folded -> Icons.Rounded.Laptop
        "samsung" in folded || "xiaomi" in folded || "huawei" in folded || "oneplus" in folded -> Icons.Rounded.PhoneAndroid
        "amazon" in folded || "echo" in folded -> Icons.Rounded.Speaker
        "google" in folded || "chromecast" in folded -> Icons.Rounded.Tv
        "raspberry" in folded || "espressif" in folded -> Icons.Rounded.Memory
        mac.isLocallyAdministered -> Icons.Rounded.QuestionMark
        associated -> Icons.Rounded.Wifi
        else -> Icons.Rounded.SettingsInputAntenna
    }
}

// LAN

fun LanDevice.icon(): ImageVector = when (kind) {
    HostKind.ROUTER -> Icons.Rounded.Router
    HostKind.PHONE -> Icons.Rounded.PhoneAndroid
    HostKind.IPHONE -> Icons.Rounded.PhoneIphone
    HostKind.TABLET -> Icons.Rounded.TabletAndroid
    HostKind.LAPTOP -> Icons.Rounded.Laptop
    HostKind.MEDIA_BOX -> MediaBox
    HostKind.TV -> Icons.Rounded.Tv
    HostKind.WATCH -> Icons.Rounded.Watch
    HostKind.DESKTOP -> Icons.Rounded.DesktopWindows
    HostKind.CAMERA -> Icons.Rounded.Videocam
    HostKind.SENSOR -> Icons.Rounded.Sensors
    HostKind.SPEAKER -> Icons.Rounded.Speaker
    HostKind.PRINTER -> Icons.Rounded.Print
    HostKind.CONSOLE -> Icons.Rounded.SportsEsports
    HostKind.BOARD -> Icons.Rounded.Memory
    HostKind.STORAGE -> Icons.Rounded.Storage
    HostKind.UNKNOWN -> Icons.Rounded.Apps
}

/** A low set-top box, distinct from the television glyph. */
/** The icons [icon] gives a host, found again by name. */
private val hostIcons: Map<String, ImageVector> by lazy {
    listOf(
        Icons.Rounded.Router, Icons.Rounded.PhoneAndroid, Icons.Rounded.PhoneIphone, Icons.Rounded.TabletAndroid,
        Icons.Rounded.Laptop, MediaBox, Icons.Rounded.Tv, Icons.Rounded.Watch, Icons.Rounded.DesktopWindows,
        Icons.Rounded.Videocam, Icons.Rounded.Sensors, Icons.Rounded.Speaker, Icons.Rounded.Print,
        Icons.Rounded.SportsEsports, Icons.Rounded.Memory, Icons.Rounded.Storage,
    ).associateBy { it.name }
}

/** The host icon kept under [name]; a web page's for a host of no known kind. */
fun deviceIcon(name: String?): ImageVector = hostIcons[name] ?: Icons.Rounded.Language

private val MediaBox: ImageVector by lazy {
    ImageVector.Builder(
        name = "MediaBox",
        defaultWidth = 24.dp,
        defaultHeight = 24.dp,
        viewportWidth = 24f,
        viewportHeight = 24f,
    ).path(
        fill = SolidColor(Color.Black),
        pathFillType = PathFillType.EvenOdd,
    ) {
        moveTo(4f, 8.5f)
        lineTo(20f, 8.5f)
        arcTo(2f, 2f, 0f, false, true, 22f, 10.5f)
        lineTo(22f, 15.5f)
        arcTo(2f, 2f, 0f, false, true, 20f, 17.5f)
        lineTo(4f, 17.5f)
        arcTo(2f, 2f, 0f, false, true, 2f, 15.5f)
        lineTo(2f, 10.5f)
        arcTo(2f, 2f, 0f, false, true, 4f, 8.5f)
        close()
        moveTo(17.8f, 13f)
        arcTo(1.15f, 1.15f, 0f, false, true, 15.5f, 13f)
        arcTo(1.15f, 1.15f, 0f, false, true, 17.8f, 13f)
        close()
    }.build()
}

// Bluetooth

fun BleDevice.icon(): ImageVector {
    if (isSpectraSensor) return Icons.Rounded.SettingsInputAntenna
    if (proximity != null) return Icons.Rounded.Headphones
    when (heySiriDevice) {
        "iPhone" -> return Icons.Rounded.PhoneIphone
        "iPad" -> return Icons.Rounded.TabletAndroid
        "Watch" -> return Icons.Rounded.Watch
        "MacBook" -> return Icons.Rounded.Laptop
        "HomePod" -> return Icons.Rounded.Speaker
    }
    if (apple.any { it is AppleAdvertisement.HomeKit }) return Icons.Rounded.Home
    if (apple.any { it is AppleAdvertisement.AirPlayTarget || it is AppleAdvertisement.AirPlaySource }) return Icons.Rounded.Tv
    if (advertisesFindMy) return Icons.Rounded.LocationOn
    if (apple.any { it is AppleAdvertisement.AirPrint }) return Icons.Rounded.Print
    for (service in services) {
        when (Catalog.canonicalUuid(service.uuid)) {
            "180D" -> return Icons.Rounded.Favorite
            "1812" -> return Icons.Rounded.Keyboard
            "1814" -> return Icons.AutoMirrored.Rounded.DirectionsRun
            "1816" -> return Icons.AutoMirrored.Rounded.DirectionsBike
            "180F" -> return Icons.Rounded.BatteryFull
            "FE2C", "110B", "111E" -> return Icons.Rounded.Headphones
        }
    }
    when (deviceClass) {
        "Audio" -> return Icons.Rounded.Headphones
        "Computer" -> return Icons.Rounded.Laptop
        "Phone" -> return Icons.Rounded.PhoneAndroid
        "Peripheral" -> return Icons.Rounded.Keyboard
        "Imaging" -> return Icons.Rounded.Print
        "Wearable" -> return Icons.Rounded.Watch
    }
    if (companyId == BleAdvertisement.APPLE_COMPANY) return Icons.Rounded.PhoneIphone
    return Icons.Rounded.Bluetooth
}

/** Like [BleDevice.displayName], in the reader's language. */
fun BleDevice.shownName(): String {
    // A name the device broadcast is its own; one the app made up from its messages is translated.
    if (!localName.isNullOrBlank() || !peripheralName.isNullOrBlank()) return displayName
    return if (proximity?.modelName != null || heySiriDevice != null || displayName == companyName) displayName else tr(displayName)
}

/** Like [BleDevice.subtitle], in the reader's language. */
fun BleDevice.shownSubtitle(): String {
    val parts = mutableListOf<String>()
    if (transport == BleDevice.Transport.CLASSIC) parts.add(tr("Classic"))
    val company = companyName
    val shown = displayName
    if (company != null && company != shown) parts.add(company)
    val battery = proximity?.batterySummary?.let(::batteryText)
    when {
        battery != null -> parts.add(battery)
        nearbyActivity != null -> parts.add(tr(nearbyActivity!!.label))
        nearbyAction != null -> parts.add(tr(nearbyAction!!.label))
        else -> services.firstNotNullOfOrNull { it.name }?.takeIf { it != shown }?.let { parts.add(it) }
    }
    deviceClass?.let { if (it != shown) parts.add(tr(it)) }
    if (parts.isEmpty()) parts.add(address)
    return parts.joinToString(" · ")
}

/** "Left 80% (charging)" pieces from the core, in the reader's language. */
fun batteryText(summary: String): String = summary.split(" · ").joinToString(" · ") { part ->
    val charging = part.endsWith(" (charging)")
    val bare = part.removeSuffix(" (charging)")
    val space = bare.indexOf(' ')
    if (space < 0) return@joinToString part
    val label = tr(bare.substring(0, space))
    val value = bare.substring(space + 1)
    if (charging) tr("%s %s, charging", label, value) else "$label $value"
}

fun appleLabel(message: AppleAdvertisement): String = when (message) {
    is AppleAdvertisement.Proximity -> message.pairing.modelLabel
    is AppleAdvertisement.HomeKit -> message.category?.let(::tr) ?: "HomeKit"
    is AppleAdvertisement.NearbyActionMessage -> message.action?.label?.let(::tr) ?: tr("Nearby")
    is AppleAdvertisement.NearbyInfoMessage -> message.activity?.label?.let(::tr) ?: tr("Nearby")
    else -> tr(message.label)
}

fun appleDetail(message: AppleAdvertisement): String? = when (message) {
    is AppleAdvertisement.Proximity -> message.pairing.batterySummary?.let(::batteryText)
    is AppleAdvertisement.FindMy -> message.status?.let { status ->
        listOfNotNull(status.ownerLabel, status.batteryLabel).joinToString(" · ") { tr(it) }
    }
    else -> message.detail
}
