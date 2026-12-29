package cattivole.spectra

import cattivole.spectra.core.AccessReport
import cattivole.spectra.core.InternetAccess
import cattivole.spectra.core.InternetPath
import cattivole.spectra.core.InternetPath.Stretch
import cattivole.spectra.core.LinkReport
import cattivole.spectra.core.LinkStatus
import cattivole.spectra.core.ProbeResult
import cattivole.spectra.core.ProbeRoute
import cattivole.spectra.core.ResourceReach
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Mirrors the iOS `InternetPathTests`. */
class InternetPathTest {
    private fun path(route: ProbeRoute = ProbeRoute.WIFI, running: Boolean = false, fill: LinkReport.() -> Unit) =
        InternetPath(LinkReport().apply(fill), running, route)

    private fun reach(ok: Boolean, millis: Int? = null) = ProbeResult("x", ok, millis)

    private fun access(open: Boolean, listed: Boolean, blocked: Boolean): AccessReport {
        fun sites(ok: Boolean) = List(5) { ResourceReach("$it", ok, null) }
        return AccessReport(sites(open), sites(listed), sites(blocked))
    }

    private fun check(near: Stretch, far: Stretch, path: InternetPath) = assertEquals(near to far, path.near to path.far)

    @Test fun nothingIsClaimedBeforeACheck() {
        val path = InternetPath(null, false, ProbeRoute.WIFI)
        check(Stretch.IDLE, Stretch.IDLE, path)
        assertTrue(path.hasRouter && !path.hasProblem)
        assertEquals(Stretch.RUNNING, InternetPath(LinkReport(), true, ProbeRoute.WIFI).far)
    }

    @Test fun theLightFollowsTheVerdict() {
        fun light(open: Boolean, listed: Boolean, blocked: Boolean) = path {
            status = LinkStatus.ONLINE
            access = access(open, listed, blocked)
        }.access
        assertNull(InternetPath(null, false, ProbeRoute.WIFI).access)
        assertNull(InternetPath(LinkReport(), true, ProbeRoute.WIFI).access)
        assertEquals(InternetAccess.FULL, light(open = true, listed = true, blocked = true))
        assertEquals(InternetAccess.FILTERED, light(open = true, listed = true, blocked = false))
        assertEquals(InternetAccess.WHITELIST_ONLY, light(open = false, listed = true, blocked = false))
        // The answer came before the sites were asked, or the VPN kept the check in: nothing to judge by.
        assertNull(path { status = LinkStatus.ONLINE }.access)
        assertNull(path { status = LinkStatus.VPN_ONLY }.access)
    }

    @Test fun theLightIsRedWithoutTheInternet() {
        for (without in listOf(LinkStatus.CAPTIVE, LinkStatus.LAN, LinkStatus.OFFLINE, LinkStatus.NO_NETWORK)) {
            for (route in listOf(ProbeRoute.WIFI, ProbeRoute.CELLULAR)) {
                assertEquals(InternetAccess.NONE, path(route) { status = without }.access)
            }
        }
    }

    @Test fun aWorkingLineShowsItsTimes() {
        val path = path {
            status = LinkStatus.ONLINE
            gateway = reach(true, 4)
            web = reach(true, 18)
            access = access(open = true, listed = true, blocked = true)
        }
        check(Stretch.WORKS, Stretch.WORKS, path)
        assertEquals(4 to 18, path.routerMillis to path.webMillis)
        assertFalse(path.hasProblem)
    }

    /** Plenty of routers do not answer on the asked ports while passing everything through. */
    @Test fun aSilentRouterIsNotACutWhenTheInternetWorks() {
        check(Stretch.WORKS, Stretch.WORKS, path { status = LinkStatus.ONLINE; gateway = reach(false); web = reach(true, 18) })
    }

    @Test fun blockedServicesMakeTheFarStretchPartial() {
        val path = path {
            status = LinkStatus.ONLINE
            gateway = reach(true, 4)
            web = reach(true, 18)
            access = access(open = true, listed = true, blocked = false)
        }
        check(Stretch.WORKS, Stretch.PARTIAL, path)
        assertTrue(path.hasProblem)
    }

    @Test fun theCutIsShownWhereItIs() {
        check(Stretch.WORKS, Stretch.BROKEN, path { status = LinkStatus.LAN; gateway = reach(true, 4); dns = reach(false); web = reach(false) })
        check(Stretch.BROKEN, Stretch.IDLE, path { status = LinkStatus.OFFLINE; gateway = reach(false); dns = reach(false); web = reach(false) })
        check(Stretch.WORKS, Stretch.BROKEN, path { status = LinkStatus.OFFLINE; gateway = reach(false); dns = reach(true, 9); web = reach(false) })
        assertEquals(Stretch.BROKEN, path { status = LinkStatus.NO_NETWORK }.near)
    }

    @Test fun theMobileNetworkHasNoRouter() {
        val works = path(ProbeRoute.CELLULAR) { status = LinkStatus.ONLINE; web = reach(true, 40) }
        assertFalse(works.hasRouter)
        check(Stretch.WORKS, Stretch.WORKS, works)
        check(Stretch.BROKEN, Stretch.BROKEN, path(ProbeRoute.CELLULAR) { status = LinkStatus.OFFLINE; dns = reach(false); web = reach(false) })
    }

    @Test fun aSpeedTestAloneKeepsTheRouter() {
        assertTrue(path { status = LinkStatus.ONLINE }.hasRouter)
    }

    /** A check the VPN held back says nothing of the network, good or bad. */
    @Test fun aCheckHeldByTheVpnClaimsNothing() {
        val path = path { status = LinkStatus.VPN_ONLY }
        check(Stretch.IDLE, Stretch.IDLE, path)
        assertFalse(path.hasProblem)
    }
}
