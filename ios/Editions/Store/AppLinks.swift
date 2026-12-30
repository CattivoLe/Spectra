import Foundation

/// The app's public pages. Versions before 2.0, when the app was called Probe Lab, link to `/probelab/`: those pages stay
/// while people have them.
enum AppLinks {
    static let support = URL(string: "https://cattivole.github.io/spectra/")!
    static let privacy = URL(string: "https://cattivole.github.io/spectra/privacy.html")!
    static let reportProblem = URL(string: "https://github.com/CattivoLe/CattivoLe.github.io/issues/new?title=%5BSpectra%5D%20")!

    /// Opens the App Store at the form for a review.
    static let review = URL(string: "https://apps.apple.com/app/id6832088075?action=write-review")!

    static var shortVersion: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0" }

    static var version: String {
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(shortVersion) (\(build))"
    }
}
