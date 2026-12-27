package cattivole.spectra.core

/** A device of the network, as far as the rules care. */
data class StayHost(
    val ip: String,
    /** Null when it is known by its address alone. */
    val name: String? = null,
    /** What it is when nothing that speaks for a camera is counted. */
    val kind: DeviceArt = DeviceArt.UNKNOWN,
    val isRouter: Boolean = false,
    val isPhone: Boolean = false,
    /** It took or refused a connection, answered over UPnP or announced itself. An entry in a neighbour table is not enough. */
    val answered: Boolean = true,
    val hasRtsp: Boolean = false,
    val upnpType: String? = null,
    /** What it calls itself: names, model, the maker by UPnP, the title and the realm of its page. */
    val words: List<String> = emptyList(),
    /** The maker by the hardware address, which Android rarely tells. */
    val maker: String? = null,
) {
    companion object {
        fun of(device: LanDevice, answered: Boolean): StayHost {
            val upnp = device.profile.upnp
            val banners = device.profile.banners
            return StayHost(
                ip = device.ipAddress,
                name = device.knownName,
                kind = device.artApartFromCamera,
                isRouter = device.isGateway,
                isPhone = device.isLocalDevice,
                answered = answered,
                hasRtsp = device.profile.rtsp.isNotEmpty(),
                upnpType = upnp?.deviceType,
                words = device.hostnames + device.services.flatMap { listOfNotNull(it.name, it.model) } +
                    listOfNotNull(upnp?.friendlyName, upnp?.model, upnp?.manufacturer) +
                    banners.flatMap { listOfNotNull(it.title, it.realm) },
                maker = device.manufacturer,
            )
        }
    }
}

/** A tag heard nearby. How long it has been there is left out on purpose: in a room that says nothing. */
data class StayTag(
    val kind: TrackerAssessment.Kind,
    /** Null when it does not say. */
    val separated: Boolean?,
    val rssi: Int,
)

/** A Wi‑Fi client the sensor has heard sending like a camera, three scans of it. */
data class StaySender(val maker: String?, val rssi: Int, val rate: Long)

/** What a check has gathered. */
data class StayFacts(
    val hosts: List<StayHost> = emptyList(),
    val senders: List<StaySender> = emptyList(),
    val tags: List<StayTag> = emptyList(),
)

/** From what was gathered to what is said. Pure; the iOS `StayRules` gives the same for the same. */
object StayRules {
    /** The version of the tables below. */
    const val VERSION = 1

    /**
     * What a steady sender is worth when it is close. `NOTE` until the rule has been tried on real cameras; then `CHECK`,
     * on both platforms at once.
     */
    val streamWeight = StayWeight.NOTE

    /** The weakest signal of what is probably not far, dBm. The same edge as "near" in [Proximity]. */
    const val CLOSE = -72

    /** From so many cameras on they may be the building's own. */
    const val MANY = 3

    /** Fewer addresses than this say nothing about whether the network answers for all of them. */
    private const val ENOUGH_ADDRESSES = 64

    private val cameraWords = listOf("camera", "ipcam", "webcam", "netcam", "nvr", "dvr", "doorbell") + Catalog.cameraMakers

    /** A camera's answer from these may be a function of theirs: a screen to cast to, an app, a recorder. */
    private val otherKinds = setOf(
        DeviceArt.TV, DeviceArt.BOX, DeviceArt.CONSOLE, DeviceArt.PHONE, DeviceArt.TABLET, DeviceArt.LAPTOP,
        DeviceArt.DESKTOP, DeviceArt.STORAGE, DeviceArt.ROUTER,
    )

    // Signs

    fun signs(host: StayHost): List<StaySign> = buildList {
        if (host.isPhone) return@buildList
        if (host.hasRtsp) add(StaySign.RTSP)
        if (NotableDevice.isCameraType(host.upnpType)) add(StaySign.UPNP_CAMERA)
        // A router's name and maker say nothing of a camera.
        if (host.isRouter) return@buildList
        if (host.words.any { it.hasWordOf(cameraWords) }) add(StaySign.CAMERA_NAME)
        if (NotableDevice.isCameraMaker(host.maker)) add(StaySign.CAMERA_MAKER)
    }

    // Weights

    /** The row of the table of weights that fits first, and what it says. */
    private data class Row(val number: Int, val weight: StayWeight)

    private fun row(signs: List<StaySign>, kind: DeviceArt?, rssi: Int?): Row? {
        val answersAsCamera = StaySign.RTSP in signs || StaySign.UPNP_CAMERA in signs
        val isClose = rssi != null && rssi >= CLOSE
        return when {
            answersAsCamera && kind in otherKinds -> Row(1, StayWeight.CHECK)
            answersAsCamera -> Row(2, StayWeight.LOOK)
            StaySign.CAMERA_NAME in signs || StaySign.CAMERA_MAKER in signs -> Row(3, StayWeight.CHECK)
            isClose && StaySign.TRACKER_LOST in signs -> Row(4, StayWeight.CHECK)
            isClose && StaySign.STREAM in signs && streamWeight == StayWeight.CHECK -> Row(4, StayWeight.CHECK)
            signs.isNotEmpty() -> Row(5, StayWeight.NOTE)
            else -> null
        }
    }

    /** What a device that answers as a camera may be instead; null when nothing says so. */
    fun otherKind(finding: StayFinding): DeviceArt? =
        otherKinds.firstOrNull { it.name.equals(finding.kind, ignoreCase = true) }
            ?.takeIf { finding.has(StaySign.RTSP) || finding.has(StaySign.UPNP_CAMERA) }

    private class Draft(val row: Row, val finding: StayFinding)

    private fun draft(signs: List<StaySign>, kind: DeviceArt? = null, rssi: Int? = null, fill: StayFinding): Draft? =
        row(signs, kind, rssi)?.let { row ->
            Draft(row, fill.copy(signs = signs.map { it.code }, weight = row.weight.code, rssi = rssi))
        }

    private val blank = StayFinding(id = "", signs = emptyList(), weight = "")

    /** Everything that is worth a word, the most important first. */
    fun findings(facts: StayFacts): List<StayFinding> {
        val hosts = facts.hosts.mapNotNull { host ->
            val kind = host.kind.takeUnless { it == DeviceArt.UNKNOWN } ?: DeviceArt.CAMERA
            draft(
                signs(host), host.kind,
                fill = blank.copy(
                    name = withoutMac(host.name), ip = host.ip, kind = kind.name.lowercase(), maker = withoutMac(host.maker),
                ),
            )
        }
        val senders = facts.senders.mapNotNull {
            draft(listOf(StaySign.STREAM), rssi = it.rssi, fill = blank.copy(maker = it.maker, rate = it.rate))
        }
        // One that says its owner is near is nobody's worry.
        val tags = facts.tags.filter { it.separated != false }.groupBy { it.kind }.mapNotNull { (kind, all) ->
            val signs = listOfNotNull(
                StaySign.TRACKER_LOST.takeIf { all.any { it.separated == true } },
                StaySign.TRACKER_NEARBY.takeIf { all.any { it.separated == null } },
            )
            draft(signs, rssi = all.maxOf { it.rssi }, fill = blank.copy(value = kind.code, count = all.size))
        }
        val order = compareBy<Draft> { it.row.weight }.thenBy { it.row.number }
            .thenByDescending { it.finding.rssi ?: Int.MIN_VALUE }
            .then(compareBy(nullsLast()) { it.finding.name })
            .then(compareBy(nullsLast()) { it.finding.ip?.let(::ipv4Value) })
            // Nothing above tells two tags of equal signal apart.
            .then(compareBy(nullsLast()) { it.finding.value ?: it.finding.maker })
        return (hosts + senders + tags).sortedWith(order).mapIndexed { index, draft -> draft.finding.copy(id = "${index + 1}") }
    }

    /** Some cameras carry their hardware address in the name. */
    private val mac = Regex("""(?i)(?:[0-9a-f]{2}[:-]?){5}[0-9a-f]{2}""")

    /** [text] as it is or, with a hardware address in it, what is left without it. */
    internal fun withoutMac(text: String?): String? {
        if (text == null || !mac.containsMatchIn(text)) return text
        return text.replace(mac, "").trim { !it.isLetterOrDigit() }.ifEmpty { null }
    }

    // The network

    /** More than half of the addresses answered, so something answers for them. */
    fun answersForAll(swept: Int, answered: Int): Boolean = swept >= ENOUGH_ADDRESSES && answered * 2 > swept

    /** Why a scan that has reached its end does not count; null when it does. [trouble] is what is in the way of 1.1.1.1. */
    fun missed(swept: Int, hosts: List<StayHost>, vpn: Boolean, trouble: StayReason?): StayReason? = when {
        answersForAll(swept, hosts.count { it.answered && !it.isPhone }) -> StayReason.ANSWERS_FOR_ALL
        neighbours(hosts) > 0 -> null
        vpn -> StayReason.VPN
        else -> trouble ?: StayReason.NO_NEIGHBOURS
    }

    /** How many devices besides the phone and the router have answered. */
    fun neighbours(hosts: List<StayHost>): Int = hosts.count { it.answered && !it.isPhone && !it.isRouter }

    // The verdict

    fun verdict(record: StayRecord): StayVerdict {
        val weights = record.findings.filterNot { it.explained }.mapNotNull { StayWeight.of(it.weight) }
        return when {
            StayWeight.LOOK in weights -> StayVerdict.LOOK
            StayWeight.CHECK in weights -> StayVerdict.CHECK
            !record.isDone(StayBlock.NETWORK) || !record.isDone(StayBlock.TRACKERS) || record.isPartOfNetwork -> StayVerdict.PARTIAL
            else -> StayVerdict.QUIET
        }
    }

    /** So many cameras at once may be the building's own surveillance. */
    fun hasMany(record: StayRecord): Boolean =
        record.findings.count { !it.explained && it.weight == StayWeight.LOOK.code } >= MANY
}
