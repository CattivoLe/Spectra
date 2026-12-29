import Foundation
import Testing
@testable import Spectra

/// What makes this build an update of the published app rather than a new one, and what it keeps for Pro.
struct StoreEditionTests {
    /// The names 1.2 saved data under. A change here loses the history, summaries, model or search keys of everyone
    /// who updates.
    @Test func dataKeepsTheNamesOf12() {
        #expect(Bundle.main.bundleIdentifier == "cattivole.probelab")
        #expect(Edition.storage.history == "probelab-history.json")
        // New since then, and the same in both editions.
        #expect(Edition.storage.checkups == "spectra-checkups.json")
        #expect(Edition.storage.stays == "spectra-stays.json")
        #expect(Edition.storage.assistant == "Assistant")
        #expect(Edition.storage.webSecrets == "cattivole.probelab.assistant.web")
        #expect(Edition.storage.modelDownloads == "cattivole.probelab.assistant.models")
        #expect(Edition.storage.cardPrefix == "probelab-card:")
        #expect(ProAccess.productID == "probelab.pro")
    }

    @MainActor @Test func theAssistantOpensTheFolderOf12() {
        #expect(AssistantModel.databaseURL.path.hasSuffix("/Application Support/Assistant/summaries.sqlite"))
        #expect(AssistantModel.modelsDirectory.path.hasSuffix("/Application Support/Assistant/Models"))
    }

    /// iOS refuses a Bonjour type the Info.plist does not list, and the local network check would never end.
    @Test func theLocalNetworkProbeIsDeclared() throws {
        let types = try #require(Bundle.main.object(forInfoDictionaryKey: "NSBonjourServices") as? [String])
        #expect(types.contains(Edition.storage.localNetworkProbe))
        #expect(Set(bonjourServiceTypes).isSubset(of: types))
    }

    /// 1.2 went out as build 3, and the App Store takes only a higher one. The extensions have to carry the same number.
    @Test func theBuildIsNewerThan12() throws {
        let build = try #require(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String)
        #expect(try #require(Int(build)) >= 4)
        let plugIns = try #require(Bundle.main.builtInPlugInsURL)
        let share = try #require(Bundle(url: plugIns.appendingPathComponent("SpectraStoreShare.appex")))
        #expect(share.bundleIdentifier == "cattivole.probelab.share")
        #expect(share.object(forInfoDictionaryKey: "CFBundleVersion") as? String == build)
        let widget = try #require(Bundle(url: plugIns.appendingPathComponent("SpectraStoreWidget.appex")))
        #expect(widget.bundleIdentifier == "cattivole.probelab.widget")
        #expect(widget.object(forInfoDictionaryKey: "CFBundleVersion") as? String == build)
    }

    /// A list saved by 1.2 opens as it was: sites the person removed do not come back.
    @Test func removedSitesStayRemoved() throws {
        let suite = "sites-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(["telegram.org", "example.org"], forKey: "watchedResources")
        #expect(ResourceWatch(defaults: defaults).hosts == ["telegram.org", "example.org"])
        #expect(ResourceWatch.defaults.count <= ProAccess.freeSiteLimit)
    }

    /// Both editions share one catalog of texts; those of the recorder and the saved passwords are left out here.
    @Test func textsOfTheFullEditionAreLeftOut() throws {
        let russian = try #require(Bundle.main.path(forResource: "ru", ofType: "lproj").flatMap(Bundle.init(path:)))
        func text(_ key: String) -> String { russian.localizedString(forKey: key, value: "missing", table: nil) }
        #expect(text("Assistant") == "Ассистент")
        #expect(text("Older sessions: %lld") != "missing")
        for key in ["Decrypt TLS", "Record traffic", "Export for hashcat (.hc22000)", "Copy password"] {
            #expect(text(key) == "missing", "\(key) is in the Store app")
        }
    }

    /// The sensor is new here: 1.2 saved nothing from one, so its phone has no Wi‑Fi tab until a board connects.
    @Test func theWiFiTabWaitsForASensor() throws {
        #expect(!Edition.showsWiFiWithoutSensor)
        let entries = try JSONDecoder().decode([HistoryEntry].self, from: Version12DataTests.fixture("probelab-history.json"))
        #expect(!entries.isEmpty)
        #expect(entries.forArea(.wifi).isEmpty)
        #expect(entries.allSatisfy { $0.networks.isEmpty && $0.lines.isEmpty && $0.captureID == nil })
    }

    /// Sensors update from the flasher's site; the images stay in the Full edition.
    @Test func noFirmwareIsInside() {
        #expect(SensorFirmware.bundled.isEmpty)
        #expect(!ThirdPartyLicenses.bundled.contains { $0.group == .firmware })
    }
}
