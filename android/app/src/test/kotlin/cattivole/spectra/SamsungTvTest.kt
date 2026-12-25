package cattivole.spectra

import cattivole.spectra.core.DiscoveredPort
import cattivole.spectra.core.KeyGuard
import cattivole.spectra.core.KnownNetworks
import cattivole.spectra.core.LanDevice
import cattivole.spectra.core.SamsungTv
import cattivole.spectra.core.SamsungTv.Power
import cattivole.spectra.core.SamsungTv.Reply
import cattivole.spectra.core.SamsungTvWaker
import cattivole.spectra.core.TvTokens
import cattivole.spectra.core.WakeResult
import cattivole.spectra.core.canWake
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Mirrors the iOS `SamsungTVTests`. The answers have the shape a 2025 TV gives. */
class SamsungTvTest {
    private fun answer(power: String?, type: String = "Samsung SmartTV"): String {
        val state = power?.let { "\"PowerState\":\"$it\"," }.orEmpty()
        return "HTTP/1.0 200 OK\r\ncontent-type: application/json\r\n\r\n" +
            """{"device":{"OS":"Tizen",$state"id":"uuid:1","type":"$type"},"id":"uuid:1","type":"$type"}"""
    }

    @Test
    fun readsWhatTheTvSaysOfItself() {
        assertEquals(SamsungTv.Info("uuid:1", Power.ON), SamsungTv.info(answer("on")))
        assertEquals(SamsungTv.Info("uuid:1", Power.STANDBY), SamsungTv.info(answer("standby")))
        assertEquals(SamsungTv.Info("uuid:1", Power.UNTOLD), SamsungTv.info(answer(null)))
        assertNull(SamsungTv.info(answer("on", type = "Printer")))
        assertNull(SamsungTv.info("HTTP/1.0 401 Unauthorized\r\n\r\n"))
    }

    @Test
    fun connectsAsARemoteControl() {
        val start = "https://192.168.1.70:8002/api/v2/channels/samsung.remote.control?name=U3BlY3RyYQ=="
        assertEquals(start, SamsungTv.remoteUrl("192.168.1.70", null))
        assertEquals("$start&token=12345678", SamsungTv.remoteUrl("192.168.1.70", "12345678"))
    }

    @Test
    fun readsTheAnswerToAConnection() {
        assertEquals(Reply.Connected("123"), SamsungTv.reply("""{"event":"ms.channel.connect","data":{"token":"123","clients":[]}}"""))
        assertEquals(Reply.Connected("123"), SamsungTv.reply("""{"event":"ms.channel.connect","data":{"token":123}}"""))
        assertEquals(Reply.Connected(null), SamsungTv.reply("""{"event":"ms.channel.connect","data":{}}"""))
        assertEquals(Reply.Refused, SamsungTv.reply("""{"event":"ms.channel.unauthorized"}"""))
        assertEquals(Reply.Refused, SamsungTv.reply("""{"event":"ms.channel.timeOut"}"""))
        assertEquals(Reply.Other, SamsungTv.reply("""{"event":"ms.channel.clientConnect"}"""))
        assertEquals(Reply.Other, SamsungTv.reply("nonsense"))
    }

    private object Flip : KeyGuard {
        override fun seal(plain: ByteArray) = plain.map { (it.toInt() xor 0x5A).toByte() }.toByteArray()
        override fun open(sealed: ByteArray) = seal(sealed)
    }

    /** Stands in for the TV and the phone's settings. */
    private class Stage(var power: Power?, val reply: Reply?, token: String? = null, val obeys: Boolean = true) :
        SamsungTvWaker.Line, KnownNetworks.Store {
        val rows = mutableMapOf<String, String>()
        val tokens = TvTokens(this, Flip)
        var presses = 0
        var questions = 0

        init {
            token?.let { tokens.keep(it, "uuid:1") }
        }

        override fun get(key: String) = rows[key]
        override fun put(key: String, value: String?) {
            if (value == null) rows.remove(key) else rows[key] = value
        }

        override suspend fun ask(ip: String) = power?.let { SamsungTv.Info("uuid:1", it) }
        override suspend fun connect(ip: String, token: String?, pressingPower: Boolean, waitMs: Long): Reply? {
            if (pressingPower && reply is Reply.Connected) {
                presses++
                if (obeys) power = Power.ON
            }
            return reply
        }
        override suspend fun pause(ms: Long) = Unit

        fun wake() = runBlocking { SamsungTvWaker(tokens, this@Stage).wake("192.168.1.70") { questions++ } }
        val token get() = tokens.token("uuid:1")
    }

    @Test
    fun thePowerKeyTurnsOnATvOnStandby() {
        val tv = Stage(Power.STANDBY, Reply.Connected(null), token = "123")
        assertEquals(WakeResult.TV_TURNED_ON, tv.wake())
        assertEquals(listOf(1, 0, "123"), listOf(tv.presses, tv.questions, tv.token))
        assertFalse("the token is not kept in the clear", "123" in tv.rows.values)
        val stubborn = Stage(Power.STANDBY, Reply.Connected("456"), token = "123", obeys = false)
        assertEquals(WakeResult.TV_STAYS_OFF, stubborn.wake())
        assertEquals("456", stubborn.token)
    }

    /** The same key would turn it off. */
    @Test
    fun aTvThatIsOnNeverGetsTheKey() {
        val known = Stage(Power.ON, Reply.Connected(null), token = "123")
        assertEquals(WakeResult.TV_IS_ON, known.wake())
        val new = Stage(Power.ON, Reply.Connected("123"))
        assertEquals(WakeResult.TV_ALLOWED, new.wake())
        assertEquals(listOf("123", 1), listOf(new.token, new.questions))
        val refusing = Stage(Power.ON, Reply.Refused)
        assertEquals(WakeResult.TV_REFUSED, refusing.wake())
        val silent = Stage(Power.UNTOLD, Reply.Connected(null), token = "123")
        assertNull(silent.wake())
        assertEquals(0, known.presses + new.presses + refusing.presses + silent.presses)
    }

    @Test
    fun permissionIsNeededFirst() {
        assertEquals(WakeResult.TV_NEEDS_PERMISSION, Stage(Power.STANDBY, Reply.Connected("1")).wake())
        val revoked = Stage(Power.STANDBY, Reply.Refused, token = "123")
        assertEquals(WakeResult.TV_NEEDS_PERMISSION, revoked.wake())
        assertNull(revoked.token)
    }

    /** Then the Wake-on-LAN packet is what is left. */
    @Test
    fun aTvThatDoesNotAnswerIsLeftToThePacket() {
        assertNull(Stage(null, null, token = "123").wake())
        assertNull(Stage(Power.STANDBY, null, token = "123").wake())
    }

    @Test
    fun aTvThatMayBeASamsungOneNeedsNoAddress() {
        val tv = LanDevice("192.168.1.70", hostnames = listOf("Living-Room-TV.local"), openPorts = listOf(DiscoveredPort(8001, "HTTP")))
        assertTrue(tv.canWake(null))
    }
}
