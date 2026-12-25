package cattivole.spectra.core

/**
 * What a sensor on the phone's network can do that Android keeps from an app: see which hardware address answers at
 * an IP, and send a packet to everyone past a VPN. `SensorLink` does the asking.
 */
interface LanHelper {
    /** The addresses that answered, and what kept the sensor from finding the rest. */
    suspend fun hardwareAddresses(ips: List<String>, subnet: SubnetInfo, ssid: String?): LanHelp.Found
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

    data class Found(val addresses: Map<String, MacAddress> = emptyMap(), val trouble: Trouble? = null)

    /** Why the sensor could not look. The person can do something about most of these, so the app says which it is. */
    sealed class Trouble {
        data object NoSensor : Trouble()
        data object OldFirmware : Trouble()

        /** It is on no network, and has no password for this one. Null: Android does not tell the app the network's name. */
        data class NeedsPassword(val ssid: String?) : Trouble()
        data class JoinFailed(val ssid: String) : Trouble()
        data object Elsewhere : Trouble()

        /** Busy with something else, or silent. */
        data object NoAnswer : Trouble()
    }

    /** How far the question about hardware addresses has come. */
    sealed class Progress {
        data object Asking : Progress()
        data object Answered : Progress()
        data class Failed(val trouble: Trouble) : Progress()
    }

    /**
     * The networks the sensor may join to get to the phone's, best first: that one, and the other band of the same
     * router, "Home" for "Home-5G". Only those with a password. A guess by name is safe: the sensor's answer counts
     * only when its router is the phone's.
     */
    fun joinable(ssid: String?, saved: List<String>): List<String> {
        if (ssid.isNullOrEmpty()) return emptyList()
        val base = withoutBand(ssid)
        return saved.filter { it == ssid } + saved.filter { it != ssid && withoutBand(it) == base }
    }

    private val band = Regex("(?:[-_ ](?:2|2\\.4|5)(?:g|ghz)?|(?:2|2\\.4|5)g(?:hz)?)$", RegexOption.IGNORE_CASE)

    /** "Home" of "Home-5G", "Home_2.4GHz" and "Home 5". */
    private fun withoutBand(ssid: String): String = ssid.replace(band, "").ifEmpty { ssid }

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
