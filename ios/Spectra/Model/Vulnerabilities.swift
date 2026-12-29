import Foundation

/// One question to the NVD, the US national vulnerability database: about a device model, by the words of its
/// name, or about a program a device named in a banner, by its version. `label` is both what the user sees and all
/// that goes out: «D-Link DCS-932L», «lighttpd 1.4.35». Never an address, a MAC or a name a person gave.
/// Mirrors Vulnerabilities.kt.
nonisolated struct VulnQuery: Hashable, Codable, Sendable {
    enum Kind: String, Codable, Sendable { case model, software }

    var kind: Kind
    var label: String
    /// The program's name in the NVD's product dictionary, and its version. Software only.
    var product: String?
    var version: String?

    var key: String { "\(kind.rawValue):\(label.lowercased())" }

    /// The request for a page of entries. A model is found by the words of its name in an entry's text; a program
    /// by its version, which the NVD checks against the version ranges of each entry.
    func url(start: Int = 0, page: Int = Vulnerabilities.page) -> URL? {
        var parts = URLComponents(string: Vulnerabilities.endpoint)
        var items: [URLQueryItem]
        switch kind {
        case .model:
            items = [URLQueryItem(name: "keywordSearch", value: label)]
        case .software:
            guard let product, let version else { return nil }
            items = [URLQueryItem(name: "virtualMatchString", value: "cpe:2.3:*:*:\(product):\(version)")]
        }
        items += [URLQueryItem(name: "resultsPerPage", value: String(page)), URLQueryItem(name: "startIndex", value: String(start))]
        parts?.queryItems = items
        return parts?.url
    }
}

/// One entry of the NVD.
nonisolated struct KnownVulnerability: Codable, Equatable, Sendable, Identifiable {
    enum Severity: Int, Codable, Comparable, Sendable {
        case unknown, low, medium, high, critical
        static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    }

    /// «CVE-2023-1389».
    var id: String
    /// The day it was published, «2023-03-15».
    var published: String
    var score: Double?
    var severity: Severity
    /// The day CISA put it on its list of vulnerabilities used in real attacks; nil when it is not on it.
    var exploitedSince: String?
    /// The NVD's own description, in English, cut short.
    var summary: String

    var exploited: Bool { exploitedSince != nil }
    var year: String { String(published.prefix(4)) }
    var page: URL? { URL(string: "https://nvd.nist.gov/vuln/detail/\(id)") }
}

/// What the NVD answered to one question: how many entries there are, and the worst of them.
nonisolated struct VulnAnswer: Codable, Equatable, Sendable {
    var query: VulnQuery
    /// Every entry the NVD has for the question.
    var total: Int
    /// How many of them were read: the oldest hundred and the newest hundred at most.
    var read: Int
    /// Of the entries read: on CISA's list, and rated high or critical.
    var exploited: Int
    var serious: Int
    /// The entries read, the worst first, at most `Vulnerabilities.kept`.
    var items: [KnownVulnerability]
    var askedAt: Date

    var worst: KnownVulnerability? { items.first }
    /// The most urgent of the entries; nil when there is none.
    var weight: CheckupWeight? {
        guard total > 0 else { return nil }
        return DangerScale.vulnerability(serious > 0 ? .high : .low, exploited: exploited > 0, model: query.kind == .model)
    }
}

nonisolated enum Vulnerabilities {
    static let endpoint = "https://services.nvd.nist.gov/rest/json/cves/2.0"
    /// Entries asked for at once; the NVD gives them oldest first.
    static let page = 100
    /// Entries kept of one answer.
    static let kept = 30
    static let summaryLimit = 280
    /// Questions about one device: its model and up to three programs.
    static let perDevice = 4

    // MARK: What to ask

    /// The questions a device's own words allow, the model first. `maker` and `model` are what the scan learned
    /// of the product (never a name a person gave it); `banners` are Server lines of its web, UPnP and RTSP services.
    static func queries(maker: String?, model: String?, banners: [String]) -> [VulnQuery] {
        var found: [VulnQuery] = []
        if let query = modelQuery(maker: maker, model: model) { found.append(query) }
        for banner in banners {
            for query in software(in: banner) where !found.contains(where: { $0.key == query.key }) {
                found.append(query)
            }
        }
        return Array(found.prefix(perDevice))
    }

    /// A model is asked about by the words of its name: every one of them has to be in an entry's text. A name
    /// that is distinctive by itself («DCS-932L», «Archer AX21») goes alone, since entries spell makers in many
    /// ways; a short or plain one («Giga», «AX21») needs the maker's brand in front, and is not asked without it.
    static func modelQuery(maker: String?, model: String?) -> VulnQuery? {
        guard let model else { return nil }
        let words = model.split(whereSeparator: { $0.isWhitespace || "()[]\"',;".contains($0) }).map(String.init)
            // «Archer C7 5.0»: a bare version is not in an entry's text as a word of the name.
            .filter { $0.wholeMatch(of: /(?i)v?\d+(?:\.\d+)+/) == nil }
            .prefix(4)
        let name = words.joined(separator: " ")
        guard name.count >= 3, name.contains(where: \.isLetter) else { return nil }
        let brand = maker.flatMap(brand)
        let distinctive = name.contains(where: \.isNumber) && name.count >= 5
        if let brand, name.range(of: brand, options: .caseInsensitive) != nil { return VulnQuery(kind: .model, label: name) }
        if distinctive { return VulnQuery(kind: .model, label: name) }
        guard let brand else { return nil }
        return VulnQuery(kind: .model, label: "\(brand) \(name)")
    }

    /// Words of a company's registered name that are not its brand.
    private static let companyWords: Set<String> = [
        "inc", "incorporated", "co", "ltd", "limited", "corp", "corporation", "company", "llc", "gmbh", "ag", "sa", "sas", "bv",
        "sia", "plc", "oy", "ab", "srl", "spa", "kk", "pte", "pty", "technologies", "technology", "tech", "electronics",
        "electronic", "international", "intl", "communications", "communication", "digital", "systems", "networks", "trading",
        "group", "holdings", "industries", "industrial", "computer", "computers", "mobile", "devices", "broadband", "smart",
        "com", "the", "of", "branch", "hangzhou", "shenzhen", "zhejiang", "beijing", "shanghai", "guangzhou", "guangdong",
        "dongguan", "nanjing", "suzhou", "xiamen", "taiwan", "china",
    ]

    /// Makers whose registered name is not what entries call them.
    private static let brandNames: [String: String] = [
        "asustek": "ASUS", "mikrotikls": "MikroTik", "routerboard": "MikroTik", "hewlett": "HP", "hon": "Foxconn",
        "tplink": "TP-Link", "dlink": "D-Link",
    ]

    /// The brand in a maker's name: «TP-LINK TECHNOLOGIES CO.,LTD.» is TP-LINK, «Hangzhou Hikvision Digital
    /// Technology» is Hikvision.
    static func brand(_ maker: String) -> String? {
        let words = maker.split(whereSeparator: { $0.isWhitespace || ",.()".contains($0) }).map(String.init)
        guard let first = words.first(where: { !companyWords.contains($0.lowercased()) && $0.contains(where: \.isLetter) }) else { return nil }
        return brandNames[first.lowercased()] ?? (first.count >= 2 ? first : nil)
    }

    /// Programs whose name in a banner is known in the NVD's product dictionary: banner name, lowercased, to
    /// dictionary name. Only these are asked about; a banner's other words («Linux/3.14», «UPnP/1.0») are not.
    static let programs: [String: String] = [
        "lighttpd": "lighttpd", "nginx": "nginx", "apache": "http_server", "microsoft-iis": "internet_information_services",
        "miniupnpd": "miniupnpd", "boa": "boa", "mini_httpd": "mini_httpd", "thttpd": "thttpd",
        "goahead-webs": "goahead", "goahead": "goahead", "goahead-http": "goahead",
        "rompager": "rompager", "allegro-software-rompager": "rompager", "php": "php", "openssl": "openssl",
        "jetty": "jetty", "portable sdk for upnp devices": "libupnp", "gsoap": "gsoap",
        "openresty": "openresty", "miniserv": "webmin",
    ]

    /// The programs a banner names with a version: «Linux/3.14 UPnP/1.0 MiniUPnPd/1.9» gives MiniUPnPd 1.9.
    static func software(in banner: String) -> [VulnQuery] {
        var found: [VulnQuery] = []
        for match in banner.matches(of: /([A-Za-z][A-Za-z0-9_\-]*(?: [A-Za-z][A-Za-z0-9_\-]*)*)[\/(]v?(\d+(?:\.\d+)+[A-Za-z0-9]*)/) {
            let named = String(match.1)
            let version = String(match.2).lowercased()
            // «UPnP/1.0, Portable SDK for UPnP devices/1.6.19»: the whole name first, then its last word.
            let last = named.split(separator: " ").last.map(String.init) ?? named
            guard let (shown, product) = [named, last].lazy.compactMap({ name in programs[name.lowercased()].map { (name, $0) } }).first else { continue }
            let query = VulnQuery(kind: .software, label: "\(shown) \(version)", product: product, version: version)
            if !found.contains(where: { $0.product == product && $0.version == version }) { found.append(query) }
        }
        return found
    }

    // MARK: Reading the answer

    /// One page of the NVD's answer: how many entries there are in all, and the ones on this page as they came.
    static func entries(inJSON data: Data) -> (total: Int, items: [KnownVulnerability])? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let total = root["totalResults"] as? Int,
              let list = root["vulnerabilities"] as? [[String: Any]] else { return nil }
        return (total, list.compactMap { ($0["cve"] as? [String: Any]).flatMap(entry) })
    }

    private static func entry(_ cve: [String: Any]) -> KnownVulnerability? {
        guard let id = cve["id"] as? String, id.hasPrefix("CVE-") else { return nil }
        // A withdrawn entry is not a vulnerability.
        if (cve["vulnStatus"] as? String)?.lowercased() == "rejected" { return nil }
        let texts = cve["descriptions"] as? [[String: Any]] ?? []
        let english = texts.first { $0["lang"] as? String == "en" } ?? texts.first
        var summary = (english?["value"] as? String ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if summary.count > summaryLimit { summary = String(summary.prefix(summaryLimit - 1)) + "…" }
        let rating = rating(cve["metrics"] as? [String: Any] ?? [:])
        return KnownVulnerability(
            id: id, published: String((cve["published"] as? String ?? "").prefix(10)),
            score: rating?.score, severity: rating?.severity ?? .unknown,
            exploitedSince: (cve["cisaExploitAdd"] as? String).flatMap { $0.isEmpty ? nil : $0 },
            summary: summary
        )
    }

    /// The newest kind of CVSS rating an entry has, the NVD's own («Primary») before a vendor's.
    private static func rating(_ metrics: [String: Any]) -> (score: Double, severity: KnownVulnerability.Severity)? {
        for kind in ["cvssMetricV40", "cvssMetricV31", "cvssMetricV30", "cvssMetricV2"] {
            guard let list = metrics[kind] as? [[String: Any]], !list.isEmpty else { continue }
            let chosen = list.first { $0["type"] as? String == "Primary" } ?? list[0]
            guard let data = chosen["cvssData"] as? [String: Any], let score = (data["baseScore"] as? NSNumber)?.doubleValue else { continue }
            // Version 2 keeps the word outside the vector's data and has no «critical».
            let word = (data["baseSeverity"] as? String ?? chosen["baseSeverity"] as? String ?? "").lowercased()
            return (score, severity(word: word, score: score))
        }
        return nil
    }

    static func severity(word: String, score: Double) -> KnownVulnerability.Severity {
        switch word {
        case "critical": .critical
        case "high": .high
        case "medium": .medium
        case "low": .low
        default: score >= 9 ? .critical : score >= 7 ? .high : score >= 4 ? .medium : score > 0 ? .low : .unknown
        }
    }

    /// The worst first: used in real attacks, then by rating, then the newest.
    static func ranked(_ items: [KnownVulnerability]) -> [KnownVulnerability] {
        items.sorted { a, b in
            if a.exploited != b.exploited { return a.exploited }
            if (a.score ?? -1) != (b.score ?? -1) { return (a.score ?? -1) > (b.score ?? -1) }
            if a.published != b.published { return a.published > b.published }
            return a.id > b.id
        }
    }

    /// The answer made of the entries read (one page, or two when the newest are on a later one).
    static func answer(_ query: VulnQuery, total: Int, items: [KnownVulnerability], now: Date) -> VulnAnswer {
        var seen: Set<String> = []
        let unique = items.filter { seen.insert($0.id).inserted }
        return VulnAnswer(
            query: query, total: max(total, unique.count), read: unique.count,
            exploited: unique.filter(\.exploited).count,
            serious: unique.filter { $0.severity >= .high }.count,
            items: Array(ranked(unique).prefix(kept)), askedAt: now
        )
    }

    /// Where the page with the newest entries starts when the first page did not reach them; nil when it did.
    static func lastPageStart(total: Int, read: Int) -> Int? {
        total > read && read > 0 ? max(read, total - page) : nil
    }
}
