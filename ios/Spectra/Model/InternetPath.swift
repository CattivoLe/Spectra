import Foundation

/// The way out of the network as the Internet tab draws it: this phone, the router, the internet, and how each stretch does.
nonisolated struct InternetPath: Equatable {
    enum Stretch: Equatable {
        /// Not checked yet.
        case idle
        case running
        case works
        /// The internet answers, but not all of it: blocked services or an allow-list.
        case partial
        case broken

        var isProblem: Bool { self == .partial || self == .broken }
    }

    var route: ProbeRoute
    /// The mobile network has no router of the person's own on the way.
    var hasRouter: Bool
    var routerMillis: Int?
    var webMillis: Int?
    /// From the phone to the router. Follows `far` when there is no router.
    var near: Stretch
    /// From the router, or from the phone when there is none, to the internet.
    var far: Stretch

    /// What the connection lets through. Nil while there is nothing to judge by.
    var access: InternetAccess?

    var hasProblem: Bool { near.isProblem || far.isProblem }

    @MainActor init(report: LinkSnapshot?, running: Bool, route: ProbeRoute) {
        self.route = route
        // A speed test alone leaves a report that never asked the gateway.
        let asked = report?.web != nil
        hasRouter = route != .cellular && !(asked && report?.gateway == nil)
        routerMillis = report?.gateway?.millis
        webMillis = report?.web?.millis

        switch report?.status {
        case nil:
            far = running ? .running : .idle
            near = far
        case .online:
            near = .works
            switch report?.access?.verdict {
            case .full, nil: far = .works
            case .filtered, .whitelistOnly: far = .partial
            case .some(.none): far = .broken
            }
        case .captive, .lan:
            near = .works
            far = .broken
        case .offline:
            // Names resolve or the router answers: the first stretch is fine.
            let inside = report?.gateway?.ok == true || report?.dns?.ok == true
            near = inside ? .works : .broken
            far = inside ? .broken : .idle
        case .noNetwork:
            near = .broken
            far = .idle
        }
        if !hasRouter {
            if near == .broken { far = .broken }
            near = far
        }
        // Without a network, or behind a sign-in page, the sites are never asked: that is no access either.
        access = report?.access?.verdict ?? (near == .broken || far == .broken ? InternetAccess.none : nil)
    }
}
