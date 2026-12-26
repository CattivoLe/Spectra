import CryptoKit
import Foundation
import Testing
@testable import Spectra

struct SensorFirmwareTests {
    /// An application image as `FirmwareUpdate.validate` wants it: the ESP magic byte, the ESP32-C5's number, then filler.
    private let image: Data = {
        var data = Data([0xE9]) + Data((0..<200_000).map { UInt8(truncatingIfNeeded: $0 / 7) })
        data[12] = 0x17
        data[13] = 0
        return data
    }()

    private func manifest(board: String = "esp32c5", offset: Int = 0x10000, md5: String? = nil) throws -> Data {
        let packed = Data([0x78, 0x9C]) + (try (image as NSData).compressed(using: .zlib) as Data) + Data(count: 4)
        let sum = md5 ?? Insecure.MD5.hash(data: image).map { String(format: "%02x", $0) }.joined()
        return try JSONSerialization.data(withJSONObject: [
            "board": board, "chip": "ESP32-C5", "version": "0.12.0", "flashSize": "8MB",
            "files": [
                ["name": "bootloader.bin", "offset": 0, "size": 1, "md5": "", "data": "AA=="],
                ["name": "app.bin", "offset": offset, "size": image.count, "md5": sum, "data": packed.base64EncodedString()],
            ],
        ] as [String: Any])
    }

    @Test func boardsWithTheSameChipGetTheirOwnImage() {
        #expect(SensorFirmware.Board(chip: "ESP32-S3", name: "M5Cardputer") == .cardputer)
        #expect(SensorFirmware.Board(chip: "ESP32-S3", name: "ESP32-S3") == .s3)
        #expect(SensorFirmware.Board(chip: "ESP32-C5", name: "ESP32-C5") == .c5)
        #expect(SensorFirmware.Board(chip: "ESP32", name: "WROOM32") == .wroom32)
        // Which of the two S3 boards is not clear: nothing is offered.
        #expect(SensorFirmware.Board(chip: "ESP32-S3", name: nil) == nil)
        #expect(SensorFirmware.Board(chip: "ESP32-H2", name: "ESP32-H2") == nil)
    }

    /// The images inside the app go by the board as well: an S3 board without its own never gets the Cardputer's.
    @Test func anImageInTheAppGoesToItsOwnBoardOnly() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func image(chip: UInt8, version: String) -> Data {
            var data = Data([0xE9]) + Data(count: 199_999)
            data[12] = chip
            data.replaceSubrange(1_000..<(1_000 + 11 + version.utf8.count), with: Data("SPECTRA-FW:\(version)".utf8))
            return data
        }
        try image(chip: 0x09, version: "0.11.0").write(to: folder.appendingPathComponent("firmware.bin"))
        // Built for another chip than its name says: not offered to anyone.
        try image(chip: 0x09, version: "0.11.0").write(to: folder.appendingPathComponent("firmware-esp32-c5.bin"))
        let images = SensorFirmware.images(in: folder)
        #expect(Set(images.keys) == [.cardputer])
        #expect(images[.cardputer]?.version == "0.11.0")
    }

    @Test func aSensorNamesItsBoard() {
        var info = SensorInfo(proto: SensorProtocol.version, fw: "0.11.0", chip: "ESP32-S3", bands: ["2.4"], interval: 30, name: "ESP32-S3")
        #expect(info.board == .s3)
        info.name = nil
        #expect(info.board == nil)
    }

    @Test func theAddressIsTheFlashersFile() {
        #expect(SensorFirmware.Board.s3.url.absoluteString == "https://veilixlab.com/flash/fw/esp32s3-n8.json")
    }

    @Test func theApplicationImageIsUnpacked() async throws {
        let firmware = try await SensorFirmware.decode(manifest(), board: .c5)
        #expect(firmware.version == "0.12.0")
        #expect(firmware.image == image)
    }

    @Test func aWrongOrDamagedFileIsRefused() async throws {
        let wrongSum = try manifest(md5: String(repeating: "0", count: 32))
        let otherBoard = try manifest(board: "esp32")
        let noApplication = try manifest(offset: 0x8000)
        for data in [wrongSum, otherBoard, noApplication, Data("<html>".utf8)] {
            await #expect(throws: SensorFirmware.Failure.damaged) { try await SensorFirmware.decode(data, board: .c5) }
        }
        // The file says it is for the WROOM-32, but the image inside is the ESP32-C5's.
        await #expect(throws: SensorFirmware.Failure.damaged) { try await SensorFirmware.decode(otherBoard, board: .wroom32) }
    }

    @Test func versionsCompareAsNumbers() {
        let firmware = SensorFirmware(version: "0.11.0", image: Data())
        #expect(firmware.isNewer(than: "0.9.4"))
        #expect(!firmware.isNewer(than: "0.11.0"))
        #expect(!firmware.isNewer(than: "0.12.0"))
        #expect(firmware.isOlder(than: "0.12.0"))
        #expect(!firmware.isOlder(than: "0.11.0"))
        #expect(!firmware.isOlder(than: "0.9.4"))
    }

    @Test func anOlderImageInTheAppIsNotOffered() {
        let images = [SensorFirmware.Board.cardputer: SensorFirmware(version: "0.11.1", image: Data())]
        #expect(SensorFirmware.offered(for: .cardputer, installed: "0.13.0", from: images) == nil)
        #expect(SensorFirmware.offered(for: .cardputer, installed: "0.11.1", from: images)?.version == "0.11.1")
        #expect(SensorFirmware.offered(for: .cardputer, installed: "0.9.4", from: images)?.version == "0.11.1")
        #expect(SensorFirmware.offered(for: .c5, installed: "0.9.4", from: images) == nil)
    }

    /// The flasher's real files, when their folder is given:
    /// `TEST_RUNNER_SPECTRA_FLASHER_FILES=<folder> xcodebuild test …`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SPECTRA_FLASHER_FILES"] != nil), arguments: SensorFirmware.Board.allCases)
    func realFlasherFilesPass(board: SensorFirmware.Board) async throws {
        let folder = try #require(ProcessInfo.processInfo.environment["SPECTRA_FLASHER_FILES"])
        let data = try Data(contentsOf: URL(fileURLWithPath: folder).appendingPathComponent("\(board.rawValue).json"))
        let firmware = try await SensorFirmware.decode(data, board: board)
        #expect(firmware.image.count > 500_000)
    }
}
