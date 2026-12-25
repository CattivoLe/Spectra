import Network
import Observation
import SwiftUI

/// What was checked about recent links: the certificate and registry answer and the redirects, kept while the app
/// runs. The Check a link screen and the link card's buttons both write here, so either one shows what the other
/// found. Mirrors LinkShelf in InternetCards.kt.
@MainActor
@Observable
final class LinkShelf {
    struct Entry: Equatable {
        var site: SiteReport?
        var redirects: RedirectTrace?
    }

    /// How many links are remembered; the oldest goes first.
    static let keep = 8

    private var entries: [(link: String, entry: Entry)] = []

    func entry(_ link: String) -> Entry {
        entries.first { $0.link == link }?.entry ?? Entry()
    }

    func keep(site report: SiteReport, for link: String) {
        update(link) { $0.site = report }
    }

    func keep(redirects trace: RedirectTrace, for link: String) {
        update(link) { $0.redirects = trace }
    }

    private func update(_ link: String, _ change: (inout Entry) -> Void) {
        var entry = entry(link)
        change(&entry)
        entries.removeAll { $0.link == link }
        entries.append((link, entry))
        if entries.count > Self.keep { entries.removeFirst(entries.count - Self.keep) }
    }

    /// The link card for `link` with whatever either side found about it.
    func facts(_ link: String, now: Date = .now, ties: [CrossLink] = []) -> CardFacts {
        let key = LinkInspector.inspect(link)?.link ?? link
        let found = entry(key)
        return InternetCards.link(link, site: found.site, redirects: found.redirects, now: now, ties: ties)
    }

    /// Only a web link with a name has a certificate and a registry record to ask about.
    nonisolated static func isWeb(_ inspection: LinkInspection) -> Bool {
        (inspection.scheme == "https" || inspection.scheme == "http") && !inspection.host.isEmpty
    }

    /// Where its redirects start: the link with its scheme.
    nonisolated static func start(_ inspection: LinkInspection) -> URL? {
        inspection.url ?? URL(string: inspection.link.contains("://") ? inspection.link : "\(inspection.scheme)://\(inspection.link)")
    }

    /// The hooks the link screen uses in the app.
    var screenHooks: LinkScreenHooks {
        LinkScreenHooks(
            kept: { [self] link in let found = entry(link); return (found.site, found.redirects) },
            keepSite: { [self] report, link in keep(site: report, for: link) },
            keepRedirects: { [self] trace, link in keep(redirects: trace, for: link) },
            decorate: { view, link in AnyView(view.summaryButton(subject: { .link(link) })) }
        )
    }
}
