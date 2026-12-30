package cattivole.spectra.core

import java.net.URI
import java.security.SecureRandom

// Notices of a trap through an ntfy server, of protocol version 15 (docs/protocol.md): the sensor sends them by itself while
// no phone is near. It keeps the settings, and every phone of the owner reads them from it. Mirrors the iOS TrapNtfy.swift.

/** `0x2E`: how the notices are set and how they are doing. */
data class TrapNtfy(
    val isOn: Boolean = false,
    /** Also when a phone has confirmed the guest. */
    val isAlways: Boolean = false,
    /** The sensor has an access token and does not tell it. */
    val hasToken: Boolean = false,
    val result: Result = Result.NEVER,
    /** What the server answered, when it refused. */
    val http: Int = 0,
    val lastSent: Long? = null,
    /** Guests the server was not told about yet. */
    val waiting: Int = 0,
    val server: String = "",
    /** Empty when nothing was ever set. */
    val topic: String = "",
) {
    enum class Result { NEVER, SENDING, SENT, NO_SERVER, REFUSED }

    /** What the sensor is told: the settings with changes. */
    data class Setup(
        val isOn: Boolean,
        val isAlways: Boolean,
        val server: String,
        val topic: String,
        /** Null keeps the one the sensor has, as long as the server stays. */
        val token: String? = null,
    ) {
        /** Null when the token does not fit: half of it is another one. */
        val command: ByteArray?
            get() {
                val token = token.orEmpty()
                if (token.length > 64 || !token.all { it in '!'..'~' }) return null
                return ByteWriter().apply {
                    u8(TrapProtocol.SET_NTFY)
                    u8((if (isOn) ON else 0) or (if (isAlways) ALWAYS else 0) or (if (this@Setup.token == null) TOKEN else 0))
                    listOf(server, topic, token).forEach { text(it) }
                }.toByteArray()
            }

        /** Without the token: a line of a log is no place for it. */
        override fun toString(): String = "TrapNtfy.Setup($isOn)"
    }

    fun setup() = Setup(isOn, isAlways, server.ifEmpty { PUBLIC_SERVER }, topic.ifEmpty(::newTopic))

    /** Opens the ntfy app with a subscription to the topic. */
    val appLink: String
        get() = "ntfy://${server.substringAfter("://")}/$topic" + if (server.startsWith("http://")) "?secure=false" else ""

    companion object {
        private const val ON = 0x01
        private const val ALWAYS = 0x02
        private const val TOKEN = 0x04
        const val PUBLIC_SERVER = "https://ntfy.sh"

        fun decode(data: ByteArray, now: Long = System.currentTimeMillis()): TrapNtfy? {
            if (data.size < 12 || data.u8(0) != TrapProtocol.NTFY_STATE) return null
            val flags = data.u8(1)
            val age = data.u16le(5) or (data.u16le(7) shl 16)
            val texts = TrapProtocol.Texts(data, 10)
            return TrapNtfy(
                isOn = flags and ON != 0,
                isAlways = flags and ALWAYS != 0,
                hasToken = flags and TOKEN != 0,
                result = Result.entries.getOrElse(data.u8(2)) { Result.REFUSED },
                http = data.u16le(3),
                lastSent = if (age == -1) null else now - (age.toLong() and 0xFFFF_FFFFL) * 1000,
                waiting = data.u8(9),
                server = texts.next() ?: return null,
                topic = texts.next() ?: return null,
            )
        }

        /** The name is all that keeps others out, so it is long and random. */
        fun newTopic(): String {
            val letters = "abcdefghijkmnpqrstuvwxyz23456789"
            val random = SecureRandom()
            return "spectra-" + String(CharArray(24) { letters[random.nextInt(letters.length)] })
        }

        /** The address as the sensor needs it, or null when it is none. */
        fun server(typed: String): String? {
            var text = typed.trim()
            if ("://" !in text) text = "https://$text"
            text = text.trimEnd('/')
            if (text.length > 64 || !text.all { it in '!'..'~' }) return null
            val uri = runCatching { URI(text) }.getOrNull() ?: return null
            val isWeb = uri.scheme == "https" || uri.scheme == "http"
            return text.takeIf { isWeb && !uri.host.isNullOrEmpty() && uri.query == null && uri.fragment == null && uri.userInfo == null }
        }

        /** The sensor has no languages: it says what the phone gave it. */
        fun words(texts: List<String>): ByteArray = ByteWriter().apply {
            u8(TrapProtocol.SET_NTFY_WORDS)
            texts.forEach { text(TrapSetup.fitted(it, 80)) }
        }.toByteArray()

        /** Visitors not to report, by hardware address or, without one, by IP. The sensor keeps 32. */
        fun quiet(visitors: Set<String>): ByteArray {
            val rows = visitors.sorted().mapNotNull { visitor ->
                val isMac = ':' in visitor
                val bytes = visitor.split(if (isMac) ':' else '.').map { it.toIntOrNull(if (isMac) 16 else 10)?.takeIf { one -> one in 0..255 } }
                if (null in bytes || bytes.size != (if (isMac) 6 else 4)) null else listOf(if (isMac) 1 else 0) + bytes.filterNotNull() + List(6 - bytes.size) { 0 }
            }.take(32)
            return ByteWriter().apply {
                u8(TrapProtocol.SET_NTFY_QUIET)
                u8(rows.size)
                rows.flatten().forEach(::u8)
            }.toByteArray()
        }

        private fun ByteWriter.text(text: String) {
            val bytes = text.encodeToByteArray()
            u8(bytes.size)
            bytes(bytes)
        }
    }
}
