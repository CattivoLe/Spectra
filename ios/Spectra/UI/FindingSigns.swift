import SwiftUI

/// Which sign each kind of conclusion takes. Screens ask here and never choose a sign themselves.
extension CheckupWeight {
    nonisolated var sign: FindingSign {
        switch self {
        case .now: .now
        case .soon: .soon
        case .tip: .tip
        }
    }

    /// For words and signs.
    var color: Color { sign.color }
    /// For outlines, which bear a brighter red than words do.
    var markColor: Color { self == .now ? SpectraStyle.alert : color }
    var label: String { CheckupTexts.weight(self) }
}

extension FindingMark {
    /// A level of the scale, spoken by its word.
    init(_ weight: CheckupWeight) { self.init(weight.sign, label: weight.label) }
}

nonisolated extension CheckupVerdict {
    var sign: FindingSign {
        switch self {
        case .act: .now
        case .improve: .soon
        case .incomplete: .unknown
        case .clear: .fine
        }
    }
}

nonisolated extension StayVerdict {
    /// Nil when nothing was noticed: a tick would promise that the room is safe.
    var sign: FindingSign? {
        switch self {
        case .look, .check: .soon
        case .partial: .unknown
        case .quiet: nil
        }
    }
}

nonisolated extension StayFinding {
    /// Never red: a phone cannot tell for certain. What the person has explained is only good to know.
    var sign: FindingSign { (knownWeight ?? .note) == .note || isExplained ? .tip : .soon }
}

nonisolated extension InternetAccess {
    /// What does not open is a breakdown, not a danger, so nothing here is red; the title beside it tells one from another.
    var sign: FindingSign { self == .full ? .fine : .soon }
}

nonisolated extension ResourceReach {
    var sign: FindingSign { ok ? .fine : .soon }
}

nonisolated extension TLSObservation {
    var sign: FindingSign {
        if error != nil { return .unknown }
        return trusted && expected ? .fine : DangerScale.intercepted.sign
    }
}

nonisolated extension CardRisk {
    var sign: FindingSign {
        switch self {
        case .critical: .now
        case .warning: .soon
        case .info: .tip
        case .ok: .fine
        }
    }
}
