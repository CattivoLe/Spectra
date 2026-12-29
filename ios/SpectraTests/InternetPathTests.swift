import Foundation
import Testing
@testable import Spectra

@MainActor
struct InternetPathTests {
    private func path(_ route: ProbeRoute = .wifi, running: Bool = false, _ fill: (inout LinkSnapshot) -> Void) -> InternetPath {
        var report = LinkSnapshot()
        fill(&report)
        return InternetPath(report: report, running: running, route: route)
    }

    private func reach(_ ok: Bool, _ millis: Int? = nil) -> ProbeResult { ProbeResult(name: "x", ok: ok, millis: millis) }

    private func access(open: Bool, listed: Bool, blocked: Bool) -> AccessReport {
        func sites(_ ok: Bool) -> [ResourceReach] { (0..<5).map { ResourceReach(host: "\($0)", ok: ok, millis: nil) } }
        return AccessReport(open: sites(open), listed: sites(listed), blocked: sites(blocked))
    }

    @Test func nothingIsClaimedBeforeACheck() {
        let path = InternetPath(report: nil, running: false, route: .wifi)
        #expect(path.near == .idle && path.far == .idle && path.hasRouter && !path.hasProblem)
        #expect(InternetPath(report: LinkSnapshot(), running: true, route: .wifi).far == .running)
    }

    @Test func aWorkingLineShowsItsTimes() {
        let path = path { $0.status = .online; $0.gateway = reach(true, 4); $0.web = reach(true, 18); $0.access = access(open: true, listed: true, blocked: true) }
        #expect(path.near == .works && path.far == .works && !path.hasProblem)
        #expect(path.routerMillis == 4 && path.webMillis == 18)
    }

    @Test func theLightFollowsTheVerdict() {
        #expect(InternetPath(report: nil, running: false, route: .wifi).access == nil)
        #expect(InternetPath(report: LinkSnapshot(), running: true, route: .wifi).access == nil)
        #expect(path { $0.status = .online; $0.access = access(open: true, listed: true, blocked: true) }.access == .full)
        #expect(path { $0.status = .online; $0.access = access(open: true, listed: true, blocked: false) }.access == .filtered)
        #expect(path { $0.status = .online; $0.access = access(open: false, listed: true, blocked: false) }.access == .whitelistOnly)
        // The answer came before the sites were asked: nothing to judge by yet.
        #expect(path { $0.status = .online }.access == nil)
    }

    @Test(arguments: [LinkStatus.captive, .lan, .offline, .noNetwork], [ProbeRoute.wifi, .cellular])
    func theLightIsRedWithoutTheInternet(status: LinkStatus, route: ProbeRoute) {
        #expect(path(route) { $0.status = status }.access == InternetAccess.none)
    }

    /// Plenty of routers do not answer on the asked ports while passing everything through.
    @Test func aSilentRouterIsNotACutWhenTheInternetWorks() {
        let path = path { $0.status = .online; $0.gateway = reach(false); $0.web = reach(true, 18) }
        #expect(path.hasRouter && path.near == .works && path.far == .works)
    }

    @Test func blockedServicesMakeTheFarStretchPartial() {
        let path = path { $0.status = .online; $0.gateway = reach(true, 4); $0.web = reach(true, 18); $0.access = access(open: true, listed: true, blocked: false) }
        #expect(path.near == .works && path.far == .partial && path.hasProblem)
    }

    @Test func theCutIsShownWhereItIs() {
        let after = path { $0.status = .lan; $0.gateway = reach(true, 4); $0.dns = reach(false); $0.web = reach(false) }
        #expect(after.near == .works && after.far == .broken)
        let before = path { $0.status = .offline; $0.gateway = reach(false); $0.dns = reach(false); $0.web = reach(false) }
        #expect(before.near == .broken && before.far == .idle)
        let names = path { $0.status = .offline; $0.gateway = reach(false); $0.dns = reach(true, 9); $0.web = reach(false) }
        #expect(names.near == .works && names.far == .broken)
        #expect(path { $0.status = .noNetwork }.near == .broken)
    }

    @Test func theMobileNetworkHasNoRouter() {
        let works = path(.cellular) { $0.status = .online; $0.web = reach(true, 40) }
        #expect(!works.hasRouter && works.near == .works && works.far == .works)
        let cut = path(.cellular) { $0.status = .offline; $0.dns = reach(false); $0.web = reach(false) }
        #expect(!cut.hasRouter && cut.near == .broken && cut.far == .broken)
    }

    /// A speed test before any check makes a report that never asked the gateway.
    @Test func aSpeedTestAloneKeepsTheRouter() {
        let path = path { $0.status = .online; $0.speed = SpeedSample(downBps: 1e8) }
        #expect(path.hasRouter && path.far == .works)
    }
}
