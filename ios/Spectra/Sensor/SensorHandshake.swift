import CryptoKit
import Foundation
import Security

/// Whether the sensor on the line is the person's own (protocol v14). Nothing private goes to it, and nothing it says is
/// taken, until this ends well.
///
/// The sensor obeys paired phones only, over an encrypted link. A phone cannot see whether a link is encrypted, so a false
/// sensor could just say that all is fine and be given the saved networks. That is why the true one hands over a key when
/// it is paired, and proves at every connection that it has it. Mirrors the Android `core/SensorHandshake.kt`.
nonisolated struct SensorHandshake {
    enum Refusal: Equatable {
        /// It has an owner, and does not take another phone now.
        case foreign
        /// It is not the one this phone was paired with: erased since, or another one under its address.
        case changed
        /// The person did not agree, or typed another code.
        case notPaired
        /// The sensor does not know this phone any more, and the phone's Bluetooth settings still hold it.
        case forgotten

        /// The key this phone has is of no use any more, and trying again changes nothing.
        var asksToPairAnew: Bool { self == .changed || self == .forgotten }
    }

    enum Step: Equatable {
        case wait
        case write(Data)
        /// A key to keep comes with a new pairing, and again when the sensor has made another one.
        case trusted(newKey: Data?)
        /// Firmware before v14: anybody nearby can connect to it.
        case old
        case refused(Refusal)
    }

    static let version = 14
    static let keyLength = 16

    private let key: Data?
    private let nonce: Data
    private var isRead = false
    private var isOld = false
    private var isSubscribed = false
    private var hasWord = false
    /// The system asks the person to agree to the pairing, or for the code on the sensor's screen.
    private(set) var isPairing = false
    private(set) var isDone = false

    init(key: Data?, nonce: Data = Self.random()) {
        self.key = key
        self.nonce = nonce
    }

    /// What Info says: the protocol, and whose the sensor is.
    mutating func read(proto: Int, own: Int?) -> Step {
        guard !isDone else { return .wait }
        guard proto >= Self.version, let own else {
            guard key == nil else { return .refused(.changed) }
            isOld = true
            return ask()
        }
        switch own {
        case 1:
            return .refused(.foreign)
        case 0, 2:
            // An owner's phone that finds it with no owner: whatever stands there now, it is to be added anew.
            guard key == nil else { return .refused(.changed) }
            isPairing = true
        default:
            break
        }
        isRead = true
        return ask()
    }

    mutating func subscribed() -> Step {
        isSubscribed = true
        return ask()
    }

    /// The messages of the handshake; `.wait` for all others.
    mutating func receive(_ data: Data) -> Step {
        let bytes = [UInt8](data)
        switch bytes.first {
        case 0x2B:
            hasWord = true
            return ask()
        case 0x2C:
            guard !isDone, isRead, let key else { return .wait }
            guard HMAC<SHA256>.isValidAuthenticationCode(bytes.dropFirst(), authenticating: nonce, using: SymmetricKey(data: key)) else {
                return .refused(.changed)
            }
            return trusted(nil)
        case 0x2D:
            // While the proof is awaited a new key would be the false sensor's own.
            guard bytes.count == 1 + Self.keyLength, isRead, key == nil || isDone else { return .wait }
            return trusted(Data(bytes.dropFirst()))
        default:
            return .wait
        }
    }

    private mutating func trusted(_ newKey: Data?) -> Step {
        isDone = true
        isPairing = false
        return .trusted(newKey: newKey)
    }

    /// The sensor's word (0x2B) means that the link is encrypted and commands are obeyed.
    private mutating func ask() -> Step {
        if isOld, isSubscribed, !isDone {
            isDone = true
            return .old
        }
        guard !isDone, isRead, isSubscribed, hasWord else { return .wait }
        return .write(key == nil ? Data([0x18]) : Data([0x17]) + nonce)
    }

    static func random() -> Data { Data((0..<16).map { _ in UInt8.random(in: 0...255) }) }
}

/// Which phones the sensor knows (0x2B).
nonisolated struct SensorPhones: Equatable {
    var count: Int
    var max: Int
    /// It takes one more phone for this long.
    var secondsLeft: Int

    /// How long a sensor is told to wait for another phone.
    static let window = 120
    static let accept = Data([0x15, UInt8(window)])
    static let acceptNoMore = Data([0x15, 0])
    static let forgetOthers = Data([0x16, 0])
    static let erase = Data([0x16, 1])

    init?(_ data: Data) {
        let bytes = [UInt8](data)
        guard bytes.count >= 5, bytes[0] == 0x2B else { return nil }
        count = Int(bytes[2])
        max = Int(bytes[3])
        secondsLeft = Int(bytes[4])
    }
}

/// The keys of the sensors paired with, in the Keychain of this device: they are in no backup, as the pairing itself is not.
nonisolated struct SensorKeys {
    var service = "Spectra.sensor-key"

    /// The Keychain is closed until the phone is unlocked after a restart. That is not the same as having no key: a
    /// sensor without one is taken at its word.
    struct Locked: Error {}

    func key(of id: String) throws -> Data? {
        var find = query(id)
        find[kSecReturnData as String] = true
        var result: CFTypeRef?
        switch SecItemCopyMatching(find as CFDictionary, &result) {
        case errSecSuccess: return result as? Data
        case errSecItemNotFound: return nil
        default: throw Locked()
        }
    }

    func keep(_ key: Data, of id: String) {
        guard SecItemUpdate(query(id) as CFDictionary, [kSecValueData as String: key] as CFDictionary) == errSecItemNotFound else { return }
        var add = query(id)
        add[kSecValueData as String] = key
        // A trap in range wakes the app while the phone is locked.
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }

    func forget(_ id: String) {
        SecItemDelete(query(id) as CFDictionary)
    }

    private func query(_ id: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: id, kSecAttrSynchronizable as String: false]
    }
}
