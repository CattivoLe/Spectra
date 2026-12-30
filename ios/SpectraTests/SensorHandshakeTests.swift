import Foundation
import Testing
@testable import Spectra

/// Mirrors SensorHandshakeTest.kt.
struct SensorHandshakeTests {
    private let key = Data(0..<16)
    private let nonce = Data(16..<32)
    private let word = Data([0x2B, 3, 1, 6, 0])
    /// HMAC-SHA256 of the nonce with the key, worked out elsewhere.
    private let proof = Data([
        0x2C, 0xE7, 0x6B, 0x9E, 0x0F, 0xE4, 0x02, 0x1D, 0x62, 0xEA, 0x97, 0x74, 0x5E, 0xF4, 0x3C, 0x65, 0x4D,
        0xC1, 0x46, 0x98, 0xAA, 0x79, 0x9A, 0xCB, 0x9C, 0xCC, 0x3E, 0x7F, 0x2A, 0x2B, 0x41, 0xA1, 0x9E,
    ])

    @Test func aNewSensorGivesItsKey() {
        var hand = SensorHandshake(key: nil, nonce: nonce)
        #expect(hand.read(proto: 14, own: 0) == .wait)
        #expect(hand.isPairing)
        #expect(hand.subscribed() == .wait)
        // Until the link is encrypted the sensor has nothing to say.
        #expect(hand.receive(Data([0x19, 0, 0, 50, 0])) == .wait)
        #expect(hand.receive(word) == .write(Data([0x18])))
        #expect(hand.receive(Data([0x2D]) + key) == .trusted(newKey: key))
        #expect(hand.isDone)
        #expect(!hand.isPairing)
    }

    @Test func aKnownSensorProvesItself() {
        var hand = SensorHandshake(key: key, nonce: nonce)
        #expect(hand.subscribed() == .wait)
        #expect(hand.receive(word) == .wait)
        #expect(hand.read(proto: 14, own: 3) == .write(Data([0x17]) + nonce))
        #expect(!hand.isPairing)
        #expect(hand.receive(proof) == .trusted(newKey: nil))
        // Another phone was forgotten: the key is made anew.
        #expect(hand.receive(Data([0x2D]) + nonce) == .trusted(newKey: nonce))
    }

    @Test func aFalseSensorIsLetGoOf() {
        var hand = SensorHandshake(key: key, nonce: nonce)
        _ = hand.read(proto: 14, own: 3)
        _ = hand.subscribed()
        _ = hand.receive(word)
        // It cannot give a key of its own instead of the proof.
        #expect(hand.receive(Data([0x2D]) + nonce) == .wait)
        #expect(!hand.isDone)
        var wrong = proof
        wrong[5] ^= 1
        #expect(hand.receive(wrong) == .refused(.changed))
        #expect(hand.receive(Data([0x2C])) == .refused(.changed))
        // Nor pretend to be new, or to have old firmware.
        for (proto, own) in [(14, 0), (14, 2), (13, nil), (0, nil)] as [(Int, Int?)] {
            var other = SensorHandshake(key: key, nonce: nonce)
            #expect(other.read(proto: proto, own: own) == .refused(.changed))
        }
    }

    @Test func anothersSensorIsLeftAlone() {
        var hand = SensorHandshake(key: nil, nonce: nonce)
        #expect(hand.read(proto: 14, own: 1) == .refused(.foreign))
        var open = SensorHandshake(key: nil, nonce: nonce)
        #expect(open.read(proto: 14, own: 2) == .wait)
        #expect(open.isPairing)
    }

    @Test func onlyAUselessKeyAsksToPairAnew() {
        #expect(SensorHandshake.Refusal.changed.asksToPairAnew)
        #expect(SensorHandshake.Refusal.forgotten.asksToPairAnew)
        #expect(!SensorHandshake.Refusal.foreign.asksToPairAnew)
        #expect(!SensorHandshake.Refusal.notPaired.asksToPairAnew)
    }

    @Test func oldFirmwareIsTakenAsItIs() {
        var hand = SensorHandshake(key: nil, nonce: nonce)
        #expect(hand.read(proto: 12, own: nil) == .wait)
        #expect(hand.subscribed() == .old)
        #expect(hand.isDone)
        #expect(hand.subscribed() == .wait)
    }

    @Test func phonesAreRead() throws {
        let phones = try #require(SensorPhones(Data([0x2B, 3, 2, 6, 118])))
        #expect(phones.count == 2)
        #expect(phones.max == 6)
        #expect(phones.secondsLeft == 118)
        #expect(SensorPhones(Data([0x2B, 3, 2])) == nil)
        #expect(SensorPhones(Data([0x2A, 3, 2, 6, 0])) == nil)
        #expect(SensorPhones.accept == Data([0x15, 120]))
        #expect(SensorPhones.erase == Data([0x16, 1]))
        #expect(SensorHandshake.random().count == 16)
        #expect(SensorHandshake.random() != SensorHandshake.random())
    }

    @Test func keysAreKeptInTheKeychain() throws {
        let keys = SensorKeys(service: "Spectra.sensor-key.tests")
        defer { keys.forget("a") }
        #expect(try keys.key(of: "a") == nil)
        keys.keep(key, of: "a")
        keys.keep(nonce, of: "a")
        #expect(try keys.key(of: "a") == nonce)
        #expect(try keys.key(of: "b") == nil)
        keys.forget("a")
        #expect(try keys.key(of: "a") == nil)
    }
}
