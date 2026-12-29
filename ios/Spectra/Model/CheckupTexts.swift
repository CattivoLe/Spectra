import Foundation

/// Every word of the checkup that depends on what was found. The texts are the same on Android, and written out whole:
/// the App Store edition is built only with the strings the sources mention.
enum CheckupTexts {
    // MARK: Verdict, blocks, reasons

    static func verdict(_ verdict: CheckupVerdict) -> String {
        switch verdict {
        case .act: String(localized: "Something needs fixing now")
        case .improve: String(localized: "A few things are worth fixing")
        case .incomplete: String(localized: "No problems found, but not everything was checked")
        case .clear: String(localized: "Nothing to fix")
        }
    }

    static func weight(_ weight: CheckupWeight) -> String {
        switch weight {
        case .now: String(localized: "Now")
        case .soon: String(localized: "Soon")
        case .tip: String(localized: "checkup.weight.tip", defaultValue: "Good to know", comment: "How urgent a finding is: nothing has to be done")
        }
    }

    static func block(_ block: CheckupBlock) -> String {
        switch block {
        case .wifi: String(localized: "Wi‑Fi protection")
        case .devices: String(localized: "Devices on the network")
        case .forwarding: String(localized: "Ports open to the internet")
        case .connection: String(localized: "Internet connection")
        case .dns: String(localized: "Site addresses (DNS)")
        case .trackers: String(localized: "Tracking tags")
        case .phone: String(localized: "The phone itself")
        }
    }

    /// "Not checked: devices, DNS".
    static func inline(_ blocks: [CheckupBlock]) -> String {
        blocks.map { block in
            switch block {
            case .wifi: String(localized: "checkup.block.wifi.inline", defaultValue: "Wi‑Fi protection")
            case .devices: String(localized: "devices")
            case .forwarding: String(localized: "ports open to the internet")
            case .connection: String(localized: "connection")
            case .dns: String(localized: "DNS")
            case .trackers: String(localized: "tracking tags")
            case .phone: String(localized: "the phone itself")
            }
        }.joined(separator: ", ")
    }

    /// What a block cannot see even when it is checked.
    static func notes(_ block: CheckupBlock, isDone: Bool) -> [String] {
        switch block {
        case .forwarding where isDone:
            [String(localized: "Only the forwards the router reports by itself are visible. Ones added by hand may be missing.")]
        case .trackers:
            (isDone ? [String(localized: "Only tags heard during the checkup are visible.")] : [])
                + [String(localized: "AirTags are not recognized on iPhone: iOS hides them from apps. iOS itself warns about an unknown AirTag that travels with you.")]
        default: []
        }
    }

    static func reason(_ reason: CheckupReason) -> String {
        switch reason {
        case .noPermission: String(localized: "No permission")
        case .nameHidden: String(localized: "The system did not share Wi‑Fi details")
        case .noWifi: String(localized: "Not connected to Wi‑Fi")
        case .mobileOnly: String(localized: "Only mobile data is on")
        case .wired: String(localized: "Wired connection")
        case .foreignNetwork: String(localized: "The usual checkup does not scan other people's networks")
        case .ipv6Only: String(localized: "checkup.reason.ipv6Only", defaultValue: "IPv6-only network")
        case .vpn: String(localized: "A VPN is in the way")
        case .noInternet: String(localized: "No internet. The network may be waiting for a sign-in")
        case .captivePortal: String(localized: "The network wants a sign-in")
        case .bluetoothOff: String(localized: "Bluetooth is off")
        case .unsupported: String(localized: "Not supported on this phone")
        case .routerSilent: String(localized: "The router does not report port forwards")
        case .noAnswer: String(localized: "No usable answer")
        case .timedOut: String(localized: "Ran out of time")
        case .networkChanged: String(localized: "The network changed during the checkup")
        case .stopped: String(localized: "You stopped the checkup")
        case .interrupted: String(localized: "The app was in the background")
        }
    }

    /// What another look at one finding came to.
    static func recheck(_ outcome: CheckupRecheck.Outcome, of rule: CheckupRule) -> String {
        switch outcome {
        case .fixed: String(localized: "Fixed")
        case .partly(let fixed, let all): String(localized: "Fixed on \(fixed) of \(all)")
        case .still where CheckupRecheck.byMark.contains(rule): String(localized: "Still on the network. If you know this device, mark it as Trusted.")
        case .still where CheckupRecheck.hidesPassword.contains(rule):
            String(localized: "Still reachable. Spectra cannot see whether there is a password: if you have set one, hide this action.")
        case .still: String(localized: "Still there")
        case .silent: String(localized: "No answer. The device may be off, asleep or no longer on the network.")
        case .otherNetwork: String(localized: "The phone is on another network now")
        case .unchecked(let why): String(localized: "Could not check: \(reason(why))")
        }
    }

    static func title(_ fix: CheckupFix) -> String { title(fix.action) }

    /// Which access to allow, for a block without one.
    static func hint(_ block: CheckupBlock) -> String? {
        switch block {
        case .wifi: String(localized: "Allow precise location in the app's settings: without it the system does not share Wi‑Fi details.")
        case .devices, .forwarding: String(localized: "Allow Local Network in the app's settings: without it devices cannot be found.")
        case .trackers: String(localized: "Allow Bluetooth in the app's settings: without it tags cannot be heard.")
        default: nil
        }
    }

    /// Why the network has no name and what follows. In step with nameless in CheckupWords.kt.
    static func nameless(_ location: CheckupAccess) -> String {
        switch location {
        case .denied, .notAsked: String(localized: "iOS names the network only to apps with precise location, and Spectra does not have it. So Spectra will ask about this network again next time.")
        case .nameOff: String(localized: "The network name is turned off in the app, so Spectra will ask about this network again next time.")
        case .allowed: String(localized: "The system did not name this network, so Spectra will ask again next time.")
        }
    }

    static func step(_ step: CheckupRunner.Step) -> String {
        switch step {
        case .wifi: String(localized: "Looking at the Wi‑Fi")
        case .connection: String(localized: "Checking the connection")
        case .dns: String(localized: "Comparing DNS")
        case .devices: String(localized: "Finding devices")
        case .router: String(localized: "Asking the router")
        case .bluetooth: String(localized: "Listening for Bluetooth")
        }
    }

    // MARK: Actions

    /// "MacBook, NAS and 2 more".
    static func names(_ subjects: [CheckupSubject]) -> String {
        let names = subjects.map(name)
        switch names.count {
        case 0: return ""
        case 1: return names[0]
        case 2: return String(localized: "\(names[0]) and \(names[1])")
        default: return String(localized: "\(names[0]), \(names[1]) and \(names.count - 2) more")
        }
    }

    /// A tag's kind is kept by its code, so it reads in the language of the app.
    static func name(_ subject: CheckupSubject) -> String {
        subject.prints.first.flatMap { tag($0) } ?? subject.name ?? subject.ip ?? ""
    }

    /// A tag by the print of its kind; nil when this version does not know it.
    static func tag(_ print: String) -> String? {
        switch print {
        case "kind:findMy": TrackerAssessment.Kind.findMy.label
        case "kind:findMyDevice": TrackerAssessment.Kind.findMyDevice.label
        case "kind:tile": TrackerAssessment.Kind.tile.label
        case "kind:smartTag": TrackerAssessment.Kind.smartTag.label
        case "kind:chipolo": TrackerAssessment.Kind.chipolo.label
        case "kind:pebblebee": "Pebblebee"
        default: nil
        }
    }

    static func title(_ rule: CheckupRule, _ subjects: [CheckupSubject], value: String?) -> String {
        let names = names(subjects)
        return switch rule {
        case .internetDanger: String(localized: "Close internet access to “\(names)”")
        case .adb: String(localized: "Turn off network debugging on “\(names)”")
        case .telnet: String(localized: "Turn off Telnet on “\(names)”")
        case .guestShares: String(localized: "Put a password on the shared folders of “\(names)”")
        case .redis: String(localized: "Close the Redis database on “\(names)”")
        case .httpsIntercepted: String(localized: "Do not enter passwords on this network: secure connections are being opened")
        case .dnsSubstituted: String(localized: "Change your DNS: site addresses are being replaced")
        case .wifiOpen: String(localized: "Set a Wi‑Fi password")
        case .wifiWep: String(localized: "Change Wi‑Fi security: WEP has long been broken")
        case .screenLockOff: String(localized: "Set a passcode on this phone")
        case .trackerFollows: String(localized: "Check your belongings: a tag has been near you for \(value.flatMap(Int.init) ?? 10) min")
        case .suspiciousDevice: String(localized: "Disconnect “\(names)” from the network")
        case .newDevice: String(localized: "Check the new device “\(names)”")
        case .internetOpen: String(localized: "Check whether “\(names)” needs to be reachable from the internet")
        case .portForwards: String(localized: "Review port forwards in the router")
        case .remoteAccess: String(localized: "Check the remote access password on “\(names)”")
        case .dataServices: String(localized: "Make sure “\(names)” asks for a password before sharing data")
        case .camera: String(localized: "Change the factory password of the camera “\(names)”")
        case .ftp: String(localized: "Replace FTP on “\(names)”: its password is sent in the clear")
        case .tr069: String(localized: "Ask your provider why remote router management is open")
        case .dnsLocal: String(localized: "Check your DNS: some sites lead to an address on your network")
        case .trackerLost: String(localized: "A tag away from its owner is nearby: listen for 10 more minutes")
        case .wifiOpenForeign: String(localized: "Keep sensitive things off this network: it is poorly protected")
        case .routerUpnp: String(localized: "Turn off UPnP in the router unless a console needs it")
        case .routerHttp: String(localized: "Open the router page over https")
        case .dnsInvents: String(localized: "Your provider inserts its own pages; another DNS helps")
        case .trackerNearby: String(localized: "Nearby: \(names). If it is not yours, listen for 10 minutes")
        case .reviewDevices: String(localized: "Look through the devices: are they all yours?")
        // Rules of Android: this app never makes them.
        case .wifiWpa1, .oldPatch, .usbDebugging: ""
        }
    }

    static func title(_ action: CheckupAction) -> String {
        action.knownRule.map { title($0, action.subjects, value: action.value) } ?? ""
    }

    /// Why it matters, in a sentence or two.
    static func why(_ action: CheckupAction) -> String {
        guard let rule = action.knownRule else { return "" }
        let kinds = Set(action.subjects.map(\.kind))
        let ports = Set(action.subjects.flatMap { $0.ports ?? [] })
        /// A text about certain ports fits only when every device has no others.
        func only(_ known: Set<Int>) -> Bool {
            !ports.isEmpty && ports.isSubset(of: known) && action.subjects.allSatisfy { $0.ports?.isEmpty == false }
        }
        switch rule {
        case .internetDanger: return String(localized: "Anyone on the internet can try to open this device, not only people at home. Doors like this one are where passwords get guessed.")
        case .adb: return String(localized: "Network debugging gives a shell on the device without a password. Turn it off when not in use.")
        case .telnet:
            return kinds == ["router"]
                ? String(localized: "Telnet on a router is how most router botnets got in. Turn it off in the router's settings.")
                : String(localized: "Logins cross the network in clear text. Telnet is the first door botnets try, usually with factory passwords.")
        case .guestShares: return String(localized: "Folders on this device opened without a password. Anyone on the Wi‑Fi can read them.")
        case .redis: return String(localized: "Redis accepts commands without a password unless it was configured with one.")
        case .httpsIntercepted: return String(localized: "The certificates of well-known sites were replaced: something between this phone and the sites can read what you send. This also happens with a filter on a work or school network.")
        case .dnsSubstituted: return String(localized: "DNS finds a site by its name. Here it sends some sites to someone else's address, so a page may turn out to be a fake.")
        case .wifiOpen: return String(localized: "Without a password, anyone nearby can join your network and see your devices.")
        case .wifiWep: return String(localized: "WEP is an old kind of protection. Its password can be worked out in minutes with ordinary tools.")
        case .screenLockOff: return String(localized: "Without a screen lock, whoever picks up this phone can open your mail, photos and accounts.")
        case .trackerFollows: return String(localized: "This tag is away from its owner and has stayed near you. It may be here by accident, or someone may have left it.")
        case .suspiciousDevice: return String(localized: "You marked this device as suspicious, and it is on your network again.")
        case .newDevice: return String(localized: "This device was not here at the first checkup, and you have not said yet whether you know it.")
        case .internetOpen:
            return kinds == ["console"]
                ? String(localized: "The router lets connections from the internet through to this console. Online games often need this.")
                : String(localized: "The router lets connections from the internet through to this device. Games, torrents and home servers often open such a door by themselves.")
        case .portForwards: return String(localized: "Each forward is a door from the internet into your network. These lead to a device that was not found now.")
        case .remoteAccess:
            if only([3389]) { return String(localized: "RDP is constantly tried with guessed passwords. Make sure the account has a strong one.") }
            if only([5900]) { return String(localized: "VNC often runs with a weak password or none, and its traffic is not encrypted.") }
            if only([3283]) { return String(localized: "The Mac can be controlled from the network. Fine if you set it up; otherwise turn off Remote Management.") }
            if only([10000]) { return String(localized: "A server administration panel. Keep it updated and behind a strong password.") }
            return String(localized: "This device can be controlled over the network. That is fine if you set it up and the password is strong.")
        case .dataServices:
            if only([139, 445]) { return String(localized: "Shared folders are reachable from the Wi-Fi. Check that each share asks for a password.") }
            if only([2049]) { return String(localized: "NFS trusts the client's word about who is asking. Anyone on the network can usually mount an unrestricted export.") }
            if only([1883]) { return String(localized: "Smart-home messages pass through here. Many brokers accept connections without a login, which lets anyone read sensors and send commands.") }
            if only([3306, 5432]) { return String(localized: "A database answers on the network. It should listen on localhost only unless other machines need it.") }
            return String(localized: "This device gives out files or data over the network. Without a password, anyone on the Wi‑Fi can get them.")
        case .camera: return String(localized: "The camera's stream is reachable from the Wi-Fi. Many cameras ship with a default password; change it.")
        case .ftp: return String(localized: "Passwords and files are sent unencrypted; anyone on the Wi-Fi can read them.")
        case .tr069: return String(localized: "The port an internet provider uses to manage routers. Flaws in it have let worms in; it should not answer on the Wi-Fi.")
        case .dnsLocal: return String(localized: "For some sites, this network answers with an address inside your own home. Ad filters do this, and so does a wrong setting.")
        case .trackerLost: return String(localized: "The tag says it is away from its owner. Whether it is moving with you becomes clear in about 10 minutes.")
        case .wifiOpenForeign: return String(localized: "On a network like this, people nearby can overhear whatever is sent without encryption.")
        case .routerUpnp: return String(localized: "Any device on the Wi-Fi can ask the router to open a port to the internet, without a login. Turn UPnP off in the router unless a game console or similar needs it.")
        case .routerHttp: return String(localized: "The router's password crosses the Wi-Fi in the clear when you log in. Use the https address if the router offers one.")
        case .dnsInvents: return String(localized: "When you mistype an address, you get your provider's page, often with ads, instead of an error.")
        case .trackerNearby: return String(localized: "Tags like this usually hang on someone's keys or bag. Time will tell: a neighbour's tag stays behind when you leave.")
        case .reviewDevices: return String(localized: "This is the first checkup of this network. The devices found now will count as known, so make sure none of them is a stranger's.")
        case .wifiWpa1, .oldPatch, .usbDebugging: return ""
        }
    }

    /// How to fix it: two or three steps.
    static func steps(_ action: CheckupAction, place: CheckupPlace) -> [String] {
        guard let rule = action.knownRule else { return [] }
        let kinds = Set(action.subjects.map(\.kind))
        switch rule {
        case .internetDanger:
            let last = switch kinds {
            case ["camera"]: String(localized: "To watch the camera from outside, use its maker's app with a password of your own instead of an open port.")
            case ["storage"]: String(localized: "To reach your files from outside, use the maker's remote access or a VPN to your home, with a strong password.")
            default: String(localized: "If the rule comes back, the device adds it by itself: turn off remote access in its settings.")
            }
            return [Shared.router, Shared.forward, last]
        case .adb:
            return [
                String(localized: "In that device's settings, find the developer options. On a TV box they are usually near the system section."),
                String(localized: "Turn off debugging over the network. If there is no separate switch, turn off the developer options altogether."),
                String(localized: "If you did not turn it on, look through the installed apps and remove the ones you do not know."),
            ]
        case .telnet where kinds == ["router"]:
            return [Shared.router, String(localized: "Look for management or remote access and turn Telnet off."), Shared.routerUpdate]
        case .telnet:
            return [
                String(localized: "Open the device's page or app and look for Telnet in the network or access settings. Turn it off."),
                Shared.ownStrong,
                String(localized: "If it cannot be turned off, install updates or keep the device on a separate guest network."),
            ]
        case .guestShares:
            return [
                String(localized: "In the device's settings, open sharing and see which folders are shared."),
                String(localized: "Stop sharing the folders nobody needs."),
                kinds == ["storage"]
                    ? String(localized: "Turn off the guest account and give access only to users with a password.")
                    : String(localized: "For the rest, turn off guest access and turn on the password for shared folders."),
            ]
        case .redis:
            return [
                String(localized: "If you did not install Redis, find out which program on this device brought it along."),
                String(localized: "If only this device uses it, let Redis accept connections from the device itself only."),
                String(localized: "If other devices need it, set a password for it."),
            ]
        case .httpsIntercepted:
            return [
                Shared.mobile,
                String(localized: "On a work or school network, ask whoever runs it whether this is intended."),
                String(localized: "At home, look for a filter in the router. On this phone, remove a profile you did not install: Settings → General → VPN & Device Management."),
            ]
        case .dnsSubstituted:
            return [
                Shared.mobile,
                place == .foreign ? String(localized: "Tell whoever runs this network. You cannot fix it from your phone.") : Shared.dnsRouter,
                Shared.dnsPhone,
            ]
        case .wifiOpen:
            return [Shared.router, Shared.wifiSecurity,
                    String(localized: "Join your devices again with the new password. For guests, turn on a separate guest network if the router has one.")]
        case .wifiWep:
            return [Shared.router, Shared.wifiSecurity,
                    String(localized: "If the router offers nothing but WEP, update it. If that does not help, it is time to replace it.")]
        case .screenLockOff:
            return [
                String(localized: "Open Settings → Face ID & Passcode. On a phone with a Home button: Touch ID & Passcode."),
                String(localized: "Turn the passcode on and choose at least six digits."),
            ]
        case .trackerFollows:
            return [
                String(localized: "Walk to another place and check in Spectra whether the tag is still near. In a crowd it may be in someone else's bag."),
                Shared.search,
                String(localized: "If you find a tag that is not yours and feel uneasy, stay where there are people and contact the police."),
            ]
        case .suspiciousDevice:
            return [
                String(localized: "If you know it now, change the mark on the device's screen to Trusted."),
                Shared.wifiPassword,
                String(localized: "Some routers can also block one device: look at their list of connected devices."),
            ]
        case .newDevice:
            return [
                String(localized: "Open the device and look at its name and maker. It may be a new phone, a TV or a guest."),
                String(localized: "If you know it, mark it as Trusted."),
                Shared.wifiPassword,
            ]
        case .internetOpen:
            return [String(localized: "If you use something like that on this device, leave it as it is and hide this action."), Shared.router, Shared.forward]
        case .portForwards:
            return [
                Shared.router,
                String(localized: "Look for the list of port forwards. It may also be called virtual servers or NAT."),
                String(localized: "Keep only the rules you set up yourself and still need."),
            ]
        case .remoteAccess:
            return [
                String(localized: "If you do not use remote access, turn it off in the device's settings."),
                String(localized: "If you do, set a strong password of your own for it."),
                Shared.update,
            ]
        case .dataServices:
            return [
                String(localized: "In the device's settings, see what it shares: folders, a database or smart home messages."),
                String(localized: "Turn off what you do not use."),
                String(localized: "For the rest, turn on sign-in with a password."),
            ]
        case .camera:
            return [String(localized: "Open the camera's app or page and find its account or password settings."), Shared.ownStrong, Shared.update]
        case .ftp:
            return [
                String(localized: "If nobody uses FTP, turn it off in the device's settings. On printers and cameras it is often on from the factory."),
                String(localized: "If you need it to move files, look for SFTP or shared folders with a password instead."),
            ]
        case .tr069:
            return [
                String(localized: "Ask your provider whether port 7547 has to be open inside your home network and whether they can close it."),
                String(localized: "If the router is your own, look for remote management by the provider (TR-069 or CWMP) and turn it off."),
            ]
        case .dnsLocal:
            return [
                String(localized: "If you run an ad filter such as Pi-hole or AdGuard Home, this is expected: hide this action."),
                Shared.dnsRouter,
                String(localized: "Run the checkup again to see whether it is gone."),
            ]
        case .trackerLost: return [Shared.listen, Shared.search]
        case .wifiOpenForeign:
            return [
                String(localized: "Use mobile data for passwords, payments and work."),
                String(localized: "If you have a VPN you trust, turn it on."),
                String(localized: "When you leave, tell the phone to forget this network so that it does not join by itself."),
            ]
        case .routerUpnp:
            return [
                Shared.router,
                String(localized: "Look for UPnP and turn it off. It is usually in the network or advanced settings."),
                String(localized: "If games or calls get worse after that, turn it back on and hide this action."),
            ]
        case .routerHttp:
            return [
                String(localized: "Type https:// before the router's address in the browser."),
                String(localized: "The browser may warn about the certificate, because routers usually make their own. Go on only if this is your home network and your router's address."),
                String(localized: "If the page does not open, look in the router for a setting that turns https on."),
            ]
        case .dnsInvents:
            return [String(localized: "Choose a DNS service you know and set it in your router: then it works for the whole home."), Shared.dnsPhone]
        case .trackerNearby: return [String(localized: "If the tag is yours, hide this action."), Shared.listen, Shared.search]
        case .reviewDevices:
            return [
                String(localized: "Open the list and look at the names and makers."),
                String(localized: "Mark your own as Trusted and strange ones as Suspicious."),
                Shared.wifiPassword,
            ]
        case .wifiWpa1, .oldPatch, .usbDebugging: return []
        }
    }

    /// Steps several rules have in common.
    private enum Shared {
        static var router: String { String(localized: "Open your router's page or app. The address and password are often on a sticker on the router itself.") }
        static var forward: String { String(localized: "Look for the list of port forwards. It may also be called virtual servers or NAT. Remove the rule that leads to this device if you do not need it.") }
        static var wifiPassword: String { String(localized: "If nobody at home recognizes it, change the Wi‑Fi password. Your own devices will need the new one to join again.") }
        static var update: String { String(localized: "Install updates if the device's page or app offers them.") }
        static var routerUpdate: String { String(localized: "If there is no such setting, look for a router update. If the router belongs to your provider, ask them.") }
        static var mobile: String { String(localized: "Until this is sorted out, use mobile data for passwords and card details, not this Wi‑Fi.") }
        static var dnsRouter: String { String(localized: "At home, open your router's page and look for the DNS server setting. If there is an address you did not set, switch it back to automatic and change the router's password.") }
        static var dnsPhone: String { String(localized: "Or change DNS on this phone only: Settings → Wi‑Fi → the “i” next to the network → Configure DNS.") }
        static var wifiSecurity: String { String(localized: "Look for wireless security. Choose WPA3, or WPA2 if some devices do not support it, and set a password of at least 12 characters.") }
        static var listen: String { String(localized: "Open Bluetooth in Spectra and keep the app on screen for 10 minutes. It is best to walk around meanwhile.") }
        static var search: String { String(localized: "If the tag is still with you, look through your bag, pockets and car. Find on the tag's screen shows when you are getting closer.") }
        static var ownStrong: String { String(localized: "Set a password of your own that you do not use anywhere else.") }
    }

    // MARK: Comparison

    /// "Since the last checkup (Dec 12): 1 fixed, 2 new". `day` writes the date in full where the text outlives the day.
    static func comparison(_ comparison: CheckupComparison, day write: (Date) -> String = { shortDay($0) }) -> String {
        guard let since = comparison.since else {
            if comparison.fixed.isEmpty, comparison.new.isEmpty { return String(localized: "First checkup of this network: nothing to compare yet") }
            return String(localized: "First checkup of this network. Apart from it: \(comparison.fixed.count) fixed, \(comparison.new.count) new")
        }
        let date = write(Date(milliseconds: since))
        if comparison.fixed.isEmpty, comparison.new.isEmpty, comparison.gone.isEmpty { return String(localized: "No changes since \(date)") }
        return String(localized: "Since the last checkup (\(date)): \(comparison.fixed.count) fixed, \(comparison.new.count) new")
    }

    /// "Problems: 5 before, 2 left". What cannot be told now is named, so that it is not taken for fixed.
    static func progress(_ progress: CheckupProgress) -> String {
        progress.unknown == 0
            ? String(localized: "Problems: \(progress.found) before, \(progress.left) left")
            : String(localized: "Problems: \(progress.found) before, \(progress.left) left, \(progress.unknown) not checked")
    }

    /// Since when it is counted; nil when all of it is of one checkup.
    static func since(_ progress: CheckupProgress) -> String? {
        progress.since.map { String(localized: "By the checkups of this network since \(shortDay(Date(milliseconds: $0)))") }
    }

    private static func shortDay(_ day: Date) -> String {
        isThisYear(day) ? day.formatted(.dateTime.day().month(.abbreviated)) : day.formatted(date: .abbreviated, time: .omitted)
    }

    /// What was to be done about it says what it was.
    static func title(_ change: CheckupChange) -> String {
        title(change.rule, change.subject.map { [$0] } ?? [], value: nil)
    }

    private static func isThisYear(_ day: Date) -> Bool { Calendar.current.isDate(day, equalTo: .now, toGranularity: .year) }

    // MARK: Past checkups

    /// "Today", "Yesterday", "Saturday, Dec 12", as in History.
    static func day(_ day: Date) -> String {
        if Calendar.current.isDateInToday(day) { return String(localized: "Today") }
        if Calendar.current.isDateInYesterday(day) { return String(localized: "Yesterday") }
        let format = Date.FormatStyle.dateTime.weekday(.wide).day().month()
        return day.formatted(isThisYear(day) ? format : format.year())
    }

    /// "Checkup from December 12. Things may be different now".
    static func note(_ old: Checkup) -> String {
        String(localized: "Checkup from \(noteDay(old.finished)). Things may be different now")
    }

    /// Without the full stop that ends "12 декабря 2025 г.": the sentence has its own.
    static func noteDay(_ day: Date, locale: Locale = .autoupdatingCurrent) -> String {
        let format = Date.FormatStyle.dateTime.day().month(.wide).locale(locale)
        let text = day.formatted(isThisYear(day) ? format : format.year())
        return text.hasSuffix(".") ? String(text.dropLast()) : text
    }

    // MARK: Reminders

    static func period(_ period: CheckupReminder.Period) -> String {
        switch period {
        case .week: String(localized: "Once a week")
        case .month: String(localized: "Once a month")
        case .quarter: String(localized: "Once in three months")
        }
    }

    /// "Once a month, 7:00 PM".
    static func value(_ reminder: CheckupReminder, locale: Locale = .autoupdatingCurrent) -> String {
        String(localized: "\(period(reminder.period)), \(clock(hour: reminder.hour, minute: reminder.minute, locale: locale))")
    }

    /// "Next: January 27, 7:00 PM". Never further than three months, so without the year.
    static func next(_ date: Date, locale: Locale = .autoupdatingCurrent) -> String {
        let day = date.formatted(.dateTime.day().month(.wide).locale(locale))
        let time = Calendar.current.dateComponents([.hour, .minute], from: date)
        let when = String(localized: "\(day), \(clock(hour: time.hour ?? 0, minute: time.minute ?? 0, locale: locale))")
        return String(localized: "Next: \(when)")
    }

    /// With 12 or 24 hours, as the phone is set. On a day of its own, because today this time may not exist.
    private static func clock(hour: Int, minute: Int, locale: Locale) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = .gmt
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter.string(from: Date(timeIntervalSince1970: Double(hour * 3600 + minute * 60)))
    }

    /// Under the title of a reminder. The year is only of another one than that of the day it is shown.
    static func reminder(lastCheckup: Date?, shownOn day: Date, locale: Locale = .autoupdatingCurrent) -> String {
        guard let lastCheckup else { return String(localized: "Check your network and phone") }
        let format = Date.FormatStyle.dateTime.day().month(.wide).locale(locale)
        let isSameYear = Calendar.current.isDate(lastCheckup, equalTo: day, toGranularity: .year)
        return String(localized: "The last one was on \(lastCheckup.formatted(isSameYear ? format : format.year()))")
    }

    // MARK: One checkup

    /// Where it was made.
    static func network(_ checkup: Checkup) -> String {
        if let name = checkup.network?.ssid { return name }
        return switch checkup.knownPlace {
        case .own: String(localized: "Home network")
        case .foreign: String(localized: "Someone else's network")
        case .none: String(localized: "No network")
        }
    }

    /// "Checked 6 of 7 · fixed 2 · new 1". The numbers are those of the result: `comparison` is the same one.
    static func summary(_ checkup: Checkup, _ comparison: CheckupComparison?) -> String {
        var parts = [String(localized: "Checked \(checkup.checkedCount) of \(CheckupBlock.allCases.count)")]
        if let fixed = comparison?.fixed.count, fixed > 0 { parts.append(String(localized: "fixed \(fixed)")) }
        if let new = comparison?.new.count, new > 0 { parts.append(String(localized: "new \(new)")) }
        return parts.joined(separator: " · ")
    }

    /// What is over the devices that were away: an old checkup says nothing about now.
    static func gone(isCurrent: Bool) -> String {
        isCurrent ? String(localized: "Not on the network now") : String(localized: "Not on the network then")
    }

    /// "Today, 7:05 PM", "Dec 12 at 7:05 PM"; the year is only of another one.
    static func time(_ checkup: Checkup, locale: Locale = .autoupdatingCurrent) -> String { time(checkup.finished, locale: locale) }

    static func time(_ day: Date, locale: Locale = .autoupdatingCurrent) -> String {
        let calendar = Calendar.current
        if isThisYear(day), !calendar.isDateInToday(day), !calendar.isDateInYesterday(day) {
            return day.formatted(.dateTime.day().month(.abbreviated).hour().minute().locale(locale))
        }
        return time(day, day: .medium, locale: locale)
    }

    /// "7:05 PM", written as in `time`.
    static func clock(_ checkup: Checkup) -> String { time(checkup.finished, day: .none, locale: .autoupdatingCurrent) }

    private static func time(_ date: Date, day: DateFormatter.Style, locale: Locale) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.dateStyle = day
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        return formatter.string(from: date)
    }
}

/// The checklist: what the system does not tell an app.
enum CheckupChecklist {
    struct Item: Identifiable {
        /// Kept in the file.
        var id: String
        var title: String
        var path: String
    }

    static func items(isPhone: Bool) -> [Item] {
        var items = [
            Item(id: "router.password", title: String(localized: "The router has its own password and current firmware"),
                 path: String(localized: "The router's page or app")),
            Item(id: "ios.updates", title: String(localized: "Automatic updates are on"),
                 path: String(localized: "Settings → General → Software Update")),
        ]
        if isPhone {
            items.append(Item(id: "ios.stolenDevice", title: String(localized: "Stolen Device Protection is on"),
                              path: String(localized: "Settings → Face ID & Passcode")))
        }
        items += [
            Item(id: "ios.findMy", title: String(localized: "Find My is on"), path: String(localized: "Settings → your name → Find My")),
            Item(id: "ios.twoFactor", title: String(localized: "Apple Account uses two-factor authentication"),
                 path: String(localized: "Settings → your name → Sign-In & Security")),
            Item(id: "ios.passwords", title: String(localized: "Passwords recommendations reviewed, passkeys on for important sites"),
                 path: String(localized: "The Passwords app → Security")),
        ]
        return items
    }
}
