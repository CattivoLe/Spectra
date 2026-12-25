package cattivole.spectra.core

/** What kind of thing a Bluetooth device is, from what it says about itself. Null means nothing told: a wrong picture is worse than none. */
object BleKind {
    /** The name is the best witness. Whole words only, so that "Bandwidth" is not a band and "Matvey" not a TV. */
    fun ofName(name: String): DeviceArt? {
        val folded = name.lowercase()
        val words = folded.split(Regex("[^\\p{L}\\p{N}]+")).filter { it.isNotEmpty() }
        // "Watch6" and "Buds2" are the word and a number.
        val bare = (words + words.map { it.trimEnd(Char::isDigit) }).toSet()
        return names.firstOrNull { (_, marks) ->
            marks.any { mark -> if (' ' in mark || '-' in mark) mark in folded else mark in bare }
        }?.first
    }

    /** In order: "Galaxy Buds" are earbuds before they are a Galaxy, and "JBL Tune" is headphones before it is a JBL. */
    private val names: List<Pair<DeviceArt, List<String>>> = listOf(
        DeviceArt.HEADPHONES to listOf("headphones", "headphone", "headset", "airpods max", "wh-", "quietcomfort", "jbl tune", "jbl live", "momentum", "наушники"),
        DeviceArt.EARBUDS to listOf("airpods", "buds", "earbuds", "freebuds", "earpods", "tws", "wf-", "linkbuds"),
        DeviceArt.BAND to listOf("band", "smartband", "miband", "galaxy fit", "fitbit", "whoop", "polar", "браслет"),
        DeviceArt.WATCH to listOf("watch", "smartwatch", "amazfit", "garmin", "fenix", "forerunner", "vivoactive", "venu", "часы"),
        DeviceArt.BOX to listOf("apple tv", "appletv", "chromecast", "fire tv", "firetv", "mi box", "tv box", "tv stick"),
        DeviceArt.TV to listOf("tv", "bravia", "телевизор"),
        DeviceArt.CONSOLE to listOf("playstation", "ps5", "ps4"),
        DeviceArt.GAMEPAD to listOf("controller", "gamepad", "dualsense", "dualshock", "joy-con", "8bitdo"),
        DeviceArt.KEYBOARD to listOf("keyboard", "keychron", "mx keys", "клавиатура"),
        DeviceArt.MOUSE to listOf("mouse", "mx master", "mx anywhere", "мышь"),
        DeviceArt.BULB to listOf("bulb", "lamp", "light", "hue", "yeelight", "elk-bledom", "triones", "лампа"),
        DeviceArt.PLUG to listOf("plug", "socket", "розетка"),
        DeviceArt.CAMERA to listOf("camera", "gopro", "insta360", "камера"),
        DeviceArt.PRINTER to listOf("printer", "laserjet", "deskjet", "officejet", "pixma", "epson", "принтер"),
        DeviceArt.SPEAKER to listOf("speaker", "soundbar", "jbl", "homepod", "sonos", "boombox", "megaboom", "marshall", "колонка", "яндекс станция", "yandex station"),
        DeviceArt.TABLET to listOf("ipad", "tablet", "galaxy tab", "планшет"),
        DeviceArt.LAPTOP to listOf("macbook", "galaxy book", "laptop", "thinkpad", "matebook", "ноутбук"),
        DeviceArt.DESKTOP to listOf("imac", "mac mini", "desktop-"),
        DeviceArt.PHONE to listOf("iphone", "phone", "smartphone", "pixel", "galaxy", "redmi", "poco", "телефон"),
        DeviceArt.HUB to listOf("thermometer", "sensor", "lywsd03mmc", "govee", "switchbot"),
    )

    /** Four-digit service numbers as [Catalog.canonicalUuid] gives them. */
    fun ofServices(services: List<String>): DeviceArt? = services.firstNotNullOfOrNull { service ->
        when (service.uppercase()) {
            "180D" -> DeviceArt.BAND
            "1812" -> DeviceArt.KEYBOARD
            "184E", "1844" -> DeviceArt.HEADPHONES
            "1809", "181A" -> DeviceArt.HUB
            else -> null
        }
    }

    const val MICROSOFT = 6

    /** The beacon Windows and Xbox send all the time names the kind of the machine: MS-CDP, "Version and Device Type". */
    fun ofMicrosoftBeacon(payload: ByteArray): DeviceArt? {
        if (payload.size < 2 || payload[0].toInt() != 1) return null
        return when (payload[1].toInt() and 0x1F) {
            1 -> DeviceArt.CONSOLE
            6, 8, 11 -> DeviceArt.PHONE
            7, 16 -> DeviceArt.TABLET
            9, 12 -> DeviceArt.DESKTOP
            15 -> DeviceArt.LAPTOP
            else -> null
        }
    }

    /** Only makers of one kind of thing: Samsung or Sony would tell nothing. */
    fun ofCompany(company: String): DeviceArt? {
        val folded = company.lowercase()
        return makers.firstOrNull { it.first in folded }?.second
    }

    private val makers = listOf(
        "garmin" to DeviceArt.WATCH, "fitbit" to DeviceArt.BAND, "whoop" to DeviceArt.BAND, "huami" to DeviceArt.BAND, "polar electro" to DeviceArt.BAND,
        "bose" to DeviceArt.HEADPHONES, "sennheiser" to DeviceArt.HEADPHONES, "gn audio" to DeviceArt.HEADPHONES, "gn netcom" to DeviceArt.HEADPHONES,
        "sonos" to DeviceArt.SPEAKER, "harman" to DeviceArt.SPEAKER, "signify" to DeviceArt.BULB, "gopro" to DeviceArt.CAMERA,
    )
}

/** A tag for anything that behaves like one, then what the name says, then what its messages, its services and its maker tell. */
val BleDevice.art: DeviceArt
    get() {
        if (TrackerDetector.assess(this, lastSeen) != null) return DeviceArt.TAG
        if (isSpectraSensor) return DeviceArt.BOARD
        for (name in listOfNotNull(localName, peripheralName)) BleKind.ofName(name)?.let { return it }
        return artOfMessages
            ?: BleKind.ofServices(services.map { Catalog.canonicalUuid(it.uuid) })
            ?: (if (companyId == BleKind.MICROSOFT) BleKind.ofMicrosoftBeacon(manufacturerPayload) else null)
            ?: companyName?.let(BleKind::ofCompany)
            ?: DeviceArt.UNKNOWN
    }

private val BleDevice.artOfMessages: DeviceArt?
    get() {
        proximity?.let { pairing ->
            val name = pairing.modelName.orEmpty()
            return if (name.startsWith("Beats") || name.startsWith("Powerbeats") || "Max" in name) DeviceArt.HEADPHONES else DeviceArt.EARBUDS
        }
        when (heySiriDevice) {
            "iPhone" -> return DeviceArt.PHONE
            "iPad" -> return DeviceArt.TABLET
            "Watch" -> return DeviceArt.WATCH
            "MacBook" -> return DeviceArt.LAPTOP
            "HomePod" -> return DeviceArt.SPEAKER
        }
        if (apple.any { it is AppleAdvertisement.HomeKit }) return DeviceArt.HUB
        if (apple.any { it is AppleAdvertisement.AirPlayTarget || it is AppleAdvertisement.AirPlaySource }) return DeviceArt.BOX
        if (apple.any { it is AppleAdvertisement.AirPrint }) return DeviceArt.PRINTER
        if (services.any { Catalog.canonicalUuid(it.uuid) in HEADSET_SERVICES }) return DeviceArt.HEADPHONES
        // The class a Classic device answers an inquiry with.
        return when (deviceClass) {
            "Audio" -> DeviceArt.HEADPHONES
            "Computer" -> DeviceArt.LAPTOP
            "Phone" -> DeviceArt.PHONE
            "Peripheral" -> DeviceArt.KEYBOARD
            "Imaging" -> DeviceArt.PRINTER
            "Wearable" -> DeviceArt.WATCH
            else -> null
        }
    }

/** Fast Pair, audio sink and hands-free. */
private val HEADSET_SERVICES = setOf("FE2C", "110B", "111E")
