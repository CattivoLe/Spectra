package cattivole.spectra.core

/**
 * Why an action matters and how to go about it: English keys of the texts, which are the same on iOS (`CheckupTexts`).
 * A wording for one kind of device, or for one port, is used only when it fits every device of the action.
 */
object CheckupAdvice {
    private const val ROUTER = "Open your router's page or app. The address and password are often on a sticker on the router itself."
    private const val FORWARD = "Look for the list of port forwards. It may also be called virtual servers or NAT. Remove the rule that leads to this device if you do not need it."
    private const val WIFI_PASSWORD = "If nobody at home recognizes it, change the Wi‑Fi password. Your own devices will need the new one to join again."
    private const val UPDATE = "Install updates if the device's page or app offers them."
    private const val ROUTER_UPDATE = "If there is no such setting, look for a router update. If the router belongs to your provider, ask them."
    private const val MOBILE = "Until this is sorted out, use mobile data for passwords and card details, not this Wi‑Fi."
    private const val DNS_ROUTER = "At home, open your router's page and look for the DNS server setting. If there is an address you did not set, switch it back to automatic and change the router's password."
    private const val DNS_PHONE = "Or change DNS on this phone only: look for “Private DNS” in the system settings."
    private const val WIFI_SECURITY = "Look for wireless security. Choose WPA3, or WPA2 if some devices do not support it, and set a password of at least 12 characters."
    private const val LISTEN = "Open Bluetooth in Spectra and keep the app on screen for 10 minutes. It is best to walk around meanwhile."
    private const val SEARCH = "If the tag is still with you, look through your bag, pockets and car. Find on the tag's screen shows when you are getting closer."
    private const val OWN_STRONG = "Set a password of your own that you do not use anywhere else."

    private fun CheckupAction.isAllOf(kind: DeviceArt): Boolean =
        subjects.isNotEmpty() && subjects.all { it.kind == kind.name.lowercase() }

    /** Every device of the action has some of [known] open, and nothing else that led to the rule. */
    private fun CheckupAction.isOnlyPorts(vararg known: Int): Boolean =
        subjects.isNotEmpty() && subjects.all { !it.ports.isNullOrEmpty() && it.ports.all { port -> port in known } }

    /** One or two sentences. */
    fun why(rule: CheckupRule, action: CheckupAction): String = when (rule) {
        CheckupRule.INTERNET_DANGER -> "Anyone on the internet can try to open this device, not only people at home. Doors like this one are where passwords get guessed."
        CheckupRule.ADB -> "Network debugging gives a shell on the device without a password. Turn it off when not in use."
        CheckupRule.TELNET ->
            if (action.isAllOf(DeviceArt.ROUTER)) "Telnet on a router is how most router botnets got in. Turn it off in the router's settings."
            else "Logins cross the network in clear text. Telnet is the first door botnets try, usually with factory passwords."
        CheckupRule.GUEST_SHARES -> "Folders on this device opened without a password. Anyone on the Wi‑Fi can read them."
        CheckupRule.REDIS -> "Redis accepts commands without a password unless it was configured with one."
        CheckupRule.HTTPS_INTERCEPTED -> "The certificates of well-known sites were replaced: something between this phone and the sites can read what you send. This also happens with a filter on a work or school network."
        CheckupRule.DNS_SUBSTITUTED -> "DNS finds a site by its name. Here it sends some sites to someone else's address, so a page may turn out to be a fake."
        CheckupRule.WIFI_OPEN -> "Without a password, anyone nearby can join your network and see your devices."
        CheckupRule.WIFI_WEP -> "WEP is an old kind of protection. Its password can be worked out in minutes with ordinary tools."
        CheckupRule.SCREEN_LOCK_OFF -> "Without a screen lock, whoever picks up this phone can open your mail, photos and accounts."
        CheckupRule.TRACKER_FOLLOWS -> "This tag is away from its owner and has stayed near you. It may be here by accident, or someone may have left it."
        CheckupRule.SUSPICIOUS_DEVICE -> "You marked this device as suspicious, and it is on your network again."
        CheckupRule.NEW_DEVICE -> "This device was not here at the first checkup, and you have not said yet whether you know it."
        CheckupRule.INTERNET_OPEN ->
            if (action.isAllOf(DeviceArt.CONSOLE)) "The router lets connections from the internet through to this console. Online games often need this."
            else "The router lets connections from the internet through to this device. Games, torrents and home servers often open such a door by themselves."
        CheckupRule.PORT_FORWARDS -> "Each forward is a door from the internet into your network. These lead to a device that was not found now."
        CheckupRule.REMOTE_ACCESS -> when {
            action.isOnlyPorts(3389) -> "RDP is constantly tried with guessed passwords. Make sure the account has a strong one."
            action.isOnlyPorts(5900) -> "VNC often runs with a weak password or none, and its traffic is not encrypted."
            action.isOnlyPorts(3283) -> "The Mac can be controlled from the network. Fine if you set it up; otherwise turn off Remote Management."
            action.isOnlyPorts(10000) -> "A server administration panel. Keep it updated and behind a strong password."
            else -> "This device can be controlled over the network. That is fine if you set it up and the password is strong."
        }
        CheckupRule.DATA_SERVICES -> when {
            action.isOnlyPorts(139, 445) -> "Shared folders are reachable from the Wi-Fi. Check that each share asks for a password."
            action.isOnlyPorts(2049) -> "NFS trusts the client's word about who is asking. Anyone on the network can usually mount an unrestricted export."
            action.isOnlyPorts(1883) -> "Smart-home messages pass through here. Many brokers accept connections without a login, which lets anyone read sensors and send commands."
            action.isOnlyPorts(3306, 5432) -> "A database answers on the network. It should listen on localhost only unless other machines need it."
            else -> "This device gives out files or data over the network. Without a password, anyone on the Wi‑Fi can get them."
        }
        CheckupRule.CAMERA -> "The camera's stream is reachable from the Wi-Fi. Many cameras ship with a default password; change it."
        CheckupRule.FTP -> "Passwords and files are sent unencrypted; anyone on the Wi-Fi can read them."
        CheckupRule.TR069 -> "The port an internet provider uses to manage routers. Flaws in it have let worms in; it should not answer on the Wi-Fi."
        CheckupRule.DNS_LOCAL -> "For some sites, this network answers with an address inside your own home. Ad filters do this, and so does a wrong setting."
        CheckupRule.WIFI_WPA1 -> "The first version of WPA is outdated and easier to break than WPA2 and WPA3."
        CheckupRule.TRACKER_LOST -> "The tag says it is away from its owner. Whether it is moving with you becomes clear in about 10 minutes."
        CheckupRule.OLD_PATCH -> "Updates close weak spots that are already known. The older the last one, the more of them stay open."
        CheckupRule.WIFI_OPEN_FOREIGN -> "On a network like this, people nearby can overhear whatever is sent without encryption."
        CheckupRule.USB_DEBUGGING -> "With this on, a computer you have allowed can read and change a lot on the phone."
        CheckupRule.ROUTER_UPNP -> "Any device on the Wi-Fi can ask the router to open a port to the internet, without a login. Turn UPnP off in the router unless a game console or similar needs it."
        CheckupRule.ROUTER_HTTP -> "The router's password crosses the Wi-Fi in the clear when you log in. Use the https address if the router offers one."
        CheckupRule.DNS_INVENTS -> "When you mistype an address, you get your provider's page, often with ads, instead of an error."
        CheckupRule.TRACKER_NEARBY -> "Tags like this usually hang on someone's keys or bag. Time will tell: a neighbour's tag stays behind when you leave."
        CheckupRule.REVIEW_DEVICES -> "This is the first checkup of this network. The devices found now will count as known, so make sure none of them is a stranger's."
    }

    /** Two or three steps, in order. */
    fun steps(rule: CheckupRule, action: CheckupAction, place: CheckupPlace): List<String> = when (rule) {
        CheckupRule.INTERNET_DANGER -> listOf(
            ROUTER,
            FORWARD,
            when {
                action.isAllOf(DeviceArt.CAMERA) -> "To watch the camera from outside, use its maker's app with a password of your own instead of an open port."
                action.isAllOf(DeviceArt.STORAGE) -> "To reach your files from outside, use the maker's remote access or a VPN to your home, with a strong password."
                else -> "If the rule comes back, the device adds it by itself: turn off remote access in its settings."
            },
        )
        CheckupRule.ADB -> listOf(
            "In that device's settings, find the developer options. On a TV box they are usually near the system section.",
            "Turn off debugging over the network. If there is no separate switch, turn off the developer options altogether.",
            "If you did not turn it on, look through the installed apps and remove the ones you do not know.",
        )
        CheckupRule.TELNET ->
            if (action.isAllOf(DeviceArt.ROUTER)) listOf(ROUTER, "Look for management or remote access and turn Telnet off.", ROUTER_UPDATE)
            else listOf(
                "Open the device's page or app and look for Telnet in the network or access settings. Turn it off.",
                OWN_STRONG,
                "If it cannot be turned off, install updates or keep the device on a separate guest network.",
            )
        CheckupRule.GUEST_SHARES -> listOf(
            "In the device's settings, open sharing and see which folders are shared.",
            "Stop sharing the folders nobody needs.",
            if (action.isAllOf(DeviceArt.STORAGE)) "Turn off the guest account and give access only to users with a password."
            else "For the rest, turn off guest access and turn on the password for shared folders.",
        )
        CheckupRule.REDIS -> listOf(
            "If you did not install Redis, find out which program on this device brought it along.",
            "If only this device uses it, let Redis accept connections from the device itself only.",
            "If other devices need it, set a password for it.",
        )
        CheckupRule.HTTPS_INTERCEPTED -> listOf(
            MOBILE,
            "On a work or school network, ask whoever runs it whether this is intended.",
            "At home, look for a filter in the router. On this phone, search the system settings for “certificates” and remove the user ones you did not install.",
        )
        CheckupRule.DNS_SUBSTITUTED -> listOf(
            MOBILE,
            if (place == CheckupPlace.FOREIGN) "Tell whoever runs this network. You cannot fix it from your phone." else DNS_ROUTER,
            DNS_PHONE,
        )
        CheckupRule.WIFI_OPEN -> listOf(
            ROUTER,
            WIFI_SECURITY,
            "Join your devices again with the new password. For guests, turn on a separate guest network if the router has one.",
        )
        CheckupRule.WIFI_WEP -> listOf(
            ROUTER,
            WIFI_SECURITY,
            "If the router offers nothing but WEP, update it. If that does not help, it is time to replace it.",
        )
        CheckupRule.SCREEN_LOCK_OFF -> listOf(
            "In the system settings, find the screen lock. It is usually in the security section.",
            "Choose a PIN of at least six digits or a password, then add your fingerprint or face.",
        )
        CheckupRule.TRACKER_FOLLOWS -> listOf(
            "Walk to another place and check in Spectra whether the tag is still near. In a crowd it may be in someone else's bag.",
            SEARCH,
            "If you find a tag that is not yours and feel uneasy, stay where there are people and contact the police.",
        )
        CheckupRule.SUSPICIOUS_DEVICE -> listOf(
            "If you know it now, change the mark on the device's screen to Trusted.",
            WIFI_PASSWORD,
            "Some routers can also block one device: look at their list of connected devices.",
        )
        CheckupRule.NEW_DEVICE -> listOf(
            "Open the device and look at its name and maker. It may be a new phone, a TV or a guest.",
            "If you know it, mark it as Trusted.",
            WIFI_PASSWORD,
        )
        CheckupRule.INTERNET_OPEN -> listOf(
            "If you use something like that on this device, leave it as it is and hide this action.",
            ROUTER,
            FORWARD,
        )
        CheckupRule.PORT_FORWARDS -> listOf(
            ROUTER,
            "Look for the list of port forwards. It may also be called virtual servers or NAT.",
            "Keep only the rules you set up yourself and still need.",
        )
        CheckupRule.REMOTE_ACCESS -> listOf(
            "If you do not use remote access, turn it off in the device's settings.",
            "If you do, set a strong password of your own for it.",
            UPDATE,
        )
        CheckupRule.DATA_SERVICES -> listOf(
            "In the device's settings, see what it shares: folders, a database or smart home messages.",
            "Turn off what you do not use.",
            "For the rest, turn on sign-in with a password.",
        )
        CheckupRule.CAMERA -> listOf(
            "Open the camera's app or page and find its account or password settings.",
            OWN_STRONG,
            UPDATE,
        )
        CheckupRule.FTP -> listOf(
            "If nobody uses FTP, turn it off in the device's settings. On printers and cameras it is often on from the factory.",
            "If you need it to move files, look for SFTP or shared folders with a password instead.",
        )
        CheckupRule.TR069 -> listOf(
            "Ask your provider whether port 7547 has to be open inside your home network and whether they can close it.",
            "If the router is your own, look for remote management by the provider (TR-069 or CWMP) and turn it off.",
        )
        CheckupRule.DNS_LOCAL -> listOf(
            "If you run an ad filter such as Pi-hole or AdGuard Home, this is expected: hide this action.",
            DNS_ROUTER,
            "Run the checkup again to see whether it is gone.",
        )
        CheckupRule.WIFI_WPA1 -> listOf(
            ROUTER,
            WIFI_SECURITY,
            "If an old device can no longer join, update it or move it to a guest network.",
        )
        CheckupRule.TRACKER_LOST -> listOf(LISTEN, SEARCH)
        CheckupRule.OLD_PATCH -> listOf(
            "In the system settings, search for “update” and install what it offers. There may be a separate Google Play system update.",
            "If there are no updates any more, keep your apps updated and install them only from the store.",
            "When you choose your next phone, look at how long its maker promises updates.",
        )
        CheckupRule.WIFI_OPEN_FOREIGN -> listOf(
            "Use mobile data for passwords, payments and work.",
            "If you have a VPN you trust, turn it on.",
            "When you leave, tell the phone to forget this network so that it does not join by itself.",
        )
        CheckupRule.USB_DEBUGGING -> listOf(
            "In the system settings, open the developer options and turn off USB debugging.",
            "In the same place you can withdraw access from computers you allowed earlier.",
        )
        CheckupRule.ROUTER_UPNP -> listOf(
            ROUTER,
            "Look for UPnP and turn it off. It is usually in the network or advanced settings.",
            "If games or calls get worse after that, turn it back on and hide this action.",
        )
        CheckupRule.ROUTER_HTTP -> listOf(
            "Type https:// before the router's address in the browser.",
            "The browser may warn about the certificate, because routers usually make their own. Go on only if this is your home network and your router's address.",
            "If the page does not open, look in the router for a setting that turns https on.",
        )
        CheckupRule.DNS_INVENTS -> listOf(
            "Choose a DNS service you know and set it in your router: then it works for the whole home.",
            DNS_PHONE,
        )
        CheckupRule.TRACKER_NEARBY -> listOf(
            "If the tag is yours, hide this action.",
            LISTEN,
            SEARCH,
        )
        CheckupRule.REVIEW_DEVICES -> listOf(
            "Open the list and look at the names and makers.",
            "Mark your own as Trusted and strange ones as Suspicious.",
            WIFI_PASSWORD,
        )
    }
}
