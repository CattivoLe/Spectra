package cattivole.spectra.core

/** Where an action's button leads. */
enum class CheckupTarget { DEVICE, ROUTER, CONNECTION, TAG, BLUETOOTH, LAN, SETTINGS, NONE }

/**
 * Every rule, in the order of the table: at equal weight an earlier one goes first. [title] is the English key; what
 * fills it is the devices, the minutes, the date or the kind of tag. Mirrors the iOS `CheckupRule`.
 */
enum class CheckupRule(
    val code: String,
    val block: CheckupBlock,
    val weight: CheckupWeight,
    val target: CheckupTarget,
    val title: String,
) {
    INTERNET_DANGER("internetDanger", CheckupBlock.FORWARDING, CheckupWeight.NOW, CheckupTarget.DEVICE, "Close internet access to “%s”"),
    ADB("adb", CheckupBlock.DEVICES, CheckupWeight.NOW, CheckupTarget.DEVICE, "Turn off network debugging on “%s”"),
    TELNET("telnet", CheckupBlock.DEVICES, CheckupWeight.NOW, CheckupTarget.DEVICE, "Turn off Telnet on “%s”"),
    GUEST_SHARES("guestShares", CheckupBlock.DEVICES, CheckupWeight.NOW, CheckupTarget.DEVICE, "Put a password on the shared folders of “%s”"),
    REDIS("redis", CheckupBlock.DEVICES, CheckupWeight.NOW, CheckupTarget.DEVICE, "Close the Redis database on “%s”"),
    HTTPS_INTERCEPTED(
        "httpsIntercepted", CheckupBlock.CONNECTION, CheckupWeight.NOW, CheckupTarget.CONNECTION,
        "Do not enter passwords on this network: secure connections are being opened",
    ),
    DNS_SUBSTITUTED("dnsSubstituted", CheckupBlock.DNS, CheckupWeight.NOW, CheckupTarget.CONNECTION, "Change your DNS: site addresses are being replaced"),
    WIFI_OPEN("wifiOpen", CheckupBlock.WIFI, CheckupWeight.NOW, CheckupTarget.ROUTER, "Set a Wi‑Fi password"),
    WIFI_WEP("wifiWep", CheckupBlock.WIFI, CheckupWeight.NOW, CheckupTarget.ROUTER, "Change Wi‑Fi security: WEP has long been broken"),
    SCREEN_LOCK_OFF("screenLockOff", CheckupBlock.PHONE, CheckupWeight.NOW, CheckupTarget.SETTINGS, "Set a passcode on this phone"),
    TRACKER_FOLLOWS(
        "trackerFollows", CheckupBlock.TRACKERS, CheckupWeight.NOW, CheckupTarget.TAG,
        "Check your belongings: a tag has been near you for %d min",
    ),
    SUSPICIOUS_DEVICE("suspiciousDevice", CheckupBlock.DEVICES, CheckupWeight.NOW, CheckupTarget.DEVICE, "Disconnect “%s” from the network"),
    NEW_DEVICE("newDevice", CheckupBlock.DEVICES, CheckupWeight.SOON, CheckupTarget.DEVICE, "Check the new device “%s”"),
    INTERNET_OPEN(
        "internetOpen", CheckupBlock.FORWARDING, CheckupWeight.SOON, CheckupTarget.DEVICE,
        "Check whether “%s” needs to be reachable from the internet",
    ),
    PORT_FORWARDS("portForwards", CheckupBlock.FORWARDING, CheckupWeight.SOON, CheckupTarget.ROUTER, "Review port forwards in the router"),
    REMOTE_ACCESS("remoteAccess", CheckupBlock.DEVICES, CheckupWeight.SOON, CheckupTarget.DEVICE, "Check the remote access password on “%s”"),
    DATA_SERVICES(
        "dataServices", CheckupBlock.DEVICES, CheckupWeight.SOON, CheckupTarget.DEVICE,
        "Make sure “%s” asks for a password before sharing data",
    ),
    CAMERA("camera", CheckupBlock.DEVICES, CheckupWeight.SOON, CheckupTarget.DEVICE, "Change the factory password of the camera “%s”"),
    FTP("ftp", CheckupBlock.DEVICES, CheckupWeight.SOON, CheckupTarget.DEVICE, "Replace FTP on “%s”: its password is sent in the clear"),
    TR069("tr069", CheckupBlock.DEVICES, CheckupWeight.SOON, CheckupTarget.ROUTER, "Ask your provider why remote router management is open"),
    DNS_LOCAL("dnsLocal", CheckupBlock.DNS, CheckupWeight.SOON, CheckupTarget.CONNECTION, "Check your DNS: some sites lead to an address on your network"),

    /** Android only: iOS does not tell WPA from WPA2. */
    WIFI_WPA1("wifiWpa1", CheckupBlock.WIFI, CheckupWeight.SOON, CheckupTarget.ROUTER, "Turn on WPA2 or WPA3 in the router"),
    TRACKER_LOST("trackerLost", CheckupBlock.TRACKERS, CheckupWeight.SOON, CheckupTarget.BLUETOOTH, "A tag away from its owner is nearby: listen for 10 more minutes"),

    /** Android only. */
    OLD_PATCH("oldPatch", CheckupBlock.PHONE, CheckupWeight.SOON, CheckupTarget.SETTINGS, "Update Android: last security patch is from %s"),
    WIFI_OPEN_FOREIGN("wifiOpenForeign", CheckupBlock.WIFI, CheckupWeight.SOON, CheckupTarget.NONE, "Keep sensitive things off this network: it is poorly protected"),

    /** Android only. */
    USB_DEBUGGING("usbDebugging", CheckupBlock.PHONE, CheckupWeight.TIP, CheckupTarget.SETTINGS, "Turn off USB debugging if you do not use it"),
    ROUTER_UPNP("routerUpnp", CheckupBlock.FORWARDING, CheckupWeight.TIP, CheckupTarget.ROUTER, "Turn off UPnP in the router unless a console needs it"),
    ROUTER_HTTP("routerHttp", CheckupBlock.DEVICES, CheckupWeight.TIP, CheckupTarget.ROUTER, "Open the router page over https"),
    DNS_INVENTS("dnsInvents", CheckupBlock.DNS, CheckupWeight.TIP, CheckupTarget.CONNECTION, "Your provider inserts its own pages; another DNS helps"),
    TRACKER_NEARBY(
        "trackerNearby", CheckupBlock.TRACKERS, CheckupWeight.TIP, CheckupTarget.BLUETOOTH,
        "Nearby: %s. If it is not yours, listen for 10 minutes",
    ),
    REVIEW_DEVICES("reviewDevices", CheckupBlock.DEVICES, CheckupWeight.TIP, CheckupTarget.LAN, "Look through the devices: are they all yours?"),
    ;

    /** The version of the table this rule came with. */
    val since: Int get() = 1

    /** Its text names a device. "Trusted" makes these milder; the router's own settings it does not touch. */
    val aboutDevice: Boolean get() = target == CheckupTarget.DEVICE

    /** The phone and the tags around it do not depend on the network. */
    val hiddenEverywhere: Boolean get() = !block.ofNetwork

    companion object {
        /** Grows when rules are added: a rule the last checkup did not have is not news. */
        const val VERSION = 1

        fun of(code: String): CheckupRule? = entries.firstOrNull { it.code == code }
    }
}

/** How the Wi‑Fi the phone is on is protected. */
enum class WifiProtection {
    OPEN, WEP, WPA1, GOOD,
    ;

    companion object {
        /**
         * Null when it is not known: no reading of the access point, or readings that contradict each other. "Open"
         * is said only when [isOpenWifi] is sure.
         */
        fun of(joined: AuthMode?, savedPassword: String?, heard: List<AuthMode>): WifiProtection? = when {
            joined == null -> null
            isOpenWifi(joined, savedPassword, heard) -> OPEN
            joined == AuthMode.OPEN -> null
            joined.raw == 1 -> WEP
            joined.raw == 2 -> WPA1
            joined.raw in 3..15 -> GOOD
            else -> null
        }
    }
}

/** A host of the network, as the rules see it. */
data class CheckupHost(
    val ip: String,
    /** Null when the host is known by its address alone. */
    val name: String? = null,
    val kind: DeviceArt = DeviceArt.UNKNOWN,
    val prints: List<String> = listOf("ip:$ip"),
    val trust: DeviceTrust = DeviceTrust.UNKNOWN,
    val isRouter: Boolean = false,
    val isPhone: Boolean = false,
    /** What [PortRisk] says: its codes, with the ports behind each. */
    val risks: Map<String, List<Int>> = emptyMap(),
    val openPorts: Set<Int> = emptySet(),
    val portsScanned: Boolean = false,
    /** It answered as a video camera. */
    val hasRtsp: Boolean = false,
    /** Ports a web page was found on. */
    val webPorts: Set<Int> = emptySet(),
    val port5000: Port5000 = Port5000.WEB,
    /** The router's rules that are on and lead here. */
    val inbound: List<PortMapping> = emptyList(),
    /** It shares folders, but the talk about guests broke off: what is known of them is not of this look. */
    val guestsUnknown: Boolean = false,
) {
    companion object {
        fun of(device: LanDevice) = of(device, device.riskFindings.associate { it.code to it.ports })

        /** [PortRisk] judges the router's rules by the host itself, before it has any findings. */
        fun of(device: LanDevice, risks: Map<String, List<Int>>) = CheckupHost(
            ip = device.ipAddress,
            name = device.knownName,
            kind = device.art,
            prints = device.fingerprints,
            trust = device.trust,
            isRouter = device.isGateway,
            isPhone = device.isLocalDevice,
            risks = risks,
            openPorts = device.openPorts.map { it.number }.toSet(),
            portsScanned = device.portsScanned,
            hasRtsp = device.profile.rtsp.isNotEmpty(),
            webPorts = device.profile.banners.map { it.port }.toSet(),
            port5000 = device.port5000,
            inbound = device.profile.inbound.filter { it.enabled },
            guestsUnknown = device.openPorts.any { it.number == 445 } && device.profile.windows?.certain != true,
        )
    }
}

/** A Bluetooth tag nearby. */
data class CheckupTag(
    val kind: TrackerAssessment.Kind,
    val level: TrackerAssessment.Level,
    val separated: Boolean?,
    val minutes: Int,
) {
    companion object {
        fun of(tag: TrackerAssessment) = CheckupTag(tag.kind, tag.level, tag.separated, (tag.presentFor / 60_000).toInt())
    }
}

/** The kind of a tag as the file has it, the same on both platforms. */
val TrackerAssessment.Kind.code: String
    get() = when (this) {
        TrackerAssessment.Kind.FIND_MY -> "findMy"
        TrackerAssessment.Kind.FIND_MY_DEVICE -> "findMyDevice"
        TrackerAssessment.Kind.TILE -> "tile"
        TrackerAssessment.Kind.SMART_TAG -> "smartTag"
        TrackerAssessment.Kind.CHIPOLO -> "chipolo"
        TrackerAssessment.Kind.PEBBLEBEE -> "pebblebee"
    }

/** What the phone says about itself. */
data class PhoneFacts(
    val screenLock: Boolean = true,
    /** The security patch, `2026-11-05`; null when the system does not name one. */
    val patch: String? = null,
    val patchIsOld: Boolean = false,
    val usbDebugging: Boolean = false,
)

/** Everything one run has learned. Only what a finished block found counts. */
data class CheckupFacts(
    val place: CheckupPlace = CheckupPlace.OWN,
    val network: CheckupNetwork? = null,
    val blocks: Map<CheckupBlock, CheckupBlockState> = emptyMap(),
    val protection: WifiProtection? = null,
    val hosts: List<CheckupHost> = emptyList(),
    /** The router's forwardings that are on, wherever they lead. */
    val forwardings: List<PortMapping> = emptyList(),
    val intercepted: Boolean = false,
    val substituted: List<DnsSubstitution> = emptyList(),
    val inventsNames: Boolean = false,
    val tags: List<CheckupTag> = emptyList(),
    val phone: PhoneFacts = PhoneFacts(),
) {
    fun isDone(block: CheckupBlock): Boolean = blocks[block]?.isDone == true
}

/** One thing that was there and is not, or the other way round. */
data class CheckupChange(val rule: CheckupRule, val subject: CheckupSubject? = null, val value: String? = null)

data class CheckupComparison(
    /** When the network was last compared with; null on its first checkup. */
    val since: Long? = null,
    val fixed: List<CheckupChange> = emptyList(),
    val new: List<CheckupChange> = emptyList(),
    /** Devices with a problem that are not on the network any more: not fixed, just away. */
    val gone: List<CheckupChange> = emptyList(),
) {
    val hasNoChanges: Boolean get() = fixed.isEmpty() && new.isEmpty() && gone.isEmpty()

    /** The first checkup of a network has nothing to be compared with, and says nothing about it. */
    val isWorthShowing: Boolean get() = since != null || !hasNoChanges
}

/**
 * What the checkup says, from what the checks found: actions, their order, the verdict, what changed. Pure, and in
 * step with the iOS `CheckupRules`: the same facts give the same codes on both platforms.
 */
object CheckupRules {
    // Actions

    /** What a port finding becomes in the checkup. */
    sealed interface PortOutcome {
        data class Action(val rule: CheckupRule) : PortOutcome

        /** Judged by the forwardings themselves. */
        data object Forwarding : PortOutcome

        /** Stays in the device's card. */
        data object Nothing : PortOutcome
    }

    /** Null for a code nobody has decided about, which a test does not allow. */
    fun outcome(code: String): PortOutcome? = when (code) {
        "telnet" -> PortOutcome.Action(CheckupRule.TELNET)
        "adb" -> PortOutcome.Action(CheckupRule.ADB)
        "redis" -> PortOutcome.Action(CheckupRule.REDIS)
        PortRisk.GUEST_SHARES -> PortOutcome.Action(CheckupRule.GUEST_SHARES)
        "rdp", "vnc", "appleRemote", "webmin" -> PortOutcome.Action(CheckupRule.REMOTE_ACCESS)
        "smb", "nfs", "mqtt", "database" -> PortOutcome.Action(CheckupRule.DATA_SERVICES)
        "rtsp" -> PortOutcome.Action(CheckupRule.CAMERA)
        "ftp" -> PortOutcome.Action(CheckupRule.FTP)
        "tr069" -> PortOutcome.Action(CheckupRule.TR069)
        PortRisk.ROUTER_WEB_PAGE -> PortOutcome.Action(CheckupRule.ROUTER_HTTP)
        PortRisk.INBOUND, PortRisk.FORWARDING_ON, PortRisk.UPNP_CONTROL -> PortOutcome.Forwarding
        "rpc", "upnp", "mail", "webPage", "devServer", "print", "ssh" -> PortOutcome.Nothing
        else -> null
    }

    /** Every action, sorted, before anything is hidden. [known] is the network as it was before this run. */
    fun actions(facts: CheckupFacts, known: CheckupKnownNetwork?): List<CheckupAction> {
        val plain = LinkedHashMap<CheckupRule, String?>()
        val hosts = LinkedHashMap<CheckupRule, MutableList<CheckupHost>>()
        fun add(rule: CheckupRule, value: String? = null) {
            if (rule !in plain) plain[rule] = value
        }
        fun add(rule: CheckupRule, host: CheckupHost) {
            val list = hosts.getOrPut(rule) { mutableListOf() }
            if (list.none { it.ip == host.ip }) list.add(host)
        }

        if (facts.isDone(CheckupBlock.WIFI)) {
            val foreign = facts.place == CheckupPlace.FOREIGN
            when (facts.protection) {
                WifiProtection.OPEN -> add(if (foreign) CheckupRule.WIFI_OPEN_FOREIGN else CheckupRule.WIFI_OPEN)
                WifiProtection.WEP -> add(if (foreign) CheckupRule.WIFI_OPEN_FOREIGN else CheckupRule.WIFI_WEP)
                WifiProtection.WPA1 -> if (!foreign) add(CheckupRule.WIFI_WPA1)
                WifiProtection.GOOD, null -> Unit
            }
        }

        if (facts.isDone(CheckupBlock.DEVICES)) {
            val newcomers = newcomers(facts.hosts, known)
            for ((index, host) in facts.hosts.withIndex()) {
                for (code in host.risks.keys) {
                    val rule = (outcome(code) as? PortOutcome.Action)?.rule ?: continue
                    if (rule.aboutDevice) add(rule, host) else add(rule)
                }
                if (host.isRouter || host.isPhone) continue
                if (host.trust == DeviceTrust.SUSPICIOUS) add(CheckupRule.SUSPICIOUS_DEVICE, host)
                if (host.trust == DeviceTrust.UNKNOWN && index in newcomers) add(CheckupRule.NEW_DEVICE, host)
            }
            if (known?.baselineAt == null) add(CheckupRule.REVIEW_DEVICES)
        }

        if (facts.isDone(CheckupBlock.FORWARDING)) {
            add(CheckupRule.ROUTER_UPNP)
            val reached = facts.hosts.filter { it.inbound.isNotEmpty() }
            for (host in reached) reach(host)?.let { add(it, host) }
            if (reached.isEmpty() && facts.forwardings.isNotEmpty()) add(CheckupRule.PORT_FORWARDS)
        }

        if (facts.isDone(CheckupBlock.CONNECTION) && facts.intercepted) add(CheckupRule.HTTPS_INTERCEPTED)
        if (facts.isDone(CheckupBlock.DNS)) {
            if (facts.substituted.any { !it.local }) add(CheckupRule.DNS_SUBSTITUTED)
            if (facts.substituted.any { it.local }) add(CheckupRule.DNS_LOCAL)
            if (facts.inventsNames) add(CheckupRule.DNS_INVENTS)
        }
        if (facts.isDone(CheckupBlock.PHONE)) {
            if (!facts.phone.screenLock) add(CheckupRule.SCREEN_LOCK_OFF)
            if (facts.phone.patchIsOld) add(CheckupRule.OLD_PATCH, facts.phone.patch)
            if (facts.phone.usbDebugging) add(CheckupRule.USB_DEBUGGING)
        }

        val found = plain.map { (rule, value) -> CheckupAction(rule.code, rule.weight.code, value = value) } +
            hosts.mapNotNull { (rule, list) -> grouped(rule, list) } +
            if (facts.isDone(CheckupBlock.TRACKERS)) tagActions(facts.tags) else emptyList()
        return found.sortedWith(order)
    }

    private fun grouped(rule: CheckupRule, hosts: List<CheckupHost>): CheckupAction? {
        val subjects = hosts.mapNotNull { host ->
            val weight = if (host.trust == DeviceTrust.TRUSTED) rule.weight.lowered else rule.weight
            weight?.let { host to it }
        }.map { (host, weight) ->
            val kind = host.kind.takeUnless { it == DeviceArt.UNKNOWN }?.name?.lowercase()
            CheckupSubject(host.name, host.ip, kind, ports(rule, host), host.prints, weight.code)
        }
        val sorted = ordered(subjects)
        return sorted.firstOrNull()?.let { CheckupAction(rule.code, it.weight, sorted) }
    }

    /** The devices of one action: the most urgent first, then by name. */
    internal fun ordered(subjects: List<CheckupSubject>): List<CheckupSubject> = subjects.sortedWith(
        compareBy<CheckupSubject> { CheckupWeight.of(it.weight) ?: CheckupWeight.TIP }
            .thenBy { (it.name ?: it.ip).orEmpty().lowercase() }
            .thenBy { address(it.ip.orEmpty()) },
    )

    /** The ports that led to [rule], for the two rules whose wording tells one port from another. */
    private fun ports(rule: CheckupRule, host: CheckupHost): List<Int>? {
        if (rule != CheckupRule.REMOTE_ACCESS && rule != CheckupRule.DATA_SERVICES) return null
        return host.risks.filterKeys { outcome(it) == PortOutcome.Action(rule) }.values.flatten().distinct().sorted()
    }

    private fun address(ip: String): Long = ip.split('.').fold(0L) { sum, part -> sum * 256 + (part.toLongOrNull() ?: 0) }

    private fun tagActions(tags: List<CheckupTag>): List<CheckupAction> {
        fun action(rule: CheckupRule, tags: List<CheckupTag>, value: (CheckupTag) -> String? = { null }): CheckupAction? {
            val first = tags.firstOrNull() ?: return null
            val subjects = tags.map { it.kind }.distinct().map {
                CheckupSubject(it.label, kind = "tag", prints = listOf("kind:${it.code}"), weight = rule.weight.code)
            }
            return CheckupAction(rule.code, rule.weight.code, subjects, value = value(first))
        }
        val watched = tags.filter { it.level == TrackerAssessment.Level.WATCH }
        return listOfNotNull(
            action(CheckupRule.TRACKER_FOLLOWS, tags.filter { it.level == TrackerAssessment.Level.ALERT }.sortedByDescending { it.minutes }) {
                it.minutes.toString()
            },
            action(CheckupRule.TRACKER_LOST, watched.filter { it.separated == true }),
            action(CheckupRule.TRACKER_NEARBY, watched.filter { it.separated == null }) { it.kind.code },
        )
    }

    /** More urgent first, then as in the table. */
    internal val order = compareBy<CheckupAction>(
        { CheckupWeight.of(it.weight)?.ordinal ?: Int.MAX_VALUE },
        { CheckupRule.of(it.rule)?.ordinal ?: Int.MAX_VALUE },
    )

    /** Which of [hosts] were not there when this network was first looked at. Without a baseline nothing is new. */
    private fun newcomers(hosts: List<CheckupHost>, known: CheckupKnownNetwork?): Set<Int> {
        val baseline = known?.baselineAt ?: return emptySet()
        val found = match(hosts.map { it.prints }, known.devices.map { it.prints })
        return hosts.indices.filter { index -> found[index]?.let { known.devices[it].firstSeen > baseline } ?: true }.toSet()
    }

    // Forwardings

    /** Ports that must not be reachable from the internet. 5000 counts only when it is a web page. */
    val dangerousPorts = setOf(
        22, 23, 3283, 3389, 5555, 5900, 7547, 10000,
        21, 139, 445, 548, 2049,
        1883, 3306, 5432, 6379,
        554, 8554,
        80, 81, 443, 3000, 5000, 5001, 8000, 8001, 8008, 8080, 8081, 8123, 8443, 8888, 9000, 9090,
    )

    /** The other ports [PortRisk] knows: open to the internet they are worth a question, not an alarm. */
    val ordinaryPorts = setOf(25, 110, 143, 111, 135, 1900, 49152, 515, 9100)

    /** Plex is made to be reached from outside. */
    private const val PLEX = 32400

    /** The worse of what the rules leading to this host mean; null when none does. */
    fun reach(host: CheckupHost): CheckupRule? {
        val outcomes = host.inbound.map { judge(it, host) }
        return if (CheckupRule.INTERNET_DANGER in outcomes) CheckupRule.INTERNET_DANGER else outcomes.firstOrNull()
    }

    /** The first row of the table that fits. What the port inside is for says more than its number outside. */
    fun judge(rule: PortMapping, host: CheckupHost): CheckupRule {
        val inside = rule.internalPort
        val noAirPlay = { port: Int -> port != 5000 || host.port5000 == Port5000.WEB }
        fun dangerous(port: Int) = port in dangerousPorts && noAirPlay(port)
        val usuallyChecked = DiscoveredPort.commonPorts.any { it.first == inside }
        return when {
            rule.remoteHost != null && rule.remoteHost !in anyone -> CheckupRule.INTERNET_OPEN
            host.kind == DeviceArt.CAMERA || host.hasRtsp -> CheckupRule.INTERNET_DANGER
            !rule.proto.equals("TCP", ignoreCase = true) -> CheckupRule.INTERNET_OPEN
            inside == PLEX -> CheckupRule.INTERNET_OPEN
            usuallyChecked && host.portsScanned && inside !in host.openPorts -> CheckupRule.INTERNET_OPEN
            dangerous(inside) -> CheckupRule.INTERNET_DANGER
            inside in host.webPorts && noAirPlay(inside) -> CheckupRule.INTERNET_DANGER
            dangerous(rule.externalPort) -> CheckupRule.INTERNET_DANGER
            else -> CheckupRule.INTERNET_OPEN
        }
    }

    /** How routers write "any address" in a rule. */
    private val anyone = setOf("", "*", "0.0.0.0")

    // Verdict and list

    private fun isKnown(action: CheckupAction) = CheckupRule.of(action.rule) != null && CheckupWeight.of(action.weight) != null

    /** What is judged and shown: known rules that are not hidden, in order. */
    fun visible(record: CheckupRecord): List<CheckupAction> =
        record.actions.filter { !it.hidden && isKnown(it) }.sortedWith(order)

    /** What is counted as "to fix": tips are not. */
    fun fixes(record: CheckupRecord): List<CheckupAction> = visible(record).filter { it.weight != CheckupWeight.TIP.code }

    fun hidden(record: CheckupRecord): List<CheckupAction> =
        record.actions.filter { it.hidden && isKnown(it) }.sortedWith(order)

    fun verdict(record: CheckupRecord): CheckupVerdict {
        val weights = visible(record).map { it.weight }
        val missed = essential.any { block ->
            !record.isDone(block) && !(block == CheckupBlock.WIFI && record.reason(block) == CheckupReason.WIRED)
        }
        return when {
            CheckupWeight.NOW.code in weights -> CheckupVerdict.ACT
            CheckupWeight.SOON.code in weights -> CheckupVerdict.IMPROVE
            missed -> CheckupVerdict.INCOMPLETE
            else -> CheckupVerdict.CLEAR
        }
    }

    /** Unchecked, they keep the verdict from being "clear". */
    private val essential = listOf(CheckupBlock.WIFI, CheckupBlock.DEVICES, CheckupBlock.CONNECTION, CheckupBlock.DNS)

    private const val LIST_LIMIT = 5

    /** Tips only keep a short list company. */
    private const val TIP_LIMIT = 3

    data class Pick(val shown: List<CheckupAction>, val more: List<CheckupAction>)

    /** What the list shows at once and what waits under "N more". [actions] are the visible ones, in order. */
    fun pick(actions: List<CheckupAction>): Pick {
        val shown = mutableListOf<CheckupAction>()
        val more = mutableListOf<CheckupAction>()
        for (action in actions) {
            val limit = if (action.weight == CheckupWeight.TIP.code) TIP_LIMIT else LIST_LIMIT
            (if (shown.size < limit) shown else more).add(action)
        }
        return Pick(shown, more)
    }

    // Recognising

    fun isStrong(print: String) = !print.startsWith("ip:")

    fun isHardware(print: String) = print.startsWith("mac:")

    private fun isTag(print: String) = print.startsWith("kind:")

    /** What two sets of prints have in common, the surest last. */
    private enum class Likeness { ADDRESS, NAME, NAME_AND_ADDRESS, HARDWARE, HARDWARE_AND_NAME, HARDWARE_AND_ADDRESS }

    /**
     * Null when they are of different devices. Two hardware addresses that differ tell devices of one name apart:
     * cameras of one model share the maker's name. The IP address is enough only when one of the two has nothing else.
     */
    private fun likeness(a: List<String>, b: List<String>): Likeness? {
        val common = a.filter { it in b }
        val addressCommon = common.any { !isStrong(it) }
        val nameCommon = common.any { isStrong(it) && !isHardware(it) }
        return when {
            common.any(::isHardware) -> when {
                addressCommon -> Likeness.HARDWARE_AND_ADDRESS
                nameCommon -> Likeness.HARDWARE_AND_NAME
                else -> Likeness.HARDWARE
            }
            a.any(::isHardware) && b.any(::isHardware) -> null
            nameCommon -> if (addressCommon) Likeness.NAME_AND_ADDRESS else Likeness.NAME
            addressCommon && (a.none(::isStrong) || b.none(::isStrong)) -> Likeness.ADDRESS
            else -> null
        }
    }

    /**
     * Whether two sets of prints may be of one device. Two devices can share a name: where there are several on each
     * side, [match] tells them apart.
     */
    fun isSameDevice(a: List<String>, b: List<String>): Boolean = likeness(a, b) != null

    /** The one of [all] that is this device: the surest match wins. */
    fun indexOf(prints: List<String>, all: List<List<String>>): Int? =
        all.mapIndexedNotNull { index, other -> likeness(prints, other)?.let { index to it } }.maxByOrNull { it.second }?.first

    /** When a name alone is enough to be the known device. */
    enum class Namesakes {
        /** Always: the first one is it, the others are not. */
        FIRST,

        /** When there are known ones for all that have it, whichever is which. */
        ENOUGH,

        /** When only one device has it and only one is known. */
        SINGLE,
    }

    /**
     * For each device [found] on the network at one time, which of [known] it is. A known one is only one of them, so
     * of two with the same name the second is another device; the surest matches go first. Only one hardware address may
     * stand for several: behind a repeater devices share it.
     */
    fun match(found: List<List<String>>, known: List<List<String>>, namesakes: Namesakes = Namesakes.FIRST): List<Int?> {
        val having = HashMap<String, MutableList<Int>>()
        known.forEachIndexed { index, prints -> for (print in prints) having.getOrPut(print) { mutableListOf() }.add(index) }
        // By the known ones in their order.
        val options = found.map { prints ->
            prints.flatMap { having[it].orEmpty() }.distinct().sorted().mapNotNull { index -> likeness(prints, known[index])?.let { index to it } }
        }
        val result = arrayOfNulls<Int>(found.size)
        val takers = HashMap<Int, Int>()
        fun isFree(index: Int, device: Int): Boolean {
            val taker = takers[index] ?: return true
            return found[device].any { isHardware(it) && it in found[taker] }
        }
        for (level in Likeness.entries.reversed()) {
            for (device in found.indices) {
                if (result[device] != null) continue
                val free = options[device].filter { (index, likeness) -> likeness == level && isFree(index, device) }.map { it.first }
                val first = free.firstOrNull() ?: continue
                if (namesakes != Namesakes.FIRST && level == Likeness.NAME) {
                    val rivals = found.indices.count { other -> result[other] == null && (first to level) in options[other] }
                    if (rivals > free.size || (namesakes == Namesakes.SINGLE && free.size > 1)) continue
                }
                result[device] = first
                takers.putIfAbsent(first, device)
            }
        }
        return result.toList()
    }

    /**
     * Whether the device was on the network at [time] or later. One that left does not hide behind another of its name
     * that stayed; one with nothing but an address is whoever has the address now.
     */
    fun isSeen(prints: List<String>, devices: List<CheckupKnownDevice>, time: Long): Boolean {
        val alike = devices.mapNotNull { device -> likeness(prints, device.prints)?.let { it to (device.lastSeen >= time) } }
        val best = alike.maxOfOrNull { it.first } ?: return false
        return alike.any { (likeness, seen) -> likeness == best && seen }
    }

    /** No more devices than this are remembered in one network. */
    const val DEVICE_LIMIT = 500

    /**
     * What a device is known by once it was met as [found]. Names add up; of the addresses, the hardware one too, only
     * the last one is the device's.
     */
    fun prints(known: List<String>, found: List<String>): List<String> {
        val (strong, address) = found.partition(::isStrong)
        return strong + known.filter { isStrong(it) && it !in strong && !(isHardware(it) && strong.any(::isHardware)) } + address
    }

    /** The network's devices after a run that saw [hosts]. */
    fun devices(known: List<CheckupKnownDevice>, hosts: List<CheckupHost>, now: Long): List<CheckupKnownDevice> {
        val list = known.toMutableList()
        val found = match(hosts.map { it.prints }, known.map { it.prints })
        for ((host, index) in hosts.zip(found)) {
            if (index == null) {
                list.add(CheckupKnownDevice(host.prints, now, now))
            } else {
                list[index] = list[index].copy(prints = prints(list[index].prints, host.prints), lastSeen = now)
            }
        }
        return if (list.size <= DEVICE_LIMIT) list else list.sortedByDescending { it.lastSeen }.take(DEVICE_LIMIT)
    }

    // Hiding

    /**
     * Whether what the user hid covers this action: every device of it was hidden, and is no more urgent than it was
     * then. Devices hidden on different days add up. [hosts] are all the devices on the network now, with the problem
     * or not: they tell the hidden one from another of its name. When that cannot be told, the action is shown.
     */
    fun isCovered(
        action: CheckupAction,
        network: CheckupNetwork?,
        hidden: List<CheckupHidden>,
        hosts: List<CheckupHost> = emptyList(),
    ): Boolean {
        val rule = CheckupRule.of(action.rule) ?: return false
        val entries = hidden.filter { it.rule == action.rule && isInScope(it, rule, network) }
        if (action.subjects.isEmpty()) return entries.any { isEnough(it, action.weight) }
        val present = (hosts.map { it.prints } + action.subjects.map { it.prints }).distinct()
        // Tags are told by their kind alone: any number of them is one.
        val covered = entries.map { entry ->
            val devices = split(entry.prints)
            val found = match(present, devices, Namesakes.ENOUGH)
            entry to present.filterIndexed { index, prints ->
                found[index] != null || (prints.any(::isTag) && devices.any { isSameDevice(prints, it) })
            }
        }
        return action.subjects.all { subject ->
            covered.any { (entry, prints) -> isEnough(entry, subject.weight) && subject.prints in prints }
        }
    }

    /** Whether [entry] hides what is as urgent as [weight]. */
    private fun isEnough(entry: CheckupHidden, weight: String): Boolean {
        val kept = CheckupWeight.of(entry.weight) ?: return false
        return CheckupWeight.of(weight)?.let { it >= kept } == true
    }

    /**
     * What was hidden before, with [entry] added. An older one gives way only when [entry] says all it does: the same
     * devices by all they are known by, hidden while no less urgent.
     */
    fun hiding(entry: CheckupHidden, before: List<CheckupHidden>): List<CheckupHidden> {
        val rule = CheckupRule.of(entry.rule)
        val devices = split(entry.prints)
        return before.filterNot { old ->
            old.rule == entry.rule && rule != null && isInScope(old, rule, entry.network) && isEnough(entry, old.weight) &&
                split(old.prints).all { device -> devices.any { it.containsAll(device) } }
        } + entry
    }

    fun isInScope(entry: CheckupHidden, rule: CheckupRule, network: CheckupNetwork?): Boolean =
        rule.hiddenEverywhere || (network != null && entry.network?.isSame(network) == true)

    /** The prints of several devices, one after another, as separate devices: each ends with its address. */
    private fun split(prints: List<String>): List<List<String>> {
        val devices = mutableListOf(mutableListOf<String>())
        for (print in prints) {
            devices.last().add(print)
            if (!isStrong(print)) devices.add(mutableListOf())
        }
        return devices.filter { it.isNotEmpty() }
    }

    // Comparison

    private fun CheckupRecord.isBefore(other: CheckupRecord) = id != other.id && startedAt < other.startedAt

    private fun CheckupRecord.isOfNetwork(other: CheckupRecord) =
        network != null && other.network != null && other.network.isSame(network)

    /**
     * The devices of all the checkups of this network before [current] that were not there during it, for the record to
     * keep: a device that comes back later must not turn "gone" into "fixed". Of all and not of the last one, because
     * that one may be deleted. Null when the network cannot be recognised.
     */
    fun unseen(current: CheckupRecord, all: List<CheckupRecord>, isSeen: (List<String>) -> Boolean): List<List<String>>? {
        if (current.network?.isRecognisable != true) return null
        return all.filter { it.isBefore(current) && it.isOfNetwork(current) }
            .flatMap { it.actions }
            .flatMap { it.subjects }
            .map { it.prints }
            // Tags are not of the network. Told by the print: the rule may be a newer version's.
            .filter { it.none(::isTag) }
            .distinct()
            .filterNot(isSeen)
    }

    /**
     * What changed since the checkups before [current]. For every block it is the last one of this network where the
     * block was checked. Whether a device was on the network during [current] the record says itself; [isSeen] is asked
     * about a record that does not.
     */
    fun compare(current: CheckupRecord, all: List<CheckupRecord>, isSeen: (List<String>) -> Boolean): CheckupComparison {
        val earlier = all.filter { it.isBefore(current) }.sortedByDescending { it.startedAt }
        val wasSeen = current.unseen?.let { unseen -> { prints: List<String> -> prints !in unseen } } ?: isSeen
        var result = CheckupComparison()
        for (block in CheckupBlock.entries) {
            if (block == CheckupBlock.TRACKERS || !current.isDone(block)) continue
            val base = earlier.firstOrNull { old ->
                old.isDone(block) && (
                    block == CheckupBlock.PHONE || old.isOfNetwork(current)
                    )
            } ?: continue
            if (block != CheckupBlock.PHONE) result = result.copy(since = maxOf(result.since ?: 0, base.finishedAt))
            result = compare(block, current, base, wasSeen, result)
        }
        // By the table of the rules, not by the blocks.
        fun List<CheckupChange>.ordered() = sortedBy { it.rule.ordinal }
        return result.copy(fixed = result.fixed.ordered(), new = result.new.ordered(), gone = result.gone.ordered())
    }

    private fun compare(
        block: CheckupBlock,
        current: CheckupRecord,
        base: CheckupRecord,
        isSeen: (List<String>) -> Boolean,
        result: CheckupComparison,
    ): CheckupComparison {
        // Hidden ones still exist: a pair hidden on one side is neither fixed nor new.
        // All their devices take part, whatever the problem: a camera that still has another one is not its neighbour.
        val before = devices(base)
        val after = devices(current)
        val same = after.zip(match(after, before)).toMap()
        val now = pairs(block, current) { prints -> same[prints]?.let { before[it] } ?: prints }
        val then = pairs(block, base) { it }
        val fixed = mutableListOf<CheckupChange>()
        val new = mutableListOf<CheckupChange>()
        val gone = mutableListOf<CheckupChange>()
        fun List<Finding>.hasWorse(pair: Finding) =
            worse(pair.change.rule, pair.change.subject)?.let { rule -> any { it.change.rule == rule && it.isSameDevice(pair) } } == true
        for (pair in then) {
            if (pair.hidden || now.any(pair::isSame)) continue
            when {
                pair.change.subject != null && !isSeen(pair.change.subject.prints) -> gone.add(pair.change)
                // It got worse: that is only new.
                now.hasWorse(pair) -> Unit
                else -> fixed.add(pair.change)
            }
        }
        for (pair in now) {
            if (pair.hidden || pair.change.rule.since > base.rules || then.any(pair::isSame)) continue
            // A dangerous port gave way to an ordinary one: that is only fixed.
            if (!then.hasWorse(pair)) new.add(pair.change)
        }
        return result.copy(fixed = result.fixed + fixed, new = result.new + new, gone = result.gone + gone)
    }

    /**
     * What a finding becomes when it gets worse: the milder one is then not named beside it. A folder open to guests
     * hides the question about the password of the same port, and of no other.
     */
    fun worse(rule: CheckupRule, subject: CheckupSubject?): CheckupRule? = when {
        rule == CheckupRule.INTERNET_OPEN -> CheckupRule.INTERNET_DANGER
        rule == CheckupRule.DATA_SERVICES && subject?.ports.orEmpty().all { it == 139 || it == 445 } -> CheckupRule.GUEST_SHARES
        else -> null
    }

    private fun devices(record: CheckupRecord): List<List<String>> =
        record.actions.flatMap { it.subjects }.map { it.prints }.filter { it.none(::isTag) }.distinct()

    /** A rule and one device it is about: its prints in the older of the two checkups, or its own when it was not there. */
    private class Finding(val change: CheckupChange, val hidden: Boolean, val device: List<String>? = null) {
        fun isSameDevice(other: Finding): Boolean = device == other.device

        fun isSame(other: Finding): Boolean = change.rule == other.change.rule && isSameDevice(other)
    }

    private fun pairs(
        block: CheckupBlock,
        record: CheckupRecord,
        then: (List<String>) -> List<String>,
    ): List<Finding> = record.actions.flatMap { action ->
        val rule = CheckupRule.of(action.rule)
        when {
            rule == null || rule.block != block || rule == CheckupRule.REVIEW_DEVICES -> emptyList()
            action.subjects.isEmpty() -> listOf(Finding(CheckupChange(rule, value = action.value), action.hidden))
            else -> action.subjects.map { Finding(CheckupChange(rule, it, action.value), action.hidden, then(it.prints)) }
        }
    }
}
