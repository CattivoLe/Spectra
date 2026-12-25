import Foundation
import Testing
@testable import Spectra

/// Mirrors WakeOnLanTest.kt.
struct WakeOnLANTests {
    private let address: [UInt8] = [0xAA, 0xBB, 0xCC, 0, 0, 1]

    private func host(_ name: String?, ip: String = "192.168.1.70") -> LANDevice {
        LANDevice(ipAddress: ip, hostnames: name.map { [$0] } ?? [])
    }

    @Test func packetIsSixFFThenTheAddressSixteenTimes() {
        let packet = WakeOnLAN.packet(for: address)
        #expect(packet.count == 102)
        #expect(packet.prefix(6).allSatisfy { $0 == 0xFF })
        for copy in 0..<16 { #expect(Array(packet[(6 + copy * 6)..<(12 + copy * 6)]) == address) }
    }

    @Test(arguments: ["AA:BB:CC:00:00:01", "aa-bb-cc-00-00-01", "aabb.cc00.0001", "AABBCC000001", "  aa:bb:cc:00:00:01\n"])
    func addressIsReadInEveryUsualSpelling(text: String) {
        #expect(WakeOnLAN.parse(text) == address)
    }

    @Test(arguments: [
        "", "AA:BB:CC:00:00", "AA:BB:CC:00:00:01:02", "AA:BB:CC:00:00:0G", "AA:BB-CC:00:00:01", "A:BB:CC:00:00:01",
        "+A:BB:CC:00:00:01", "AABBCC00001", "192.168.1.70",
        // Nobody's, everybody's, and a multicast group's.
        "00:00:00:00:00:00", "FF:FF:FF:FF:FF:FF", "01:00:5E:00:00:01",
    ])
    func whatIsNoCardsAddressIsRefused(text: String) {
        #expect(WakeOnLAN.parse(text) == nil)
    }

    @Test func broadcastAddressFollowsTheMask() {
        func broadcast(_ ip: String, _ mask: String) -> String? { SubnetInfo(localIP: ip, netmask: mask).broadcastAddress }
        #expect(broadcast("192.168.1.23", "255.255.255.0") == "192.168.1.255")
        #expect(broadcast("192.168.1.100", "255.255.255.128") == "192.168.1.127")
        #expect(broadcast("10.0.1.7", "255.255.252.0") == "10.0.3.255")
        #expect(broadcast("172.16.4.5", "255.255.0.0") == "172.16.255.255")
        #expect(broadcast("10.1.2.3", "255.0.0.0") == "10.255.255.255")
        #expect(broadcast("192.168.1.2", "255.255.255.252") == "192.168.1.3")
        // Two addresses or one: nobody else to tell.
        #expect(broadcast("192.168.1.2", "255.255.255.254") == nil)
        #expect(broadcast("192.168.1.2", "255.255.255.255") == nil)
        #expect(broadcast("nonsense", "255.255.255.0") == nil)
    }

    @Test func subnetKnowsItsOwn() {
        let subnet = SubnetInfo(localIP: "192.168.1.23", netmask: "255.255.255.0")
        #expect(subnet.contains("192.168.1.70"))
        #expect(!subnet.contains("192.168.2.70"))
        #expect(!subnet.contains("nonsense"))
        #expect(SubnetInfo(localIP: "10.0.1.7", netmask: "255.255.252.0").contains("10.0.3.9"))
    }

    @Test func computersStorageAndUnknownHostsAreOffered() {
        let typed = MACAddress(bytes: address)
        #expect(host("MacBook-Air.local").canWake(typed: nil))
        #expect(host("DiskStation.local").canWake(typed: nil))
        let windows = host(nil)
        windows.profile = LANProfile(windows: WindowsHost(computerName: "OFFICE-PC", domain: nil, shares: [], guestSession: false))
        #expect(windows.canWake(typed: nil))
        #expect(!host("Canon-Printer.local").canWake(typed: nil))
        #expect(!host("Living-Room-TV.local").canWake(typed: nil))
        // A computer behind a firewall says nothing about itself.
        #expect(host(nil).canWake(typed: nil))
        #expect(host("smart-plug").canWake(typed: nil))
        // TVs and players once their address is known, printers never.
        #expect(LANDevice(ipAddress: "192.168.1.70", macAddress: typed, hostnames: ["Living-Room-TV.local"]).canWake(typed: nil))
        #expect(!LANDevice(ipAddress: "192.168.1.70", macAddress: typed, hostnames: ["Canon-Printer.local"]).canWake(typed: nil))
        // A TV that may be a Samsung one needs no address: it takes the power key.
        #expect(LANDevice(ipAddress: "192.168.1.70", hostnames: ["Living-Room-TV.local"], openPorts: [DiscoveredPort(number: 8001, service: "HTTP")]).canWake(typed: nil))
        // The owner knows better, but the router and this phone are awake as it is.
        #expect(host("Living-Room-TV.local").canWake(typed: typed))
        #expect(!LANDevice(ipAddress: "192.168.1.1", isGateway: true).canWake(typed: typed))
        #expect(!LANDevice(ipAddress: "192.168.1.23", isLocalDevice: true).canWake(typed: typed))
    }

    /// A node-status answer: the question, a compressed name, then the table of names and the card's address.
    private func nodeStatus(ending address: [UInt8]) -> Data {
        var data = LANIdentity.netbiosNodeStatusRequest()
        data.append(contentsOf: [0xC0, 0x0C, 0x00, 0x21, 0x00, 0x01, 0, 0, 0, 0, 0, 65, 2])
        for (name, suffix, flags) in [("OFFICE-PC", UInt8(0), UInt8(0x04)), ("WORKGROUP", 0, 0x84)] {
            data.append(contentsOf: Array(name.padding(toLength: 15, withPad: " ", startingAt: 0).utf8) + [suffix, flags, 0])
        }
        return data + Data(address)
    }

    @Test func windowsTellsItsAddress() {
        let answer = nodeStatus(ending: address)
        #expect(LANIdentity.parseNetBIOS(answer).map(\.name) == ["OFFICE-PC", "WORKGROUP"])
        #expect(LANIdentity.netbiosAddress(answer) == address)
        // Samba sends zeros, and an answer may be cut short.
        #expect(LANIdentity.netbiosAddress(nodeStatus(ending: [0, 0, 0, 0, 0, 0])) == nil)
        #expect(LANIdentity.netbiosAddress(answer.dropLast()) == nil)
        #expect(LANIdentity.netbiosAddress(Data()) == nil)
    }

    @Test func linuxAnnouncesItsAddress() {
        let found = LANIdentity.workstation("picam [aa:bb:cc:00:00:01]")
        #expect(found?.name == "picam")
        #expect(found?.address == address)
        #expect(LANIdentity.workstation("picam") == nil)
        #expect(LANIdentity.workstation("picam [00:00:00:00:00:00]") == nil)
    }

    /// Stays on this machine: loopback stands in for the computer's last address.
    @Test func outcomeSaysWhatTheSystemTook() async {
        #expect(await WakeOnLAN.send(address, everyone: nil, alone: "127.0.0.1") == .direct)
        #expect(await WakeOnLAN.send(address, everyone: "127.0.0.1", alone: "127.0.0.1") == .sent)
        #expect(await WakeOnLAN.send(address, everyone: nil, alone: "nonsense") == .failed)
    }

    @Test func typedAddressIsKeptWithTheLabel() {
        let defaults = UserDefaults(suiteName: "wake-\(UUID().uuidString)")!
        let labels = DeviceLabels(defaults: defaults)
        let computer = host("office-pc")
        labels.set(DeviceLabel(name: "Work", trust: .trusted, note: "desk"), for: computer)
        labels.setWakeAddress(MACAddress(bytes: address), for: computer)

        // Found again by name at another address after a restart, with the rest of the label in place.
        let later = host("office-pc", ip: "192.168.1.71")
        let again = DeviceLabels(defaults: defaults)
        #expect(again.label(for: later) == DeviceLabel(name: "Work", trust: .trusted, note: "desk", wakeAddress: "AA:BB:CC:00:00:01"))
        #expect(again.wakeAddress(for: later)?.bytes == address)

        labels.set(DeviceLabel(), for: computer)
        #expect(DeviceLabels(defaults: defaults).label(for: later) == nil)
    }

    @Test func labelsSavedBeforeWakingStillOpen() throws {
        let old = Data(#"{"name":"NAS","trust":"trusted"}"#.utf8)
        #expect(try JSONDecoder().decode(DeviceLabel.self, from: old) == DeviceLabel(name: "NAS", trust: .trusted))
    }
}
