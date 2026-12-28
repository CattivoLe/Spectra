package cattivole.spectra.core

/** A sentence about a finding. Both parts are English keys; [label] goes in place of `%s`. */
data class StayLine(val text: String, val label: String? = null)

/** Said one after another by a screen reader. Some of [parts] end with a full stop of their own. */
fun sentences(parts: List<String>): String = parts.filter { it.isNotEmpty() }.joinToString(" ") { if (it.last() in ".!?") it else "$it." }

/** The words of a hotel check, as English keys. Mirrors the iOS `StayAdvice`. */
object StayAdvice {
    const val TITLE = "Hotel or rental"
    const val ROW = "Look for cameras and tags"
    const val INTRO = "Spectra looks at what is visible on the Wi‑Fi and which tags are nearby. It cannot find everything, so look around the room too."
    const val AGREE = "Check this network and Bluetooth"
    const val AGREE_WHY =
        "Spectra asks the devices on this network what they are, without passwords or video. If the network's rules forbid this, choose “Bluetooth only”."
    const val ONLY = "Bluetooth only"
    const val ONLY_SENSOR = "Bluetooth and the sensor"
    const val SENSOR = "The sensor listens for devices nearby that keep sending. It does not join this network."
    const val JOIN = "To look for cameras, join the Wi‑Fi of this place."
    const val VERDICT_REST = "There may still be cameras: go through the room with the list below."
    const val SEEN = "Devices visible: %d. The network may not show all of them."
    const val PART = "A large network: checked %d addresses of %d"
    const val MANY = "Several cameras at once. It may be the building's own surveillance."
    const val EXPLAINED = "Sorted out"
    const val DO = "What to do"
    const val ROOM = "Look around the room yourself"
    const val LOOKED = "Looked"
    const val ODD = "Something is odd"
    const val LIMITS = "What this cannot find"
    const val AGAIN = "Check again"
    const val NEW_PLACE = "New place"
    const val CHECKUP = "The usual checkup"
    const val DELETE = "Delete this check"

    /** What kind of tag it is, or just that it is one: a later version may know more kinds. Null for anything else. */
    fun tag(finding: StayFinding): String? =
        if (finding.isTag) TrackerAssessment.Kind.entries.firstOrNull { it.code == finding.value }?.label ?: "Tag" else null

    /** How many devices to speak of; null when the number says nothing. */
    fun seen(record: StayRecord): Int? = record.seen?.takeIf { it > 0 && record.reason(StayBlock.NETWORK) != StayReason.ANSWERS_FOR_ALL }

    /** What to do is open at once where it has to be done now. */
    fun opensSteps(finding: StayFinding): Boolean = finding.weight == StayWeight.LOOK.code && !finding.explained

    /** The air was listened to, by a sensor that says which [bands] it hears, and 5 GHz is not among them. */
    fun hearsOnly24(record: StayRecord, bands: List<String>?): Boolean =
        record.isDone(StayBlock.AIR) && !bands.isNullOrEmpty() && "5" !in bands

    /** What each sign means, and what else it may be. */
    fun about(finding: StayFinding): List<StayLine> = buildList {
        val tag = tag(finding)
        for (sign in finding.signs.mapNotNull(StaySign::of)) when (sign) {
            StaySign.RTSP -> add(StayLine("Answers like a video camera. An intercom or a video recorder may do so too."))
            StaySign.UPNP_CAMERA -> add(StayLine("Calls itself a camera."))
            StaySign.CAMERA_NAME -> add(StayLine("Has a camera's name."))
            StaySign.CAMERA_MAKER -> add(StayLine("Made by a company that makes cameras, among other things."))
            StaySign.STREAM -> add(StayLine("Keeps sending over Wi‑Fi, as a camera, a backup or a live broadcast does."))
            StaySign.TRACKER_LOST -> add(StayLine("A tag away from its owner: %s. The phone cannot tell whose it is.", tag))
            StaySign.TRACKER_NEARBY -> add(StayLine("A tag nearby: %s. It may be on your keys or a neighbour's things.", tag))
        }
        StayRules.otherKind(finding)?.let(::label)?.let { add(StayLine("It also looks like: %s.", it)) }
        finding.rssi?.let {
            add(StayLine(if (it >= StayRules.CLOSE) "Probably not far, but it may be behind a wall." else "Probably not in this room."))
        }
    }

    private fun label(kind: DeviceArt): String? = when (kind) {
        DeviceArt.TV -> "TV"
        DeviceArt.BOX -> "Media player"
        DeviceArt.CONSOLE -> "Game console"
        DeviceArt.PHONE -> "Phone"
        DeviceArt.TABLET -> "Tablet"
        DeviceArt.LAPTOP -> "Laptop"
        DeviceArt.DESKTOP -> "Computer"
        DeviceArt.STORAGE -> "Storage"
        DeviceArt.ROUTER -> "Router"
        else -> null
    }

    private val aboutThing = listOf(
        "Find the thing by eye. Do not break it, sign in to it or guess its password.",
        "Ask the host or the front desk what it is. The listing may mention a doorbell or an outdoor camera.",
        "If a lens points into the room, cover it and take photos of the thing and where it is.",
        "If there is no clear answer, ask for another room or leave, and contact the booking service and the police.",
    )

    /** The same as in the usual checkup. */
    private val aboutTag: List<String>
        get() = CheckupRule.TRACKER_FOLLOWS.let { CheckupAdvice.steps(it, CheckupAction(it.code, it.weight.code), CheckupPlace.FOREIGN) }

    fun steps(finding: StayFinding): List<String> =
        if (finding.isTag) aboutTag else aboutThing

    /** For what the user has found odd in the room. */
    fun steps(item: StayRoom): List<String> = if (item == StayRoom.BELONGINGS) aboutTag else aboutThing

    /** What no check of this kind can find. [hearsOnly24]: the sensor that listens has no 5 GHz. */
    fun limits(hearsOnly24: Boolean, hidesGoogleTags: Boolean): List<String> = listOfNotNull(
        "A camera that records to a memory card and stays offline",
        "A camera on a cable, a SIM card or another network",
        "A camera that is off",
        "A camera on 5 GHz: the sensor hears 2.4 GHz only".takeIf { hearsOnly24 },
        "Google tags: this version of Android may hide them from apps".takeIf { hidesGoogleTags },
    )

    /**
     * Android 12 to 14 may leave these tags out for an app that has promised not to work out the location from Bluetooth,
     * as Spectra has (`neverForLocation`).
     */
    fun hidesGoogleTags(sdk: Int): Boolean = sdk in 31..34
}
