import ImageIO
import SwiftUI

/// An encoded value on its way to its own screen, and how its place was reached. In memory alone.
struct OpenedValue: Hashable {
    var spot: ValueDecoder.Spot
    var prior: [ValueDecoder.Step] = []
}

/// What a value is written in. Grey, like the text around it: it does not say the value is worth a look.
struct SpotLabel: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .font(.caption.weight(.medium))
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.primary.opacity(0.07), in: .rect(cornerRadius: 6))
            .foregroundStyle(SpectraStyle.secondaryText)
    }
}

/// A header or a parameter, with a quiet label under it for each encoded value in it.
struct FieldRow: View {
    let field: HttpField
    var spots: [ValueDecoder.Spot] = []
    @Binding var opened: OpenedValue?

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(field.name).font(.caption).foregroundStyle(SpectraStyle.secondaryText)
            Text(field.value).font(.callout).textSelection(.enabled)
            if !spots.isEmpty {
                FlowLayout(spacing: 8) {
                    ForEach(Array(spots.enumerated()), id: \.offset) { _, spot in
                        Button { opened = OpenedValue(spot: spot) } label: {
                            // A cookie or a field of JSON is named: there can be several.
                            SpotLabel(text: spot.name == field.name ? spot.kind.rawValue : "\(spot.name.tail) · \(spot.kind.rawValue)")
                                .padding(.vertical, 4)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityHint("Show what is inside")
                    }
                }
            }
        }
    }
}

/// The encoded values of a body: only their number, until it is tapped. The body does not point at its secrets.
struct BodySpots: View {
    let spots: [ValueDecoder.Spot]

    var body: some View {
        if !spots.isEmpty {
            DisclosureGroup {
                SpotLinks(spots: spots)
            } label: {
                Text("Encoded values: \(spots.count)").foregroundStyle(SpectraStyle.secondaryText)
            }
        }
    }
}

private struct SpotLinks: View {
    let spots: [ValueDecoder.Spot]
    /// The way to what holds them.
    var steps: [ValueDecoder.Step] = []

    var body: some View {
        ForEach(Array(spots.enumerated()), id: \.offset) { _, spot in
            NavigationLink {
                DecodedValueView(value: OpenedValue(spot: spot, prior: steps.isEmpty ? [] : steps + [.field(spot.name)]))
            } label: {
                HStack {
                    Text(verbatim: spot.name.isEmpty ? String(localized: "The whole body") : spot.name)
                        .font(.callout).lineLimit(1).truncationMode(.head)
                    Spacer()
                    SpotLabel(text: spot.kind.rawValue)
                }
            }
        }
    }
}

/// What a value holds, with a picture made small enough to draw. `decoded` is nil when there was nothing to open.
private nonisolated struct LoadedValue: @unchecked Sendable {
    var decoded: ValueDecoder.Decoded?
    var picture: CGImage?
    var width = 0
    var height = 0

    init(_ decoded: ValueDecoder.Decoded?) {
        self.decoded = decoded
        guard case .image(let bytes)? = decoded?.content, let source = CGImageSourceCreateWithData(Data(bytes) as CFData, nil),
              let size = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return }
        width = size[kCGImagePropertyPixelWidth] as? Int ?? 0
        height = size[kCGImagePropertyPixelHeight] as? Int ?? 0
        // A small file can unfold into gigabytes of pixels: it is never drawn whole.
        picture = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: min(max(width, height, 1), 2048),
        ] as CFDictionary)
    }
}

/// One encoded value opened: the steps to what is inside, and that.
struct DecodedValueView: View {
    let value: OpenedValue
    @State private var loaded: LoadedValue?

    var body: some View {
        SpectraList {
            if let loaded, let decoded = loaded.decoded {
                DecodedSections(loaded: loaded, decoded: decoded, prior: value.prior)
            } else {
                ProgressView().frame(maxWidth: .infinity).task { await load() }
            }
        }
        .navigationTitle(value.spot.name.isEmpty ? String(localized: "Encoded value") : value.spot.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func load() async {
        let value = value
        loaded = await Task.detached(priority: .userInitiated) { LoadedValue(ValueDecoder.open(value.spot, after: value.prior)) }.value
    }
}

/// A value of one's own, pasted or typed: opened by the same rules as those in a request.
struct DecodeTextView: View {
    @State private var text = ""
    @State private var tooLong = false
    @State private var loaded: LoadedValue?

    var body: some View {
        SpectraForm {
            Section {
                TextField("JWT, Base64 or URL encoding", text: $text, axis: .vertical)
                    .font(.caption.monospaced())
                    .lineLimit(3...8)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.asciiCapable)
                HStack {
                    PasteButton(payloadType: String.self) { items in
                        let pasted = items.first ?? ""
                        Task { @MainActor in text = pasted }
                    }
                    Spacer()
                    if !text.isEmpty { Button("Clear") { text = "" }.buttonStyle(.borderless) }
                }
                if tooLong {
                    Label("Only the first \(ValueDecoder.pastedLimit) characters were taken.", systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(SpectraStyle.caution)
                }
            }
            if let loaded, !text.isEmpty {
                if let decoded = loaded.decoded {
                    DecodedSections(loaded: loaded, decoded: decoded, prior: [])
                } else {
                    Text("There is nothing to open in this text.").foregroundStyle(SpectraStyle.secondaryText)
                }
            }
        }
        .navigationTitle("Value decoder")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: text) { _, new in
            if new.count > ValueDecoder.pastedLimit {
                text = String(new.prefix(ValueDecoder.pastedLimit))
                tooLong = true
            } else if new.count < ValueDecoder.pastedLimit {
                tooLong = false
            }
        }
        .task(id: text) {
            let text = text
            // While it is being typed.
            guard (try? await Task.sleep(for: .milliseconds(200))) != nil else { return }
            let made = await Task.detached(priority: .userInitiated) { LoadedValue(ValueDecoder.openPasted(text)) }.value
            if !Task.isCancelled { loaded = made }
        }
    }
}

private struct DecodedSections: View {
    let loaded: LoadedValue
    let decoded: ValueDecoder.Decoded
    let prior: [ValueDecoder.Step]

    private var steps: [ValueDecoder.Step] { prior + decoded.steps }

    var body: some View {
        Section {
            InfoRow("Steps", value: (steps.map(\.shown) + [decoded.content.shown].compactMap { $0 }).joined(separator: " → "))
            if decoded.cut {
                Label("Only the start is shown: the packed data is too long or damaged.", systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(SpectraStyle.caution)
            }
            if case .jwt(let token) = decoded.content { TokenRows(token: token) }
        } footer: {
            Text("Decoded on this phone. Nothing is saved or sent.")
                .footerText()
        }
        switch decoded.content {
        case .jwt(let token):
            Section("Token header") { BodyTextPreview(text: token.header, title: "Token header") }
            Section("Token contents") { BodyTextPreview(text: token.payload, title: "Token contents") }
            inner(token.spots)
        case .json(let text, let spots):
            Section("Contents") { BodyTextPreview(text: text, title: "Contents") }
            inner(spots)
        case .text(let text):
            Section("Contents") { BodyTextPreview(text: text, title: "Contents") }
        case .image(let bytes):
            Section("Contents") { picture(size: Int64(bytes.count)) }
        case .binary(let bytes):
            Section("Contents") {
                Text("Binary data, \(byteCount(bytes.count)).")
                Text(BodyPreview.hexDump(bytes)).font(.caption2.monospaced()).textSelection(.enabled)
                if bytes.count > BodyPreview.hexLimit {
                    Text("The first \(byteCount(BodyPreview.hexLimit)) are shown.").font(.caption).foregroundStyle(SpectraStyle.secondaryText)
                }
            }
        }
    }

    @ViewBuilder
    private func inner(_ spots: [ValueDecoder.Spot]) -> some View {
        if !spots.isEmpty {
            Section("Encoded values: \(spots.count)") { SpotLinks(spots: spots, steps: steps) }
        }
    }

    @ViewBuilder
    private func picture(size: Int64) -> some View {
        if let picture = loaded.picture {
            Image(decorative: picture, scale: 1).resizable().scaledToFit().frame(maxHeight: 480)
            Text("Image, \(loaded.width) × \(loaded.height), \(byteCount(Int(size)))").font(.caption).foregroundStyle(SpectraStyle.secondaryText)
        } else {
            Text("Image, \(byteCount(Int(size))). This phone cannot draw this format.")
        }
    }

    private func byteCount(_ count: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(count), countStyle: .binary) }
}

/// Until when a token is good, and what is not known about it.
private struct TokenRows: View {
    let token: ValueDecoder.Token

    var body: some View {
        let validity = token.validity(at: Int64(Date.now.timeIntervalSince1970))
        InfoRow(validity == .expired ? "Expired" : "Valid until") {
            Text(token.expires.map(date) ?? String(localized: "no end date"))
                .foregroundStyle(validity == .expired ? SpectraStyle.caution : SpectraStyle.secondaryText)
        }
        if let notBefore = token.notBefore {
            InfoRow("Not valid before") {
                Text(date(notBefore)).foregroundStyle(validity == .notYet ? SpectraStyle.caution : SpectraStyle.secondaryText)
            }
        }
        if let issued = token.issued { InfoRow("Issued", value: date(issued)) }
        switch token.signature {
        case .algorithmNone: warning("The algorithm is “none”: this token has no signature.")
        case .missing: warning("This token has no signature.")
        case .unchecked: EmptyView()
        }
        Text("The signature was not checked: anyone could have written what is inside.").font(.footnote).foregroundStyle(SpectraStyle.secondaryText)
    }

    private func warning(_ text: LocalizedStringKey) -> some View {
        Label(text, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(SpectraStyle.caution)
    }

    private func date(_ seconds: Int64) -> String {
        Date(timeIntervalSince1970: Double(seconds)).formatted(date: .abbreviated, time: .shortened)
    }
}

private extension String {
    /// The end of a long path: the field itself is there.
    var tail: String { count > 40 ? "…" + suffix(39) : self }
}

private extension ValueDecoder.Step {
    var shown: String {
        switch self {
        case .url: String(localized: "URL encoding")
        case .base64: "Base64"
        case .base64url: "Base64url"
        case .gzip: "gzip"
        case .deflate: "deflate"
        case .jwt: "JWT"
        case .field(let name): name.tail
        }
    }
}

private extension ValueDecoder.Content {
    /// Nil for a token: its step has named it.
    var shown: String? {
        switch self {
        case .jwt: nil
        case .json: "JSON"
        case .text: String(localized: "text")
        case .image: String(localized: "image")
        case .binary: String(localized: "bytes")
        }
    }
}
