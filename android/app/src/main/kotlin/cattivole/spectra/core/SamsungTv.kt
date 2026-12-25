package cattivole.spectra.core

import org.json.JSONObject
import java.net.URLEncoder
import java.util.Base64

/**
 * Turning on a Samsung TV (2017 and later) that is on standby. Mirrors the iOS `SamsungTV`.
 *
 * On standby such a TV stays on the network and ignores the Wake-on-LAN packet: that one is for a TV whose network
 * card alone is awake. What it does take is the power key of a remote control, over a WebSocket. The TV asks its
 * owner once, on its screen, and then knows the app by a token.
 */
object SamsungTv {
    /** The name in the TV's question and in its list of devices. */
    const val APP_NAME = "Spectra"

    const val INFO_PORT = 8001
    const val REMOTE_PORT = 8002

    enum class Power {
        ON,
        STANDBY,

        /** Older ones do not say. The power key would turn off one that is on, so it is not sent. */
        UNTOLD,
    }

    /** [id] stays the same whatever address the TV gets. */
    data class Info(val id: String, val power: Power)

    /** The TV's answer to a connection. */
    sealed interface Reply {
        /** The token comes only when the TV gives out a new one. */
        data class Connected(val token: String?) : Reply
        data object Refused : Reply
        data object Other : Reply
    }

    const val INFO_REQUEST = "GET /api/v2/ HTTP/1.0\r\nHost: tv\r\nConnection: close\r\n\r\n"

    const val POWER_KEY =
        """{"method":"ms.remote.control","params":{"Cmd":"Click","DataOfCmd":"KEY_POWER","Option":"false","TypeOfRemote":"SendRemoteKey"}}"""

    /** The TV's description of itself, from an HTTP answer. Null for anything that is not a Samsung TV. */
    fun info(answer: String): Info? {
        val start = answer.indexOf('{').takeIf { it >= 0 } ?: return null
        val whole = runCatching { JSONObject(answer.substring(start)) }.getOrNull() ?: return null
        val device = whole.optJSONObject("device") ?: return null
        val type = device.optString("type").ifEmpty { whole.optString("type") }
        if ("Samsung" !in type) return null
        val id = listOf(device.optString("id"), device.optString("duid"), whole.optString("id"))
            .firstOrNull { it.isNotEmpty() } ?: return null
        val power = when (device.optString("PowerState")) {
            "" -> Power.UNTOLD
            "on" -> Power.ON
            else -> Power.STANDBY
        }
        return Info(id, power)
    }

    /** With https in place of wss: that is how OkHttp takes it. */
    fun remoteUrl(ip: String, token: String?): String {
        // With its "==" as it is, the way other remote control apps send it.
        val name = Base64.getEncoder().encodeToString(APP_NAME.toByteArray())
        val known = token?.let { "&token=" + URLEncoder.encode(it, "UTF-8") }.orEmpty()
        return "https://$ip:$REMOTE_PORT/api/v2/channels/samsung.remote.control?name=$name$known"
    }

    fun reply(message: String): Reply {
        val whole = runCatching { JSONObject(message) }.getOrNull() ?: return Reply.Other
        return when (whole.optString("event")) {
            "ms.channel.connect" -> Reply.Connected(whole.optJSONObject("data")?.optString("token")?.ifEmpty { null })
            // Nobody answered the question on the screen, or the answer was no.
            "ms.channel.unauthorized", "ms.channel.timeOut" -> Reply.Refused
            else -> Reply.Other
        }
    }
}

/**
 * The tokens Samsung TVs gave the app, by the TV's id. One is enough to use the TV as its remote control would, so
 * each is sealed by [guard]. One that cannot be opened reads as none: the TV is then asked again.
 */
class TvTokens(private val store: KnownNetworks.Store, private val guard: KeyGuard) {
    fun token(id: String): String? = store.get(id)?.let { sealed ->
        runCatching { String(guard.open(Base64.getDecoder().decode(sealed)), Charsets.UTF_8) }.getOrNull()
    }

    fun keep(token: String, id: String) {
        val sealed = runCatching { Base64.getEncoder().encodeToString(guard.seal(token.toByteArray(Charsets.UTF_8))) }
        store.put(id, sealed.getOrNull())
    }

    fun forget(id: String) = store.put(id, null)
}

/** Decides what a Samsung TV needs and does it. The TV itself is behind [Line], so that tests can stand in for it. */
class SamsungTvWaker(private val tokens: TvTokens, private val line: Line) {
    interface Line {
        /** What the TV says about itself; null when it does not answer. */
        suspend fun ask(ip: String): SamsungTv.Info?

        /**
         * Connects as a remote control and, with [pressingPower], presses the power key. Null when the TV did not take
         * the connection. Without a token the TV asks its owner first, which takes a while.
         */
        suspend fun connect(ip: String, token: String?, pressingPower: Boolean, waitMs: Long): SamsungTv.Reply?

        suspend fun pause(ms: Long)
    }

    /**
     * Null when this is not such a TV, or it does not answer: then the Wake-on-LAN packet is what is left.
     * [asking] is called when the TV is about to put its question on the screen.
     */
    suspend fun wake(ip: String, asking: () -> Unit): WakeResult? {
        val info = line.ask(ip)?.takeIf { it.power != SamsungTv.Power.UNTOLD } ?: return null
        val token = tokens.token(info.id)
        if (info.power == SamsungTv.Power.ON) {
            // The power key would turn it off. A TV that is on can be asked for permission, though.
            if (token != null) return WakeResult.TV_IS_ON
            asking()
            val reply = line.connect(ip, null, pressingPower = false, waitMs = OWNER_WAIT_MS)
            val new = (reply as? SamsungTv.Reply.Connected)?.token ?: return WakeResult.TV_REFUSED
            tokens.keep(new, info.id)
            return WakeResult.TV_ALLOWED
        }
        if (token == null) return WakeResult.TV_NEEDS_PERMISSION
        when (val reply = line.connect(ip, token, pressingPower = true, waitMs = CONNECT_WAIT_MS)) {
            is SamsungTv.Reply.Connected -> reply.token?.let { tokens.keep(it, info.id) }
            SamsungTv.Reply.Refused -> {
                // Its owner took the permission back.
                tokens.forget(info.id)
                return WakeResult.TV_NEEDS_PERMISSION
            }
            SamsungTv.Reply.Other, null -> return null
        }
        repeat(CHECKS) {
            line.pause(1000)
            if (line.ask(ip)?.power == SamsungTv.Power.ON) return WakeResult.TV_TURNED_ON
        }
        return WakeResult.TV_STAYS_OFF
    }

    private companion object {
        /** The TV gives its owner about half a minute to answer. */
        const val OWNER_WAIT_MS = 35_000L
        const val CONNECT_WAIT_MS = 8_000L
        const val CHECKS = 8
    }
}

/** Worth asking whether it is a Samsung TV: only the TV's own answer says so for certain. */
val LanDevice.mayBeSamsungTv: Boolean
    get() = openPorts.any { it.number == SamsungTv.INFO_PORT } && art in setOf(DeviceArt.TV, DeviceArt.BOX, DeviceArt.UNKNOWN)
