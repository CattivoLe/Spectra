import Foundation

/// The app's public pages. They keep the address they had when the app was called Probe Lab: the App Store record and
/// installed copies link to it.
enum AppLinks {
    static let support = URL(string: "https://cattivole.github.io/probelab/")!
    static let privacy = URL(string: "https://cattivole.github.io/probelab/privacy.html")!
    static let reportProblem = URL(string: "https://github.com/CattivoLe/CattivoLe.github.io/issues/new?title=%5BSpectra%5D%20")!

    static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }
}
