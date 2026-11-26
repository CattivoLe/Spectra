package cattivole.spectra.core

/**
 * Whether a network protects its management frames (802.11w, "PMF"). A
 * deauthentication attack is forged "disconnect" frames, and they only work on
 * a device whose link to the network is not protected this way.
 *
 * The sensor reports the security type, not the PMF bits of the beacon, so
 * from it comes what the type implies: WPA3 and OWE cannot be used without PMF,
 * a WPA2/WPA3 network offers it without insisting, WEP and WPA cannot have it,
 * and plain WPA2 may go either way. The phone's own scan can say it outright
 * (`[MFPR]`, `[MFPC]` in its capabilities), and that wins. Mirrors the iOS
 * `Model/FrameProtection.swift`.
 */
enum class FrameProtection(
    /** As `Threats` and the snapshot carry it; the same names as on iOS. */
    val raw: String,
    /** For the model, in English. */
    val words: String,
) {
    /** Every device on the network is protected. */
    REQUIRED("required", "required: every device on it ignores forged disconnect frames"),

    /** Offered: a device that joined the old way is not protected. */
    OPTIONAL("optional", "optional: only devices that joined with WPA3 ignore forged disconnect frames"),

    /** The security type has no such protection. */
    NONE("none", "not possible with this security: forged disconnect frames work on it"),
    UNKNOWN("unknown", "not known: the scan does not show it, and a WPA2 network often runs without it"),
    ;

    companion object {
        fun of(auth: AuthMode): FrameProtection = when (auth.raw) {
            6, 9, 10, 11, 13, 14 -> REQUIRED // WPA3 (PSK, extended key, Enterprise), OWE, DPP
            7, 12, 15 -> OPTIONAL // the WPA2/WPA3 mixes
            0, 1, 2 -> NONE // Open, WEP, WPA
            else -> UNKNOWN // WPA2, WPA/WPA2, WPA2 Enterprise, WAPI, anything new
        }

        /** What the phone's own scan says outright, or the reading's security type. */
        fun of(reading: AccessPointReading): FrameProtection = reading.frameProtection ?: of(reading.auth)

        /**
         * From the capabilities text of an Android scan result, upper-cased. Null when it names neither flag: older
         * versions of Android do not print them, so their absence says nothing.
         */
        fun fromScan(capabilities: String): FrameProtection? = when {
            "[MFPR]" in capabilities -> REQUIRED
            "[MFPC]" in capabilities -> OPTIONAL
            else -> null
        }
    }
}
