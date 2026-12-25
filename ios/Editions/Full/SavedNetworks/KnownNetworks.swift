import Foundation
import Security

/// A network the app keeps, with its password ("" for an open one).
nonisolated struct SavedWiFiNetwork: Equatable, Hashable, Identifiable {
    var ssid: String
    var password: String
    var id: String { ssid }
}

/// Where the list of saved networks is kept: the Keychain in the app, a plain box in tests.
nonisolated protocol KnownNetworksVault {
    /// Nil when nothing was stored yet. Throws when the store cannot be read right now, which is not the same:
    /// a list that is there but locked must not be taken for an empty one.
    func read() throws -> Data?
    /// False when the list could not be stored.
    func write(_ data: Data) -> Bool
}

/// Every network a linked sensor has joined and handed over, the phone joined through Spectra, or the user added.
/// The sensor only keeps a short unsent buffer; this is the list it draws from.
///
/// The list holds passwords, so it lives in the Keychain, on this device only: it is in no backup and does not
/// move to another phone. Earlier versions kept it in the app's settings as plain text; that copy is moved here
/// on the first read and erased. Mirrors the Android `core/KnownNetworks.kt`.
nonisolated final class KnownNetworks {
    typealias Item = SavedWiFiNetwork

    /// The settings key earlier versions wrote the list under.
    static let legacyKey = "spectra-known-wifi"

    private let vault: KnownNetworksVault
    private let defaults: UserDefaults
    private var cached: [Item]?

    init(vault: KnownNetworksVault = KeychainNetworksVault(), defaults: UserDefaults = .standard) {
        self.vault = vault
        self.defaults = defaults
    }

    /// Newest first.
    func all() -> [Item] { load() ?? [] }

    func remember(ssid: String, password: String) {
        guard !ssid.isEmpty, var rows = load() else { return }
        rows.removeAll { $0.ssid == ssid }
        rows.insert(Item(ssid: ssid, password: password), at: 0)
        save(rows)
    }

    func forget(ssid: String) {
        guard let rows = load() else { return }
        save(rows.filter { $0.ssid != ssid })
    }

    /// Nil while the Keychain cannot be read; nothing is written then, so the stored list stays as it is.
    private func load() -> [Item]? {
        if let cached { return cached }
        let stored: Data?
        do { stored = try vault.read() } catch { return nil }
        let rows: [Item]
        if let stored {
            rows = Self.decode(stored)
            defaults.removeObject(forKey: Self.legacyKey) // left behind when the move was cut short
        } else if let old = defaults.string(forKey: Self.legacyKey) {
            rows = Self.decode(Data(old.utf8))
            // The plain copy goes only once the Keychain has the list; otherwise the next start tries again.
            if vault.write(Self.encode(rows)) { defaults.removeObject(forKey: Self.legacyKey) }
        } else {
            rows = []
        }
        cached = rows
        return rows
    }

    private func save(_ rows: [Item]) {
        cached = rows
        if vault.write(Self.encode(rows)) { defaults.removeObject(forKey: Self.legacyKey) }
    }

    static func encode(_ rows: [Item]) -> Data {
        let array = rows.map { ["ssid": $0.ssid, "pass": $0.password] }
        return (try? JSONSerialization.data(withJSONObject: array)) ?? Data("[]".utf8)
    }

    static func decode(_ data: Data) -> [Item] {
        guard let array = try? JSONSerialization.jsonObject(with: data) as? [[String: String]] else { return [] }
        return array.compactMap { row in
            guard let ssid = row["ssid"], !ssid.isEmpty else { return nil }
            return Item(ssid: ssid, password: row["pass"] ?? "")
        }
    }
}

/// One Keychain item with the whole list. It can be read once the phone has been unlocked after a restart, so
/// the sensor still gets its networks while the app works in the background, and it never leaves this device.
nonisolated struct KeychainNetworksVault: KnownNetworksVault {
    var service = "Spectra.known-wifi"

    private struct Unavailable: Error { var status: OSStatus }

    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "list",
            kSecAttrSynchronizable as String: false,
        ]
    }

    func read() throws -> Data? {
        var find = query
        find[kSecReturnData as String] = true
        find[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(find as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw Unavailable(status: status) }
        return data
    }

    func write(_ data: Data) -> Bool {
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        guard status == errSecItemNotFound else { return status == errSecSuccess }
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    /// Removes the item. Tests clean up after themselves with it.
    func erase() {
        SecItemDelete(query as CFDictionary)
    }
}
