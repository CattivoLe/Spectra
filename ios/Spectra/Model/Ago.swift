import Foundation

/// How long ago something was, in as few letters as it takes. The same steps as `ago` in Android's Format.kt.
nonisolated enum Ago {
    static func text(_ date: Date, now: Date = .now) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(date)))
        return switch seconds {
        case ..<10: String(localized: "just now")
        case ..<60: String(localized: "\(seconds) s ago")
        case ..<3600: String(localized: "\(seconds / 60) min ago")
        case ..<86_400: String(localized: "\(seconds / 3600) h \(seconds % 3600 / 60) min ago")
        default: date.formatted(.dateTime.day().month(.abbreviated).hour().minute())
        }
    }
}
