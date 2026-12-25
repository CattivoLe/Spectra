import Foundation
import Testing
@testable import Spectra

struct KnownNetworksTests {
    /// Stands in for the Keychain; `locked` makes it unreadable, `full` makes it refuse to store.
    private final class Box: KnownNetworksVault, @unchecked Sendable {
        struct Locked: Error {}
        var data: Data?
        var locked = false
        var full = false
        var writes = 0

        func read() throws -> Data? {
            if locked { throw Locked() }
            return data
        }

        func write(_ data: Data) -> Bool {
            if full || locked { return false }
            self.data = data
            writes += 1
            return true
        }
    }

    private func defaults() -> UserDefaults {
        UserDefaults(suiteName: "known-wifi-test-\(UUID().uuidString)")!
    }

    private let plain = #"[{"ssid":"Home","pass":"secret"},{"ssid":"Cafe","pass":""}]"#

    @Test func newestFirstAndOneRowPerName() {
        let box = Box()
        let list = KnownNetworks(vault: box, defaults: defaults())
        list.remember(ssid: "Home", password: "one")
        list.remember(ssid: "Cafe", password: "")
        list.remember(ssid: "Home", password: "two")
        list.remember(ssid: "", password: "nameless")
        #expect(list.all() == [SavedWiFiNetwork(ssid: "Home", password: "two"), SavedWiFiNetwork(ssid: "Cafe", password: "")])
        list.forget(ssid: "Home")
        #expect(list.all().map(\.ssid) == ["Cafe"])
        // Another instance over the same vault reads what was stored.
        #expect(KnownNetworks(vault: box, defaults: defaults()).all().map(\.ssid) == ["Cafe"])
    }

    @Test func nothingIsWrittenToTheSettings() {
        let settings = defaults()
        let list = KnownNetworks(vault: Box(), defaults: settings)
        list.remember(ssid: "Home", password: "secret")
        #expect(settings.object(forKey: KnownNetworks.legacyKey) == nil)
        #expect(settings.dictionaryRepresentation().values.contains { "\($0)".contains("secret") } == false)
    }

    @Test func thePlainListOfEarlierVersionsIsMovedAndErased() {
        let settings = defaults()
        settings.set(plain, forKey: KnownNetworks.legacyKey)
        let box = Box()
        let list = KnownNetworks(vault: box, defaults: settings)
        #expect(list.all() == [SavedWiFiNetwork(ssid: "Home", password: "secret"), SavedWiFiNetwork(ssid: "Cafe", password: "")])
        #expect(settings.object(forKey: KnownNetworks.legacyKey) == nil)
        #expect(KnownNetworks.decode(box.data ?? Data()).map(\.ssid) == ["Home", "Cafe"])
    }

    @Test func thePlainListStaysUntilTheVaultTakesIt() {
        let settings = defaults()
        settings.set(plain, forKey: KnownNetworks.legacyKey)
        let box = Box()
        box.full = true
        let list = KnownNetworks(vault: box, defaults: settings)
        // The list is still usable, and the only copy of it is not thrown away.
        #expect(list.all().map(\.ssid) == ["Home", "Cafe"])
        #expect(settings.string(forKey: KnownNetworks.legacyKey) == plain)
        // Once the vault stores again, the next change moves everything and erases the plain copy.
        box.full = false
        list.remember(ssid: "Office", password: "pw")
        #expect(settings.object(forKey: KnownNetworks.legacyKey) == nil)
        #expect(KnownNetworks.decode(box.data ?? Data()).map(\.ssid) == ["Office", "Home", "Cafe"])
    }

    @Test func aStoredListWinsOverALeftoverPlainOne() {
        let settings = defaults()
        settings.set(plain, forKey: KnownNetworks.legacyKey)
        let box = Box()
        box.data = KnownNetworks.encode([SavedWiFiNetwork(ssid: "Office", password: "pw")])
        #expect(KnownNetworks(vault: box, defaults: settings).all().map(\.ssid) == ["Office"])
        #expect(settings.object(forKey: KnownNetworks.legacyKey) == nil)
    }

    @Test func aLockedVaultIsNotTakenForAnEmptyOne() {
        let box = Box()
        box.data = KnownNetworks.encode([SavedWiFiNetwork(ssid: "Home", password: "secret")])
        box.locked = true
        let list = KnownNetworks(vault: box, defaults: defaults())
        #expect(list.all().isEmpty)
        list.remember(ssid: "Cafe", password: "x")
        list.forget(ssid: "Home")
        box.locked = false
        // Nothing was overwritten while it could not be read, and the list is read once it can be.
        #expect(box.writes == 0)
        #expect(list.all().map(\.ssid) == ["Home"])
    }

    @Test func damagedDataReadsAsNoNetworks() {
        #expect(KnownNetworks.decode(Data("not json".utf8)).isEmpty)
        #expect(KnownNetworks.decode(Data(#"[{"pass":"x"},{"ssid":""}]"#.utf8)).isEmpty)
    }

    /// The real Keychain of the test host: stored, replaced, read by a second instance, erased.
    @Test func keychainKeepsTheList() throws {
        let vault = KeychainNetworksVault(service: "Spectra.known-wifi.test-\(UUID().uuidString)")
        defer { vault.erase() }
        #expect(try vault.read() == nil)
        let list = KnownNetworks(vault: vault, defaults: defaults())
        list.remember(ssid: "Home", password: "secret")
        list.remember(ssid: "Home", password: "changed")
        #expect(KnownNetworks(vault: vault, defaults: defaults()).all() == [SavedWiFiNetwork(ssid: "Home", password: "changed")])
        vault.erase()
        #expect(try vault.read() == nil)
    }
}
