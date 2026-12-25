import Foundation

/// What kind of thing a Bluetooth device is, from what it says about itself. Nil means nothing told: a wrong picture is worse than none.
nonisolated enum BLEKind {
    /// The name is the best witness. Whole words only, so that "Bandwidth" is not a band and "Matvey" not a TV.
    static func art(name: String) -> DeviceArt? {
        let folded = name.lowercased()
        let words = folded.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        // "Watch6" and "Buds2" are the word and a number.
        let bare = Set(words + words.map { word in String(word.reversed().drop(while: \.isNumber).reversed()) })
        for (art, marks) in names where marks.contains(where: { $0.contains(" ") || $0.contains("-") ? folded.contains($0) : bare.contains($0) }) {
            return art
        }
        return nil
    }

    /// In order: "Galaxy Buds" are earbuds before they are a Galaxy, and "JBL Tune" is headphones before it is a JBL.
    private static let names: [(DeviceArt, [String])] = [
        (.headphones, ["headphones", "headphone", "headset", "airpods max", "wh-", "quietcomfort", "jbl tune", "jbl live", "momentum", "наушники"]),
        (.earbuds, ["airpods", "buds", "earbuds", "freebuds", "earpods", "tws", "wf-", "linkbuds"]),
        (.band, ["band", "smartband", "miband", "galaxy fit", "fitbit", "whoop", "polar", "браслет"]),
        (.watch, ["watch", "smartwatch", "amazfit", "garmin", "fenix", "forerunner", "vivoactive", "venu", "часы"]),
        (.box, ["apple tv", "appletv", "chromecast", "fire tv", "firetv", "mi box", "tv box", "tv stick"]),
        (.tv, ["tv", "bravia", "телевизор"]),
        (.console, ["playstation", "ps5", "ps4"]),
        (.gamepad, ["controller", "gamepad", "dualsense", "dualshock", "joy-con", "8bitdo"]),
        (.keyboard, ["keyboard", "keychron", "mx keys", "клавиатура"]),
        (.mouse, ["mouse", "mx master", "mx anywhere", "мышь"]),
        (.bulb, ["bulb", "lamp", "light", "hue", "yeelight", "elk-bledom", "triones", "лампа"]),
        (.plug, ["plug", "socket", "розетка"]),
        (.camera, ["camera", "gopro", "insta360", "камера"]),
        (.printer, ["printer", "laserjet", "deskjet", "officejet", "pixma", "epson", "принтер"]),
        (.speaker, ["speaker", "soundbar", "jbl", "homepod", "sonos", "boombox", "megaboom", "marshall", "колонка", "яндекс станция", "yandex station"]),
        (.tablet, ["ipad", "tablet", "galaxy tab", "планшет"]),
        (.laptop, ["macbook", "galaxy book", "laptop", "thinkpad", "matebook", "ноутбук"]),
        (.desktop, ["imac", "mac mini", "desktop-"]),
        (.phone, ["iphone", "phone", "smartphone", "pixel", "galaxy", "redmi", "poco", "телефон"]),
        (.hub, ["thermometer", "sensor", "lywsd03mmc", "govee", "switchbot"]),
    ]

    /// Four-digit service numbers as `BLENumbers.canonical` gives them.
    static func art(services: [String]) -> DeviceArt? {
        for service in services {
            switch service {
            case "180D": return .band
            case "1812": return .keyboard
            case "184E", "1844": return .headphones
            case "1809", "181A": return .hub
            default: continue
            }
        }
        return nil
    }

    static let microsoft: UInt16 = 6

    /// The beacon Windows and Xbox send all the time names the kind of the machine: MS-CDP, "Version and Device Type".
    static func art(microsoftBeacon payload: Data) -> DeviceArt? {
        let bytes = Array(payload.prefix(2))
        guard bytes.count == 2, bytes[0] == 1 else { return nil }
        return switch bytes[1] & 0x1F {
        case 1: .console
        case 6, 8, 11: .phone
        case 7, 16: .tablet
        case 9, 12: .desktop
        case 15: .laptop
        default: nil
        }
    }

    /// Only makers of one kind of thing: Samsung or Sony would tell nothing.
    static func art(company: String) -> DeviceArt? {
        let folded = company.lowercased()
        return makers.first { folded.contains($0.0) }?.1
    }

    private static let makers: [(String, DeviceArt)] = [
        ("garmin", .watch), ("fitbit", .band), ("whoop", .band), ("huami", .band), ("polar electro", .band),
        ("bose", .headphones), ("sennheiser", .headphones), ("gn audio", .headphones), ("gn netcom", .headphones),
        ("sonos", .speaker), ("harman", .speaker), ("signify", .bulb), ("gopro", .camera),
    ]
}
