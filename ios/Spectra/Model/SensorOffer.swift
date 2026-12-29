import Foundation

/// A board to buy as a sensor: what the shop calls it, about how much it costs, and what it is good for.
/// The same table as SensorOffer.kt.
struct SensorOffer: Equatable, Identifiable {
    var board: SensorFirmware.Board
    var name: String
    /// US dollars without delivery, as of December 2026. Said as "about": shops differ.
    var dollars: Int
    var bands: [Double]

    var id: String { board.rawValue }

    /// The one that hears most goes first.
    static let all = [
        SensorOffer(board: .c5, name: "ESP32-C5-DevKitC-1 N4", dollars: 15, bands: [2.4, 5]),
        SensorOffer(board: .cardputer, name: "M5Stack Cardputer-Adv", dollars: 30, bands: [2.4]),
        SensorOffer(board: .s3, name: "ESP32-S3-DevKitC-1 N8", dollars: 15, bands: [2.4]),
        SensorOffer(board: .wroom32, name: "ESP32-WROOM-32 (CH340)", dollars: 10, bands: [2.4]),
    ]

    var gives: String {
        switch board {
        case .c5: String(localized: "Hears both 2.4 and 5 GHz, so it finds the most networks. No screen: you see everything on the phone.")
        case .cardputer: String(localized: "Has a screen, a keyboard and a battery, and also works without the phone. Hears 2.4 GHz only.")
        case .s3: String(localized: "No screen or battery. Hears 2.4 GHz only.")
        case .wroom32: String(localized: "The cheapest one. No screen or battery. Hears 2.4 GHz only.")
        }
    }
}
