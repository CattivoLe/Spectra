import Foundation

/// Opens values written in a code for the wire: a JWT, Base64 and what is inside it. It only reads: nothing is
/// decrypted and no signature is checked. Values are named by strict rules, as an ordinary word, an identifier or a hash
/// called Base64 is worse than a value missed. What it opens is never kept, logged or handed to the assistant:
/// `TrafficSecrets` works on the request as recorded. Port of Android `ValueDecoder`: one table of values in the tests.
nonisolated enum ValueDecoder {
    enum Kind: String, Sendable { case jwt = "JWT", base64 = "Base64" }

    /// A value worth opening, and where it stands: a field, a cookie, a path in JSON. An empty name is the whole of it.
    struct Spot: Hashable, Sendable {
        var name: String
        var kind: Kind
        /// The encoded part alone, without `Bearer` or a cookie's name.
        var value: String
        /// The place itself says it is Base64 (`Basic`), or a person does: no guessing.
        var declared = false
    }

    enum Step: Hashable, Sendable {
        case url, base64, base64url, gzip, deflate, jwt
        /// Into one field of what was opened before; not a decoding.
        case field(String)
    }

    enum Content: Equatable, Sendable {
        case jwt(Token)
        case json(String, spots: [Spot])
        case text(String)
        case image([UInt8])
        case binary([UInt8])
    }

    struct Decoded: Equatable, Sendable {
        var steps: [Step]
        var content: Content
        /// Unpacking stopped at the limit, or the packed data ends too early.
        var cut = false
    }

    struct Token: Equatable, Sendable {
        enum Signature: Sendable { case algorithmNone, missing, unchecked }
        enum Validity: Sendable { case expired, notYet, current, unlimited }
        var header: String
        var payload: String
        var signature: Signature
        /// Seconds since the epoch, as the token has them.
        var issued: Int64?
        var notBefore: Int64?
        var expires: Int64?
        var spots: [Spot]

        func validity(at now: Int64) -> Validity {
            if let expires, expires <= now { return .expired }
            if let notBefore, notBefore > now { return .notYet }
            return expires == nil ? .unlimited : .current
        }
    }

    /// No value longer than the longest body kept.
    static let inputLimit = 4 * 1024 * 1024
    /// The most of a pasted text: a field cannot carry a whole body.
    static let pastedLimit = 100_000
    /// The most one unpacking gives.
    static let outputLimit = 1024 * 1024
    /// As much as recognising a value needs of what is packed in it.
    private static let glimpse = 64 * 1024
    static let maxSteps = 8
    /// How many values of one body are listed, and how many are tried.
    static let spotLimit = 50
    private static let tryLimit = 10_000
    private static let shortest = 8

    // MARK: - Recognising

    /// What `value` is written in, when that is certain.
    static func kind(of value: String) -> Kind? {
        guard value.utf8.count >= shortest, value.utf8.count <= inputLimit else { return nil }
        var text = trimmed(value)
        for _ in 0..<3 {
            if text.utf8.count < shortest { return nil }
            if token(text, spots: false) != nil { return .jwt }
            if let data = dataURL(text) { return data.isEmpty || base64(data) == nil ? nil : .base64 }
            if let raw = base64(text), isTelling(raw) { return .base64 }
            guard let plain = percentDecoded(text) else { return nil }
            text = trimmed(plain)
        }
        return nil
    }

    private struct Raw {
        var bytes: [UInt8]
        var isURL: Bool
        /// Letters and digits, without the padding.
        var length: Int
        var padded: Bool
        var hasPlusAndSlash: Bool
        var mixed: Bool
        var hasDigit: Bool
    }

    /// Reads Base64 or Base64url, with or without padding; line breaks are skipped. Only what an encoder writes passes:
    /// one alphabet, a whole length, no bits left over (`loose` lets those be).
    private static func base64(_ text: String, loose: Bool = false) -> Raw? {
        var out: [UInt8] = []
        out.reserveCapacity(text.utf8.count / 4 * 3 + 3)
        var bits: UInt32 = 0
        var length = 0, padding = 0
        var plus = false, slash = false, url = false, upper = false, lower = false, digit = false
        for c in text.utf8 {
            let six: UInt32
            switch c {
            case UInt8(ascii: "A")...UInt8(ascii: "Z"): six = UInt32(c - 65); upper = true
            case UInt8(ascii: "a")...UInt8(ascii: "z"): six = UInt32(c - 97) + 26; lower = true
            case UInt8(ascii: "0")...UInt8(ascii: "9"): six = UInt32(c - 48) + 52; digit = true
            case UInt8(ascii: "+"): six = 62; plus = true
            case UInt8(ascii: "/"): six = 63; slash = true
            case UInt8(ascii: "-"): six = 62; url = true
            case UInt8(ascii: "_"): six = 63; url = true
            case UInt8(ascii: "="): padding += 1; continue
            case 10, 13: continue
            default: return nil
            }
            if padding > 0 { return nil }
            bits = bits << 6 | six
            length += 1
            if length % 4 == 0 {
                out.append(UInt8(truncatingIfNeeded: bits >> 16)); out.append(UInt8(truncatingIfNeeded: bits >> 8)); out.append(UInt8(truncatingIfNeeded: bits))
                bits = 0
            }
        }
        let rest = length % 4
        if length == 0 || rest == 1 || url && (plus || slash) || padding > 2 || padding > 0 && (length + padding) % 4 != 0 { return nil }
        if rest == 2 {
            if !loose, bits & 0xF != 0 { return nil }
            out.append(UInt8(truncatingIfNeeded: bits >> 4))
        } else if rest == 3 {
            if !loose, bits & 0x3 != 0 { return nil }
            out.append(UInt8(truncatingIfNeeded: bits >> 10)); out.append(UInt8(truncatingIfNeeded: bits >> 2))
        }
        return Raw(bytes: out, isURL: url, length: length, padded: padding > 0, hasPlusAndSlash: plus && slash, mixed: upper && lower, hasDigit: digit)
    }

    /// Whether what came out of the Base64 proves it was Base64. Any word of a fitting length decodes to something.
    private static func isTelling(_ raw: Raw) -> Bool {
        // Any text gives capitals and small letters both; hex, numbers and most words do not have them.
        guard raw.mixed else { return false }
        let bytes = raw.bytes
        let text = strictText(bytes)
        if let text, startsLikeJSON(text) {
            let scan = JSONScan.read(text)
            if scan.complete, scan.isContainer { return true }
        }
        guard raw.length >= 16 else { return false }
        if let text { return isPlausible(text, bytes: bytes.count) }
        if BodyPreview.isImage(bytes, contentType: nil) || unpacked(bytes, cap: glimpse) != nil { return true }
        // Bytes with no meaning of their own: only when long, with a mark no identifier has, and not of a hash's size.
        guard bytes.count >= 40, bytes.count != 48, bytes.count != 64, raw.hasDigit else { return false }
        return raw.padded || raw.length >= 200 && raw.hasPlusAndSlash
    }

    /// Text a person or a program would write, not characters that happen to be printable. The shorter, the stricter.
    private static func isPlausible(_ text: String, bytes: Int) -> Bool {
        var total = 0, plain = 0
        var scripts: Set<UInt32> = []
        var strange = false, foreign = false
        for scalar in text.unicodeScalars {
            total += 1
            if scalar == " " || scalar.properties.isAlphabetic || scalar.properties.numericType != nil {
                plain += 1
                if scalar.value > 127 {
                    foreign = true
                    scripts.insert(scalar.value < 0x250 ? 0 : (0x400..<0x530).contains(scalar.value) ? 4 : scalar.value >> 8)
                }
            } else if scalar.value > 127 {
                foreign = true
                if !(0x2000..<0x2070).contains(scalar.value) { strange = true }
            }
        }
        if bytes >= 40 { return plain * 2 >= total }
        if foreign, strange || scripts.count > 1 || bytes < 18 { return false }
        return plain * 10 >= total * (bytes < 18 ? 9 : 8)
    }

    // MARK: - Opening

    /// Opens `spot` as far as it goes: `url → Base64 → gzip → JSON`. `prior` is how its place was reached.
    static func open(_ spot: Spot, after prior: [Step] = []) -> Decoded {
        var steps: [Step] = []
        var cut = false
        var declared = spot.declared
        let before = prior.count { if case .field = $0 { false } else { true } }
        var hasRoom: Bool { before + steps.count < maxSteps }
        guard spot.value.utf8.count <= inputLimit else { return Decoded(steps: [], content: .text(String(spot.value.prefix(1000))), cut: true) }
        var text = trimmed(spot.value)
        while true {
            if hasRoom, let token = token(text, spots: before + steps.count + 1 < maxSteps) {
                return Decoded(steps: steps + [.jwt], content: .jwt(token), cut: cut)
            }
            if startsLikeJSON(text) {
                var spots = Spots(isOn: hasRoom)
                let scan = JSONScan.read(text, pretty: true) { spots.add($0, at: $1) }
                if scan.complete { return Decoded(steps: steps, content: .json(scan.pretty ?? text, spots: spots.found), cut: cut) }
                // Reading stops at the last value listed: the rest is still JSON.
                if spots.isFull, let pretty = JSONScan.read(text, pretty: true).pretty {
                    return Decoded(steps: steps, content: .json(pretty, spots: spots.found), cut: cut)
                }
            }
            guard hasRoom else { return Decoded(steps: steps, content: .text(text), cut: cut) }
            let data = dataURL(text)
            guard let raw = base64(data ?? text, loose: declared || data != nil), declared || data != nil || isTelling(raw) else {
                guard let plain = percentDecoded(text) else { return Decoded(steps: steps, content: .text(text), cut: cut) }
                steps.append(.url)
                text = trimmed(plain)
                continue
            }
            declared = false
            steps.append(raw.isURL ? .base64url : .base64)
            var bytes = raw.bytes
            while hasRoom, let inner = unpacked(bytes, cap: outputLimit) {
                steps.append(inner.step)
                bytes = inner.bytes
                cut = cut || inner.cut
            }
            if BodyPreview.isImage(bytes, contentType: nil) { return Decoded(steps: steps, content: .image(bytes), cut: cut) }
            guard let inner = strictText(bytes, cut: cut) else { return Decoded(steps: steps, content: .binary(bytes), cut: cut) }
            text = trimmed(inner)
        }
    }

    /// What a person pasted: a value, or a header's worth of it (`Bearer …`). Nil when there is nothing to open.
    static func openPasted(_ text: String) -> Decoded? {
        let value = trimmed(text)
        if value.isEmpty { return nil }
        let bare = credentials(value)?.value ?? value
        var decoded = open(Spot(name: "", kind: .base64, value: bare))
        if decoded.steps.isEmpty, case .text = decoded.content {
            decoded = open(Spot(name: "", kind: .base64, value: bare, declared: true))
        }
        if decoded.steps.isEmpty, case .text = decoded.content { return nil }
        return decoded
    }

    private static func token(_ text: String, spots wantsSpots: Bool) -> Token? {
        guard text.utf8.count >= 20, text.utf8.count <= inputLimit, text.utf8.count(where: { $0 == UInt8(ascii: ".") }) == 2 else { return nil }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard let first = base64(parts[0], loose: true), let head = strictText(first.bytes), startsLikeJSON(head) else { return nil }
        let header = JSONScan.read(head, pretty: true)
        guard header.complete, let algorithm = header.top["alg"], algorithm.isString,
              let second = base64(parts[1], loose: true), let body = strictText(second.bytes), body.first == "{",
              parts[2].isEmpty || base64(parts[2], loose: true) != nil else { return nil }
        var spots = Spots(isOn: wantsSpots)
        _ = JSONScan.read(body) { spots.add($0, at: $1) }
        let payload = JSONScan.read(body, pretty: true)
        guard payload.complete else { return nil }
        func date(_ name: String) -> Int64? {
            guard let field = payload.top[name], !field.isString, let seconds = Double(field.text), (0...253_402_300_799).contains(seconds) else { return nil }
            return Int64(seconds)
        }
        return Token(
            header: header.pretty ?? head, payload: payload.pretty ?? body,
            signature: algorithm.text.lowercased() == "none" ? .algorithmNone : parts[2].isEmpty ? .missing : .unchecked,
            issued: date("iat"), notBefore: date("nbf"), expires: date("exp"), spots: spots.found
        )
    }

    /// gzip and deflate, by what a recording already undoes. Nil when the bytes are neither.
    private static func unpacked(_ bytes: [UInt8], cap: Int) -> (step: Step, bytes: [UInt8], cut: Bool)? {
        guard bytes.count >= 8 else { return nil }
        let isGzip = bytes[0] == 0x1F && bytes[1] == 0x8B && bytes[2] == 8
        let (out, cut) = decodeBody(bytes, headers: [HttpField(name: "Content-Encoding", value: isGzip ? "gzip" : "deflate")], cap: cap)
        // What cannot be unpacked comes back as it was.
        if out.isEmpty || out.prefix(64) == bytes.prefix(64) { return nil }
        if isGzip { return (.gzip, out, cut) }
        // Deflate has no mark of its own (SAML sends it bare): random bytes can start like it, but give no text for long.
        if cut, out.count < cap { return nil }
        guard out.count >= 16, out.count * 2 >= bytes.count, let text = strictText(out, cut: cut), isPlausible(text, bytes: out.count) else { return nil }
        return (.deflate, out, cut)
    }

    // MARK: - In a request

    /// The values of one exchange, field by field, in the order the fields have.
    struct Found: Equatable, Sendable {
        var query: [[Spot]] = []
        var parameters: [[Spot]] = []
        var requestHeaders: [[Spot]] = []
        var responseHeaders: [[Spot]] = []
    }

    static func inExchange(_ exchange: HttpExchange) -> Found {
        Found(
            query: exchange.query.map { inValue($0.name, $0.value, isForm: true) },
            parameters: exchange.parameters.map { inValue($0.name, $0.value, isForm: true) },
            requestHeaders: exchange.requestHeaders.map(inHeader),
            responseHeaders: exchange.responseHeaders.map(inHeader)
        )
    }

    static func inHeader(_ header: HttpField) -> [Spot] {
        let name = header.name.lowercased()
        // HTTP/2 sends the address as a header: its parameters are listed on their own.
        if name.hasPrefix(":") { return [] }
        switch name {
        case "cookie":
            return header.value.split(separator: ";").prefix(100).flatMap { cookie(String($0)) }
        case "set-cookie":
            return cookie(String(header.value.prefix { $0 != ";" }))
        case "location", "referer", "content-location":
            // OAuth hands tokens over after the `#`.
            let parts = header.value.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            return (queryFields(parts[0]) + (parts.count > 1 ? queryFields("?" + parts[1]) : [])).flatMap { inValue($0.name, $0.value, isForm: true) }
        default:
            if let found = credentials(header.value) {
                if found.isBasic { return base64(found.value, loose: true) == nil ? [] : [Spot(name: header.name, kind: .base64, value: found.value, declared: true)] }
                return inValue(header.name, found.value)
            }
            return inValue(header.name, header.value)
        }
    }

    private static func cookie(_ pair: String) -> [Spot] {
        guard let equals = pair.firstIndex(of: "=") else { return [] }
        return inValue(pair[..<equals].trimmingCharacters(in: .whitespaces), String(pair[pair.index(after: equals)...]))
    }

    /// `Bearer x`, `Basic x`: the scheme goes, the value stays.
    private static func credentials(_ value: String) -> (value: String, isBasic: Bool)? {
        let parts = value.split(separator: " ", maxSplits: 1).map(String.init)
        guard parts.count == 2, ["bearer", "basic", "jwt", "token"].contains(parts[0].lowercased()) else { return nil }
        return (parts[1].trimmingCharacters(in: .whitespaces), parts[0].lowercased() == "basic")
    }

    /// `isForm`: a plus sent as it is has been read as a space.
    static func inValue(_ name: String, _ value: String, isForm: Bool = false) -> [Spot] {
        if value.utf8.count > inputLimit { return [] }
        if startsLikeJSON(value) {
            var spots = Spots(isOn: true)
            _ = JSONScan.read(value) { text, path in
                spots.add(text) {
                    let inner = path()
                    return name + (inner.hasPrefix("[") ? "" : ".") + inner
                }
            }
            return spots.found
        }
        if let kind = kind(of: value) { return [Spot(name: name, kind: kind, value: trimmed(value))] }
        guard isForm, value.contains(" ") else { return [] }
        let mended = trimmed(value).replacingOccurrences(of: " ", with: "+")
        return kind(of: mended).map { [Spot(name: name, kind: $0, value: mended)] } ?? []
    }

    /// The strings of a JSON body, the fields of a form, or the whole body when it is one value.
    static func inBody(_ body: [UInt8], contentType: String?) -> [Spot] {
        let type = contentType?.lowercased() ?? ""
        if body.isEmpty || ["image/", "video/", "audio/", "font/"].contains(where: type.hasPrefix) { return [] }
        if type.contains("x-www-form-urlencoded") {
            return Array(formFields(body).flatMap { inValue($0.name, $0.value, isForm: true) }.prefix(spotLimit))
        }
        var text = String(decoding: body, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines.union(["\u{FEFF}"]))
        for guardPrefix in [")]}',", "while(1);"] where text.hasPrefix(guardPrefix) { text = String(text.dropFirst(guardPrefix.count)) }
        if startsLikeJSON(text) || text.hasPrefix("\"") {
            var spots = Spots(isOn: true)
            _ = JSONScan.read(text) { spots.add($0, at: $1) }
            return spots.found
        }
        return kind(of: text).map { [Spot(name: "", kind: $0, value: text)] } ?? []
    }

    /// Collects the values of one JSON text, and stops the reading when there are enough.
    private struct Spots {
        var isOn: Bool
        private(set) var found: [Spot] = []
        private var tried = 0
        var isFull: Bool { found.count >= spotLimit || tried >= tryLimit }

        init(isOn: Bool) { self.isOn = isOn }

        mutating func add(_ value: String, at path: () -> String) -> Bool {
            guard isOn, value.utf8.count >= shortest, !value.utf8.prefix(40).contains(UInt8(ascii: " ")) else { return true }
            tried += 1
            if let kind = kind(of: value) { found.append(Spot(name: path(), kind: kind, value: trimmed(value))) }
            return !isFull
        }
    }

    // MARK: - Text

    private static func trimmed(_ text: String) -> String {
        let plain = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard plain.utf8.count > 2, plain.hasPrefix("\""), plain.hasSuffix("\"") else { return plain }
        return String(plain.dropFirst().dropLast())
    }

    private static func startsLikeJSON(_ text: String) -> Bool {
        let first = text.utf8.first { $0 > 32 }
        return first == UInt8(ascii: "{") || first == UInt8(ascii: "[")
    }

    /// The Base64 of `data:image/png;base64,…`.
    private static func dataURL(_ text: String) -> String? {
        guard text.hasPrefix("data:"), let comma = text.utf8.prefix(200).firstIndex(of: UInt8(ascii: ",")), text[..<comma].hasSuffix(";base64") else { return nil }
        return String(text[text.index(after: comma)...])
    }

    /// The bytes as text when all of them are: valid UTF-8 without control characters. A `cut` one may end inside a character.
    private static func strictText(_ bytes: [UInt8], cut: Bool = false) -> String? {
        var text = String(bytes: bytes, encoding: .utf8)
        if text == nil, cut {
            for less in 1...3 where text == nil && bytes.count > less { text = String(bytes: bytes.dropLast(less), encoding: .utf8) }
        }
        guard var text, !text.isEmpty else { return nil }
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        let isClean = text.unicodeScalars.allSatisfy {
            $0.value >= 32 && !(127..<160).contains($0.value) && $0.value != 0xFFFD || $0 == "\n" || $0 == "\r" || $0 == "\t"
        }
        return isClean ? text : nil
    }

    /// Undoes `%7B`; a plus stays a plus. Nil unless the whole text is written that way: no character a URL cannot have.
    private static func percentDecoded(_ text: String) -> String? {
        let bytes = Array(text.utf8)
        guard bytes.contains(UInt8(ascii: "%")) else { return nil }
        func hex(_ c: UInt8) -> UInt8? { Character(Unicode.Scalar(c)).hexDigitValue.map(UInt8.init) }
        var out: [UInt8] = []
        var i = 0
        while i < bytes.count {
            let c = bytes[i]
            if c <= 32 || c >= 127 || "\"<>\\^`{|}".utf8.contains(c) { return nil }
            if c == UInt8(ascii: "%") {
                guard i + 2 < bytes.count, let high = hex(bytes[i + 1]), let low = hex(bytes[i + 2]) else { return nil }
                out.append(high << 4 | low)
                i += 3
            } else {
                out.append(c)
                i += 1
            }
        }
        return strictText(out)
    }
}
