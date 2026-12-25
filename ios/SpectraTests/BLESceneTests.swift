import Foundation
import Testing
@testable import Spectra

struct BLESceneTests {
    private typealias Device = BLESceneLayout.Device

    private func id(_ number: UInt8) -> UUID {
        UUID(uuid: (number, 7, 3, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, number))
    }

    private func distance(_ place: BLESceneLayout.Place) -> CGFloat {
        hypot(place.x - BLESceneLayout.center.x, (place.y - BLESceneLayout.center.y) / StageFloor.tilt)
    }

    @Test func aLouderDeviceStandsNearer() throws {
        let layout = BLESceneLayout(devices: [
            Device(id: id(1), art: .watch, rssi: -90), Device(id: id(2), art: .phone, rssi: -45), Device(id: id(3), art: .tv, rssi: -70),
        ])
        #expect(layout.places.sorted { distance($0) < distance($1) }.map(\.id) == [id(2), id(3), id(1)])
        #expect(layout.dots.isEmpty)
    }

    @Test func aDeviceNothingIsKnownAboutIsADot() {
        let layout = BLESceneLayout(devices: [
            Device(id: id(1), art: .unknown, rssi: -50), Device(id: id(2), art: .unknown, rssi: -50, hasName: true),
        ])
        #expect(layout.places.map(\.id) == [id(2)])
        #expect(layout.dots.count == 1)
    }

    @Test func aTagThatFollowsIsShownEvenInACrowd() {
        var devices = (1...30).map { Device(id: id($0), art: .phone, rssi: -50, hasName: true) }
        devices.append(Device(id: id(99), art: .tag, rssi: -50, tracker: .alert))
        let layout = BLESceneLayout(devices: devices)
        #expect(layout.places.contains { $0.id == id(99) })
        // No two on one spot, and nobody is lost without a trace.
        #expect(Set(layout.places.map { "\($0.x) \($0.y)" }).count == layout.places.count)
        #expect(layout.places.count + layout.dots.count == 31)
    }

    @Test func whoDoesNotFitOnARingStandsOnTheNextOne() {
        let near = (1...4).map { Device(id: id($0), art: .earbuds, rssi: -50, hasName: true) }
        let middle = (5...7).map { Device(id: id($0), art: .watch, rssi: -70, hasName: true) }
        let far = (8...9).map { Device(id: id($0), art: .tv, rssi: -90, hasName: true) }
        let layout = BLESceneLayout(devices: far + middle + near)
        #expect(layout.places.count == 9 && layout.dots.isEmpty)
        let farthest = { (devices: [Device]) in layout.places.filter { devices.contains($0.device) }.map(distance).max() ?? 0 }
        let nearest = { (devices: [Device]) in layout.places.filter { devices.contains($0.device) }.map(distance).min() ?? 0 }
        #expect(farthest(near) <= nearest(middle) + 0.01 && farthest(middle) <= nearest(far) + 0.01)
    }

    @Test func noiseAndOrderDoNotMoveAnyone() {
        let devices = (1...6).map { Device(id: id($0), art: .phone, rssi: -65) }
        let louder = devices.map { Device(id: $0.id, art: $0.art, rssi: $0.rssi + 3) }
        let spots = { (layout: BLESceneLayout) in Dictionary(uniqueKeysWithValues: layout.places.map { ($0.id, $0.x) }) }
        #expect(spots(BLESceneLayout(devices: devices)) == spots(BLESceneLayout(devices: louder.reversed())))
    }

    @Test func everyoneFitsTheStage() {
        for rssi in [-40, -70, -95] {
            for place in BLESceneLayout(devices: (1...12).map { Device(id: id($0), art: .laptop, rssi: rssi) }).places {
                #expect(place.x > 20 && place.x < BLESceneLayout.size.width - 20)
                #expect(place.y - DeviceArt.floor * place.scale > 0 && place.y < BLESceneLayout.size.height - 20)
            }
        }
    }

    @MainActor @Test func theDrawingFollowsWhatTheDeviceSaysItIs() {
        let device = BLEDevice(id: id(1), rssi: -50, seen: .now)
        #expect(device.art == .unknown)
        device.localName = "Spectra-1A2B"
        #expect(device.art == .board)
    }
}
