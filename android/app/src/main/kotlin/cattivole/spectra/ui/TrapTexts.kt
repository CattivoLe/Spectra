package cattivole.spectra.ui

import cattivole.spectra.core.MacAddress
import cattivole.spectra.core.TrapFind
import cattivole.spectra.core.TrapLevel
import cattivole.spectra.core.TrapMask
import cattivole.spectra.core.TrapScan
import cattivole.spectra.core.TrapServiceKind
import cattivole.spectra.core.TrapStatus

/** The words for guests of a trap, on the screen and in the notices. */
object TrapTexts {
    fun title(level: TrapLevel): String = when (level) {
        TrapLevel.TOUCH -> tr("Knocked at a port")
        TrapLevel.TALK -> tr("Talked to a service")
        TrapLevel.SCAN -> tr("Scans the ports")
        TrapLevel.LOGIN -> tr("Tries to sign in")
    }

    /**
     * What the sensor says through ntfy, in the order it wants them: a guest of each level, a test, and a guest it could
     * not tell about in time.
     */
    fun ntfyWords(): List<String> = TrapLevel.entries.map(::title) + tr("Test: notices get here") + tr("This was a while ago")

    fun mask(mask: TrapMask): String = when (mask) {
        TrapMask.STORAGE -> tr("Network storage")
        TrapMask.CAMERA -> tr("Camera")
        TrapMask.LINUX -> tr("Linux server")
    }

    fun state(status: TrapStatus): String = when (status.state) {
        TrapStatus.State.OFF -> tr("Off")
        TrapStatus.State.JOINING -> tr("Joining “%s”…", status.ssid)
        TrapStatus.State.ON_GUARD -> tr("On guard")
        TrapStatus.State.NO_NETWORK -> tr("“%s” is not in range", status.ssid)
        TrapStatus.State.BAD_PASSWORD -> tr("“%s” does not accept the password", status.ssid)
    }

    fun service(raw: Int, port: Int): String = tr("%s, port %s", TrapServiceKind.of(raw)?.title ?: "TCP", port.toString())

    fun ports(ports: Collection<Int>): String = ports.sorted().joinToString(", ")

    fun maker(mac: String?): String? = mac?.let(MacAddress::parse)?.vendor()

    fun title(scan: TrapScan): String = scan.tool?.let { tr("This is a scanner: %s", it) } ?: tr("This is a scanner")

    fun explain(scan: TrapScan): String =
        scan.tool?.let { tr("%s is a program that looks for devices, their open ports and what answers there. Somebody runs it on this device.", it) }
            ?: tr("It went through several ports within seconds: so do programs that look for a way in. Some TVs, routers and home apps look around the network like that too.")

    /** What it means that a guest tried this password. */
    fun title(find: TrapFind): String = when (find) {
        is TrapFind.Bait -> tr("The bait was taken")
        is TrapFind.Network -> tr("Somebody knows your password")
    }

    fun explain(find: TrapFind): String = when (find) {
        is TrapFind.Bait -> tr("Somebody has read the file you left: %s.", find.place)
        is TrapFind.Network -> tr("It is the password of the saved network “%s”.", find.ssid)
    }

    /** Beside the password itself. */
    fun mark(find: TrapFind): String = when (find) {
        is TrapFind.Bait -> tr("Your bait: %s", find.place)
        is TrapFind.Network -> tr("Your password: network “%s”", find.ssid)
    }

    /** A bait first: it says more. */
    fun sorted(finds: Collection<TrapFind>): List<TrapFind> = finds.sortedWith(compareBy({ it is TrapFind.Network }, ::explain))

    fun names(users: String): Set<String> = users.split(",").map { it.trim() }.filter { it.isNotEmpty() }.toSet()
}
