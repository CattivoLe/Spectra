import SwiftUI

/// An open port as a socket on the back of the device. A tap opens its web page or stream; a hold offers the rest.
struct PortTile: View {
    enum Kind: Equatable { case plain, web, stream }

    var port: DiscoveredPort
    var service: String
    var kind: Kind = .plain
    /// How urgent what the port says of its device is.
    var weight: CheckupWeight?
    /// The page is kept in the web interfaces.
    var kept = false
    var open: () -> Void = {}
    /// Nil for a saved host, whose pages cannot be kept from here.
    var toggleKept: (() -> Void)?
    var copy: () -> Void = {}

    private var mark: CheckupWeight? { weight.flatMap { $0 >= .soon ? $0 : nil } }

    var body: some View {
        if kind == .plain {
            face
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: "\(port.number), \(service)"))
                .accessibilityValue(Text(mark?.label ?? ""))
        } else {
            // A menu of its own per tile, not .contextMenu: inside one List row a long press went to the wrong item.
            Menu {
                Button(kind == .web ? "Open in browser" : "Open stream", systemImage: kind == .web ? "safari" : "play.circle", action: open)
                if kind == .web, let toggleKept {
                    Button(kept ? "Remove from web interfaces" : "Add to web interfaces",
                           systemImage: kept ? "bookmark.slash" : "bookmark", action: toggleKept)
                }
                Button("Copy address", systemImage: "doc.on.doc", action: copy)
            } label: {
                face
            } primaryAction: {
                open()
            }
            .menuStyle(.button)
            .tint(.primary)
            // Borderless: in a List row any other style makes every tile fire at once.
            .buttonStyle(.borderless)
            .accessibilityLabel(Text(verbatim: "\(port.number), \(service)"))
            .accessibilityValue(Text(mark?.label ?? ""))
            .sensoryFeedback(.selection, trigger: kept)
        }
    }

    private var face: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(port.number, format: .number.grouping(.never))
                .font(.body.monospacedDigit().weight(.semibold))
                .foregroundStyle(.primary)
                // Room for the marks, so that a five-digit port shrinks and does not run under them.
                .padding(.trailing, kind == .plain && mark == nil ? 0 : 12)
            Text(service)
                .font(.caption)
                .foregroundStyle(SpectraStyle.secondaryText)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .padding(.leading, 11)
        .padding(.trailing, 6)
        .background(kind == .plain ? AnyShapeStyle(.clear) : AnyShapeStyle(.fill.tertiary), in: .rect(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(mark.map { AnyShapeStyle($0.markColor.opacity(0.55)) } ?? AnyShapeStyle(.separator), lineWidth: 1)
        }
        .overlay(alignment: .topTrailing) {
            VStack(spacing: 5) {
                if kind == .web { Image(systemName: "arrow.up.right") }
                if kind == .stream { Image(systemName: "play.fill") }
                if let mark { Circle().fill(mark.markColor).frame(width: 6, height: 6) }
                if kept { Image(systemName: "bookmark.fill") }
            }
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(SpectraStyle.accentText)
            .padding(8)
        }
        .contentShape(.rect(cornerRadius: 12))
    }
}
