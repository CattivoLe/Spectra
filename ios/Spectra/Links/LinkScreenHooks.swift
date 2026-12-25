import Network
import SwiftUI

/// What the app adds to the link screen: findings shared with the assistant's link card (`LinkShelf`) and the ✨
/// button. The Share Extension builds `Links/` too and has neither, so it leaves this `nil` and the screen works
/// on its own there.
struct LinkScreenHooks {
    /// What was already checked about a link, on this screen or by its summary card.
    var kept: @MainActor (String) -> (site: SiteReport?, redirects: RedirectTrace?)
    var keepSite: @MainActor (SiteReport, String) -> Void
    var keepRedirects: @MainActor (RedirectTrace, String) -> Void
    /// Adds the ✨ summary button for a link to the screen.
    var decorate: @MainActor (AnyView, String) -> AnyView
}

extension EnvironmentValues {
    @Entry var linkScreen: LinkScreenHooks? = nil
}

extension LinkInspector {
    /// The name to ask the registry about, or `nil` for a bare address or an account on a free host (its platform's
    /// registration says nothing about the account). The link screen and the link card ask the same.
    static func registryName(_ inspection: LinkInspection) -> String? {
        let ascii = inspection.asciiHost ?? inspection.host
        guard IPv4Address(ascii) == nil, IPv6Address(ascii) == nil else { return nil }
        let labels = ascii.lowercased().split(separator: ".").map(String.init)
        guard labels.count >= 2 else { return nil }
        let (site, platform) = siteOf(labels)
        return platform == nil ? site : nil
    }
}
