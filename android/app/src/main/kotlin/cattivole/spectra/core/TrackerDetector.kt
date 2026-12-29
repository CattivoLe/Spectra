package cattivole.spectra.core

/**
 * A Bluetooth tag that can report its position through someone else's phones,
 * and how worried its presence should make you. Mirrors the iOS
 * `TrackerDetector`.
 */
data class TrackerAssessment(
    val kind: Kind,
    /** True when the tag says it has lost its owner; null when it cannot say. */
    val separated: Boolean?,
    val batteryLabel: String?,
    /** How long the tag has been continuously nearby, in milliseconds. */
    val presentFor: Long,
    val level: Level,
) {
    enum class Kind(val label: String) {
        FIND_MY("Find My tag"),
        FIND_MY_DEVICE("Find My Device tag"),
        TILE("Tile"),
        SMART_TAG("Samsung SmartTag"),
        CHIPOLO("Chipolo"),
        PEBBLEBEE("Pebblebee"),
    }

    enum class Level {
        /** Near its owner, or not nearby: nothing to do. */
        INFO,

        /** Away from its owner and nearby, but not for long yet. */
        WATCH,

        /** Away from its owner and continuously near you for a while. */
        ALERT,
    }

    /** Whether to worry, in words. Tile, SmartTag and Chipolo do not say if they are away from the owner. */
    val advice: String
        get() = when (level) {
            Level.ALERT -> if (separated == true) {
                "This tag has lost its owner and has stayed within range of you. Move to another place and come back to this screen: if it is still here, look for it with Find."
            } else {
                "This tag has stayed within range of you and cannot say whether its owner is near. Move to another place and come back to this screen: if it is still here, look for it with Find."
            }
            Level.WATCH -> if (separated == true) {
                "Away from its owner, but only just nearby. Nothing to do unless it stays with you."
            } else {
                "Only just nearby, and it cannot say whether its owner is near. Nothing to do unless it stays with you."
            }
            Level.INFO -> if (separated == false) {
                "Its owner is nearby: someone's keys or luggage, not a tag planted on you."
            } else {
                "Out of range now."
            }
        }

    val ownerLabel: String?
        get() = when (separated) {
            true -> "Away from its owner"
            false -> "Near its owner"
            null -> null
        }
}

/**
 * Spots trackers among the advertisements and judges whether one may be
 * travelling with the user. Pure, for tests.
 *
 * The judgement is deliberately simple: a tag that has lost its owner and has
 * stayed within earshot for [FOLLOW_WINDOW_MS] deserves a look. A phone cannot
 * tell a tag in your bag from one in the bag next to you, so the advice is to
 * move and see whether it follows.
 */
object TrackerDetector {
    const val FOLLOW_WINDOW_MS = 10 * 60_000L

    fun assess(device: BleDevice, now: Long): TrackerAssessment? {
        val kind = kind(device) ?: return null
        val status = if (kind == TrackerAssessment.Kind.FIND_MY) device.findMyStatus else null
        val separated = if (kind == TrackerAssessment.Kind.FIND_MY_DEVICE) googleSeparated(device) else status?.separated
        val presentFor = device.presentFor(now)
        val level = when {
            !device.isNearby(now) || separated == false -> TrackerAssessment.Level.INFO
            presentFor >= FOLLOW_WINDOW_MS -> TrackerAssessment.Level.ALERT
            else -> TrackerAssessment.Level.WATCH
        }
        return TrackerAssessment(kind, separated, status?.batteryLabel, presentFor, level)
    }

    /**
     * Which kind of tracker the advertisement comes from, if any. Apple devices
     * that are not tags also send Find My when lost, so a device with a name or
     * an audio or Siri identity is left out.
     */
    fun kind(device: BleDevice): TrackerAssessment.Kind? {
        for (item in device.serviceData) {
            when (Catalog.canonicalUuid(item.uuid)) {
                "FEED", "FEEC" -> return TrackerAssessment.Kind.TILE
                "FD5A" -> return TrackerAssessment.Kind.SMART_TAG
                "FEAA" -> if (GoogleTagFrame.of(item.data) != null) return TrackerAssessment.Kind.FIND_MY_DEVICE
                "FE2C" -> if (item.data.size >= 21 && item.data[0].toInt() == 0x40) {
                    return TrackerAssessment.Kind.FIND_MY_DEVICE
                }
            }
        }
        if (device.companyId == 0x067C) return TrackerAssessment.Kind.TILE
        if (device.companyId == 0x08C3) return TrackerAssessment.Kind.CHIPOLO
        device.companyName?.lowercase()?.let { company ->
            if ("chipolo" in company) return TrackerAssessment.Kind.CHIPOLO
            if ("pebblebee" in company) return TrackerAssessment.Kind.PEBBLEBEE
            if ("tile" in company && "inc" in company) return TrackerAssessment.Kind.TILE
        }
        // An iPhone or Mac in Lost Mode sends Find My too, next to its other
        // Apple messages; a tag sends Find My and nothing else.
        val onlyFindMy = device.apple.all { it is AppleAdvertisement.FindMy }
        if (device.advertisesFindMy && onlyFindMy && !device.hasOwnName) return TrackerAssessment.Kind.FIND_MY
        return null
    }

    /** A Google tag says so by the frame it sends once it has lost its owner; the usual frame tells nothing. */
    private fun googleSeparated(device: BleDevice): Boolean? = true.takeIf {
        device.serviceData.any { Catalog.canonicalUuid(it.uuid) == "FEAA" && GoogleTagFrame.of(it.data) == GoogleTagFrame.SEPARATED }
    }

    /** The trackers in a list, most worrying first, then strongest first. */
    fun trackers(devices: Iterable<BleDevice>, now: Long): List<Pair<BleDevice, TrackerAssessment>> =
        devices.mapNotNull { device -> assess(device, now)?.let { device to it } }
            .sortedWith(compareByDescending<Pair<BleDevice, TrackerAssessment>> { it.second.level }.thenByDescending { it.first.rssi })
}

/**
 * A frame of Google's Find My Device network, sent as Eddystone (`FEAA`). The other Eddystone frames, `0x00` to `0x30`,
 * are ordinary beacons.
 */
enum class GoogleTagFrame(private val type: Int) {
    USUAL(0x40),

    /** The tag is in the mode against stalking: it has been away from its owner. */
    SEPARATED(0x41),
    ;

    companion object {
        /** The type and an identifier of at least 20 bytes. */
        private const val SHORTEST = 21

        fun of(data: ByteArray): GoogleTagFrame? =
            if (data.size < SHORTEST) null else entries.firstOrNull { it.type == data[0].toInt() }
    }
}
