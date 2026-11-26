import Foundation
import Testing
@testable import Spectra

/// What the NVD is asked about a device and how its answer is read. The same cases as VulnerabilitiesTest.kt.
@MainActor
struct VulnerabilitiesTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    // MARK: What is asked

    @Test func aDistinctiveModelGoesAlone() {
        #expect(Vulnerabilities.modelQuery(maker: "D-Link Corporation", model: "DCS-932L")?.label == "DCS-932L")
        #expect(Vulnerabilities.modelQuery(maker: nil, model: "Archer AX21")?.label == "Archer AX21")
    }

    @Test func aShortOrPlainModelNeedsItsBrand() {
        #expect(Vulnerabilities.modelQuery(maker: "TP-LINK TECHNOLOGIES CO.,LTD.", model: "AX21")?.label == "TP-LINK AX21")
        #expect(Vulnerabilities.modelQuery(maker: "Google Inc.", model: "Chromecast")?.label == "Google Chromecast")
        #expect(Vulnerabilities.modelQuery(maker: nil, model: "AX21") == nil)
        #expect(Vulnerabilities.modelQuery(maker: nil, model: "Chromecast") == nil)
        // The brand is not said twice.
        #expect(Vulnerabilities.modelQuery(maker: "Keenetic Limited", model: "Keenetic Giga")?.label == "Keenetic Giga")
    }

    @Test func aBareVersionAndPunctuationAreNotWordsOfAModel() {
        #expect(Vulnerabilities.modelQuery(maker: "TP-Link", model: "Archer C7 5.0")?.label == "Archer C7")
        #expect(Vulnerabilities.modelQuery(maker: nil, model: "RT-AC68U (v3.0)")?.label == "RT-AC68U")
        #expect(Vulnerabilities.modelQuery(maker: "ASUS", model: "1.0") == nil)
        #expect(Vulnerabilities.modelQuery(maker: "ASUS", model: nil) == nil)
        // No more than four words go out.
        #expect(Vulnerabilities.modelQuery(maker: nil, model: "Smart TV 4K Series 7 Ultra Edition")?.label == "Smart TV 4K Series")
    }

    @Test func theBrandIsTakenOutOfACompanyName() {
        #expect(Vulnerabilities.brand("TP-LINK TECHNOLOGIES CO.,LTD.") == "TP-LINK")
        #expect(Vulnerabilities.brand("Hangzhou Hikvision Digital Technology Co.,Ltd.") == "Hikvision")
        #expect(Vulnerabilities.brand("ASUSTek COMPUTER INC.") == "ASUS")
        #expect(Vulnerabilities.brand("Zhejiang Dahua Technology Co., Ltd.") == "Dahua")
        #expect(Vulnerabilities.brand("Routerboard.com") == "MikroTik")
        #expect(Vulnerabilities.brand("Co., Ltd.") == nil)
    }

    @Test func onlyKnownProgramsWithAVersionAreAsked() {
        let upnp = Vulnerabilities.software(in: "Linux/3.14 UPnP/1.0 MiniUPnPd/1.9")
        #expect(upnp.map(\.label) == ["MiniUPnPd 1.9"])
        #expect(upnp.first?.product == "miniupnpd")
        #expect(upnp.first?.version == "1.9")
        #expect(Vulnerabilities.software(in: "Apache/2.4.29 (Ubuntu) PHP/5.6.40").map(\.product) == ["http_server", "php"])
        #expect(Vulnerabilities.software(in: "UPnP/1.0, Portable SDK for UPnP devices/1.6.19").map(\.label) == ["Portable SDK for UPnP devices 1.6.19"])
        #expect(Vulnerabilities.software(in: "Boa/0.94.14rc21").first?.version == "0.94.14rc21")
        #expect(Vulnerabilities.software(in: "mini_httpd/1.19 19dec2003").first?.version == "1.19")
        #expect(Vulnerabilities.software(in: "Jetty(9.4.11.v20180605)").first?.version == "9.4.11")
        #expect(Vulnerabilities.software(in: "Microsoft-IIS/7.5").first?.product == "internet_information_services")
        // No version, an unknown program, a protocol: nothing to ask.
        #expect(Vulnerabilities.software(in: "nginx").isEmpty)
        #expect(Vulnerabilities.software(in: "Hikvision-Webs/3.0 Linux/3.14 UPnP/1.0 DLNADOC/1.50").isEmpty)
        #expect(Vulnerabilities.software(in: "lighttpd/1").isEmpty)
    }

    @Test func theModelComesFirstAndNothingIsAskedTwice() {
        let asked = Vulnerabilities.queries(maker: "D-Link", model: "DCS-932L", banners: [
            "lighttpd/1.4.35", "lighttpd/1.4.35", "Linux/2.6 UPnP/1.0 MiniUPnPd/1.9", "PHP/5.6.40", "OpenSSL/1.0.2k",
        ])
        #expect(asked.map(\.label) == ["DCS-932L", "lighttpd 1.4.35", "MiniUPnPd 1.9", "PHP 5.6.40"])
        #expect(Vulnerabilities.queries(maker: nil, model: nil, banners: ["Webs"]).isEmpty)
    }

    @Test func theAddressOfAQuestion() throws {
        let model = try #require(VulnQuery(kind: .model, label: "TP-LINK AX21").url()?.absoluteString)
        #expect(model == "https://services.nvd.nist.gov/rest/json/cves/2.0?keywordSearch=TP-LINK%20AX21&resultsPerPage=100&startIndex=0")
        let program = try #require(VulnQuery(kind: .software, label: "lighttpd 1.4.35", product: "lighttpd", version: "1.4.35").url(start: 100)?.absoluteString)
        #expect(program == "https://services.nvd.nist.gov/rest/json/cves/2.0?virtualMatchString=cpe:2.3:*:*:lighttpd:1.4.35&resultsPerPage=100&startIndex=100")
        #expect(VulnQuery(kind: .software, label: "x").url() == nil)
    }

    @Test func aDeviceIsAskedAboutByItsProductNotByItsOwner() {
        let profile = LANProfile(
            upnp: UPnPIdentity(friendlyName: "Alex's camera", manufacturer: "D-Link", model: "DCS-932L", deviceType: nil, server: "Linux/2.6 UPnP/1.0 MiniUPnPd/1.9"),
            banners: [HTTPBanner(port: 80, secure: false, status: 200, server: "lighttpd/1.4.35", poweredBy: nil, title: "Alex's camera", realm: "home")]
        )
        let device = LANDevice(ipAddress: "192.168.1.20", hostnames: ["alexs-camera"], profile: profile)
        let asked = Vulnerabilities.queries(for: device)
        #expect(asked.map(\.label) == ["DCS-932L", "MiniUPnPd 1.9", "lighttpd 1.4.35"])
        let sent = asked.compactMap { $0.url()?.absoluteString }.joined(separator: " ")
        #expect(!sent.contains("Alex") && !sent.contains("192.168") && !sent.contains("home"))
        // The phone itself is not asked about.
        #expect(Vulnerabilities.queries(for: LANDevice(ipAddress: "192.168.1.5", isLocalDevice: true, profile: profile)).isEmpty)
    }

    // MARK: Reading the answer

    nonisolated static func entry(_ id: String, published: String = "2020-01-02T10:00:00.000", status: String = "Analyzed",
                      metrics: String = "{}", exploited: String? = nil, text: String = "A flaw.") -> String {
        let kev = exploited.map { ", \"cisaExploitAdd\": \"\($0)\"" } ?? ""
        return """
        {"cve": {"id": "\(id)", "published": "\(published)", "vulnStatus": "\(status)"\(kev),
          "descriptions": [{"lang": "es", "value": "Un fallo."}, {"lang": "en", "value": "\(text)"}], "metrics": \(metrics)}}
        """
    }

    nonisolated static func page(total: Int, _ entries: [String]) -> Data {
        Data("{\"resultsPerPage\": \(entries.count), \"startIndex\": 0, \"totalResults\": \(total), \"vulnerabilities\": [\(entries.joined(separator: ","))]}".utf8)
    }

    nonisolated static let v31 = #"{"cvssMetricV31": [{"type": "Secondary", "cvssData": {"baseScore": 5.0, "baseSeverity": "MEDIUM"}}, {"type": "Primary", "cvssData": {"baseScore": 9.8, "baseSeverity": "CRITICAL"}}], "cvssMetricV2": [{"type": "Primary", "cvssData": {"baseScore": 7.5}, "baseSeverity": "HIGH"}]}"#
    nonisolated static let v2 = #"{"cvssMetricV2": [{"type": "Primary", "cvssData": {"baseScore": 3.3}, "baseSeverity": "LOW"}], "ssvcV203": [{"source": "x", "ssvcData": {}}]}"#
    nonisolated static let v40 = #"{"cvssMetricV40": [{"type": "Secondary", "cvssData": {"baseScore": 8.7, "baseSeverity": "HIGH"}}], "cvssMetricV31": [{"type": "Secondary", "cvssData": {"baseScore": 8.8, "baseSeverity": "HIGH"}}]}"#

    @Test func anEntryIsReadWithItsNewestRating() throws {
        let data = Self.page(total: 5, [
            Self.entry("CVE-2019-11072", published: "2019-04-10T22:29:00.267", metrics: Self.v31, text: "lighttpd before 1.4.54\\n has a   signed integer overflow."),
            Self.entry("CVE-2012-4046", metrics: Self.v2),
            Self.entry("CVE-2025-4841", metrics: Self.v40, exploited: "2025-06-01"),
            Self.entry("CVE-2021-0001", status: "Rejected"),
            Self.entry("CVE-2024-37606", metrics: #"{"ssvcV203": [{"source": "x", "ssvcData": {}}]}"#),
        ])
        let read = try #require(Vulnerabilities.entries(inJSON: data))
        #expect(read.total == 5)
        #expect(read.items.map(\.id) == ["CVE-2019-11072", "CVE-2012-4046", "CVE-2025-4841", "CVE-2024-37606"])
        let first = read.items[0]
        #expect(first.score == 9.8)
        #expect(first.severity == .critical)
        #expect(first.published == "2019-04-10")
        #expect(first.year == "2019")
        #expect(first.summary == "lighttpd before 1.4.54 has a signed integer overflow.")
        #expect(!first.exploited)
        #expect(first.page?.absoluteString == "https://nvd.nist.gov/vuln/detail/CVE-2019-11072")
        #expect(read.items[1].severity == .low)
        #expect(read.items[1].score == 3.3)
        #expect(read.items[2].score == 8.7)
        #expect(read.items[2].exploitedSince == "2025-06-01")
        #expect(read.items[3].score == nil)
        #expect(read.items[3].severity == .unknown)
        #expect(Vulnerabilities.entries(inJSON: Data("<html>".utf8)) == nil)
        #expect(Vulnerabilities.entries(inJSON: Data("{}".utf8)) == nil)
    }

    @Test func aLongDescriptionIsCut() throws {
        let read = try #require(Vulnerabilities.entries(inJSON: Self.page(total: 1, [Self.entry("CVE-2020-1", text: String(repeating: "word ", count: 200))])))
        #expect(read.items[0].summary.count == Vulnerabilities.summaryLimit)
        #expect(read.items[0].summary.hasSuffix("…"))
    }

    private func item(_ id: String, _ score: Double?, published: String = "2020-01-01", exploited: Bool = false) -> KnownVulnerability {
        KnownVulnerability(id: id, published: published, score: score,
                           severity: score.map { Vulnerabilities.severity(word: "", score: $0) } ?? .unknown,
                           exploitedSince: exploited ? "2024-01-01" : nil, summary: "A flaw.")
    }

    @Test func theWorstComeFirst() {
        let ranked = Vulnerabilities.ranked([
            item("CVE-1", 9.8), item("CVE-2", 5.0, exploited: true), item("CVE-3", nil), item("CVE-4", 9.8, published: "2024-05-05"), item("CVE-5", 7.0),
        ])
        #expect(ranked.map(\.id) == ["CVE-2", "CVE-4", "CVE-1", "CVE-5", "CVE-3"])
    }

    @Test func anAnswerCountsWhatWasRead() {
        let query = VulnQuery(kind: .model, label: "DCS-932L")
        let many = (0..<40).map { item("CVE-2020-\($0)", $0 < 6 ? 8.0 : 4.0, exploited: $0 == 3) } + [item("CVE-2020-3", 8.0)]
        let answer = Vulnerabilities.answer(query, total: 250, items: many, now: now)
        #expect(answer.total == 250)
        #expect(answer.read == 40)
        #expect(answer.exploited == 1)
        #expect(answer.serious == 6)
        #expect(answer.items.count == Vulnerabilities.kept)
        #expect(answer.worst?.id == "CVE-2020-3")
        // The NVD's count can lag behind a page it has just sent.
        #expect(Vulnerabilities.answer(query, total: 0, items: [item("CVE-1", 1)], now: now).total == 1)
        #expect(Vulnerabilities.severity(word: "", score: 9.0) == .critical)
        #expect(Vulnerabilities.severity(word: "", score: 0) == .unknown)
    }

    @Test func theNewestPageIsReadWhenTheFirstDoesNotReachIt() {
        #expect(Vulnerabilities.lastPageStart(total: 100, read: 100) == nil)
        #expect(Vulnerabilities.lastPageStart(total: 12, read: 12) == nil)
        #expect(Vulnerabilities.lastPageStart(total: 120, read: 100) == 100)
        #expect(Vulnerabilities.lastPageStart(total: 250, read: 100) == 150)
        #expect(Vulnerabilities.lastPageStart(total: 250, read: 0) == nil)
    }

    private final class Asked: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [String] = []
        var urls: [String] { lock.withLock { list } }
        func add(_ url: URL) { lock.withLock { list.append(url.absoluteString) } }
    }

    @Test func aLongAnswerTakesTwoRequests() async throws {
        let asked = Asked()
        let old = (0..<100).map { Self.entry("CVE-2010-\($0)", metrics: Self.v2) }
        let new = [Self.entry("CVE-2026-7", metrics: Self.v31, exploited: "2026-02-02")]
        let answer = try await VulnerabilityLookup.ask(VulnQuery(kind: .model, label: "DCS-932L"), now: now) { url in
            asked.add(url)
            return .success(Self.page(total: 101, url.absoluteString.hasSuffix("startIndex=0") ? old : new))
        }.get()
        #expect(asked.urls.count == 2)
        #expect(asked.urls[1].hasSuffix("startIndex=100"))
        #expect(answer.total == 101)
        #expect(answer.read == 101)
        #expect(answer.worst?.id == "CVE-2026-7")
        #expect(answer.exploited == 1)
    }

    @Test func noAnswerIsAFailureNotAnEmptyResult() async {
        let limited = await VulnerabilityLookup.ask(VulnQuery(kind: .model, label: "DCS-932L")) { _ in .failure(.limited) }
        #expect(limited == .failure(.limited))
        let broken = await VulnerabilityLookup.ask(VulnQuery(kind: .model, label: "DCS-932L")) { _ in .success(Data("Request forbidden".utf8)) }
        #expect(broken == .failure(.unreadable))
    }

    // MARK: The shelf

    @Test func theShelfKeepsAnswersAndAsksOnlyWhatIsMissing() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("vulns-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let model = VulnQuery(kind: .model, label: "DCS-932L")
        let program = VulnQuery(kind: .software, label: "lighttpd 1.4.35", product: "lighttpd", version: "1.4.35")
        let shelf = VulnerabilityShelf(file: file)
        var calls: [String] = []
        let found = Vulnerabilities.answer(model, total: 2, items: [item("CVE-1", 9.8), item("CVE-2", 5)], now: now)
        await shelf.look(up: [model, program], now: now) { query in
            calls.append(query.label)
            return query.kind == .model ? .success(found) : .failure(.limited)
        }
        #expect(calls == ["DCS-932L", "lighttpd 1.4.35"])
        #expect(shelf.answers[model.key]?.total == 2)
        #expect(shelf.answers[program.key] == nil)
        #expect(shelf.failed[program.key] == .limited)
        #expect(shelf.asking.isEmpty)
        // The second time only the unanswered question goes out; «again» asks both.
        await shelf.look(up: [model, program], now: now) { query in
            calls.append(query.label)
            return .success(Vulnerabilities.answer(query, total: 0, items: [], now: self.now))
        }
        #expect(calls.count == 3)
        #expect(shelf.failed[program.key] == nil)
        await shelf.look(up: [model, program], again: true, now: now) { query in
            calls.append(query.label)
            return .failure(.offline)
        }
        #expect(calls.count == 5)
        // A failed second try does not erase what was known.
        #expect(shelf.answers[model.key]?.total == 2)
        // The next launch reads the same answers.
        let reopened = VulnerabilityShelf(file: file)
        #expect(reopened.answers[model.key] == shelf.answers[model.key])
        #expect(reopened.answers[program.key]?.total == 0)
    }

    // MARK: The card

    @Test func aProgramUsedInAttacksIsAnAlarmAndAModelAWarning() {
        let model = VulnQuery(kind: .model, label: "Archer AX21")
        let program = VulnQuery(kind: .software, label: "lighttpd 1.4.35", product: "lighttpd", version: "1.4.35")
        let attacked = [item("CVE-2023-1389", 8.8, exploited: true), item("CVE-2023-2", 6.0)]
        let found = AssistantCards.vulnerabilityFindings([
            Vulnerabilities.answer(model, total: 5, items: attacked, now: now),
            Vulnerabilities.answer(program, total: 3, items: attacked, now: now),
            Vulnerabilities.answer(program, total: 3, items: [item("CVE-2019-11072", 9.8)], now: now),
            Vulnerabilities.answer(program, total: 1, items: [item("CVE-2019-1", 4.0)], now: now),
            Vulnerabilities.answer(model, total: 0, items: [], now: now),
        ])
        #expect(found.map(\.risk) == [.warning, .critical, .warning, .info, .info])
        #expect(found[0].text.contains("CVE-2023-1389") && found[0].text.contains("Archer AX21") && found[0].text.contains("5"))
        #expect(found[2].text.contains("9.8") && found[2].text.contains("CVE-2019-11072"))
        #expect(AssistantCards.vulnerabilityFindings([]).isEmpty)
    }

    @Test func theCardOffersTheLookupUntilItIsAnswered() {
        var snapshot = AssistantSnapshot()
        var host = AssistantSnapshot.Host(ip: "192.168.1.20", name: "camera", portsScanned: true, allPortsScanned: true)
        host.unasked = ["DCS-932L"]
        snapshot.hosts = [host]
        let before = AssistantCards.host(snapshot, ip: "192.168.1.20", now: now)
        #expect(before.steps.contains { $0.tool == "look_up_vulnerabilities" && $0.call.contains("192.168.1.20") })
        #expect(!before.data.contains("NVD"))

        host.unasked = []
        host.vulnerabilities = [Vulnerabilities.answer(VulnQuery(kind: .model, label: "DCS-932L"), total: 12,
                                                       items: [item("CVE-2025-4841", 8.7, published: "2025-05-17")], now: now)]
        snapshot.hosts = [host]
        let after = AssistantCards.host(snapshot, ip: "192.168.1.20", now: now)
        #expect(!after.steps.contains { $0.tool == "look_up_vulnerabilities" })
        #expect(after.findings.contains { $0.risk == .warning && $0.text.contains("DCS-932L") })
        #expect(after.data.contains("Model \"DCS-932L\", entries that name it: 12 entries, 1 of them read"))
        #expect(after.data.contains("CVE-2025-4841 (8.7, 2025): A flaw."))
        #expect(after.data.contains("depends on its firmware version"))
    }
}
