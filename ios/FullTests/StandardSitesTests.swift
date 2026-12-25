import Foundation
import Testing
@testable import Spectra

/// Standard sites lost to an old mistake come back once: only the Full edition ever had it.
struct StandardSitesTests {
    @Test func standardSitesComeBackOnceAndOnRequest() throws {
        let suite = "resources-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        // A list saved before the fix, with standard sites lost by mistake.
        defaults.set(["telegram.org", "mysite.org"], forKey: "watchedResources")
        let watch = ResourceWatch(defaults: defaults)
        #expect(watch.hosts == ResourceWatch.defaults + ["mysite.org"])
        watch.remove("github.com")
        #expect(watch.missingDefaults == ["github.com"])
        // Only once: a site removed on purpose stays removed.
        let reloaded = ResourceWatch(defaults: defaults)
        #expect(!reloaded.hosts.contains("github.com"))
        reloaded.restoreDefaults()
        #expect(reloaded.hosts == ResourceWatch.defaults + ["mysite.org"])
        #expect(reloaded.missingDefaults.isEmpty)
    }
}
