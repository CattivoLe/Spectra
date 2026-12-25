import SwiftUI

extension Edition {
    /// The handshake in a capture as lines of a hashcat 22000 file.
    nonisolated static func handshakeLines(from file: CaptureFile) -> [String] { Hc22000.lines(from: file) }

    /// Writes the handshake as a hashcat 22000 file and offers it to share.
    struct HandshakeExport: View {
        var lines: [String]
        var name: String
        @State private var shareItem: ShareItem?

        static var footer: Text {
            Text("A crackable handshake was found. Export it as a hashcat 22000 file to recover the Wi‑Fi password with hashcat on a computer — only for networks you own.")
        }

        var body: some View {
            Button(action: export) {
                Label("Export for hashcat (.hc22000)", systemImage: "square.and.arrow.up")
            }
            .shareSheet(item: $shareItem)
        }

        private func export() {
            let base = (name as NSString).deletingPathExtension
            let fileName = (base.isEmpty ? "capture" : base) + ".hc22000"
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
            do {
                try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url, options: .atomic)
                shareItem = ShareItem(url: url)
            } catch {
                // Writing to the temporary directory should not fail; nothing to show if it does.
            }
        }
    }
}
