package cattivole.spectra.core

import java.text.BreakIterator

// The trap of protocol version 13 (docs/protocol.md): what goes to the sensor and what comes back. Mirrors the iOS TrapProtocol.swift.

/** What the trap pretends to be. */
enum class TrapMask(
    val raw: Int,
    /** The bits of the open ports in the sensor's message count in this order. */
    val ports: List<Int>,
    /** The name the sensor takes when it is given none. */
    val usualName: String,
) {
    STORAGE(0, listOf(21, 22, 80, 445, 548, 5000), "NAS-Backup"),
    CAMERA(1, listOf(23, 80, 554, 8080), "IPCamera-02"),
    LINUX(2, listOf(22, 80, 3306, 5900, 8080), "srv-files"),
    ;

    companion object {
        fun of(raw: Int): TrapMask? = entries.firstOrNull { it.raw == raw }
    }
}

enum class TrapServiceKind(val raw: Int, val title: String) {
    SSH(0, "SSH"), TELNET(1, "Telnet"), FTP(2, "FTP"), HTTP(3, "HTTP"), SMB(4, "SMB"), AFP(5, "AFP"), RTSP(6, "RTSP"),
    MYSQL(7, "MySQL"), VNC(8, "VNC"),
    ;

    companion object {
        fun of(raw: Int): TrapServiceKind? = entries.firstOrNull { it.raw == raw }
    }
}

/** How far a guest went, the most alarming last. */
enum class TrapLevel(val raw: Int) {
    TOUCH(0), TALK(1), SCAN(2), LOGIN(3),
    ;

    companion object {
        /** A level from later firmware is at least as bad as the worst one known here. */
        fun of(raw: Int): TrapLevel = entries.firstOrNull { it.raw == raw } ?: LOGIN
    }
}

/** One attempt to sign in. The name may be empty, the password is not. */
data class TrapTry(val user: String, val password: String) {
    /** Without the password: a line of a log is no place for it. */
    override fun toString(): String = "TrapTry($user)"
}

/** `0x29`: one address at one port. Sent again under the same number when it does something more. */
data class TrapGuest(
    val seq: Long,
    val revision: Int,
    /** Seconds before the message; null when the sensor cannot tell. */
    val firstAge: Long?,
    val lastAge: Long?,
    val ip: String,
    val mac: String?,
    val port: Int,
    val service: Int,
    val level: TrapLevel,
    val sentPassword: Boolean,
    val knocks: Int,
    val logins: Int,
    val users: String,
    val request: String,
    val client: String,
    /** Only those the sensor has not told a phone about: it forgets them once they are confirmed. */
    val tries: List<TrapTry>,
) {
    companion object {
        fun decode(data: ByteArray): TrapGuest? {
            if (data.size < 36 || data.u8(0) != TrapProtocol.GUEST) return null
            fun age(at: Int): Long? = data.u32le(at).takeIf { it != 0xFFFF_FFFFL }
            val mac = MacAddress(data.copyOfRange(18, 24))
            val texts = TrapProtocol.Texts(data, 33)
            return TrapGuest(
                seq = data.u32le(1),
                revision = data.u8(5),
                firstAge = age(6),
                lastAge = age(10),
                ip = TrapProtocol.ip(data, 14),
                mac = if (mac.isZero) null else mac.text,
                port = data.u16le(24),
                service = data.u8(26),
                level = TrapLevel.of(data.u8(27)),
                sentPassword = data.u8(28) and 0x01 != 0,
                knocks = data.u16le(29),
                logins = data.u16le(31),
                users = texts.next() ?: return null,
                request = texts.next() ?: return null,
                client = texts.next() ?: return null,
                tries = (texts.next() ?: return null).split('\n').mapNotNull { line ->
                    line.indexOf('\t').takeIf { it >= 0 }?.let { TrapTry(line.substring(0, it), line.substring(it + 1)) }
                },
            )
        }
    }
}

/** `0x2A`: how the trap is set and how it is doing. */
data class TrapStatus(
    val isTrap: Boolean,
    val mask: TrapMask,
    val state: State,
    val ip: String?,
    val ports: List<Int>,
    /** Guests the sensor had to forget before a phone came for them. */
    val dropped: Int,
    val name: String,
    val ssid: String,
) {
    enum class State(val raw: Int) {
        OFF(0), JOINING(1), ON_GUARD(2), NO_NETWORK(3), BAD_PASSWORD(4),
        ;

        companion object {
            fun of(raw: Int): State? = entries.firstOrNull { it.raw == raw }
        }
    }

    companion object {
        fun decode(data: ByteArray): TrapStatus? {
            if (data.size < 14 || data.u8(0) != TrapProtocol.STATE) return null
            val mask = TrapMask.of(data.u8(2)) ?: return null
            val state = State.of(data.u8(3)) ?: return null
            val open = data.u16le(8)
            val texts = TrapProtocol.Texts(data, 12)
            return TrapStatus(
                isTrap = data.u8(1) == 1,
                mask = mask,
                state = state,
                ip = if ((4..7).all { data.u8(it) == 0 }) null else TrapProtocol.ip(data, 4),
                ports = mask.ports.filterIndexed { bit, _ -> open shr bit and 1 == 1 },
                dropped = data.u16le(10),
                name = texts.next() ?: return null,
                ssid = texts.next() ?: return null,
            )
        }
    }
}

/** What the person asks of a trap. An empty network keeps the one the sensor has, with its password. */
data class TrapSetup(val mask: TrapMask, val name: String, val ssid: String, val password: String) {
    /** Null when the network's name or password does not fit: half of either is another one. */
    val command: ByteArray?
        get() {
            if (ssid.encodeToByteArray().size > 32 || password.encodeToByteArray().size > 64) return null
            return ByteWriter().apply {
                u8(TrapProtocol.SET_ROLE)
                u8(1)
                u8(mask.raw)
                for (text in listOf(fitted(name), ssid, if (ssid.isEmpty()) "" else password)) {
                    val bytes = text.encodeToByteArray()
                    u8(bytes.size)
                    bytes(bytes)
                }
            }.toByteArray()
        }

    /** Without the password: a line of a log is no place for it. */
    override fun toString(): String = "TrapSetup($mask)"

    companion object {
        /** The sensor keeps 24 bytes of the name; letters are not cut in half. */
        fun fitted(name: String, limit: Int = 24): String {
            var text = name.trim()
            while (text.encodeToByteArray().size > limit) {
                val letters = BreakIterator.getCharacterInstance().apply { setText(text) }
                text = text.substring(0, letters.preceding(text.length))
            }
            return text
        }
    }
}

object TrapProtocol {
    const val SET_ROLE = 0x12
    const val ACK_GUEST = 0x13
    const val SET_CLOCK = 0x14
    const val SET_NTFY = 0x19
    const val SET_NTFY_WORDS = 0x1A
    const val SET_NTFY_QUIET = 0x1B
    const val TEST_NTFY = 0x1C
    const val GUEST = 0x29
    const val STATE = 0x2A
    const val NTFY_STATE = 0x2E

    fun ack(guest: TrapGuest): ByteArray = ByteWriter().apply {
        u8(ACK_GUEST)
        u32(guest.seq)
        u8(guest.revision)
    }.toByteArray()

    /** Also tells the sensor that this phone knows the trap: it answers with its state and every guest it remembers. */
    fun clock(now: Long): ByteArray = ByteWriter().apply {
        u8(SET_CLOCK)
        u32((now / 1000).coerceIn(0, 0xFFFF_FFFFL))
    }.toByteArray()

    internal fun ip(data: ByteArray, at: Int): String = (at until at + 4).joinToString(".") { data.u8(it).toString() }

    /** Texts one after another, each a length and that many bytes. */
    internal class Texts(private val data: ByteArray, private var at: Int) {
        fun next(): String? {
            if (at >= data.size) return null
            val end = at + 1 + data.u8(at)
            if (end > data.size) return null
            return data.decodeToString(at + 1, end).also { at = end }
        }
    }
}
