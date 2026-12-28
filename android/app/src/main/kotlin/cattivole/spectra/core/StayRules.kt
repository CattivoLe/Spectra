package cattivole.spectra.core

/** A device of the network, as far as the rules care. */
data class StayHost(
    val ip: String,
    /** What it calls itself, or the page that speaks for a camera. Never its maker by the hardware address. */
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
    /**
     * It may be the router all the same: it stands on the first or the last address of the subnet, where a router may have
     * a second one, or Android did not say where the router is.
     */
    val mayBeRouter: Boolean = false,
) {
    companion object {
        /** [cameraType] is the type of a camera it has answered as, whatever its description says. */
        fun of(device: LanDevice, answered: Boolean, mayBeRouter: Boolean = false, cameraType: String? = null): StayHost {
            val upnp = device.profile.upnp
            val pages = device.profile.banners.flatMap { listOfNotNull(it.title, it.realm) }
            return StayHost(
                ip = device.ipAddress,
                // Of a page only what is the sign itself, and a router's is none.
                name = device.nameOfItsOwn ?: pages.firstOrNull(StayRules::saysCamera).takeUnless { device.isGateway },
                kind = device.artApartFromCamera,
                isRouter = device.isGateway,
                isPhone = device.isLocalDevice,
                answered = answered,
                hasRtsp = device.profile.rtsp.isNotEmpty(),
                upnpType = cameraType ?: upnp?.deviceType,
                words = device.hostnames + device.services.flatMap { listOfNotNull(it.name, it.model) } +
                    listOfNotNull(upnp?.friendlyName, upnp?.model, upnp?.manufacturer) + pages,
                maker = device.manufacturer,
                mayBeRouter = mayBeRouter,
            )
        }
    }
}

/** What the device is called by what it says itself. Without that [LanDevice.knownName] would give the maker by its address. */
private val LanDevice.nameOfItsOwn: String?
    get() = LanDevice(
        ipAddress, hostnames = hostnames, openPorts = openPorts, services = services, isGateway = isGateway, isLocalDevice = isLocalDevice, profile = profile,
    ).knownName

/**
 * What the device is when nothing that speaks for a camera is counted: neither its answers nor a name with a camera's
 * word in it, or "CCTV" would be a television.
 */
val LanDevice.artApartFromCamera: DeviceArt
    get() {
        val clean = { text: String? -> text?.takeUnless(StayRules::saysCamera) }
        return LanDevice(
            ipAddress,
            macAddress = macAddress.takeIf { clean(manufacturer) == manufacturer },
            hostnames = hostnames.mapNotNull(clean),
            openPorts = openPorts,
            services = services.map { it.copy(name = clean(it.name).orEmpty(), model = clean(it.model)) },
            isGateway = isGateway,
            isLocalDevice = isLocalDevice,
            profile = profile.copy(
                rtsp = emptyList(),
                upnp = profile.upnp?.let {
                    it.copy(
                        friendlyName = clean(it.friendlyName), manufacturer = clean(it.manufacturer), model = clean(it.model),
                        deviceType = it.deviceType.takeUnless(NotableDevice::isCameraType),
                    )
                },
            ),
        ).art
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

    /** From so many addresses on more than half is enough to say that the network answers for all of them. */
    private const val ENOUGH_ADDRESSES = 64

    private val cameraWords = listOf("camera", "ipcam", "ipcamera", "webcam", "netcam", "nvr", "dvr", "doorbell", "cctv", "tvt", "intelbras")

    /** A camera's word, perhaps with a number, or a maker of cameras stands in it on its own. */
    fun saysCamera(text: String): Boolean = text.hasWordOf(cameraWords, mayBeNumbered = true) || text.hasWordOf(Catalog.cameraMakers)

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
        if (host.words.any(::saysCamera)) add(StaySign.CAMERA_NAME)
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
        // One that says its owner is near is nobody's worry. One that has lost its owner is not to be lost among the rest.
        val tags = facts.tags.filter { it.separated != false }.groupBy { it.kind }.mapNotNull { (kind, all) ->
            val lost = all.filter { it.separated == true }
            val told = lost.ifEmpty { all }
            draft(
                listOf(if (lost.isEmpty()) StaySign.TRACKER_NEARBY else StaySign.TRACKER_LOST), rssi = told.maxOf { it.rssi },
                fill = blank.copy(kind = DeviceArt.TAG.name.lowercase(), value = kind.code, count = told.size),
            )
        }
        val order = compareBy<Draft> { it.row.weight }.thenBy { it.row.number }
            .thenByDescending { it.finding.rssi ?: Int.MIN_VALUE }
            .then(compareBy(nullsLast()) { it.finding.name?.lowercase() })
            .then(compareBy(nullsLast()) { it.finding.ip?.let(::ipv4Value) })
            // Nothing above tells two tags of equal signal apart.
            .then(compareBy(nullsLast()) { it.finding.value })
            .then(compareBy(nullsLast()) { it.finding.maker })
        return (hosts + senders + tags).sortedWith(order).mapIndexed { index, draft -> draft.finding.copy(id = "${index + 1}") }
    }

    /**
     * Some cameras carry their hardware address in the name, often right after a word. Nothing around it saves it: a
     * letter too many is cut off rather than an address kept.
     */
    private val mac = Regex(
        """(?i)[0-9a-f]{12,}|[0-9a-f]{2}(?:[:\-._ ][0-9a-f]{2}){5}|[0-9a-f]{4}(?:\.[0-9a-f]{4}){2}|[0-9a-f]{6}[:\-.][0-9a-f]{6}""",
    )

    /** [text] as it is or, with a hardware address in it, what is left without it. */
    internal fun withoutMac(text: String?): String? {
        if (text == null || !mac.containsMatchIn(text)) return text
        return text.replace(mac, "").trim { !it.isLetterOrDigit() }.ifEmpty { null }
    }

    // The network

    /**
     * So many of the addresses answered that something answers for them: more than half or, among a few, all but one.
     * The phone itself is in neither number.
     */
    fun answersForAll(asked: Int, answered: Int): Boolean =
        if (asked >= ENOUGH_ADDRESSES) answered * 2 > asked else asked > 0 && answered >= asked - 1

    /**
     * Why a scan that has reached its end does not count; null when it does. [vpn]: one was on when it began or
     * is on now, and may have kept devices out of sight. [trouble] is what is in the way of 1.1.1.1.
     */
    fun missed(asked: Int, hosts: List<StayHost>, vpn: Boolean, trouble: StayReason?): StayReason? = when {
        vpn -> StayReason.VPN
        neighbours(hosts) == 0 -> trouble ?: StayReason.NO_NEIGHBOURS
        isAnsweredForAll(asked, hosts) -> StayReason.ANSWERS_FOR_ALL
        else -> null
    }

    /** Without neighbours there is nobody to answer for. */
    fun isAnsweredForAll(asked: Int, hosts: List<StayHost>): Boolean =
        neighbours(hosts) > 0 && answersForAll(asked, hosts.count { it.answered && !it.isPhone })

    /** How many devices besides the phone and the router have answered. */
    fun neighbours(hosts: List<StayHost>): Int {
        val all = hosts.filter { it.answered && !it.isPhone && !it.isRouter }
        // The only one, and where routers stand or with none known: most likely the router, under its second address or its first.
        val isRouterAgain = all.singleOrNull()?.let { it.mayBeRouter && signs(it).isEmpty() } == true
        return if (isRouterAgain) 0 else all.size
    }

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
