import Foundation
import os
import Security

/// Asks the system whether it trusts the certificate a real server showed, for the name the phone asked for: the
/// answer the app itself would have got without Spectra in between.
///
/// Done here and not by swift-nio-ssl, whose own call to Security.framework answers on a thread the bridge's
/// `EmbeddedEventLoop` cannot be woken from (see `makeSystemClientContext`).
nonisolated enum OriginTrust {
    /// Off the proxy's loop: `SecTrustEvaluateWithError` waits for another process, and every connection on the
    /// phone waits for the loop.
    private static let queue = DispatchQueue(label: "cattivole.spectra.origin-trust", qos: .userInitiated, attributes: .concurrent)

    /// `done` gets nil when the certificate is trusted, on a queue of its own.
    static func check(chain: [Data], host: String, anchors: [Data]? = nil, done: @escaping @Sendable (ServerProblem?) -> Void) {
        queue.async { done(problem(chain: chain, host: host, anchors: anchors)) }
    }

    /// `host` is a name or an IP address; `anchors` replace the system's roots (tests).
    static func problem(chain: [Data], host: String, anchors: [Data]? = nil) -> ServerProblem? {
        let certificates = chain.compactMap { SecCertificateCreateWithData(nil, $0 as CFData) }
        var made: SecTrust?
        guard !certificates.isEmpty, certificates.count == chain.count,
              SecTrustCreateWithCertificates(certificates as CFArray, SecPolicyCreateSSL(true, host as CFString), &made) == errSecSuccess,
              let trust = made else { return .untrusted }
        // A missing intermediate is not fetched: that request would come back through this very tunnel.
        SecTrustSetNetworkFetchAllowed(trust, false)
        if let anchors {
            SecTrustSetAnchorCertificates(trust, anchors.compactMap { SecCertificateCreateWithData(nil, $0 as CFData) } as CFArray)
            SecTrustSetAnchorCertificatesOnly(trust, true)
        }
        var error: CFError?
        if SecTrustEvaluateWithError(trust, &error) { return nil }
        let why = error.map { CFErrorCopyDescription($0) as String } ?? "no reason given"
        snifferLog.error("origin not trusted host=\(host, privacy: .public): \(why, privacy: .public)")
        return switch error.map({ OSStatus(CFErrorGetCode($0)) }) {
        case errSecHostNameMismatch: .wrongName
        case errSecCertificateExpired, errSecCertificateNotValidYet: .expired
        default: .untrusted
        }
    }
}
