package cattivole.spectra.core

/**
 * What a sensor on the phone's network can do that Android keeps from an app: see which hardware address answers at
 * an IP, and send a packet to everyone past a VPN. `SensorLink` does the asking.
 */
interface LanHelper {
    /** The addresses that answered. Empty when there is no sensor to ask, or it is not on [subnet]. */
    suspend fun hardwareAddresses(ips: List<String>, subnet: SubnetInfo, ssid: String?): Map<String, MacAddress>
    suspend fun wake(address: MacAddress, last: String, subnet: SubnetInfo, ssid: String?): LanHelp.Wake
}

/** The shapes of the sensor's answers `0x27` and `0x28`. Mirrors LANHelp.swift; the bytes are in docs/protocol.md. */
object LanHelp {
    /** As many addresses as one command takes. */
    const val AT_ONCE = 32

    enum class Status {
        OK, NOT_JOINED, NO_PASSWORD, JOIN_FAILED, BUSY, OTHER_NETWORK, FAILED;

        companion object {
            fun from(raw: Int): Status = entries.getOrElse(raw) { FAILED }
        }
    }

    /** Where the sensor is. */
    data class Place(val ip: String, val prefix: Int, val gateway: String) {
        /**
         * Two networks can use the same addresses, a home one and its neighbour's: the router's address has to match
         * too, when the phone knows its own.
         */
        fun isOn(subnet: SubnetInfo): Boolean =
            prefix == subnet.prefixLength && subnet.contains(ip) && (subnet.gateway == null || subnet.gateway == gateway)
    }

    data class Answer(val id: Int, val status: Status, val place: Place)

    /** One `0x27`: a long list comes in several. */
    data class Addresses(val answer: Answer, val part: Int, val parts: Int, val found: Map<String, MacAddress>)

    enum class Wake {
        /** The sensor sent the packet to the whole subnet. */
        SENT,

        /** There is a sensor, but it is not on this network. */
        ELSEWHERE,

        /** No sensor, an older one, or it could not. */
        UNAVAILABLE,
    }

    /**
     * Whoever answers at an address is not always its owner: a router may answer for others, and an Apple TV does for
     * a sleeping Mac. An address several hosts share says nothing about any of them. The router is left out as well:
     * its address keys the network in History, which must not change because a sensor happened to be near.
     */
    fun own(found: Map<String, MacAddress>, known: Map<String, MacAddress>, gateway: String?): Map<String, MacAddress> {
        val owners = (found.entries + known.entries).groupBy({ it.value.text }, { it.key }).mapValues { it.value.toSet() }
        return found.filter { (ip, address) ->
            ip != gateway && ip !in known && owners[address.text]?.size == 1 && WakeOnLan.isOneCard(address)
        }
    }

    /** What came of waking a computer once the sensor was asked too. */
    fun WakeResult.with(sensor: Wake): WakeResult = when (sensor) {
        Wake.SENT -> WakeResult.SENSOR
        Wake.ELSEWHERE -> if (this == WakeResult.DIRECT) WakeResult.DIRECT_SENSOR_ELSEWHERE else this
        Wake.UNAVAILABLE -> this
    }
}
