package cattivole.spectra

import cattivole.spectra.core.KeyGuard
import cattivole.spectra.core.KnownNetworks
import cattivole.spectra.core.SensorHandshake
import cattivole.spectra.core.SensorHandshake.Refusal
import cattivole.spectra.core.SensorHandshake.Step
import cattivole.spectra.core.SensorKeys
import cattivole.spectra.core.SensorPhones
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Mirrors SensorHandshakeTests.swift. */
class SensorHandshakeTest {
    private val key = ByteArray(16) { it.toByte() }
    private val nonce = ByteArray(16) { (it + 16).toByte() }
    private val word = byteArrayOf(0x2B, 3, 1, 6, 0)

    /** HMAC-SHA256 of the nonce with the key, worked out elsewhere. */
    private val proof = "2ce76b9e0fe4021d62ea97745ef43c654dc14698aa799acb9ccc3e7f2a2b41a19e"
        .chunked(2).map { it.toInt(16).toByte() }.toByteArray()

    private fun assertWrites(expected: ByteArray, step: Step) = assertArrayEquals(expected, (step as Step.Write).bytes)

    @Test
    fun aNewSensorGivesItsKey() {
        val hand = SensorHandshake(null, nonce)
        assertEquals(Step.Wait, hand.read(14, 0))
        assertTrue(hand.isPairing)
        assertEquals(Step.Wait, hand.subscribed())
        // Until the link is encrypted the sensor has nothing to say.
        assertEquals(Step.Wait, hand.receive(byteArrayOf(0x19, 0, 0, 50, 0)))
        assertWrites(byteArrayOf(0x18), hand.receive(word))
        assertArrayEquals(key, (hand.receive(byteArrayOf(0x2D) + key) as Step.Trusted).newKey)
        assertTrue(hand.isDone)
        assertFalse(hand.isPairing)
    }

    @Test
    fun aKnownSensorProvesItself() {
        val hand = SensorHandshake(key, nonce)
        assertEquals(Step.Wait, hand.subscribed())
        assertEquals(Step.Wait, hand.receive(word))
        assertWrites(byteArrayOf(0x17) + nonce, hand.read(14, 3))
        assertFalse(hand.isPairing)
        assertNull((hand.receive(proof) as Step.Trusted).newKey)
        // Another phone was forgotten: the key is made anew.
        assertArrayEquals(nonce, (hand.receive(byteArrayOf(0x2D) + nonce) as Step.Trusted).newKey)
    }

    @Test
    fun aFalseSensorIsLetGoOf() {
        val hand = SensorHandshake(key, nonce)
        hand.read(14, 3)
        hand.subscribed()
        hand.receive(word)
        // It cannot give a key of its own instead of the proof.
        assertEquals(Step.Wait, hand.receive(byteArrayOf(0x2D) + nonce))
        assertFalse(hand.isDone)
        val wrong = proof.copyOf().also { it[5] = (it[5].toInt() xor 1).toByte() }
        assertEquals(Step.Refused(Refusal.CHANGED), hand.receive(wrong))
        assertEquals(Step.Refused(Refusal.CHANGED), hand.receive(byteArrayOf(0x2C)))
        // Nor pretend to be new, or to have old firmware.
        for ((proto, own) in listOf(14 to 0, 14 to 2, 13 to null, 0 to null)) {
            assertEquals(Step.Refused(Refusal.CHANGED), SensorHandshake(key, nonce).read(proto, own))
        }
    }

    @Test
    fun anothersSensorIsLeftAlone() {
        assertEquals(Step.Refused(Refusal.FOREIGN), SensorHandshake(null, nonce).read(14, 1))
        val open = SensorHandshake(null, nonce)
        assertEquals(Step.Wait, open.read(14, 2))
        assertTrue(open.isPairing)
    }

    @Test
    fun onlyAUselessKeyAsksToPairAnew() {
        assertTrue(Refusal.CHANGED.asksToPairAnew)
        assertTrue(Refusal.FORGOTTEN.asksToPairAnew)
        assertFalse(Refusal.FOREIGN.asksToPairAnew)
        assertFalse(Refusal.NOT_PAIRED.asksToPairAnew)
    }

    @Test
    fun oldFirmwareIsTakenAsItIs() {
        val hand = SensorHandshake(null, nonce)
        assertEquals(Step.Wait, hand.read(12, null))
        assertEquals(Step.Old, hand.subscribed())
        assertTrue(hand.isDone)
        assertEquals(Step.Wait, hand.subscribed())
    }

    @Test
    fun phonesAreRead() {
        assertEquals(SensorPhones(2, 6, 118), SensorPhones.decode(byteArrayOf(0x2B, 3, 2, 6, 118)))
        assertNull(SensorPhones.decode(byteArrayOf(0x2B, 3, 2)))
        assertNull(SensorPhones.decode(byteArrayOf(0x2A, 3, 2, 6, 0)))
        assertArrayEquals(byteArrayOf(0x15, 120), SensorPhones.accept)
        assertArrayEquals(byteArrayOf(0x16, 1), SensorPhones.erase)
        assertEquals(16, SensorHandshake.random().size)
        assertFalse(SensorHandshake.random().contentEquals(SensorHandshake.random()))
    }

    @Test
    fun keysAreKeptSealed() {
        val values = mutableMapOf<String, String>()
        val store = object : KnownNetworks.Store {
            override fun get(key: String): String? = values[key]
            override fun put(key: String, value: String?) {
                if (value == null) values.remove(key) else values[key] = value
            }
        }
        class Guard(val mask: Int) : KeyGuard {
            override fun seal(plain: ByteArray) = byteArrayOf(mask.toByte()) + plain.map { (it.toInt() xor mask).toByte() }
            override fun open(sealed: ByteArray): ByteArray {
                check(sealed[0] == mask.toByte())
                return sealed.drop(1).map { (it.toInt() xor mask).toByte() }.toByteArray()
            }
        }
        val keys = SensorKeys(store, Guard(0x5A))
        assertNull(keys.key("a"))
        keys.keep("a", key)
        keys.keep("a", nonce)
        assertArrayEquals(nonce, keys.key("a"))
        assertNull(keys.key("b"))
        // One that does not open is not taken for none.
        assertArrayEquals(ByteArray(16), SensorKeys(store, Guard(0x33)).key("a"))
        keys.forget("a")
        assertNull(keys.key("a"))
    }
}
