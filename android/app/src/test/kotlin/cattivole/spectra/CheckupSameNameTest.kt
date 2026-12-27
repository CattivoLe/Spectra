package cattivole.spectra

import cattivole.spectra.core.CheckupBlock
import cattivole.spectra.core.CheckupBlockState
import cattivole.spectra.core.CheckupFacts
import cattivole.spectra.core.CheckupHost
import cattivole.spectra.core.CheckupKnownDevice
import cattivole.spectra.core.CheckupNetwork
import cattivole.spectra.core.CheckupRecord
import cattivole.spectra.core.CheckupRule
import cattivole.spectra.core.CheckupRules
import cattivole.spectra.core.CheckupStore
import cattivole.spectra.core.DeviceArt
import org.junit.Assert.assertEquals
import org.junit.Test

/** Two cameras of one model give out one maker's name. Mirrors the iOS `CheckupSameNameTests`. */
class CheckupSameNameTest {
    private val home = CheckupNetwork("Example Home", "AA:BB:CC:00:00:01", "192.0.2.0/24")
    private var store = CheckupStore()

    /** Every case with the hardware addresses known and without them. */
    private fun both(test: (mac: Boolean) -> Unit) = listOf(false, true).forEach {
        store = CheckupStore()
        test(it)
    }

    /** [number] is the end of its hardware address, [last] of its IP address. */
    private fun camera(number: Int, last: Int, mac: Boolean, telnet: Boolean = false, rtsp: Boolean = false) = CheckupHost(
        "192.0.2.$last", "ipcam", DeviceArt.CAMERA,
        prints = listOfNotNull("mac:AA:BB:CC:00:00:0$number".takeIf { mac }, "name:ipcam", "ip:192.0.2.$last"),
        risks = buildMap {
            if (telnet) put("telnet", listOf(23))
            if (rtsp) put("rtsp", listOf(554))
        },
    )

    private fun run(time: Long, vararg hosts: CheckupHost): CheckupRecord {
        val blocks = CheckupBlock.entries.associateWith { CheckupBlockState.done }
        val facts = CheckupFacts(network = home, blocks = blocks, hosts = hosts.toList())
        val actions = CheckupRules.actions(facts, store.known(home))
        store.add(CheckupRecord("$time", time, time + 10, 1, "own", home, blocks.mapKeys { it.key.code }, actions), hosts.toList())
        return store.find("$time")!!
    }

    private fun new(record: CheckupRecord) = record.actions.firstOrNull { it.rule == "newDevice" }?.subjects.orEmpty().map { it.ip }
    private val devices get() = store.known(home)!!.devices

    @Test
    fun secondOneIsNew() = both { mac ->
        run(100, camera(2, 20, mac))
        // It stays news until the owner judges it.
        for (time in listOf(200L, 300L)) assertEquals(listOf("192.0.2.21"), new(run(time, camera(2, 20, mac), camera(3, 21, mac))))
        assertEquals(listOf(camera(2, 20, mac).prints, camera(3, 21, mac).prints), devices.map { it.prints })
        assertEquals(listOf(110L, 210L), devices.map { it.firstSeen })
    }

    @Test
    fun orderOfTheListDoesNotMatter() = both { mac ->
        run(100, camera(2, 20, mac))
        assertEquals(listOf("192.0.2.21"), new(run(200, camera(3, 21, mac), camera(2, 20, mac))))
    }

    @Test
    fun bothFromTheStartAreNotNew() = both { mac ->
        run(100, camera(2, 20, mac), camera(3, 21, mac))
        assertEquals(2, devices.size)
        assertEquals(emptyList<String>(), new(run(200, camera(2, 20, mac), camera(3, 21, mac))))
        // One moved, then both.
        assertEquals(emptyList<String>(), new(run(300, camera(2, 20, mac), camera(3, 35, mac))))
        assertEquals(emptyList<String>(), new(run(400, camera(2, 40, mac), camera(3, 41, mac))))
        assertEquals(2, devices.size)
    }

    @Test
    fun movedOneIsNotNew() = both { mac ->
        run(100, camera(2, 20, mac))
        assertEquals(emptyList<String>(), new(run(200, camera(2, 35, mac))))
        // The hardware address is not seen every time.
        assertEquals(emptyList<String>(), new(run(300, camera(2, 36, !mac))))
        assertEquals(1, devices.size)
    }

    @Test
    fun hidingOneDoesNotHideTheOther() = both { mac ->
        run(100, camera(2, 20, mac, telnet = true))
        store.hide(CheckupRule.TELNET)
        fun hidden(record: CheckupRecord) = record.actions.first { it.rule == "telnet" }.hidden
        assertEquals(true, hidden(run(200, camera(2, 35, mac, telnet = true))))
        assertEquals(false, hidden(run(300, camera(2, 20, mac, telnet = true), camera(3, 21, mac, telnet = true))))
        // The hidden one is on the network and fixed: this is the other.
        assertEquals(false, hidden(run(400, camera(2, 20, mac), camera(3, 21, mac, telnet = true))))
    }

    @Test
    fun problemWentFromOneToTheOther() = both { mac ->
        run(100, camera(2, 20, mac, telnet = true, rtsp = true), camera(3, 21, mac, rtsp = true))
        val now = run(200, camera(2, 20, mac, rtsp = true), camera(3, 21, mac, telnet = true, rtsp = true))
        val change = store.comparison(now)!!
        assertEquals(listOf("192.0.2.20"), change.fixed.map { it.subject?.ip })
        assertEquals(listOf("192.0.2.21"), change.new.map { it.subject?.ip })
        assertEquals(emptyList<String>(), change.gone.map { it.subject?.ip })
    }

    @Test
    fun oneThatLeftIsNotFixed() = both { mac ->
        run(100, camera(2, 20, mac, telnet = true), camera(3, 21, mac))
        val change = store.comparison(run(200, camera(3, 21, mac)))!!
        assertEquals(emptyList<String>(), change.fixed.map { it.subject?.ip })
        assertEquals(listOf("192.0.2.20"), change.gone.map { it.subject?.ip })
    }

    /** Only one of them is there, even at the same address: by the hardware address it is another one. */
    @Test
    fun replacedOneIsNew() {
        run(100, camera(2, 20, true, telnet = true))
        store.hide(CheckupRule.TELNET)
        val now = run(200, camera(3, 20, true, telnet = true))
        assertEquals(listOf("192.0.2.20"), new(now))
        assertEquals(false, now.actions.first { it.rule == "telnet" }.hidden)
        assertEquals(listOf(CheckupRule.TELNET, CheckupRule.NEW_DEVICE), store.comparison(now)!!.new.map { it.rule })
        assertEquals(2, devices.size)
    }

    /** Both have moved, and nothing tells which one was hidden. */
    @Test
    fun hiddenOneInDoubtIsShown() {
        run(100, camera(2, 20, false, telnet = true))
        store.hide(CheckupRule.TELNET)
        for (hosts in listOf(
            listOf(camera(2, 35, false), camera(3, 36, false, telnet = true)),
            listOf(camera(3, 35, false, telnet = true), camera(2, 36, false)),
        )) {
            val facts = CheckupFacts(network = home, blocks = CheckupBlock.entries.associateWith { CheckupBlockState.done }, hosts = hosts)
            val telnet = CheckupRules.actions(facts, null).first { it.rule == "telnet" }
            assertEquals(false, CheckupRules.isCovered(telnet, home, store.document.hidden, hosts))
        }
    }

    /** Two cameras kept as one device, as it was before they were told apart. */
    @Test
    fun devicesKeptAsOneComeApart() {
        val merged = CheckupKnownDevice(listOf("mac:AA:BB:CC:00:00:03", "mac:AA:BB:CC:00:00:02", "name:ipcam", "ip:192.0.2.21"), 1, 1)
        val cameras = listOf(camera(2, 20, true), camera(3, 21, true))
        val apart = CheckupRules.devices(listOf(merged), cameras, 5)
        assertEquals(listOf(cameras[1].prints, cameras[0].prints), apart.map { it.prints })
        assertEquals(listOf(1L, 5L), apart.map { it.firstSeen })
        assertEquals(apart.map { it.prints }, CheckupRules.devices(apart, cameras.reversed(), 9).map { it.prints })
    }

    /** Behind a repeater devices share its hardware address: each is still itself, and a third one is not told from them. */
    @Test
    fun oneHardwareAddressStandsForSeveral() {
        fun device(name: String, last: Int) = listOf("mac:AA:BB:CC:00:00:09", "name:$name", "ip:192.0.2.$last")
        val known = listOf(device("lamp", 20), device("plug", 21))
        assertEquals(listOf(1, 0), CheckupRules.match(listOf(device("plug", 30), device("lamp", 20)), known))
        assertEquals(listOf(0, 1, 0), CheckupRules.match(listOf(device("lamp", 20), device("plug", 21), device("lock", 22)), known))
    }

    /** The button of an action leads to its own device, whatever the order of the list. */
    @Test
    fun surestMatchWins() = both { mac ->
        val list = listOf(camera(2, 20, mac).prints, camera(3, 21, mac).prints)
        assertEquals(1, CheckupRules.indexOf(list[1], list))
        assertEquals(1, CheckupRules.indexOf(listOf("name:ipcam", "ip:192.0.2.21"), list))
    }
}
