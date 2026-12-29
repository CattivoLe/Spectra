import SwiftUI
import LocalChatKit

/// Whether this iPhone can run the assistant's model. The findings of a summary come from the app's own rules and
/// show on any iPhone; only the model that puts them into words needs the memory.
enum AssistantSupport {
    /// The model's file size, from the catalog (Ministral 3B, about 2.1 GB).
    static var modelSizeBytes: Int64 {
        let data = Bundle.main.url(forResource: "AssistantModels", withExtension: "json").flatMap { try? Data(contentsOf: $0) }
        return (try? ModelCatalog.decode(data ?? Data()))?.first { !$0.isEmbedding }?.sizeBytes ?? 2_147_023_008
    }

    static var fit: ModelFit {
        ModelCatalog.fit(fileSizeBytes: modelSizeBytes, physicalMemoryBytes: ProcessInfo.processInfo.physicalMemory)
    }

    /// Comfortable only: iPhones with 6 GB of memory and more. A tight fit crashes under everyday load.
    static var runsHere: Bool { fit == .comfortable }

    static var memoryNote: LocalizedStringKey { LocalizedStringKey(memoryText) }

    static var memoryText: String {
        String(localized: "The model needs an iPhone with 6 GB of memory or more (such as iPhone 12 Pro, 13 Pro, 14 or later). This iPhone has \(ByteCountFormatter.string(fromByteCount: Int64(ProcessInfo.processInfo.physicalMemory), countStyle: .memory)): summaries still show their findings, but not the model's words.")
    }

    /// What the Assistant tab says about this iPhone, `nil` when the assistant simply works here.
    /// Ministral needs the memory; without it, Apple Intelligence writes the texts with nothing to download.
    static func note(apple: AppleModelStatus = AppleModel.status()) -> DeviceNote? {
        if runsHere { return nil }
        switch apple {
        case .available:
            return DeviceNote(text: String(localized: "On this iPhone the assistant writes with Apple Intelligence: nothing to download."), warning: false)
        case .notEnabled, .notReady, .unsupportedLanguage:
            return DeviceNote(text: EngineBlocker.appleMessage(apple), warning: true)
        case .needsNewerSystem, .deviceNotEligible:
            return DeviceNote(text: memoryText, warning: true)
        }
    }

    struct DeviceNote: Equatable {
        var text: String
        /// Orange: the model's words will not appear until the user acts (or never on this iPhone).
        var warning: Bool
    }
}

/// The note about this iPhone wherever the assistant is described.
struct AssistantDeviceNote: View {
    var font: Font = .footnote

    var body: some View {
        if let note = AssistantSupport.note() {
            Text(note.text)
                .font(font)
                .foregroundStyle(note.warning ? AnyShapeStyle(SpectraStyle.caution) : AnyShapeStyle(SpectraStyle.secondaryText))
        }
    }
}
