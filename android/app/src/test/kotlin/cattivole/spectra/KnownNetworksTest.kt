package cattivole.spectra

import cattivole.spectra.core.KeyGuard
import cattivole.spectra.core.KnownNetworks
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class KnownNetworksTest {
    /** Stands in for the Keystore: what one guard seals another cannot open; `broken` refuses everything. */
    private class TestGuard(private val id: Byte, var broken: Boolean = false) : KeyGuard {
        override fun seal(plain: ByteArray): ByteArray {
            check(!broken) { "no keystore" }
            return byteArrayOf(id) + plain.map { (it.toInt() xor 0x5A).toByte() }
        }

        override fun open(sealed: ByteArray): ByteArray {
            check(!broken && sealed[0] == id) { "sealed by another guard" }
            return sealed.drop(1).map { (it.toInt() xor 0x5A).toByte() }.toByteArray()
        }
    }

    private class MapStore(val values: MutableMap<String, String> = mutableMapOf()) : KnownNetworks.Store {
        override fun get(key: String): String? = values[key]

        override fun put(key: String, value: String?) {
            if (value == null) values.remove(key) else values[key] = value
        }
    }

    private val plain = """[{"ssid":"Home","pass":"secret"},{"ssid":"Cafe","pass":""}]"""

    @Test
    fun newestFirstAndOneRowPerName() {
        val store = MapStore()
        val list = KnownNetworks(store, TestGuard(1))
        list.remember("Home", "one")
        list.remember("Cafe", "")
        list.remember("Home", "two")
        list.remember("", "nameless")
        assertEquals(listOf("Home" to "two", "Cafe" to ""), list.all())
        list.forget("Home")
        assertEquals(listOf("Cafe" to ""), list.all())
        // Another instance over the same store reads what was stored.
        assertEquals(listOf("Cafe" to ""), KnownNetworks(store, TestGuard(1)).all())
    }

    @Test
    fun nothingIsStoredInTheClear() {
        val store = MapStore()
        KnownNetworks(store, TestGuard(1)).remember("HomeNetwork", "secret-password")
        assertNull(store.values[KnownNetworks.PLAIN])
        assertTrue(store.values.isNotEmpty())
        assertFalse(store.values.values.any { "secret-password" in it || "HomeNetwork" in it })
    }

    @Test
    fun thePlainListOfEarlierVersionsIsSealedAndErased() {
        val store = MapStore(mutableMapOf(KnownNetworks.PLAIN to plain))
        assertEquals(listOf("Home" to "secret", "Cafe" to ""), KnownNetworks(store, TestGuard(1)).all())
        assertNull(store.values[KnownNetworks.PLAIN])
        assertEquals(listOf("Home" to "secret", "Cafe" to ""), KnownNetworks(store, TestGuard(1)).all())
    }

    @Test
    fun thePlainListStaysWhileTheKeystoreRefuses() {
        val store = MapStore(mutableMapOf(KnownNetworks.PLAIN to plain))
        val guard = TestGuard(1, broken = true)
        val list = KnownNetworks(store, guard)
        // The list is still usable, and the only copy of it is not thrown away.
        assertEquals(listOf("Home", "Cafe"), list.all().map { it.first })
        assertEquals(plain, store.values[KnownNetworks.PLAIN])
        // A change made meanwhile is kept for this run, and not written in the clear.
        list.remember("Office", "pw")
        assertEquals(listOf("Office", "Home", "Cafe"), list.all().map { it.first })
        assertEquals(plain, store.values[KnownNetworks.PLAIN])
        // Once the Keystore works, the next change seals everything and erases the plain copy.
        guard.broken = false
        list.forget("Cafe")
        assertNull(store.values[KnownNetworks.PLAIN])
        assertEquals(listOf("Office", "Home"), KnownNetworks(store, TestGuard(1)).all().map { it.first })
    }

    @Test
    fun aSealedListWinsOverALeftoverPlainOne() {
        val store = MapStore()
        KnownNetworks(store, TestGuard(1)).remember("Office", "pw")
        store.values[KnownNetworks.PLAIN] = plain
        assertEquals(listOf("Office" to "pw"), KnownNetworks(store, TestGuard(1)).all())
        assertNull(store.values[KnownNetworks.PLAIN])
    }

    @Test
    fun aListSealedOnAnotherPhoneReadsAsEmpty() {
        val store = MapStore()
        KnownNetworks(store, TestGuard(1)).remember("Home", "secret")
        val here = KnownNetworks(store, TestGuard(2))
        assertTrue(here.all().isEmpty())
        here.remember("Cafe", "x")
        assertEquals(listOf("Cafe" to "x"), KnownNetworks(store, TestGuard(2)).all())
    }

    @Test
    fun damagedTextReadsAsNoNetworks() {
        assertTrue(KnownNetworks.decode(null).isEmpty())
        assertTrue(KnownNetworks.decode("not json").isEmpty())
        assertTrue(KnownNetworks.decode("""[{"pass":"x"},{"ssid":""},7]""").isEmpty())
        val store = MapStore(mutableMapOf(KnownNetworks.SEALED to "@@ not base64 @@"))
        assertTrue(KnownNetworks(store, TestGuard(1)).all().isEmpty())
    }
}
