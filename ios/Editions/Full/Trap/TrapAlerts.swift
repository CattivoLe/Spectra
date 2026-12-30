import Foundation
import UserNotifications

/// Decides when to tell about a guest: soon after the first knock, then not more than once a minute about the same one,
/// unless it goes further than before or tries a password that means something to the person. The system shows the notice at the planned time by itself, so nothing here has to
/// be awake for it. Mirrors TrapAlertPlanner.kt.
nonisolated struct TrapAlertPlanner {
    /// What the guest did since the last notice. Older deeds were told already.
    struct News: Equatable {
        var level: TrapLevel
        var ports: Set<UInt16>
        var users: Set<String> = []
        var finds: Set<TrapFind> = []
    }

    struct Plan: Equatable {
        /// A plan for the same guest replaces the one before.
        var due: Date
        var news: News
    }

    private struct Record {
        var shown: Date?
        var level: TrapLevel?
        var plan: Plan?
        var finds: Set<TrapFind> = []
    }

    /// Long enough for a scan or the client's first words.
    static let gather: TimeInterval = 2
    static let pause: TimeInterval = 60

    private var records: [String: Record] = [:]

    mutating func note(_ guest: String, level: TrapLevel, port: UInt16, users: Set<String> = [], finds: Set<TrapFind> = [], at now: Date) -> Plan {
        var record = records[guest] ?? Record()
        if let plan = record.plan, plan.due <= now {
            record = Record(shown: plan.due, level: max(plan.news.level, record.level ?? .touch), plan: nil, finds: record.finds.union(plan.news.finds))
        }
        var news = record.plan?.news ?? News(level: level, ports: [])
        news.level = max(news.level, level)
        news.ports.insert(port)
        news.users.formUnion(users)
        news.finds.formUnion(finds)
        var due = now.addingTimeInterval(Self.gather)
        if let shown = record.shown, let known = record.level, level <= known, finds.isSubset(of: record.finds) {
            due = max(due, shown.addingTimeInterval(Self.pause))
        }
        if let planned = record.plan?.due { due = min(due, planned) }
        let plan = Plan(due: due, news: news)
        record.plan = plan
        records[guest] = record
        return plan
    }
}

/// The words for guests, on the screen and in the notices.
enum TrapTexts {
    static func title(_ level: TrapLevel) -> String {
        switch level {
        case .touch: String(localized: "Knocked at a port")
        case .talk: String(localized: "Talked to a service")
        case .scan: String(localized: "Scans the ports")
        case .login: String(localized: "Tries to sign in")
        }
    }

    /// What the sensor says through ntfy, in the order it wants them: a guest of each level, a test, and a guest it could
    /// not tell about in time.
    static var ntfyWords: [String] {
        [TrapLevel.touch, .talk, .scan, .login].map { title($0) } + [String(localized: "Test: notices get here"), String(localized: "This was a while ago")]
    }

    static func symbol(_ level: TrapLevel) -> String {
        switch level {
        case .touch: "hand.tap"
        case .talk: "text.bubble"
        case .scan: "dot.viewfinder"
        case .login: "key.fill"
        }
    }

    static func mask(_ mask: TrapMask) -> String {
        switch mask {
        case .storage: String(localized: "Network storage")
        case .camera: String(localized: "Camera")
        case .linux: String(localized: "Linux server")
        }
    }

    static func state(_ status: TrapStatus) -> String {
        switch status.state {
        case .off: String(localized: "Off")
        case .joining: String(localized: "Joining “\(status.ssid)”…")
        case .onGuard: String(localized: "On guard")
        case .noNetwork: String(localized: "“\(status.ssid)” is not in range")
        case .badPassword: String(localized: "“\(status.ssid)” does not accept the password")
        }
    }

    static func service(_ raw: UInt8, port: UInt16) -> String {
        let name = TrapService(rawValue: raw)?.name ?? "TCP"
        return String(localized: "\(name), port \(String(port))")
    }

    static func ports(_ ports: some Sequence<UInt16>) -> String { ports.sorted().map { String($0) }.joined(separator: ", ") }

    static func maker(_ mac: String?) -> String? {
        guard let address = mac.flatMap({ MACAddress(string: $0) }), !address.isRandomized else { return nil }
        return address.manufacturer
    }

    static func title(_ scan: TrapScan) -> String {
        scan.tool.map { String(localized: "This is a scanner: \($0)") } ?? String(localized: "This is a scanner")
    }

    static func explain(_ scan: TrapScan) -> String {
        scan.tool.map { String(localized: "\($0) is a program that looks for devices, their open ports and what answers there. Somebody runs it on this device.") }
            ?? String(localized: "It went through several ports within seconds: so do programs that look for a way in. Some TVs, routers and home apps look around the network like that too.")
    }

    /// What it means that a guest tried this password.
    static func title(_ find: TrapFind) -> String {
        switch find {
        case .bait: String(localized: "The bait was taken")
        case .network: String(localized: "Somebody knows your password")
        }
    }

    static func explain(_ find: TrapFind) -> String {
        switch find {
        case .bait(_, let place): String(localized: "Somebody has read the file you left: \(place).")
        case .network(let ssid): String(localized: "It is the password of the saved network “\(ssid)”.")
        }
    }

    /// Beside the password itself.
    static func mark(_ find: TrapFind) -> String {
        switch find {
        case .bait(_, let place): String(localized: "Your bait: \(place)")
        case .network(let ssid): String(localized: "Your password: network “\(ssid)”")
        }
    }

    /// A bait first: it says more.
    static func sorted(_ finds: some Sequence<TrapFind>) -> [TrapFind] {
        finds.sorted { a, b in
            switch (a, b) {
            case (.bait, .network): true
            case (.network, .bait): false
            default: explain(a) < explain(b)
            }
        }
    }

    static func names(in users: String) -> Set<String> {
        Set(users.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
    }
}

enum TrapNotifier {
    static func askPermission() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }

    /// Shows the notice at the planned time, in place of the one that is waiting or was shown about the same guest.
    static func show(_ plan: TrapAlertPlanner.Plan, visit: TrapVisit, trap: String, name: String? = nil, scan: TrapScan? = nil, now: Date = .now) {
        let content = UNMutableNotificationContent()
        // The password itself is not shown: a notice is seen on a locked phone too.
        let finds = TrapTexts.sorted(plan.news.finds)
        content.title = "\(trap): \(finds.first.map({ TrapTexts.title($0) }) ?? TrapTexts.title(plan.news.level))"
        let who = [name, visit.ip, name == nil ? TrapTexts.maker(visit.mac) : nil].compactMap { $0 }.joined(separator: " · ")
        var lines = finds.map({ TrapTexts.explain($0) }) + [who]
        if let scan { lines.append(TrapTexts.title(scan)) }
        lines.append(plan.news.ports.count == 1
            ? TrapTexts.service(visit.service, port: visit.port)
            : String(localized: "Ports: \(TrapTexts.ports(plan.news.ports))"))
        if !plan.news.users.isEmpty {
            lines.append(String(localized: "Names tried: \(plan.news.users.sorted().joined(separator: ", "))"))
        }
        content.body = lines.joined(separator: "\n")
        content.sound = .default
        content.threadIdentifier = "trap-\(visit.sensor)"
        content.interruptionLevel = .active
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(0.1, plan.due.timeIntervalSince(now)), repeats: false)
        let request = UNNotificationRequest(identifier: "\(NewDeviceNotifier.sensorPrefix)\(visit.sensor)-\(visit.visitor)", content: content, trigger: trigger)
        UNUserNotificationCenter.current().add(request)
    }

    /// Ends a check of the trap. False when the person would not have seen it.
    static func showCheck(of sensor: String, trap: String) async -> Bool {
        let center = UNUserNotificationCenter.current()
        await askPermission()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus != .denied, settings.authorizationStatus != .notDetermined,
              settings.alertSetting == .enabled || settings.lockScreenSetting == .enabled else { return false }
        let content = UNMutableNotificationContent()
        content.title = "\(trap): \(String(localized: "The check went well"))"
        content.body = String(localized: "Notices of this trap reach the phone.")
        content.sound = .default
        content.threadIdentifier = "trap-\(sensor)"
        let request = UNNotificationRequest(identifier: "\(NewDeviceNotifier.sensorPrefix)\(sensor)-check", content: content, trigger: nil)
        do { try await center.add(request) } catch { return false }
        return true
    }

    static func remove(sensor: String) {
        let center = UNUserNotificationCenter.current()
        let prefix = "\(NewDeviceNotifier.sensorPrefix)\(sensor)-"
        Task {
            let waiting = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }
            center.removePendingNotificationRequests(withIdentifiers: waiting)
            let shown = await center.deliveredNotifications().map(\.request.identifier).filter { $0.hasPrefix(prefix) }
            center.removeDeliveredNotifications(withIdentifiers: shown)
        }
    }
}
