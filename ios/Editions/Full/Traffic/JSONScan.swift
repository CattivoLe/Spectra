import Foundation

/// Reads JSON once from start to end: whether it is whole and valid, its text indented with every value and the order of
/// the fields kept as they were, the plain fields of the top object, and every string with the path to it. No recursion
/// and hard limits: the text comes from the network. Port of Android `JsonScan`.
nonisolated struct JSONScan {
    /// A plain value of the top object, as written: a string is unescaped, a number is not read.
    struct Scalar: Equatable { var text: String; var isString: Bool }

    static let maxDepth = 64
    /// Indenting can blow a small text up: past this the text is shown as it came.
    static let prettyLimit = 4 * 1024 * 1024

    private(set) var complete = false
    /// An object or a list, not a bare string or number.
    private(set) var isContainer = false
    /// Nil unless asked for, and when the text is not whole or grew too long.
    private(set) var pretty: String?
    private(set) var top: [String: Scalar] = [:]

    private struct Frame {
        var isObject: Bool
        var key = ""
        var index = 0
        var isEmpty = true
    }
    private enum Expect { case value, valueOrEnd, key, keyOrEnd, after }

    /// `onString` gets every string value with a way to ask for its path, and says whether to go on.
    static func read(_ text: String, pretty: Bool = false, onString: (_ value: String, _ path: () -> String) -> Bool = { _, _ in true }) -> JSONScan {
        var scan = JSONScan()
        scan.run(Array(text.utf8), wantsPretty: pretty, onString)
        return scan
    }

    private mutating func run(_ text: [UInt8], wantsPretty: Bool, _ onString: (String, () -> String) -> Bool) {
        let count = text.count
        var stack: [Frame] = []
        var expect = Expect.value
        var i = 0
        var out: [UInt8] = []
        var printing = wantsPretty

        func write(_ bytes: some Collection<UInt8>) {
            guard printing else { return }
            out.append(contentsOf: bytes)
            if out.count > Self.prettyLimit { printing = false; out = [] }
        }
        func newLine() { write([10] + [UInt8](repeating: 32, count: stack.count * 2)) }
        /// Before each element: a new line, after the comma that parted it from the last one.
        func element() {
            guard let last = stack.indices.last else { return }
            stack[last].isEmpty = false
            newLine()
        }
        func close() {
            guard let frame = stack.popLast() else { return }
            if !frame.isEmpty { newLine() }
            write([text[i]])
            i += 1
            expect = .after
        }
        func path() -> String {
            var path = ""
            for frame in stack {
                if frame.isObject { path += (path.isEmpty ? "" : ".") + frame.key.prefix(60) } else { path += "[\(frame.index)]" }
            }
            return path
        }
        /// The end of the string that starts at `i`, past its closing quote.
        func stringEnd() -> Int? {
            var end = i + 1
            while end < count, text[end] != UInt8(ascii: "\"") { end += text[end] == UInt8(ascii: "\\") ? 2 : 1 }
            return end < count ? end + 1 : nil
        }

        while true {
            while i < count, text[i] == 32 || (9...10).contains(text[i]) || text[i] == 13 { i += 1 }
            if expect == .after, stack.isEmpty {
                complete = i == count
                if complete, printing, wantsPretty { pretty = String(decoding: out, as: UTF8.self) }
                return
            }
            guard i < count else { return }
            let c = text[i]
            switch expect {
            case .keyOrEnd where c == UInt8(ascii: "}"): close()
            case .key, .keyOrEnd:
                guard c == UInt8(ascii: "\""), let end = stringEnd() else { return }
                element()
                stack[stack.count - 1].key = Self.unescaped(text[(i + 1)..<(end - 1)])
                write(text[i..<end])
                i = end
                while i < count, text[i] == 32 || (9...10).contains(text[i]) || text[i] == 13 { i += 1 }
                guard i < count, text[i] == UInt8(ascii: ":") else { return }
                write(": ".utf8)
                i += 1
                expect = .value
            case .valueOrEnd where c == UInt8(ascii: "]"): close()
            case .value, .valueOrEnd:
                if stack.last?.isObject == false { element() }
                if c == UInt8(ascii: "{") || c == UInt8(ascii: "[") {
                    guard stack.count < Self.maxDepth else { return }
                    if stack.isEmpty { isContainer = true }
                    stack.append(Frame(isObject: c == UInt8(ascii: "{")))
                    write([c])
                    i += 1
                    expect = c == UInt8(ascii: "{") ? .keyOrEnd : .valueOrEnd
                    continue
                }
                let isTop = stack.count == 1 && stack[0].isObject
                if c == UInt8(ascii: "\"") {
                    guard let end = stringEnd() else { return }
                    let value = Self.unescaped(text[(i + 1)..<(end - 1)])
                    if isTop { top[stack[0].key] = Scalar(text: value, isString: true) }
                    if !onString(value, path) { return }
                    write(text[i..<end])
                    i = end
                } else {
                    var end = i
                    while end < count, Self.isPlain(text[end]) { end += 1 }
                    let word = String(decoding: text[i..<end], as: UTF8.self)
                    guard ["true", "false", "null"].contains(word) || Self.isNumber(text[i..<end]) else { return }
                    if isTop { top[stack[0].key] = Scalar(text: word, isString: false) }
                    write(text[i..<end])
                    i = end
                }
                expect = .after
            case .after:
                let frame = stack[stack.count - 1]
                if c == UInt8(ascii: ",") {
                    write([c])
                    stack[stack.count - 1].index += 1
                    i += 1
                    expect = frame.isObject ? .key : .value
                } else if c == (frame.isObject ? UInt8(ascii: "}") : UInt8(ascii: "]")) {
                    close()
                } else {
                    return
                }
            }
        }
    }

    private static func isPlain(_ c: UInt8) -> Bool {
        (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(c) || (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(c)
            || c == UInt8(ascii: "E") || c == UInt8(ascii: "+") || c == UInt8(ascii: "-") || c == UInt8(ascii: ".")
    }

    /// `-?digits[.digits][e[+-]digits]`, without a needless zero in front.
    private static func isNumber(_ text: ArraySlice<UInt8>) -> Bool {
        var rest = text
        func digits() -> Int {
            let run = rest.prefix { (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }.count
            rest = rest.dropFirst(run)
            return run
        }
        if rest.first == UInt8(ascii: "-") { rest = rest.dropFirst() }
        let zero = rest.first == UInt8(ascii: "0")
        let whole = digits()
        if whole == 0 || (zero && whole > 1) { return false }
        if rest.first == UInt8(ascii: ".") {
            rest = rest.dropFirst()
            if digits() == 0 { return false }
        }
        if rest.first == UInt8(ascii: "e") || rest.first == UInt8(ascii: "E") {
            rest = rest.dropFirst()
            if rest.first == UInt8(ascii: "+") || rest.first == UInt8(ascii: "-") { rest = rest.dropFirst() }
            if digits() == 0 { return false }
        }
        return rest.isEmpty
    }

    private static func unescaped(_ raw: ArraySlice<UInt8>) -> String {
        guard raw.contains(UInt8(ascii: "\\")) else { return String(decoding: raw, as: UTF8.self) }
        var units: [UInt16] = []
        var out = ""
        var plain: [UInt8] = []
        func flush() {
            if !plain.isEmpty { out += String(decoding: plain, as: UTF8.self); plain = [] }
            if !units.isEmpty { out += String(decoding: units, as: UTF16.self); units = [] }
        }
        var i = raw.startIndex
        while i < raw.endIndex {
            guard raw[i] == UInt8(ascii: "\\"), i + 1 < raw.endIndex else {
                if !units.isEmpty { flush() }
                plain.append(raw[i])
                i += 1
                continue
            }
            let c = raw[i + 1]
            if c == UInt8(ascii: "u"), i + 6 <= raw.endIndex,
               let unit = UInt16(String(decoding: raw[(i + 2)..<(i + 6)], as: UTF8.self), radix: 16) {
                if !plain.isEmpty { flush() }
                units.append(unit)
                i += 6
                continue
            }
            if !units.isEmpty { flush() }
            switch c {
            case UInt8(ascii: "n"): plain.append(10)
            case UInt8(ascii: "r"): plain.append(13)
            case UInt8(ascii: "t"): plain.append(9)
            case UInt8(ascii: "b"): plain.append(8)
            case UInt8(ascii: "f"): plain.append(12)
            default: plain.append(c)
            }
            i += 2
        }
        flush()
        return out
    }
}
