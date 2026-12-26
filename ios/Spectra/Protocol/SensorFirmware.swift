import CryptoKit
import Foundation

/// A sensor firmware for one kind of board: the image the app was built with, or the newest one from the flasher's own
/// files on veilixlab.com (`/flash/fw/<board>.json`). The page writes a blank board over USB; after that the app sends
/// the same application image over Bluetooth.
nonisolated struct SensorFirmware: Equatable, Sendable {
    var version: String
    var image: Data

    /// The page that writes the firmware to a blank board over USB, from a desktop browser.
    static let flasher = URL(string: "https://veilixlab.com/flash/")!

    /// The boards the firmware is built for. The raw value is the name of the flasher's file.
    enum Board: String, CaseIterable, Sendable {
        case cardputer = "esp32s3"
        case s3 = "esp32s3-n8"
        case c5 = "esp32c5"
        case wroom32 = "esp32"

        /// Two boards share the ESP32-S3 chip and need different images, so that chip is told apart by the
        /// sensor's fixed name. `nil` when the sensor does not say enough: a wrong image must not be offered.
        init?(chip: String, name: String?) {
            switch (chip, name) {
            case ("ESP32-C5", _): self = .c5
            case ("ESP32", _): self = .wroom32
            case ("ESP32-S3", "M5Cardputer"): self = .cardputer
            case ("ESP32-S3", "ESP32-S3"): self = .s3
            default: return nil
            }
        }

        /// As the header of an image names it (`FirmwareUpdate.chipName`).
        var chip: String {
            switch self {
            case .cardputer, .s3: "ESP32-S3"
            case .c5: "ESP32-C5"
            case .wroom32: "ESP32"
            }
        }

        var url: URL { SensorFirmware.flasher.appendingPathComponent("fw/\(rawValue).json") }

        /// The image Tools/embed-firmware.sh puts into the app, when the board's pio build was there.
        var bundledFile: String {
            switch self {
            case .cardputer: "firmware.bin"
            case .s3: "firmware-esp32-s3-n8.bin"
            case .c5: "firmware-esp32-c5.bin"
            case .wroom32: "firmware-esp32.bin"
            }
        }
    }

    // MARK: Inside the app

    /// The images this build of the app carries. The App Store edition carries none.
    static let bundled = Bundle.main.resourceURL.map(images(in:)) ?? [:]

    /// An image counts only if its header names the board's chip: a build of the wrong environment is not offered.
    static func images(in folder: URL) -> [Board: SensorFirmware] {
        var found: [Board: SensorFirmware] = [:]
        for board in Board.allCases {
            guard let image = try? Data(contentsOf: folder.appendingPathComponent(board.bundledFile)),
                  (try? FirmwareUpdate.validate(image)) != nil, FirmwareUpdate.chipName(image) == board.chip,
                  let version = FirmwareUpdate.taggedVersion(image) else { continue }
            found[board] = SensorFirmware(version: version, image: image)
        }
        return found
    }

    /// The image in the app to offer to a sensor. One older than what the sensor runs is not: it would take features away.
    static func offered(for board: Board, installed: String, from images: [Board: SensorFirmware] = bundled) -> SensorFirmware? {
        guard let image = images[board], !image.isOlder(than: installed) else { return nil }
        return image
    }

    // MARK: From the flasher's site

    enum Failure: Error, Equatable {
        /// No answer, or not a success one.
        case unreachable
        /// The file is not what the flasher publishes, or the image in it is damaged.
        case damaged

        var message: String {
            switch self {
            case .unreachable: String(localized: "Could not reach veilixlab.com. Check the connection and try again.")
            case .damaged: String(localized: "The firmware from veilixlab.com did not pass its check. Nothing was sent to the sensor.")
            }
        }
    }

    /// Where the application image goes in flash; the other parts are only for writing over USB.
    static let applicationOffset = 0x10000

    static func latest(for board: Board, session: URLSession = .shared) async throws -> SensorFirmware {
        var request = URLRequest(url: board.url, cachePolicy: .reloadRevalidatingCacheData, timeoutInterval: 30)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure.unreachable }
        return try await decode(data, board: board)
    }

    @concurrent static func decode(_ data: Data, board: Board) async throws -> SensorFirmware {
        guard let manifest = try? JSONDecoder().decode(Manifest.self, from: data), manifest.board == board.rawValue,
              let part = manifest.files.first(where: { $0.offset == applicationOffset }),
              let packed = Data(base64Encoded: part.data), packed.count > 6,
              // A zlib stream: Foundation reads the deflate data inside its two-byte header.
              let image = try? (packed.dropFirst(2) as NSData).decompressed(using: .zlib) as Data,
              image.count == part.size,
              Insecure.MD5.hash(data: image).map({ String(format: "%02x", $0) }).joined() == part.md5.lowercased(),
              (try? FirmwareUpdate.validate(image)) != nil,
              FirmwareUpdate.chipName(image) == board.chip else { throw Failure.damaged }
        return SensorFirmware(version: manifest.version, image: image)
    }

    /// Whether this firmware is newer than what the sensor runs.
    func isNewer(than installed: String) -> Bool {
        version.compare(installed, options: .numeric) == .orderedDescending
    }

    func isOlder(than installed: String) -> Bool {
        version.compare(installed, options: .numeric) == .orderedAscending
    }

    private struct Manifest: Decodable {
        struct Part: Decodable {
            var offset: Int
            var size: Int
            var md5: String
            var data: String
        }

        var board: String
        var version: String
        var files: [Part]
    }
}
