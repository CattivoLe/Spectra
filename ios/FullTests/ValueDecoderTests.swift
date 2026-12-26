import Compression
import Foundation
import Testing
@testable import Spectra

struct ValueDecoderTests {
    private typealias Spot = ValueDecoder.Spot

    struct Case: Sendable {
        let value: String, kind: String, steps: String, inside: String
        init(_ value: String, _ kind: String, _ steps: String, _ inside: String) {
            self.value = value; self.kind = kind; self.steps = steps; self.inside = inside
        }
    }

    /// The same table is in Android's `ValueDecoderTest`: the rules are one. The value, its label, the steps down, and how
    /// what is inside begins.
    static let encoded = [
        // Tokens.
        Case("eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIxMjM0NTY3ODkwIiwibmFtZSI6IkRlbW8gVXNlciIsImlhdCI6MTUxNjIzOTAyMiwiZXhwIjoxNTE2MjQyNjIyfQ.AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8", "JWT", "JWT", "{\n  \"sub\": \"1234567890\""),
        Case("eyJhbGciOiAibm9uZSJ9.eyJzdWIiOiIxMjM0NTY3ODkwIiwibmFtZSI6IkRlbW8gVXNlciIsImlhdCI6MTUxNjIzOTAyMiwiZXhwIjoxNTE2MjQyNjIyfQ.", "JWT", "JWT", "{\n  \"sub\": \"1234567890\""),
        Case("\"eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIxMjM0NTY3ODkwIiwibmFtZSI6IkRlbW8gVXNlciIsImlhdCI6MTUxNjIzOTAyMiwiZXhwIjoxNTE2MjQyNjIyfQ.AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8\"", "JWT", "JWT", "{\n  \"sub\": \"1234567890\""),
        Case("eyJhbGciOiAibm9uZSJ9.eyJzdWIiOiIxMjM0NTY3ODkwIiwibmFtZSI6IkRlbW8gVXNlciIsImlhdCI6MTUxNjIzOTAyMiwiZXhwIjoxNTE2MjQyNjIyfQ.eCF-eCF-eCF-", "JWT", "JWT", "{\n  \"sub\""),
        Case("ZXlKaGJHY2lPaUpJVXpJMU5pSXNJblI1Y0NJNklrcFhWQ0o5LmV5SnpkV0lpT2lJeE1qTTBOVFkzT0Rrd0lpd2libUZ0WlNJNklrUmxiVzhnVlhObGNpSXNJbWxoZENJNk1UVXhOakl6T1RBeU1pd2laWGh3SWpveE5URTJNalF5TmpJeWZRLkFBRUNBd1FGQmdjSUNRb0xEQTBPRHhBUkVoTVVGUllYR0JrYUd4d2RIaDg=", "Base64", "Base64 JWT", "{\n  \"sub\""),
        // Text and JSON, both alphabets, with padding and without.
        Case("eyJ1c2VyIjoiZGVtbyIsInBsYW4iOiJmcmVlIiwiaWRzIjpbMSwyLDNdfQ==", "Base64", "Base64", "{\n  \"user\": \"demo\",\n  \"plan\": \"free\",\n  \"ids\": [\n    1,"),
        Case("eyJ1c2VyIjoiZGVtbyIsInBsYW4iOiJmcmVlIiwiaWRzIjpbMSwyLDNdfQ", "Base64", "Base64", "{\n  \"user\""),
        Case("eyJhIjoxfQ==", "Base64", "Base64", "{\n  \"a\": 1\n}"),
        Case("WzEyMzRd", "Base64", "Base64", "[\n  1234\n]"),
        Case("VGhlIHF1aWNrIGJyb3duIGZveCBqdW1wcyBvdmVyIHRoZSBsYXp5IGRvZywgYWdhaW4gYW5kIGFnYWluIGFuZCBhZ2Fpbi4=", "Base64", "Base64", "The quick brown fox jumps over the lazy dog, again and again and again."),
        Case("VGhlIHF1aWNrIGJyb3duIGZveCBqdW1wcyBvdmVyIHRoZSBsYXp5IGRvZywgYWdhaW4gYW5kIGFnYWluIGFuZCBhZ2Fpbi4", "Base64", "Base64", "The quick brown fox jumps over the lazy dog, again and again and again."),
        Case("0J/RgNC40LLQtdGCLCDRjdGC0L4g0L/RgNC+0LLQtdGA0LrQsA==", "Base64", "Base64", "Привет, это проверка"),
        Case("0J_RgNC40LLQtdGCPyDQrdGC0L4g0L_RgNC-0LLQtdGA0LrQsD4-", "Base64", "Base64url", "Привет? Это проверка>>"),
        Case("dXNlcj1kZW1vJmNpdHk9UGFyaXMmcGFnZT0yJnNvcnQ9bmFtZQ==", "Base64", "Base64", "user=demo&city"),
        Case("VGhlIHF1aWNrIGJyb3duIGZveCBqdW1wcyBvdmVyIHRoZSBsYXp5IGRvZywgYWdhaW4gYW5kIGFn\nYWluIGFuZCBhZ2Fpbi5UaGUgcXVpY2sgYnJvd24gZm94IGp1bXBzIG92ZXIgdGhlIGxhenkgZG9n\nLCBhZ2FpbiBhbmQgYWdhaW4gYW5kIGFnYWluLg==\n", "Base64", "Base64", "The quick brown fox jumps over the lazy dog, again and again and again."),
        // Steps under steps.
        Case("eyJxIjoiYT9iPmMifQ%3D%3D", "Base64", "URL Base64", "{\n  \"q\": \"a?b>c\"\n}"),
        Case("eyJ1c2VyIjoiZGVtbyIsInBsYW4iOiJmcmVlIiwiaWRzIjpbMSwyLDNdfSA%253D", "Base64", "URL URL Base64", "{\n  \"user\""),
        Case("VkdobElIRjFhV05ySUdKeWIzZHVJR1p2ZUNCcWRXMXdjeUJ2ZG1WeUlIUm9aU0JzWVhwNUlHUnZaeXdnWVdkaGFXNGdZVzVrSUdGbllXbHVJR0Z1WkNCaFoyRnBiaTQ9", "Base64", "Base64 Base64", "The quick brown fox jumps over the lazy dog, again and again and again."),
        Case("JTdCJTIydXNlciUyMiUzQSUyMmRlbW8lMjIlMkMlMjJwbGFuJTIyJTNBJTIyZnJlZSUyMiUyQyUyMmlkcyUyMiUzQSU1QjElMkMyJTJDMyU1RCU3RA==", "Base64", "Base64 URL", "{\n  \"user\""),
        Case("H4sIAAAAAAACE6tWKi1OLVKyUkpJzc1X0lEqyEnMA/LSilJTgbzMlGIlq2hDHSMd49haANhhPVkrAAAA", "Base64", "Base64 gzip", "{\n  \"user\""),
        Case("eJwLyUhVKCzNTM5WSCrKL89TSMuvUMgqzS0oVsgvSy1SKAFK5yRWVSqk5KfrKCSmJ2bmKSTmpaCz9ACcahk6", "Base64", "Base64 deflate", "The quick brown fox jumps over the lazy dog, again and again and again."),
        Case("sylOzM0psHIsLcnIC0otLE0tLlHwdLFVik9Jzc1XUghLLSrOzM%2BzVTLSM1CyswEptvIsLi5NLbLLKCkpKLbS1y8u0EutSMwtyEnVS87PtdFHVgPhoRpvBwA%3D", "Base64", "URL Base64 deflate", "<samlp:AuthnRequest ID=\"_demo\""),
        // Pictures and plain bytes.
        Case("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC", "Base64", "Base64", "image"),
        Case("data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC", "Base64", "Base64", "image"),
        Case("data:text/plain;base64,c2hvcnQ=", "Base64", "Base64", "short"),
        Case("pU3KGCUwux1tEyze1iN7LtkeP3IfyxlxF0SU1kk8nVw0YL4xIB5p/tqg7ui5mX9cfCmZ/a/lkyU81lSvTfrXFCegrrP+6SMvivIhH57kkcWxCw==", "Base64", "Base64", "bytes"),
    ]

    /// Never labelled. Also the same on Android.
    static let ordinary = [
        // Words, names and paths.
        "password", "applicationName", "international", "NotificationSettings", "XMLHttpRequestUpload", "application/json",
        "images/Backgrounds/Header12", "/usr/local/share/data", "com.example.app", "hello world hello world",
        "ThisIsALongCamelCaseIdentifierName2026", "iPhone16ProMaxDeepBlue256GB", "SCREAMING_SNAKE_CASE_NAME", "kebab-case-name-of-a-thing",
        "Mozilla/5.0", "text/html,application/xhtml+xml", "cloudcapSturdily", "enfesterUnretted",
        // Numbers, hashes and identifiers.
        "1234567890123456", "20261226T101500Z", "1.2.3", "GA1.2.1234567890.1700000000", "10.0.0.1", "fe01ce2a7fbac8fafaed7c982a04e229",
        "89e495e7941cf9e40e6980d14a16bf023ccd4c91", "2a97516c354b68848cdbd8f54a226a0a55b21ed138e207ad6c5cbb9c00aa5aea",
        "2A97516C354B68848CDBD8F54A226A0A55B21ED138E207AD6C5CBB9C00AA5AEA",
        "26c669cd0814ac40e5328752b21c4aa6450d16295e4eec30356a06a911c23983aaebe12d5da38eeebfc1b213be650498df8419194d5a26c7e0a50af156853c79",
        "550e8400-e29b-41d4-a716-446655440000", "550E8400-E29B-41D4-A716-446655440000", "507f1f77bcf86cd799439011", "/gHOKn+6yPr67XyYKgTiKQ==",
        "ieSV55Qc+eQOaYDRSha/AjzNTJE=", "KpdRbDVLaISM29j1SiJqClWyHtE44getbFy7nACqWuo=",
        "3P4QPFyd3R5VGhcOhVNAM6WcXG9Qm4wQHtSJ1wzerdJDbKgyP7TNnjaZzfop/x+0",
        "JsZpzQgUrEDlModSshxKpkUNFileTuwwNWoGqRHCOYOq6+EtXaOO7r/BshO+ZQSY34QZGU1aJsfgpQrxVoU8eQ==",
        "sha256-KpdRbDVLaISM29j1SiJqClWyHtE44getbFy7nACqWuo=", "dQw4w9WgXcQ", "V1StGXR8_Z5jdHi6B-myT", "01ARZ3NDEKTSV4RRFFQ69G5FAV",
        "AKIAIOSFODNN7EXAMPLE", "3kTMd8fJ2nQpX7vL9wZb",
        // Too short, broken, or not what it looks like.
        "", "dGVzdA==", "eyJhbGci", "a.b.c", "abcd.efgh.ijkl",
        "VGhlIHF1aWNrIGJyb3duIGZveCBqdW1wcyBvdmVyIHRoZSBsYXp5IGRvZywgYWdhaW4gYW5kIGFnYWluIGFuZCBhZ2Fpbi4!",
        "eyJ1c2VyIjoiZGVtbyIsInBsYW4iOiJmcmVlIiwiaWRzIjpbMSwyLDNdfQ===", "eyJ1c2VyIjoiZGVtbyIs-_+/YW4iOiJmcmVlIiwiaWRzIjpbMSwyLDNdfQ==", "100%25",
        "hello%20world%20hello", "%E0%A4%A",
        "pU3KGCUwux1tEyze1iN7LtkeP3IfyxlxF0SU1kk8nVw0YL4xIB5p_tqg7ui5mX9cfCmZ_a_lkyU81lSvTfrXFCegrrP-6SMvivIhH57kkcWxCw", "data:image/png;base64,",
        "data:text/plain,hello%20there", "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.bm90IGpzb24.x",
    ]

    private func shown(_ steps: [ValueDecoder.Step]) -> String {
        steps.map { step in
            switch step {
            case .url: "URL"
            case .base64: "Base64"
            case .base64url: "Base64url"
            case .gzip: "gzip"
            case .deflate: "deflate"
            case .jwt: "JWT"
            case .field(let name): "." + name
            }
        }.joined(separator: " ")
    }

    private func inside(_ content: ValueDecoder.Content) -> String {
        switch content {
        case .jwt(let token): token.payload
        case .json(let text, _), .text(let text): text
        case .image: "image"
        case .binary: "bytes"
        }
    }

    private func open(_ value: String, after prior: [ValueDecoder.Step] = [], declared: Bool = false) -> ValueDecoder.Decoded {
        ValueDecoder.open(Spot(name: "x", kind: .base64, value: value, declared: declared), after: prior)
    }

    @Test(arguments: encoded) func encodedValuesAreNamedAndOpened(item: Case) {
        #expect(ValueDecoder.kind(of: item.value)?.rawValue == item.kind)
        let decoded = open(item.value)
        #expect(shown(decoded.steps) == item.steps)
        #expect(inside(decoded.content).hasPrefix(item.inside), "\(inside(decoded.content))")
        #expect(!decoded.cut)
    }

    @Test(arguments: ordinary) func ordinaryValuesAreLeftAlone(value: String) {
        #expect(ValueDecoder.kind(of: value) == nil)
        #expect(ValueDecoder.inValue("x", value, isForm: true).isEmpty)
    }

    /// The same numbers as on Android give the same identifiers.
    @Test func randomIdentifiersAreLeftAlone() {
        var state: UInt64 = 2026
        func next(_ bound: Int) -> Int {
            state = (state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407) & 0x7FFF_FFFF_FFFF_FFFF
            return Int(state >> 33) % bound
        }
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
        var found: [String] = []
        for _ in 0..<20_000 {
            let length = 8 + next(60), alphabet = next(2) == 0 ? 62 : 64
            let value = String((0..<length).map { _ in letters[next(alphabet)] })
            if ValueDecoder.kind(of: value) != nil { found.append(value) }
        }
        #expect(found.isEmpty, "\(found)")
    }

    // MARK: JWT

    private func token(_ header: String, _ payload: String, signature: String = "c2ln") -> String {
        [header, payload].map { Data($0.utf8).base64EncodedString().replacingOccurrences(of: "=", with: "").replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_") }
            .joined(separator: ".") + "." + signature
    }

    private func opened(_ value: String) throws -> ValueDecoder.Token {
        guard case .jwt(let token) = open(value).content else { throw CancellationError() }
        return token
    }

    @Test func aTokensDatesSayWhetherItIsValid() throws {
        let full = try opened(token(#"{"alg":"RS256"}"#, #"{"iat":1000,"nbf":2000,"exp":3000.5}"#))
        #expect(full.issued == 1000 && full.notBefore == 2000 && full.expires == 3000)
        #expect(full.validity(at: 1500) == .notYet)
        #expect(full.validity(at: 2000) == .current)
        #expect(full.validity(at: 3000) == .expired)
        #expect(full.signature == .unchecked)
        #expect(try opened(token(#"{"alg":"RS256"}"#, #"{"sub":"demo"}"#)).validity(at: 1) == .unlimited)
        // Not a number of seconds: no date is made up.
        let odd = try opened(token(#"{"alg":"RS256"}"#, #"{"exp":"3000","iat":1e30,"nbf":-5}"#))
        #expect(odd.expires == nil && odd.issued == nil && odd.notBefore == nil)
    }

    @Test func aTokenWithoutASignatureIsMarked() throws {
        #expect(try opened(token(#"{"alg":"none"}"#, "{}", signature: "")).signature == .algorithmNone)
        #expect(try opened(token(#"{"alg":"None"}"#, "{}")).signature == .algorithmNone)
        #expect(try opened(token(#"{"alg":"HS256"}"#, "{}", signature: "")).signature == .missing)
        // No algorithm, or a payload that is not an object: not a JWT.
        #expect(ValueDecoder.kind(of: token(#"{"typ":"JWT"}"#, #"{"sub":"demo"}"#)) == nil)
        #expect(ValueDecoder.kind(of: token(#"{"alg":"HS256"}"#, #"["demo"]"#)) == nil)
    }

    // MARK: In a request

    private static let jwt = encoded[0].value
    private static let base64 = encoded[5].value

    @Test func headersAndCookiesAreReadByTheirForm() {
        func at(_ name: String, _ value: String) -> [Spot] { ValueDecoder.inHeader(HttpField(name: name, value: value)) }
        let jwt = Self.jwt, base64 = Self.base64
        #expect(at("Authorization", "Bearer " + jwt) == [Spot(name: "Authorization", kind: .jwt, value: jwt)])
        #expect(at("X-Token", jwt) == [Spot(name: "X-Token", kind: .jwt, value: jwt)])
        #expect(at("Authorization", "Bearer 3kTMd8fJ2nQpX7vL9wZb").isEmpty)
        // Basic says itself that it is Base64, however short.
        let basic = at("Authorization", "Basic ZGVtbzpkZW1v")
        #expect(basic == [Spot(name: "Authorization", kind: .base64, value: "ZGVtbzpkZW1v", declared: true)])
        #expect(ValueDecoder.open(basic[0]).content == .text("demo:demo"))
        #expect(at("Cookie", "theme=dark; session=\(jwt); prefs=\(base64); id=3kTMd8fJ2nQpX7vL9wZb")
            == [Spot(name: "session", kind: .jwt, value: jwt), Spot(name: "prefs", kind: .base64, value: base64)])
        #expect(at("Set-Cookie", "prefs=\"\(base64)\"; Path=/; HttpOnly") == [Spot(name: "prefs", kind: .base64, value: base64)])
        #expect(at("Location", "https://app.example/cb?state=\(base64.replacingOccurrences(of: "=", with: "%3D"))#id_token=\(jwt)")
            == [Spot(name: "state", kind: .base64, value: base64), Spot(name: "id_token", kind: .jwt, value: jwt)])
        #expect(at(":path", "/?t=" + jwt).isEmpty)
    }

    @Test func theFieldsOfAnExchangeKeepTheirPlaces() {
        let exchange = TrafficSamples.exchange(
            "POST", "/v1?page=2&token=\(Self.jwt)", request: [("X-Token", Self.jwt)], response: [("X-Id", "42")],
            parameters: [("name", "demo"), ("data", Self.base64), ("json", "{\"deep\":[{\"t\":\"\(Self.jwt)\"}]}")]
        )
        let found = ValueDecoder.inExchange(exchange)
        #expect(found.query.map(\.count) == [0, 1])
        #expect(found.parameters.map { $0.map(\.name) } == [[], ["data"], ["json.deep[0].t"]])
        #expect(found.requestHeaders.map(\.count) == [0, 1] && found.responseHeaders.map(\.count) == [0])
    }

    @Test func aPlusReadAsASpaceIsPutBack() {
        let plus = "0J/RgNC40LLQtdGCLCDRjdGC0L4g0L/RgNC+0LLQtdGA0LrQsA=="
        #expect(ValueDecoder.inValue("q", plus.replacingOccurrences(of: "+", with: " "), isForm: true) == [Spot(name: "q", kind: .base64, value: plus)])
        #expect(ValueDecoder.inValue("q", plus.replacingOccurrences(of: "+", with: " ")).isEmpty)
    }

    @Test func aBodyIsSearchedForItsStrings() {
        func names(_ text: String, _ type: String?) -> [String] {
            ValueDecoder.inBody([UInt8](text.utf8), contentType: type).map { "\($0.name) \($0.kind.rawValue)" }
        }
        let jwt = Self.jwt, base64 = Self.base64
        let json = #"{"id":"3kTMd8fJ2nQpX7vL9wZb","auth":{"access_token":"\#(jwt)"},"items":[1,{"blob":"\#(base64.replacingOccurrences(of: "/", with: "\\/"))"}]}"#
        #expect(names(json, "application/json") == ["auth.access_token JWT", "items[1].blob Base64"])
        #expect(names(")]}',\n" + json, nil).count == 2)
        // Cut half-way: what came before counts.
        #expect(names(String(json.dropLast(30)), "application/json") == ["auth.access_token JWT"])
        #expect(names("a=1&token=" + jwt, "application/x-www-form-urlencoded") == ["token JWT"])
        #expect(names(jwt + "\n", "text/plain") == [" JWT"] && names("\"\(jwt)\"", "application/json") == [" JWT"])
        #expect(names(json, "image/png").isEmpty && names("", nil).isEmpty)
        #expect(ValueDecoder.inBody([0xFF, 0xFE, 0, 1], contentType: nil).isEmpty)
        let many = "[" + Array(repeating: "\"\(jwt)\"", count: 80).joined(separator: ",") + "]"
        #expect(names(many, nil).count == ValueDecoder.spotLimit)
    }

    // MARK: Deeper

    @Test func valuesInsideAValueAreFoundWithThePathToThem() throws {
        let inner = Data(#"{"ctx":{"token":"\#(Self.jwt)"},"plain":"demo"}"#.utf8).base64EncodedString()
        guard case .json(_, let spots) = open(inner).content else { Issue.record("not JSON"); return }
        #expect(spots == [Spot(name: "ctx.token", kind: .jwt, value: Self.jwt)])
        let decoded = ValueDecoder.open(spots[0], after: [.base64, .field("ctx.token")])
        #expect(shown(decoded.steps) == "JWT")
    }

    @Test func thereIsAnEndToTheSteps() {
        var value = "The quick brown fox jumps over the lazy dog"
        for _ in 0..<20 { value = Data(value.utf8).base64EncodedString() }
        #expect(open(value).steps.count == ValueDecoder.maxSteps)
        let prior = [ValueDecoder.Step](repeating: .base64, count: ValueDecoder.maxSteps - 1)
        #expect(open(value, after: prior + [.field("a")]).steps.count == 1)
        #expect(open(Self.jwt, after: prior + [.base64]).steps.isEmpty)
        // At the last step nothing is offered any more.
        guard case .json(_, let spots) = open(Data(#"{"t":"\#(Self.jwt)"}"#.utf8).base64EncodedString(), after: prior).content else { Issue.record("not JSON"); return }
        #expect(spots.isEmpty)
    }

    private func gzip(_ data: Data) -> Data {
        let packed = try! (data as NSData).compressed(using: .zlib) as Data
        return Data([0x1F, 0x8B, 8, 0, 0, 0, 0, 0, 0, 3]) + packed + Data(count: 8)
    }

    @Test func aBombIsStopped() {
        let bomb = gzip(Data(repeating: UInt8(ascii: "a"), count: 50_000_000)).base64EncodedString()
        #expect(bomb.utf8.count < 200_000)
        #expect(ValueDecoder.kind(of: bomb) == .base64)
        let decoded = open(bomb)
        #expect(decoded.cut)
        guard case .text(let text) = decoded.content else { Issue.record("not text"); return }
        #expect(text.utf8.count == ValueDecoder.outputLimit)
        #expect(ValueDecoder.kind(of: String(repeating: "QUJD", count: ValueDecoder.inputLimit / 4 + 1)) == nil)
    }

    @Test func brokenDataNeverFails() {
        // Nested past any reader's stack.
        let deep = String(repeating: "[", count: 200_000)
        #expect(ValueDecoder.inBody([UInt8](deep.utf8), contentType: "application/json").isEmpty)
        #expect(inside(open(Data(deep.utf8).base64EncodedString(), declared: true).content) == deep)
        // A gzip cut short gives what it had.
        let text = (0..<400).map { "line \($0 * 7919) of the demo" }.joined(separator: "\n")
        let half = open(gzip(Data(text.utf8)).prefix(700).base64EncodedString())
        #expect(half.cut && inside(half.content).hasPrefix("line 0 of the demo"))
        for sample in Self.encoded.prefix(12) {
            for length in stride(from: 0, to: sample.value.count, by: 5) {
                _ = open(String(sample.value.prefix(length)), declared: true)
                _ = ValueDecoder.kind(of: String(sample.value.dropFirst(length)))
            }
        }
    }

    @Test func aPastedValueIsOpenedOnRequest() {
        #expect(shown(ValueDecoder.openPasted("Bearer \(Self.jwt)\n")?.steps ?? []) == "JWT")
        // Too short to be named by itself, but a person asked.
        #expect(ValueDecoder.openPasted("dGVzdA==")?.content == .text("test"))
        #expect(ValueDecoder.openPasted(#"{"a":1}"#)?.content == .json("{\n  \"a\": 1\n}", spots: []))
        #expect(ValueDecoder.openPasted("a%20b")?.content == .text("a b"))
        #expect(ValueDecoder.openPasted("just some words here.") == nil && ValueDecoder.openPasted("  ") == nil)
    }

    // MARK: Privacy

    /// The assistant sees a request through `TrafficSecrets`, which does not look inside encoded values: what the decoder
    /// can show must not reach a card, not even as a name.
    @MainActor @Test func whatIsInsideNeverReachesTheAssistant() throws {
        let hidden = Data(#"{"secret_plan":"swordfish","mail":"demo@example.com"}"#.utf8).base64EncodedString()
        let claims = token(#"{"alg":"HS256","kid":"swordfish"}"#, #"{"mail":"demo@example.com","password":"swordfish"}"#)
        let exchange = TrafficSamples.exchange("GET", "/v1/me?state=\(hidden)", status: 500, request: [("Authorization", "Bearer " + claims), ("Cookie", "prefs=" + hidden)],
                                               parameters: [("data", hidden)])
        #expect(ValueDecoder.inExchange(exchange).requestHeaders.flatMap { $0 }.count == 2)
        let flow = TrafficSamples.flow(exchange)
        let context = TrafficCards.Context(session: nil, flows: [flow], bodies: { _, _ in Data(#"{"blob":"\#(hidden)"}"#.utf8) }, recording: false)
        let facts = try #require(TrafficCards.request(flow, 0, context))
        let text = "\(facts) \(CardAction.allCases.map { CardPrompts.user(facts, action: $0) }) \(TrafficSecrets.inExchange(exchange))"
        for value in ["swordfish", "demo@example.com", "secret_plan", hidden, claims] { #expect(!text.contains(value), "\(value)") }
    }
}

struct JSONScanTests {
    @Test func validJSONIsIndentedAsItIs() {
        #expect(JSONScan.read(#"{"b":1.50,"a":[],"c":{},"d":[true,null,"x\/\u00e9"],"e":{"n":-1e5}}"#, pretty: true).pretty == """
        {
          "b": 1.50,
          "a": [],
          "c": {},
          "d": [
            true,
            null,
            "x\\/\\u00e9"
          ],
          "e": {
            "n": -1e5
          }
        }
        """)
    }

    @Test func whatIsNotJSONIsNotComplete() {
        for text in ["", "{", "[1,]", "{\"a\"}", "{\"a\":}", "{a:1}", "[1 2]", "[01]", "[1.]", "[-]", "[tru]", "{\"a\":1}}", "[\"a]", "{\"a\":1,}", "[}", "nope"] {
            #expect(!JSONScan.read(text).complete, "\(text)")
        }
        for text in ["[]", " {\"a\" : 1 } ", "[0,-0.5,1E+9]", "\"x\"", "12", "null"] { #expect(JSONScan.read(text).complete, "\(text)") }
        #expect(!JSONScan.read(String(repeating: "[", count: 65) + String(repeating: "]", count: 65)).complete)
        #expect(JSONScan.read(String(repeating: "[", count: 64) + String(repeating: "]", count: 64)).complete)
    }

    @Test func stringsComeWithTheirPaths() {
        var found: [String] = []
        let scan = JSONScan.read(#"{"a":"1\n\ud83d\ude00","l":[{"b":"2"},["3"]],"n":7}"#) { found.append("\($1())=\($0)"); return true }
        #expect(found == ["a=1\n😀", "l[0].b=2", "l[1][0]=3"])
        #expect(scan.top == ["a": .init(text: "1\n😀", isString: true), "n": .init(text: "7", isString: false)])
    }
}
