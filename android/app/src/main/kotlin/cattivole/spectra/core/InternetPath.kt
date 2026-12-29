package cattivole.spectra.core

/** The way out of the network as the Internet tab draws it: this phone, the router, the internet, and how each stretch does. */
class InternetPath(report: LinkReport?, running: Boolean, val route: ProbeRoute) {
    enum class Stretch {
        /** Not checked yet. */
        IDLE,
        RUNNING,
        WORKS,

        /** The internet answers, but not all of it: blocked services or an allow-list. */
        PARTIAL,
        BROKEN,
        ;

        val isProblem: Boolean get() = this == PARTIAL || this == BROKEN
    }

    /** The mobile network has no router of the person's own on the way. A speed test alone leaves a report that never asked the gateway. */
    val hasRouter: Boolean = route != ProbeRoute.CELLULAR && !(report?.web != null && report.gateway == null)
    val routerMillis: Int? = report?.gateway?.millis
    val webMillis: Int? = report?.web?.millis

    /** From the phone to the router. Follows [far] when there is no router. */
    val near: Stretch

    /** From the router, or from the phone when there is none, to the internet. */
    val far: Stretch

    /** What the connection lets through. Null while there is nothing to judge by. */
    val access: InternetAccess?

    val hasProblem: Boolean get() = near.isProblem || far.isProblem

    init {
        // Names resolve or the router answers: the first stretch is fine.
        val inside = report?.gateway?.ok == true || report?.dns?.ok == true
        val (first, second) = when (report?.status) {
            null -> if (running) Stretch.RUNNING to Stretch.RUNNING else Stretch.IDLE to Stretch.IDLE
            LinkStatus.ONLINE -> Stretch.WORKS to when (report.access?.verdict) {
                InternetAccess.FULL, null -> Stretch.WORKS
                InternetAccess.FILTERED, InternetAccess.WHITELIST_ONLY -> Stretch.PARTIAL
                InternetAccess.NONE -> Stretch.BROKEN
            }
            LinkStatus.CAPTIVE, LinkStatus.LAN -> Stretch.WORKS to Stretch.BROKEN
            LinkStatus.OFFLINE -> if (inside) Stretch.WORKS to Stretch.BROKEN else Stretch.BROKEN to Stretch.IDLE
            LinkStatus.NO_NETWORK -> Stretch.BROKEN to Stretch.IDLE
            // The VPN kept the check from leaving: nothing was learned of the way.
            LinkStatus.VPN_ONLY -> Stretch.IDLE to Stretch.IDLE
        }
        far = if (!hasRouter && first == Stretch.BROKEN) Stretch.BROKEN else second
        near = if (hasRouter) first else far
        // Without a network, or behind a sign-in page, the sites are never asked: that is red too.
        access = report?.access?.verdict ?: InternetAccess.NONE.takeIf { near == Stretch.BROKEN || far == Stretch.BROKEN }
    }
}
