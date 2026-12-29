package cattivole.spectra.core

/**
 * What a check came to, by shape as well as by color: one set of signs for every screen. The first three are the levels
 * of the danger scale. Screens ask here and never choose a sign themselves; the drawings are in `ui/WeightStyle.kt`.
 * The same set as FindingSign.swift.
 */
enum class FindingSign {
    NOW,
    SOON,
    TIP,

    /** Looked at, and all is well. */
    FINE,

    /** Not looked at, or no answer: neither good nor bad. */
    UNKNOWN,
}

val CheckupWeight.sign: FindingSign
    get() = when (this) {
        CheckupWeight.NOW -> FindingSign.NOW
        CheckupWeight.SOON -> FindingSign.SOON
        CheckupWeight.TIP -> FindingSign.TIP
    }

val CheckupVerdict.sign: FindingSign
    get() = when (this) {
        CheckupVerdict.ACT -> FindingSign.NOW
        CheckupVerdict.IMPROVE -> FindingSign.SOON
        CheckupVerdict.INCOMPLETE -> FindingSign.UNKNOWN
        CheckupVerdict.CLEAR -> FindingSign.FINE
    }

/** Null when nothing was noticed: a tick would promise that the room is safe. */
val StayVerdict.sign: FindingSign?
    get() = when (this) {
        StayVerdict.LOOK, StayVerdict.CHECK -> FindingSign.SOON
        StayVerdict.PARTIAL -> FindingSign.UNKNOWN
        StayVerdict.QUIET -> null
    }

/** Never red: a phone cannot tell for certain. What the person has explained is only good to know. */
val StayFinding.sign: FindingSign
    get() = if (explained || (StayWeight.of(weight) ?: StayWeight.NOTE) == StayWeight.NOTE) FindingSign.TIP else FindingSign.SOON

/** What does not open is a breakdown, not a danger, so nothing here is red; the title beside it tells one from another. */
val InternetAccess.sign: FindingSign get() = if (this == InternetAccess.FULL) FindingSign.FINE else FindingSign.SOON

val ResourceReach.sign: FindingSign get() = if (ok) FindingSign.FINE else FindingSign.SOON

val TlsObservation.sign: FindingSign
    get() = when {
        error != null -> FindingSign.UNKNOWN
        trusted && expected -> FindingSign.FINE
        else -> DangerScale.intercepted.sign
    }

val LinkInspection.Verdict.sign: FindingSign
    get() = when (this) {
        LinkInspection.Verdict.NO_FLAGS -> FindingSign.FINE
        LinkInspection.Verdict.CAUTION, LinkInspection.Verdict.SUSPICIOUS -> FindingSign.SOON
        LinkInspection.Verdict.DANGEROUS -> FindingSign.NOW
    }

val LinkInspection.Finding.sign: FindingSign
    get() = if (kind == LinkInspection.Kind.OFFICIAL) FindingSign.FINE else DangerScale.link(severity).sign
