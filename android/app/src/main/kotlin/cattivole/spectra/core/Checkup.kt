package cattivole.spectra.core

/** What a checkup looks at, in the order it is shown. The codes are the ones in the file. Mirrors the iOS `Checkup.swift`. */
enum class CheckupBlock(val code: String) {
    WIFI("wifi"),
    DEVICES("devices"),
    FORWARDING("forwarding"),
    CONNECTION("connection"),
    DNS("dns"),
    TRACKERS("trackers"),
    PHONE("phone"),
    ;

    /** These depend on the network the phone is on; the other two do not. */
    val ofNetwork: Boolean get() = this != TRACKERS && this != PHONE

    companion object {
        fun of(code: String): CheckupBlock? = entries.firstOrNull { it.code == code }
    }
}

/** Why a block was not checked. [text] is the English key. */
enum class CheckupReason(val code: String, val text: String) {
    NO_PERMISSION("noPermission", "No permission##checkup"),
    NAME_HIDDEN("nameHidden", "The system did not share Wi‑Fi details"),
    NO_WIFI("noWifi", "Not connected to Wi‑Fi"),
    MOBILE_ONLY("mobileOnly", "Only mobile data is on"),
    WIRED("wired", "Wired connection"),
    FOREIGN_NETWORK("foreignNetwork", "The usual checkup does not scan other people's networks"),
    IPV6_ONLY("ipv6Only", "IPv6-only network##checkup"),
    VPN("vpn", "A VPN is in the way"),
    NO_INTERNET("noInternet", "No internet. The network may be waiting for a sign-in"),
    CAPTIVE_PORTAL("captivePortal", "The network wants a sign-in"),
    BLUETOOTH_OFF("bluetoothOff", "Bluetooth is off"),
    UNSUPPORTED("unsupported", "Not supported on this phone"),
    ROUTER_SILENT("routerSilent", "The router does not report port forwards"),
    NO_ANSWER("noAnswer", "No usable answer"),
    TIMED_OUT("timedOut", "Ran out of time"),
    NETWORK_CHANGED("networkChanged", "The network changed during the checkup"),
    STOPPED("stopped", "You stopped the checkup"),
    INTERRUPTED("interrupted", "The app was in the background"),
    ;

    companion object {
        fun of(code: String?): CheckupReason? = entries.firstOrNull { it.code == code }
    }
}

/** How soon to act, the most urgent first. */
enum class CheckupWeight(val code: String) {
    NOW("now"),
    SOON("soon"),
    TIP("tip"),
    ;

    /** One step less urgent; null when there is nothing left to say. */
    val lowered: CheckupWeight? get() = entries.getOrNull(ordinal + 1)

    companion object {
        fun of(code: String): CheckupWeight? = entries.firstOrNull { it.code == code }
    }
}

/** What a whole checkup came to. [text] is the English key. */
enum class CheckupVerdict(val code: String, val text: String) {
    ACT("act", "Something needs fixing now"),
    IMPROVE("improve", "A few things are worth fixing"),
    INCOMPLETE("incomplete", "No problems found, but not everything was checked"),
    CLEAR("clear", "Nothing to fix"),
}

/** Where the checkup was made. */
enum class CheckupPlace(val code: String) {
    OWN("own"),
    FOREIGN("foreign"),
    NONE("none"),
    ;

    companion object {
        fun of(code: String): CheckupPlace? = entries.firstOrNull { it.code == code }
    }
}

/** What a network can be recognised by. */
data class CheckupNetwork(
    val ssid: String? = null,
    /** The router's hardware address. */
    val gateway: String? = null,
    val subnet: String? = null,
) : java.io.Serializable {
    /** The subnet alone says nothing: `192.168.1.0/24` is found at home and in a café. */
    val isRecognisable: Boolean get() = ssid != null || gateway != null

    fun isSame(other: CheckupNetwork): Boolean {
        if (ssid != null && other.ssid != null) return ssid == other.ssid
        return gateway != null && gateway == other.gateway
    }

    /**
     * Whether a list of devices found on [other] can be taken for this network's. Unlike [isSame], the subnet will do
     * when one of the two has neither a name nor a router to compare.
     */
    fun mayBe(other: CheckupNetwork): Boolean {
        if (subnet != null && other.subnet != null && subnet != other.subnet) return false
        val comparable = (ssid != null && other.ssid != null) || (gateway != null && other.gateway != null)
        return if (comparable) isSame(other) else subnet != null && subnet == other.subnet
    }

    /** This network with what [older] knew and it does not. */
    fun filled(older: CheckupNetwork) = CheckupNetwork(ssid ?: older.ssid, gateway ?: older.gateway, subnet ?: older.subnet)
}

/**
 * A block's outcome as the file keeps it. Codes stay text here and below: one this version does not know is kept in
 * the file and left out on screen.
 */
data class CheckupBlockState(val state: String, val reason: String? = null) {
    val isDone: Boolean get() = state == DONE

    companion object {
        const val DONE = "done"
        const val UNCHECKED = "unchecked"
        val done = CheckupBlockState(DONE)
        fun missed(reason: CheckupReason) = CheckupBlockState(UNCHECKED, reason.code)
    }
}

/** A device, or a kind of tag, that an action is about. */
data class CheckupSubject(
    val name: String? = null,
    val ip: String? = null,
    /** The kind of device: [DeviceArt] in small letters. */
    val kind: String? = null,
    /** The open ports behind the rule, in order; only for `remoteAccess` and `dataServices`. */
    val ports: List<Int>? = null,
    /** What it is recognised by: `mac:`, `name:`, `ip:`, or `kind:` for a tag. */
    val prints: List<String> = emptyList(),
    val weight: String,
)

data class CheckupAction(
    val rule: String,
    val weight: String,
    val subjects: List<CheckupSubject> = emptyList(),
    val hidden: Boolean = false,
    /** A value for the wording: minutes, the date of a patch, the kind of a tag. */
    val value: String? = null,
)

/** What was an action until another look found it put right. */
data class CheckupFix(
    val rule: String,
    /** How urgent it was. */
    val weight: String,
    /** The devices it was put right on; empty for a rule that is not about a device. */
    val subjects: List<CheckupSubject> = emptyList(),
    val value: String? = null,
    /** Unix milliseconds. */
    val at: Long,
) {
    val action: CheckupAction get() = CheckupAction(rule, weight, subjects, value = value)
}

/** One checkup: what was looked at and every action, the hidden ones too. The verdict is worked out when shown. */
data class CheckupRecord(
    val id: String,
    val startedAt: Long,
    val finishedAt: Long,
    /** The version of the table of rules it was made with. */
    val rules: Int,
    val place: String,
    val network: CheckupNetwork? = null,
    val blocks: Map<String, CheckupBlockState>,
    val actions: List<CheckupAction> = emptyList(),
    /**
     * The devices of the checkups before it that were not on the network then, each by its prints. Empty when all were
     * there; null in a record made before this was kept, and where the network cannot be recognised.
     */
    val unseen: List<List<String>>? = null,
    /** What was put right since, by another look at it alone. */
    val fixed: List<CheckupFix> = emptyList(),
) {
    fun isDone(block: CheckupBlock): Boolean = blocks[block.code]?.isDone == true

    fun reason(block: CheckupBlock): CheckupReason? = CheckupReason.of(blocks[block.code]?.takeUnless { it.isDone }?.reason)

    val doneCount: Int get() = CheckupBlock.entries.count(::isDone)

    /** Worth keeping: something besides the phone itself was checked. */
    val isWorthSaving: Boolean get() = CheckupBlock.entries.any { it != CheckupBlock.PHONE && isDone(it) }

    /** The blocks that were not checked, in the order shown. */
    val missed: List<CheckupBlock> get() = CheckupBlock.entries.filterNot(::isDone)
}

/** A device a network has shown. */
data class CheckupKnownDevice(val prints: List<String>, val firstSeen: Long, val lastSeen: Long)

/** A network that can be recognised: whose it is, and what was in it. */
data class CheckupKnownNetwork(
    val network: CheckupNetwork,
    val own: Boolean,
    /** When its devices were first looked through; what turned up later is new. */
    val baselineAt: Long? = null,
    val devices: List<CheckupKnownDevice> = emptyList(),
)

/** An action the user asked not to see. */
data class CheckupHidden(
    val rule: String,
    val weight: String,
    /** Null for what does not depend on the network: tags and the phone itself. */
    val network: CheckupNetwork? = null,
    /** The devices it was about, one after another. */
    val prints: List<String> = emptyList(),
    val at: Long,
)

/** What the user answered on the list of things the phone cannot read. */
data class CheckupMark(val state: String, val at: Long) {
    companion object {
        const val DONE = "done"
        const val SKIP = "skip"
    }
}

data class CheckupDocument(
    /** Newest first. */
    val checkups: List<CheckupRecord> = emptyList(),
    val networks: List<CheckupKnownNetwork> = emptyList(),
    val hidden: List<CheckupHidden> = emptyList(),
    val checklist: Map<String, CheckupMark> = emptyMap(),
)

/** The things the phone cannot see for itself, in the order shown. [text] and [where] are English keys. */
enum class CheckupChecklist(val code: String, val text: String, val where: String) {
    ROUTER_PASSWORD("router.password", "The router has its own password and current firmware", "The router's page or app"),
    PLAY_PROTECT("android.playProtect", "Play Protect is on", "Play Store → your picture → Play Protect"),
    FIND_DEVICE("android.findDevice", "The phone can be found and locked remotely", "Settings → Google → finding your device"),
    THEFT("android.theft", "Theft protection is on", "Settings → Google → theft protection"),
    TWO_STEP("android.twoStep", "Google Account uses 2-Step Verification", "Settings → Google → your account → Security"),
    PASSWORDS("android.passwords", "Password Checkup done, passkeys on for important sites", "Google Password Manager → Checkup"),
}

/** Whether the app opens for the first time: then it starts on the checkup, otherwise where it always did. */
object FirstTab {
    fun <T> choose(last: T?, hasEarlierData: Boolean, checkup: T, usual: T): T =
        last ?: if (hasEarlierData) usual else checkup
}
