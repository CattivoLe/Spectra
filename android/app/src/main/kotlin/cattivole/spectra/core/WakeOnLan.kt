package cattivole.spectra.core

/**
 * The Wake-on-LAN packet and who it is offered for. Mirrors the iOS `WakeOnLAN`.
 *
 * A network card left on in a sleeping computer watches for its own address repeated sixteen times and
 * switches the computer on. Nothing ever answers, so sending is all the app can report.
 */
object WakeOnLan {
    /** The discard port: nothing listens there, the card only looks for the pattern. */
    const val PORT = 9

    /** Datagrams get lost, and the first one to a quiet address may wait for ARP. */
    const val REPEATS = 3
    const val REPEAT_AFTER_MS = 150L

    /** Six bytes of FF, then the hardware address sixteen times: 102 bytes. */
    fun packet(address: MacAddress): ByteArray {
        val packet = ByteArray(6 + 16 * 6) { 0xFF.toByte() }
        for (copy in 0 until 16) address.bytes.copyInto(packet, 6 + copy * 6)
        return packet
    }

    /**
     * An address as people type or paste it: `AA:BB:CC:00:00:01`, `aa-bb-cc-00-00-01`, `aabb.cc00.0001` or
     * `AABBCC000001`. Null for anything else, and for an address no single network card can have.
     */
    fun parse(text: String): MacAddress? {
        val typed = text.trim()
        val digits = when {
            PAIRS.matches(typed) -> typed.filter { it != ':' && it != '-' }
            FOURS.matches(typed) -> typed.replace(".", "")
            BARE.matches(typed) -> typed
            else -> return null
        }
        val address = MacAddress(ByteArray(6) { digits.substring(it * 2, it * 2 + 2).toInt(16).toByte() })
        return address.takeIf(::isOneCard)
    }

    /** The lowest bit of the first byte marks a group of cards; broadcast is one of those. */
    fun isOneCard(address: MacAddress): Boolean = !address.isZero && address.bytes[0].toInt() and 0x01 == 0

    private val PAIRS = Regex("[0-9A-Fa-f]{2}([:-])[0-9A-Fa-f]{2}(\\1[0-9A-Fa-f]{2}){4}")
    private val FOURS = Regex("[0-9A-Fa-f]{4}\\.[0-9A-Fa-f]{4}\\.[0-9A-Fa-f]{4}")
    private val BARE = Regex("[0-9A-Fa-f]{12}")
}

/** What became of the packet. None but the TV's own says that the device is awake: there is no reply to tell by. */
enum class WakeResult {
    /** Sent to every host of the subnet. */
    SENT,

    /** Sent to the computer's last address only: the system refused the broadcast. */
    DIRECT,

    /** Like [DIRECT], and the connected sensor could not send it to everyone either: it is not on this network. */
    DIRECT_SENSOR_ELSEWHERE,

    /** The sensor sent it to every host of the subnet. */
    SENSOR,

    /** The phone is not on the network the device was seen on. */
    AWAY,

    /** A VPN keeps the local network to itself. */
    HELD_BY_VPN,

    FAILED,

    /** The phone and the sensor have no hardware address to put in the packet. */
    NEEDS_ADDRESS,

    // A Samsung TV on standby: it is asked to turn on, and says whether it did.
    TV_TURNED_ON,
    TV_STAYS_OFF,
    TV_IS_ON,

    /** Its owner has just let the app control it. */
    TV_ALLOWED,
    TV_REFUSED,
    TV_NEEDS_PERMISSION,
    ;

    /** About the packet, so the address it carries may be what is wrong. */
    val isAboutPacket: Boolean get() = this in setOf(SENT, DIRECT, DIRECT_SENSOR_ELSEWHERE, SENSOR, FAILED)
}

/**
 * Computers, network storage and hosts nothing is known about: a computer behind a firewall is often one of
 * those. TVs and players often can be woken too, but their owner may not know the address, so only once it is
 * known. Anything else when its owner has given an address to wake it by.
 */
fun LanDevice.canWake(typed: MacAddress?): Boolean =
    !isGateway && !isLocalDevice &&
        (
            typed != null || mayBeSamsungTv || art in setOf(DeviceArt.LAPTOP, DeviceArt.DESKTOP, DeviceArt.STORAGE, DeviceArt.UNKNOWN) ||
                (macAddress != null && art in setOf(DeviceArt.TV, DeviceArt.BOX, DeviceArt.SPEAKER))
            )
