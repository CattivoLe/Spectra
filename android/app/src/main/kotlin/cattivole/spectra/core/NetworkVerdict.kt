package cattivole.spectra.core

/**
 * What the card of a Wi‑Fi network says of its protection in one line, and what to do about it. The level comes from
 * [DangerScale]. Pure, and the same as NetworkVerdict.swift. The words are English keys for `tr()`.
 */
data class NetworkVerdict(
    val kind: Kind,
    /** Null when nothing is asked for. */
    val weight: CheckupWeight? = null,
    val isOwn: Boolean = false,
    val protection: String = "",
) {
    enum class Kind {
        OPEN,
        WEAK,

        /** The password itself is good, but WPS or TKIP lets it down. */
        SETTINGS,

        /** OWE: anyone may join, and each connection is still encrypted. */
        ENCRYPTED_OPEN,
        FINE,
        UNKNOWN,
    }

    val sign: FindingSign get() = weight?.sign ?: if (kind == Kind.UNKNOWN) FindingSign.UNKNOWN else FindingSign.FINE

    /** Takes [protection] when it has a place for it. */
    val title: String
        get() = when (kind) {
            Kind.OPEN -> "No password on this network"
            Kind.WEAK -> "Its protection is out of date: %s"
            Kind.SETTINGS -> "A router setting weakens the protection"
            Kind.ENCRYPTED_OPEN -> "No password, but traffic is encrypted"
            Kind.FINE -> "No problems with the protection"
            Kind.UNKNOWN -> "Unknown kind of protection"
        }

    /** What to do, or what it means. Someone else's network cannot be fixed, only not trusted. */
    val advice: String?
        get() = when (kind) {
            Kind.OPEN ->
                if (isOwn) "Anyone nearby can join it and see your devices. Set a password in the router."
                else "People nearby can overhear what is sent without encryption. Use mobile data for passwords, payments and work."
            Kind.WEAK ->
                if (isOwn) "It is easy to break. Choose WPA2 or WPA3 in the router."
                else "It is easy to break. Use mobile data for passwords, payments and work."
            Kind.SETTINGS ->
                if (isOwn) "Turn off what is named below in the router."
                else "If this is your router, turn off what is named below."
            Kind.ENCRYPTED_OPEN -> "Anyone can join, but people nearby cannot read what you send."
            Kind.FINE -> null
            Kind.UNKNOWN -> "Spectra cannot judge it."
        }

    companion object {
        fun of(reading: AccessPointReading, isOwn: Boolean): NetworkVerdict {
            val weight = DangerScale.wifi(reading.auth, isOwn)
            val name = reading.auth.name
            return when (reading.auth.raw) {
                0 -> NetworkVerdict(Kind.OPEN, weight, isOwn, name)
                1, 2 -> NetworkVerdict(Kind.WEAK, weight, isOwn, name)
                !in 0..15 -> NetworkVerdict(Kind.UNKNOWN, null, isOwn, name)
                else -> when {
                    hasWps(reading) || hasTkip(reading) -> NetworkVerdict(Kind.SETTINGS, CheckupWeight.SOON, isOwn, name)
                    reading.auth.raw == 9 -> NetworkVerdict(Kind.ENCRYPTED_OPEN, null, isOwn, name)
                    else -> NetworkVerdict(Kind.FINE, null, isOwn, name)
                }
            }
        }

        fun hasWps(reading: AccessPointReading): Boolean = reading.capabilities and Capabilities.WPS != 0

        fun hasTkip(reading: AccessPointReading): Boolean = reading.groupCipher == Cipher.TKIP || reading.pairwiseCipher == Cipher.TKIP
    }
}
