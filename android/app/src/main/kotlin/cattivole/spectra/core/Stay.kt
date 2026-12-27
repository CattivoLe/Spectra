package cattivole.spectra.core

/**
 * The checkup of a hotel room or a rental: what of the cameras and tags there a phone can notice. The codes are the ones
 * in the file. Mirrors the iOS `Stay.swift`.
 */
enum class StayBlock(val code: String, val text: String) {
    NETWORK("network", "Devices on the network"),

    /** What the sensor hears of the Wi‑Fi around. */
    AIR("air", "The air"),
    TRACKERS("trackers", "Tracking tags"),
}

/** Why a block was not checked. [text] is the English key. */
enum class StayReason(val code: String, val text: String) {
    NOT_AGREED("notAgreed", "You chose not to check it"),
    NO_NEIGHBOURS("noNeighbours", "Only the router is visible: there are no devices, or the network hides them from each other"),
    ANSWERS_FOR_ALL("answersForAll", "The network answers for every address, so real devices cannot be told apart"),
    NO_SENSOR("noSensor", "No sensor##stay"),
    SENSOR_OLD("sensorOld", "The sensor's firmware cannot do this"),
    NO_PERMISSION(CheckupReason.NO_PERMISSION),
    NO_WIFI(CheckupReason.NO_WIFI),
    MOBILE_ONLY(CheckupReason.MOBILE_ONLY),
    IPV6_ONLY(CheckupReason.IPV6_ONLY),
    VPN(CheckupReason.VPN),
    NO_INTERNET(CheckupReason.NO_INTERNET),
    CAPTIVE_PORTAL(CheckupReason.CAPTIVE_PORTAL),
    BLUETOOTH_OFF(CheckupReason.BLUETOOTH_OFF),
    UNSUPPORTED(CheckupReason.UNSUPPORTED),
    NO_ANSWER(CheckupReason.NO_ANSWER),
    TIMED_OUT(CheckupReason.TIMED_OUT),
    NETWORK_CHANGED(CheckupReason.NETWORK_CHANGED),
    STOPPED(CheckupReason.STOPPED),
    INTERRUPTED(CheckupReason.INTERRUPTED),
    ;

    /** The same reason, in the same words, as in the usual checkup. */
    constructor(usual: CheckupReason) : this(usual.code, usual.text)

    val missed: CheckupBlockState get() = CheckupBlockState(CheckupBlockState.UNCHECKED, code)

    companion object {
        fun of(code: String?): StayReason? = entries.firstOrNull { it.code == code }

        /** What the usual checkup's probes say; a reason of its own that cannot come up here is no usable answer. */
        fun of(usual: CheckupReason): StayReason = of(usual.code) ?: NO_ANSWER
    }
}

/** What speaks for a camera or a tag. */
enum class StaySign(val code: String) {
    RTSP("rtsp"),
    UPNP_CAMERA("upnpCamera"),
    CAMERA_NAME("cameraName"),
    CAMERA_MAKER("cameraMaker"),
    STREAM("stream"),
    TRACKER_LOST("trackerLost"),
    TRACKER_NEARBY("trackerNearby"),
    ;

    companion object {
        fun of(code: String): StaySign? = entries.firstOrNull { it.code == code }
    }
}

/** How soon to look, the most urgent first. */
enum class StayWeight(val code: String, val text: String) {
    LOOK("look", "Look now"),
    CHECK("check", "Worth checking"),
    NOTE("note", "Good to know"),
    ;

    companion object {
        fun of(code: String): StayWeight? = entries.firstOrNull { it.code == code }
    }
}

/** What it all came to. There is no "all clear" among these: a phone cannot tell that. */
enum class StayVerdict(val code: String, val text: String) {
    LOOK("look", "Something here looks like a camera"),
    CHECK("check", "A few things are worth a look"),
    PARTIAL("partial", "Nothing suspicious noticed, but not everything was checked"),
    QUIET("quiet", "Nothing suspicious noticed"),
    ;

    /** Under these it is said that there may still be cameras. */
    val foundNothing: Boolean get() = this == PARTIAL || this == QUIET
}

/** What to look at in the room with one's own eyes, in the order shown. */
enum class StayRoom(val code: String, val text: String) {
    LISTING("room.listing", "Read the listing and house rules: cameras may be mentioned there"),
    FACING("room.facing", "Look at what faces the bed and the shower: smoke detectors, clocks, vents, shelves"),
    SOCKETS("room.sockets", "Check chargers, sockets and power strips, above all ones that seem out of place"),
    LENS("room.lens", "Turn off the lights and move a flashlight slowly: a lens gives a small bright glint"),
    BELONGINGS("room.belongings", "Check the pockets of your bags for a tag that is not yours"),
    ;

    companion object {
        /** The states of a mark. */
        const val OK = "ok"
        const val ODD = "odd"
    }
}

/** The network a check was made in. The router's hardware address is not kept, unlike in the usual checkup. */
data class StayNetwork(val ssid: String? = null, val subnet: String? = null) {
    /** The same name or, when one of the two is not known, the same subnet. */
    fun isSame(now: StayNetwork): Boolean {
        val subnets = subnet != null && now.subnet != null
        if (subnets && subnet != now.subnet) return false
        return if (ssid != null && now.ssid != null) ssid == now.ssid else subnets
    }
}

/** A device or a kind of tag worth the user's attention. Codes stay text: one this version does not know is kept in the file. */
data class StayFinding(
    val id: String,
    val signs: List<String>,
    val weight: String,
    val name: String? = null,
    val ip: String? = null,
    /** [DeviceArt] in small letters. */
    val kind: String? = null,
    val maker: String? = null,
    val rssi: Int? = null,
    /** Bytes a second, for `stream`. */
    val rate: Long? = null,
    /** The code of the tag's kind. */
    val value: String? = null,
    /** How many tags of the kind there were. */
    val count: Int? = null,
    /** The user has sorted it out: it does not count for the verdict. */
    val explained: Boolean = false,
) {
    fun has(sign: StaySign): Boolean = sign.code in signs

    val isTag: Boolean get() = has(StaySign.TRACKER_LOST) || has(StaySign.TRACKER_NEARBY)
}

/** One check. No hardware address is ever in it, and no device that nothing speaks against. */
data class StayRecord(
    val id: String,
    val startedAt: Long,
    val finishedAt: Long,
    /** The version of the table of rules it was made with. */
    val rules: Int,
    val network: StayNetwork? = null,
    val blocks: Map<String, CheckupBlockState>,
    /** Addresses asked, and how many the subnet has. */
    val swept: Int? = null,
    val total: Int? = null,
    /** Neighbours that answered. */
    val seen: Int? = null,
    val findings: List<StayFinding> = emptyList(),
    /** The user's marks, by the codes of [StayRoom]. */
    val room: Map<String, CheckupMark> = emptyMap(),
) {
    fun isDone(block: StayBlock): Boolean = blocks[block.code]?.isDone == true

    fun reason(block: StayBlock): StayReason? = StayReason.of(blocks[block.code]?.takeUnless { it.isDone }?.reason)

    /** Not every address of the network was asked. */
    val isPartOfNetwork: Boolean get() = swept != null && total != null && swept < total

    /** The network is too large to be asked whole, which has to be said. That a check of a smaller one was cut short its reason says. */
    val isLargeNetwork: Boolean get() = isPartOfNetwork && total != null && total > StayCoverage.MOST

    /** The blocks that were not checked, in the order shown. */
    val missed: List<StayBlock> get() = StayBlock.entries.filterNot(::isDone)

    val isWorthSaving: Boolean get() = findings.isNotEmpty() || StayBlock.entries.any(::isDone)
}

data class StayDocument(
    /** Newest first. */
    val stays: List<StayRecord> = emptyList(),
)

/** The addresses of [subnet] a check asks: all up to a /22, otherwise the /22 around the phone. */
class StayCoverage(subnet: SubnetInfo) {
    val hosts: List<String>

    /** How many addresses the whole subnet has. */
    val total: Int

    /** The first and the last address of the whole subnet, where routers stand. */
    val edges: Set<String>

    init {
        val whole = subnet.prefixLength
        val asked = maxOf(whole, WIDEST)
        val own = ipv4Value(subnet.localIp)
        total = if (whole in 0..30) ((1L shl (32 - whole)) - 2).coerceAtMost(Int.MAX_VALUE.toLong()).toInt() else 0
        edges = if (own == null || total == 0) emptySet() else {
            val size = 1L shl (32 - whole)
            val first = own - own % size
            setOf(ipv4Text(first + 1), ipv4Text(first + size - 2))
        }
        hosts = if (own == null || asked > 30) {
            emptyList()
        } else {
            val size = 1L shl (32 - asked)
            val first = own - own % size
            (first + 1 until first + size - 1).map(::ipv4Text)
        }
    }

    companion object {
        /** The prefix of the largest network that is asked whole. */
        const val WIDEST = 22

        /** So many addresses it has. */
        const val MOST = 1022
    }
}

/** The number behind `192.0.2.1`; null for anything else. */
internal fun ipv4Value(text: String): Long? {
    val parts = text.split(".").map { it.toIntOrNull()?.takeIf { byte -> byte in 0..255 } ?: return null }
    return if (parts.size == 4) parts.fold(0L) { all, byte -> all shl 8 or byte.toLong() } else null
}

private fun ipv4Text(value: Long): String = (3 downTo 0).joinToString(".") { (value shr (8 * it) and 0xFF).toString() }
