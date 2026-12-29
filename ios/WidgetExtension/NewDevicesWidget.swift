import SwiftUI
import WidgetKit

@main
struct SpectraWidgets: WidgetBundle {
    var body: some Widget { NewDevicesWidget() }
}

struct NewDevicesWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: NewDevices.kind, provider: NewDevicesProvider()) { NewDevicesView(entry: $0) }
            .configurationDisplayName("New devices")
            .description("Devices that have appeared on your network within a day, as of the last scan.")
            .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular])
    }
}

nonisolated struct NewDevicesEntry: TimelineEntry {
    var date: Date
    var scan: NewDevices?
    var state: NewDevices.State { NewDevices.state(of: scan, at: date) }
}

nonisolated struct NewDevicesProvider: TimelineProvider {
    /// In the gallery, before there is anything of one's own to show.
    private static func example(at date: Date) -> NewDevices {
        NewDevices(network: String(localized: "Home"), checked: date, remembered: 12, isFirst: false, devices: [
            .init(name: String(localized: "Phone"), symbol: "iphone", since: date),
            .init(name: String(localized: "Camera"), symbol: "video", since: date),
        ])
    }

    private static func read() -> NewDevices? {
        let group = Bundle.main.object(forInfoDictionaryKey: "SpectraAppGroup") as? String
        return NewDevices.read(from: group.flatMap(NewDevices.folder))
    }

    func placeholder(in context: Context) -> NewDevicesEntry { NewDevicesEntry(date: .now, scan: Self.example(at: .now)) }

    func getSnapshot(in context: Context, completion: @escaping (NewDevicesEntry) -> Void) {
        let scan = Self.read()
        completion(NewDevicesEntry(date: .now, scan: context.isPreview ? scan ?? Self.example(at: .now) : scan))
    }

    /// The app asks for another timeline after a scan. Until then only time passes.
    func getTimeline(in context: Context, completion: @escaping (Timeline<NewDevicesEntry>) -> Void) {
        let now = Date.now, scan = Self.read()
        let dates = [now] + (scan?.moments(after: now) ?? [])
        completion(Timeline(entries: dates.map { NewDevicesEntry(date: $0, scan: scan) }, policy: .never))
    }
}

// MARK: - Views

struct NewDevicesView: View {
    var entry: NewDevicesEntry
    @Environment(\.widgetFamily) private var family
    @ScaledMetric(relativeTo: .subheadline) private var signWidth = 22.0

    var body: some View {
        Group {
            switch family {
            case .accessoryCircular: circle
            case .accessoryRectangular: lines
            case .systemMedium: medium
            default: summary
            }
        }
        .widgetURL(NewDevices.link)
        .containerBackground(for: .widget) { SpectraStyle.card }
    }

    // MARK: Home Screen

    private var medium: some View {
        HStack(alignment: .top, spacing: 16) {
            summary.frame(maxWidth: .infinity, alignment: .leading)
            if case .some(let devices) = entry.state {
                list(devices).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// With large text the hint goes first: the outcome and its time matter more.
    private var summary: some View {
        ViewThatFits(in: .vertical) {
            summary(hasHint: true)
            summary(hasHint: false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func summary(hasHint: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: NewDevices.symbol).accessibilityHidden(true)
                Text(verbatim: entry.scan?.network ?? "Spectra").privacySensitive(entry.scan?.network != nil)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(SpectraStyle.secondaryText)
            .lineLimit(1)
            Spacer(minLength: 0)
            outcome
            if hasHint, let hint { Text(hint).font(.caption).foregroundStyle(SpectraStyle.secondaryText) }
            if let checked { Text(checked).font(.caption2).foregroundStyle(SpectraStyle.secondaryText) }
        }
        .minimumScaleFactor(0.75)
    }

    private var hint: LocalizedStringKey? {
        switch entry.state {
        case .first: "New ones will show from the next scan."
        case .old, .never: "Open Spectra and scan the network."
        case .none, .some: nil
        }
    }

    @ViewBuilder private var outcome: some View {
        switch entry.state {
        case .some(let devices):
            Text(devices.count, format: .number)
                .font(.system(size: 44, weight: .semibold, design: .rounded))
                .foregroundStyle(FindingSign.soon.color)
                .widgetAccentable()
            Text("New within a day").font(.subheadline.weight(.semibold))
        case .none:
            Image(systemName: FindingSign.fine.symbol)
                .font(.title2)
                .foregroundStyle(FindingSign.fine.color)
                .widgetAccentable()
                .accessibilityHidden(true)
            Text("No new devices").font(.subheadline.weight(.semibold))
        case .first(let count):
            Text("Devices remembered: \(count)").font(.subheadline.weight(.semibold))
        case .old:
            Text("Checked long ago").font(.subheadline.weight(.semibold))
        case .never:
            Text("Not scanned yet").font(.subheadline.weight(.semibold))
        }
    }

    /// Three names, or fewer when the text is large.
    private func list(_ devices: [NewDevices.Device]) -> some View {
        ViewThatFits(in: .vertical) {
            if entry.scan?.hidesNames == true {
                Text("Names are hidden while Spectra is locked with Face ID.").font(.caption).foregroundStyle(SpectraStyle.secondaryText)
            } else {
                ForEach([3, 2, 1], id: \.self) { list(devices, first: $0) }
            }
        }
        .frame(maxHeight: .infinity, alignment: .center)
    }

    private func list(_ devices: [NewDevices.Device], first count: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(devices.prefix(count).enumerated()), id: \.offset) { _, device in
                HStack(spacing: 8) {
                    Image(systemName: device.symbol ?? NewDevices.symbol)
                        .foregroundStyle(SpectraStyle.accentText)
                        .frame(width: signWidth)
                        .accessibilityHidden(true)
                    Text(verbatim: device.name ?? "").lineLimit(1).privacySensitive()
                }
                .font(.subheadline)
            }
            if devices.count > count {
                Text("and \(devices.count - count) more").font(.caption).foregroundStyle(SpectraStyle.secondaryText)
            }
        }
    }

    // MARK: Lock Screen

    /// No names here: anyone can look at a locked phone.
    private var circle: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 0) {
                Image(systemName: NewDevices.symbol).font(.caption)
                switch entry.state {
                case .some(let devices): Text(devices.count, format: .number).font(.title2.weight(.semibold))
                case .none: Text(0, format: .number).font(.title2.weight(.semibold))
                case .first, .never, .old: Text(verbatim: "–").font(.title2.weight(.semibold))
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private var lines: some View {
        VStack(alignment: .leading, spacing: 1) {
            Label("Spectra", systemImage: NewDevices.symbol).font(.caption2.weight(.semibold))
            spoken.font(.headline).lineLimit(1).minimumScaleFactor(0.6).widgetAccentable()
            if let checked { Text(checked).font(.caption2) }
        }
        .minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var spoken: Text {
        switch entry.state {
        case .some(let devices): Text("New within a day: \(devices.count)")
        case .none: Text("No new devices")
        case .first(let count): Text("Devices remembered: \(count)")
        case .old: Text("Checked long ago")
        case .never: Text("Not scanned yet")
        }
    }

    // MARK: Time

    /// By the date of the entry, not by now: iOS draws the entries of the coming day in advance.
    private var checked: LocalizedStringKey? {
        guard let checked = entry.scan?.checked else { return nil }
        let time = if entry.state == .old {
            checked.formatted(.dateTime.day().month(.abbreviated))
        } else if Calendar.current.isDate(checked, inSameDayAs: entry.date) {
            checked.formatted(date: .omitted, time: .shortened)
        } else {
            checked.formatted(.dateTime.day().month(.abbreviated).hour().minute())
        }
        return "Checked: \(time)"
    }
}
