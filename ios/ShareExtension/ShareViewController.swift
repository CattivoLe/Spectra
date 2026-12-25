import Observation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// "Spectra" in the share sheet: checks the shared link, or the first link in
/// shared text, without leaving Mail or Safari.
final class ShareViewController: UIViewController {
    private let model = ShareModel()

    override func viewDidLoad() {
        super.viewDidLoad()
        let root = ShareRootView(model: model) { [weak self] in
            self?.extensionContext?.completeRequest(returningItems: nil)
        }
        let host = UIHostingController(rootView: root)
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)

        let items = extensionContext?.inputItems.compactMap { $0 as? NSExtensionItem } ?? []
        Task {
            let text = await Self.sharedText(in: items)
            model.inspection = text.flatMap(LinkInspector.inspect)
            model.loaded = true
        }
    }

    /// A shared URL wins over shared text, since Safari sends both.
    private static func sharedText(in items: [NSExtensionItem]) async -> String? {
        for item in items {
            for provider in item.attachments ?? [] where provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                if let url = try? await provider.loadItem(forTypeIdentifier: UTType.url.identifier) as? URL, !url.isFileURL {
                    return url.absoluteString
                }
            }
        }
        for item in items {
            for provider in item.attachments ?? [] where provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                if let text = try? await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier) as? String {
                    return text
                }
            }
            if let text = item.attributedContentText?.string, !text.isEmpty {
                return text
            }
        }
        return nil
    }
}

@Observable
final class ShareModel {
    var loaded = false
    var inspection: LinkInspection?
}

private struct ShareRootView: View {
    var model: ShareModel
    var done: () -> Void

    var body: some View {
        NavigationStack {
            content
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done", action: done)
                    }
                }
        }
        .tint(SpectraStyle.accentText)
    }

    @ViewBuilder
    private var content: some View {
        if let inspection = model.inspection {
            LinkInspectionView(inspection: inspection)
        } else if model.loaded {
            ContentUnavailableView(
                "No link found",
                systemImage: "link",
                description: Text("Share a link, or a message that contains one.")
            )
        } else {
            ProgressView()
        }
    }
}
