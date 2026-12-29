package cattivole.spectra.core

/**
 * How urgent a finding is: one scale for every screen. [CheckupWeight.NOW] is a fact that lets someone in, read or
 * follow today; [CheckupWeight.SOON] is a weak spot that takes one more step, or a sign without certainty;
 * [CheckupWeight.TIP] is worth knowing and no more. Where the checkup has a rule for the finding, its weight is the
 * answer. No screen judges for itself. The same table as DangerScale.swift, with the same cases in the tests.
 */
object DangerScale {
    // MARK: Devices of the network

    /**
     * What a port finding weighs on a device nobody has vouched for; null for a code nobody has decided about, which a
     * test does not allow. "inbound" is judged by where the router's rules lead: see [forward]; here it is the worst
     * it can be.
     */
    fun weight(code: String): CheckupWeight? = when (val outcome = CheckupRules.outcome(code)) {
        is CheckupRules.PortOutcome.Action -> outcome.rule.weight
        CheckupRules.PortOutcome.Nothing -> CheckupWeight.TIP
        CheckupRules.PortOutcome.Forwarding -> when (code) {
            PortRisk.INBOUND -> CheckupRule.INTERNET_DANGER.weight
            PortRisk.FORWARDING_ON -> CheckupRule.PORT_FORWARDS.weight
            else -> CheckupRule.ROUTER_UPNP.weight
        }
        null -> null
    }

    /**
     * The same on this device: one the owner trusts gets a milder word, as in the checkup. Its card keeps the finding
     * even when there is nothing left to do about it.
     */
    fun weight(code: String, trust: DeviceTrust): CheckupWeight? {
        val weight = weight(code) ?: return null
        val rule = (CheckupRules.outcome(code) as? CheckupRules.PortOutcome.Action)?.rule
        return if (trust == DeviceTrust.TRUSTED && rule?.aboutDevice == true) weight.lowered ?: CheckupWeight.TIP else weight
    }

    /** What the router's rules to a device weigh; null when none leads to it. */
    fun inbound(host: CheckupHost): CheckupWeight? {
        val weight = CheckupRules.reach(host)?.weight ?: return null
        return if (host.trust == DeviceTrust.TRUSTED) weight.lowered ?: CheckupWeight.TIP else weight
    }

    /** One rule of the router. A device that is not in the list is unknown, and so is what waits behind the port. */
    fun forward(rule: PortMapping, host: CheckupHost?): CheckupWeight =
        host?.let { inbound(it.copy(inbound = listOf(rule))) } ?: CheckupRule.PORT_FORWARDS.weight

    /** A port of the public address that answers from outside. Only its number is known. */
    fun openPort(port: Int): CheckupWeight =
        (if (port in CheckupRules.dangerousPorts) CheckupRule.INTERNET_DANGER else CheckupRule.INTERNET_OPEN).weight

    fun openPorts(ports: Collection<Int>): CheckupWeight? = ports.map(::openPort).worst()

    /** What the owner said about a device, and whether it has only just come; null when there is nothing to say. */
    fun standing(trust: DeviceTrust, isNew: Boolean): CheckupWeight? = when {
        trust == DeviceTrust.SUSPICIOUS -> CheckupRule.SUSPICIOUS_DEVICE.weight
        trust == DeviceTrust.UNKNOWN && isNew -> CheckupRule.NEW_DEVICE.weight
        else -> null
    }

    // MARK: Known vulnerabilities

    /** A program is matched by its version, a model by its name alone: the firmware may already have the fix. */
    fun vulnerability(severity: KnownVulnerability.Severity, exploited: Boolean, model: Boolean): CheckupWeight = when {
        exploited -> if (model) CheckupWeight.SOON else CheckupWeight.NOW
        severity == KnownVulnerability.Severity.CRITICAL || severity == KnownVulnerability.Severity.HIGH -> CheckupWeight.SOON
        else -> CheckupWeight.TIP
    }

    // MARK: Wi‑Fi

    /** Null when there is nothing against the protection itself. Someone else's network cannot be fixed, only not trusted. */
    fun wifi(auth: AuthMode, isOwn: Boolean): CheckupWeight? = when (auth.raw) {
        0 -> (if (isOwn) CheckupRule.WIFI_OPEN else CheckupRule.WIFI_OPEN_FOREIGN).weight
        1 -> (if (isOwn) CheckupRule.WIFI_WEP else CheckupRule.WIFI_OPEN_FOREIGN).weight
        2 -> CheckupRule.WIFI_WPA1.weight
        else -> null
    }

    /** Enough frames for an attack, or only something like one. */
    fun deauth(severity: DeauthEvent.Severity): CheckupWeight = when (severity) {
        DeauthEvent.Severity.CRITICAL -> CheckupWeight.NOW
        DeauthEvent.Severity.WARNING -> CheckupWeight.SOON
        DeauthEvent.Severity.INFO -> CheckupWeight.TIP
    }

    // MARK: Bluetooth

    /** [separated] is what the tag says of its owner; null when it cannot say. */
    fun tracker(level: TrackerAssessment.Level, separated: Boolean?): CheckupWeight = when (level) {
        TrackerAssessment.Level.ALERT -> CheckupRule.TRACKER_FOLLOWS.weight
        TrackerAssessment.Level.WATCH -> (if (separated == true) CheckupRule.TRACKER_LOST else CheckupRule.TRACKER_NEARBY).weight
        TrackerAssessment.Level.INFO -> CheckupWeight.TIP
    }

    // MARK: The internet and links

    val intercepted: CheckupWeight get() = CheckupRule.HTTPS_INTERCEPTED.weight
    val inventedNames: CheckupWeight get() = CheckupRule.DNS_INVENTS.weight

    /** The answer was someone else's address, or one of a local network. */
    fun substituted(local: Boolean): CheckupWeight = (if (local) CheckupRule.DNS_LOCAL else CheckupRule.DNS_SUBSTITUTED).weight

    fun link(severity: LinkInspection.Severity): CheckupWeight = when (severity) {
        LinkInspection.Severity.DANGER -> CheckupWeight.NOW
        LinkInspection.Severity.CAUTION -> CheckupWeight.SOON
        LinkInspection.Severity.INFO -> CheckupWeight.TIP
    }
}

/** The most urgent of them; null when there are none. */
fun Iterable<CheckupWeight>.worst(): CheckupWeight? = minOrNull()

/** Something has to be done about it: it gets a color, a place in the summary and a mark in the list. */
val CheckupWeight?.asksForAction: Boolean get() = this == CheckupWeight.NOW || this == CheckupWeight.SOON

val Threats.Finding.weight: CheckupWeight get() = if (severity == Threats.Severity.CRITICAL) CheckupWeight.NOW else CheckupWeight.SOON

val TrackerAssessment.weight: CheckupWeight get() = DangerScale.tracker(level, separated)
