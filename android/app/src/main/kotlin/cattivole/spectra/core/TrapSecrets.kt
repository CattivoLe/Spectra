package cattivole.spectra.core

import java.security.SecureRandom
import java.util.UUID

/**
 * A made-up password in a file that the person leaves where nobody should look. Whoever tries it at a trap has read the
 * file. Mirrors the iOS TrapSecrets.swift.
 */
data class TrapBait(
    val id: String,
    /** Where the file lies, in the person's words. */
    val place: String,
    val user: String,
    val password: String,
    val created: Long,
    /** When a guest tried it for the first time. */
    val taken: Long? = null,
) {
    /** Every service of a trap can be entered by its web page. */
    fun file(status: TrapStatus): File {
        val name = when (status.mask) {
            TrapMask.STORAGE -> "nas.txt"
            TrapMask.CAMERA -> "camera.txt"
            TrapMask.LINUX -> "server.txt"
        }
        val address = status.ip?.let { "\nhttp://$it" }.orEmpty()
        return File(name, "${status.name}$address\nlogin: $user\npassword: $password\n")
    }

    data class File(val name: String, val text: String)

    companion object {
        private val random = SecureRandom()

        /**
         * The password looks like one a person made up, and nobody hits upon it by chance: it only means something when
         * it comes from the file.
         */
        fun make(place: String, now: Long): TrapBait {
            fun word() = words[random.nextInt(words.size)]
            val password = "${word()}-${1000 + random.nextInt(9000)}-${word()}-${10 + random.nextInt(90)}"
            return TrapBait(UUID.randomUUID().toString(), place, "admin", password, now)
        }

        private val words = listOf(
            "Amber", "Anchor", "Autumn", "Barley", "Basil", "Beacon", "Birch", "Breeze", "Canyon", "Cedar", "Cherry", "Clover", "Copper", "Coral",
            "Cotton", "Daisy", "Ember", "Falcon", "Feather", "Forest", "Garden", "Ginger", "Harbor", "Hazel", "Heron", "Island", "Jasmin", "Juniper",
            "Lagoon", "Lantern", "Linden", "Maple", "Marble", "Meadow", "Melon", "Mirror", "Nutmeg", "Orchid", "Otter", "Pebble", "Pepper", "Planet",
            "Poplar", "Quartz", "Raven", "Ribbon", "River", "Saffron", "Sparrow", "Spruce", "Summer", "Thistle", "Thunder", "Timber", "Tulip",
            "Velvet", "Violet", "Walnut", "Willow", "Winter",
        )
    }
}

/** Whose password a guest has tried. */
sealed class TrapFind {
    data class Bait(val id: String, val place: String) : TrapFind()

    /** The password of a network saved in the app. */
    data class Network(val ssid: String) : TrapFind()
}

/** What a tried password is compared with, on this phone only. [networks] are names and passwords. */
class TrapSecrets(val baits: List<TrapBait>, val networks: List<Pair<String, String>>) {
    fun find(password: String): TrapFind? {
        if (password.isEmpty()) return null
        baits.firstOrNull { it.password == password }?.let { return TrapFind.Bait(it.id, it.place) }
        return networks.firstOrNull { it.second == password }?.let { TrapFind.Network(it.first) }
    }

    /** Each once, in the order they were tried. */
    fun finds(tries: List<TrapTry>): List<TrapFind> = tries.mapNotNull { find(it.password) }.distinct()
}

/** How a check of a trap goes: the phone knocks at it as a guest would, and the sensor has to tell. */
enum class TrapCheck {
    KNOCKING,

    /** The trap answered over the network; now it is the sensor's turn, over Bluetooth. */
    WAITING,
    PASSED,

    /** It works, but the phone shows no notices of it. */
    PASSED_SILENT,

    /** Nothing came back over the network. */
    NO_ANSWER,
    NOT_TOLD,
    ;

    val isRunning: Boolean get() = this == KNOCKING || this == WAITING

    companion object {
        /** The web page of every mask, on the first of its ports that is open. */
        fun port(status: TrapStatus): Int? = listOf(80, 8080, 5000).firstOrNull { it in status.ports }

        fun newPath(): String = "/spectra-check-" + "%08x".format(java.util.Locale.ROOT, SecureRandom().nextInt())
    }
}

/** What a guest asked for, without a password that was part of the address: `rtsp://admin:secret@…`. Mirrors TrapSecrets.swift. */
object TrapRequest {
    const val HIDDEN = "•••"

    /** The sensor cuts a request here, so the end of an address may be missing. */
    private const val LIMIT = 48
    private val named = Regex("((?:password|passwd|pass|pwd)=)[^&;/\\s]+", RegexOption.IGNORE_CASE)

    fun hidingPassword(request: String): String {
        val text = named.replace(request, "$1$HIDDEN")
        val scheme = text.indexOf("://")
        val colon = if (scheme < 0) -1 else text.indexOf(':', scheme + 3)
        if (colon < 0) return text
        val start = text.substring(0, colon + 1)
        val rest = text.substring(colon + 1)
        val at = rest.lastIndexOf('@')
        if (at >= 0) return start + HIDDEN + rest.substring(at)
        // No @: a port, or a password whose end was cut off.
        val port = rest.substringBefore('/')
        val isPort = port.length <= 5 && port.all { it in '0'..'9' } && (port.length < rest.length || request.length < LIMIT)
        return if (isPort) text else start + HIDDEN
    }

    /**
     * Nothing of a sign-in in the address: `rtsp://admin:•••@host/live` becomes `rtsp://host/live`. Takes what
     * [hidingPassword] returns.
     */
    fun withoutSignIn(request: String): String {
        val scheme = request.indexOf("://")
        if (scheme < 0) return request
        val start = request.substring(0, scheme + 3)
        val rest = request.substring(scheme + 3)
        val mark = rest.indexOf(":$HIDDEN")
        // Without an @ the host was cut off together with the end of the password.
        if (mark >= 0) return start + rest.substring(mark + 1 + HIDDEN.length).let { if (it.startsWith("@")) it.drop(1) else "" }
        // A name alone.
        val at = rest.substringBefore('/').lastIndexOf('@')
        return if (at >= 0) start + rest.substring(at + 1) else request
    }
}
