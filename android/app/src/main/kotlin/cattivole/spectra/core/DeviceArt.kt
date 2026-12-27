package cattivole.spectra.core

/** What a device is drawn as: one drawing per kind of device. Mirrors the iOS `DeviceArt`. */
enum class DeviceArt {
    ROUTER, PHONE, TABLET, WATCH, LAPTOP, DESKTOP, TV, BOX, CAMERA, SPEAKER, STORAGE, PRINTER, CONSOLE, BOARD, PLUG, HUB, UNKNOWN,

    /** The internet, on the Internet tab only. */
    GLOBE,

    /** On the Bluetooth tab only. */
    EARBUDS, HEADPHONES, TAG, BAND, KEYBOARD, MOUSE, GAMEPAD, BULB,
    ;

    /** How far a flat device is raised in a list row, to sit level with the text instead of at its foot. */
    val lift: Float
        get() = when (this) {
            BOX, HUB -> 15f
            BOARD -> 13f
            KEYBOARD, MOUSE -> 16f
            GAMEPAD -> 10f
            else -> 0f
        }

    companion object {
        /** Every device is drawn in a square of this side and stands on [FLOOR]. */
        const val SIDE = 64f
        const val FLOOR = 58f
    }
}

/** What a host is, as far as the scan can tell: its icon and its drawing both follow from this. */
enum class HostKind {
    ROUTER, PHONE, IPHONE, TABLET, LAPTOP, MEDIA_BOX, TV, WATCH, DESKTOP, CAMERA, SENSOR, SPEAKER, PRINTER, CONSOLE, BOARD, STORAGE, UNKNOWN,
}

val LanDevice.kind: HostKind get() = kind(notable)

private fun LanDevice.kind(notable: NotableDevice?): HostKind {
    if (isGateway) return HostKind.ROUTER
    if (isLocalDevice) return HostKind.PHONE
    when (identity.operatingSystem) {
        "iOS" -> return HostKind.IPHONE
        "iPadOS" -> return HostKind.TABLET
        "macOS" -> return HostKind.LAPTOP
        "tvOS", "Android TV", "Google TV" -> return HostKind.MEDIA_BOX
        "Tizen", "webOS" -> return HostKind.TV
        "watchOS" -> return HostKind.WATCH
        "Android" -> return if (looksLikeMediaPlayer()) HostKind.MEDIA_BOX else HostKind.PHONE
        "Windows" -> return HostKind.DESKTOP
    }
    when (notable) {
        NotableDevice.CAMERA -> return HostKind.CAMERA
        NotableDevice.IOT -> return HostKind.SENSOR
        null -> Unit
    }
    val name = displayName.lowercase()
    when {
        "macbook" in name || "imac" in name || "mac mini" in name || "book" in name -> return HostKind.LAPTOP
        "iphone" in name -> return HostKind.IPHONE
        "ipad" in name -> return HostKind.TABLET
        "homepod" in name -> return HostKind.SPEAKER
        isMediaPlayerName(name) -> return HostKind.MEDIA_BOX
        "tv" in name -> return HostKind.TV
        "echo" in name || "alexa" in name || "sonos" in name || "eversolo" in name -> return HostKind.SPEAKER
        "print" in name || "canon" in name || "epson" in name || "brother" in name -> return HostKind.PRINTER
        "xbox" in name || "playstation" in name || "ps5" in name || "nintendo" in name -> return HostKind.CONSOLE
        "raspberry" in name || "esp" in name -> return HostKind.BOARD
    }
    val maker = manufacturer?.lowercase() ?: return HostKind.UNKNOWN
    return when {
        "apple" in maker -> HostKind.IPHONE
        listOf("samsung", "google", "xiaomi", "huawei", "oneplus", "oppo", "vivo", "motorola").any { it in maker } -> HostKind.PHONE
        listOf("tp-link", "netgear", "asus", "d-link", "ubiquiti", "mikrotik", "keenetic", "zyxel").any { it in maker } -> HostKind.ROUTER
        listOf("canon", "epson", "brother", "hewlett").any { it in maker } -> HostKind.PRINTER
        listOf("intel", "dell", "lenovo", "micro-star", "gigabyte").any { it in maker } -> HostKind.DESKTOP
        "espressif" in maker || "raspberry" in maker -> HostKind.BOARD
        "sonos" in maker || "bose" in maker -> HostKind.SPEAKER
        "sony" in maker || "lg electronics" in maker -> HostKind.TV
        "synology" in maker || "qnap" in maker -> HostKind.STORAGE
        else -> HostKind.UNKNOWN
    }
}

/**
 * Follows [kind], and tells apart what one icon covers: storage by its name, a smart plug from other
 * home gadgets, and a computer from a host nothing is known about.
 */
val LanDevice.art: DeviceArt get() = art(notable)

/** What the device looks like when nothing that speaks for a camera is counted. */
val LanDevice.artApartFromCamera: DeviceArt get() = art(notable.takeUnless { it == NotableDevice.CAMERA })

private fun LanDevice.art(notable: NotableDevice?): DeviceArt {
    if (isGateway) return DeviceArt.ROUTER
    val names = (listOf(displayName) + hostnames + listOfNotNull(identity.manufacturer, identity.model, manufacturer))
        .joinToString(" ").lowercase()
    if (!isLocalDevice && listOf("synology", "diskstation", "qnap", "truenas", "readynas").any { it in names }) return DeviceArt.STORAGE
    return when (kind(notable)) {
        HostKind.ROUTER -> DeviceArt.ROUTER
        HostKind.PHONE, HostKind.IPHONE -> DeviceArt.PHONE
        HostKind.TABLET -> DeviceArt.TABLET
        HostKind.LAPTOP -> DeviceArt.LAPTOP
        HostKind.MEDIA_BOX -> DeviceArt.BOX
        HostKind.TV -> DeviceArt.TV
        HostKind.WATCH -> DeviceArt.WATCH
        HostKind.DESKTOP -> DeviceArt.DESKTOP
        HostKind.CAMERA -> DeviceArt.CAMERA
        HostKind.SPEAKER -> DeviceArt.SPEAKER
        HostKind.PRINTER -> DeviceArt.PRINTER
        HostKind.CONSOLE -> DeviceArt.CONSOLE
        HostKind.BOARD -> DeviceArt.BOARD
        HostKind.STORAGE -> DeviceArt.STORAGE
        // Speakers and plugs come from the same makers as other home gadgets.
        HostKind.SENSOR -> when {
            listOf("sonos", "echo", "alexa", "homepod", "speaker").any { it in names } -> DeviceArt.SPEAKER
            listOf("plug", "socket", "outlet", "shelly").any { it in names } -> DeviceArt.PLUG
            else -> DeviceArt.HUB
        }
        HostKind.UNKNOWN -> {
            val computer = profile.windows != null || listOf("intel", "dell", "lenovo", "hewlett", "desktop", "-pc").any { it in names }
            if (computer) DeviceArt.DESKTOP else DeviceArt.UNKNOWN
        }
    }
}

/** Android TV boxes are often labelled just Android, which would draw a phone. */
private fun LanDevice.looksLikeMediaPlayer(): Boolean {
    if (openPorts.any { it.number == 6466 }) return true
    if (isMediaPlayerName(displayName)) return true
    val title = displayName.lowercase()
    if (" tv" in title || title.endsWith("tv")) return true
    val servicesBlob = services.joinToString(" ") { "${it.type} ${it.name}" }.lowercase()
    return "androidtv" in servicesBlob || "googlecast" in servicesBlob || "bravia" in servicesBlob
}

private fun isMediaPlayerName(name: String): Boolean {
    val folded = name.lowercase()
    return "android tv" in folded || "google tv" in folded || "androidtv" in folded ||
        "bravia" in folded || "chromecast" in folded || "shield" in folded ||
        "roku" in folded || "apple tv" in folded || "appletv" in folded ||
        "fire tv" in folded || "firestick" in folded || "fire stick" in folded ||
        "mi box" in folded || "mibox" in folded || "media player" in folded
}

/** The drawing for a device known only by the name or the maker the sensor heard. */
fun stationArt(name: String): DeviceArt {
    val folded = name.lowercase()
    fun has(vararg words: String) = words.any { it in folded }
    return when {
        has("ipad") -> DeviceArt.TABLET
        has("mac", "book") -> DeviceArt.LAPTOP
        has("apple", "iphone", "samsung", "xiaomi", "huawei", "oneplus") -> DeviceArt.PHONE
        has("amazon", "echo") -> DeviceArt.SPEAKER
        has("google", "chromecast") -> DeviceArt.BOX
        has("raspberry", "espressif") -> DeviceArt.BOARD
        has("hikvision", "dahua", "reolink", "ezviz") -> DeviceArt.CAMERA
        else -> DeviceArt.UNKNOWN
    }
}
