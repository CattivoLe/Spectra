import Foundation
import Observation
import StoreKit

/// Why this phone has Pro, or why not.
nonisolated enum ProStatus: Equatable, Sendable {
    /// Not unlocked: the free limits apply.
    case free
    /// Spectra Pro was bought, here or by a family member (Family Sharing).
    case purchased(familyShared: Bool)
    /// The app, then called Probe Lab, was bought while it was a paid one (a build before `ProAccess.firstFreemiumBuild`).
    case earlierPurchase
    /// A developer's override in a debug build.
    case testing

    var isPro: Bool { self != .free }
}

/// The override a developer picks in a debug build, because in Xcode, the sandbox and TestFlight
/// `AppTransaction.originalAppVersion` is always "1.0" and says nothing about which build a person first installed.
nonisolated enum ProTestOverride: String, CaseIterable, Identifiable, Sendable {
    /// The real answer from the App Store.
    case none
    /// Act as if the app was first installed from build 1, a paid copy.
    case earlierBuyer
    /// Act as if the app was first installed for free: only a purchase unlocks Pro.
    case newUser
    /// Pro on, whatever the App Store says.
    case pro

    var id: String { rawValue }

    /// The build to stand in for `originalAppVersion`, or `nil` to use the real one.
    var originalBuild: String? {
        switch self {
        case .none, .pro: nil
        case .earlierBuyer: "1"
        case .newUser: String(ProAccess.firstFreemiumBuild)
        }
    }
}

/// Spectra Pro: one non-consumable purchase, plus everyone who bought the app while it was paid. Reads
/// `Transaction.currentEntitlements` (Family Sharing included) and `AppTransaction`, listens for purchases made
/// elsewhere (Ask to Buy, another device, a refund) and buys or restores on request.
@MainActor
@Observable
final class ProAccess {
    /// The product in App Store Connect (named after the app's first name; it cannot change) and in `Config/SpectraStore.storekit`.
    nonisolated static let productID = "probelab.pro"

    /// The first build (`CURRENT_PROJECT_VERSION`) sold for free with Pro inside. Every copy first installed from an
    /// earlier build was bought, and keeps Pro for good. Never lower it; raise it only together with that build
    /// number, before the build goes on sale.
    nonisolated static let firstFreemiumBuild = 3

    /// "My sites" without Pro.
    nonisolated static let freeSiteLimit = 3
    /// How far back History shows without Pro. Older sessions are kept, only hidden.
    nonisolated static let freeHistoryDays = 7

    /// Where a tester's override is kept.
    nonisolated static let overrideKey = "proTestOverride"

    private(set) var status: ProStatus = .free
    private(set) var product: Product?
    /// The price is on its way: not yet a reason to say that the App Store is not reachable.
    private(set) var isAskingPrice = false
    private(set) var purchasing = false
    private(set) var restoring = false
    /// The last purchase or restore went wrong; the paywall shows it.
    var failure: String?
    /// A purchase waits for a parent's approval (Ask to Buy).
    private(set) var pending = false
    /// The override is offered in debug builds only. TestFlight and App Review share the sandbox, so a switch shown
    /// there would also face the reviewer as a way around the purchase (guideline 3.1.1).
    let canOverride: Bool
    private(set) var testOverride: ProTestOverride

    /// Pro unlocked, for whatever reason.
    var isPro: Bool { status.isPro }

    /// Whether `free` means that there is no Pro. At launch, and for as long as the App Store does not say what was bought,
    /// it only means that nothing is known.
    var isKnown: Bool {
        isPro || (hasReadPurchases && (testOverride.originalBuild ?? originalAppVersion) != nil)
    }

    private var hasReadPurchases = false
    private var purchased: (Bool, familyShared: Bool) = (false, false)
    private var originalAppVersion: String?
    private var updates: Task<Void, Never>?
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        #if DEBUG
        canOverride = true
        #else
        canOverride = false
        #endif
        testOverride = defaults.string(forKey: Self.overrideKey).flatMap(ProTestOverride.init(rawValue:)) ?? .none
        if !canOverride { testOverride = .none }
        decide()
    }

    /// Starts listening for transactions and reads what is owned. Called once at launch.
    func start() {
        guard updates == nil else { return }
        updates = Task { [weak self] in
            for await update in Transaction.updates {
                if case .verified(let transaction) = update { await transaction.finish() }
                await self?.refresh()
            }
        }
        Task { await refresh() }
    }

    /// Asks the App Store again: the product, the entitlements and the original purchase.
    func refresh() async {
        if product == nil {
            isAskingPrice = true
            // Another question may have been answered meanwhile.
            if let answer = try? await Product.products(for: [Self.productID]).first { product = answer }
            isAskingPrice = false
        }
        var owned = false
        var family = false
        var isUnclear = false
        for await entitlement in Transaction.currentEntitlements {
            guard case .verified(let transaction) = entitlement else {
                // Something was bought, but this phone cannot confirm it.
                if entitlement.unsafePayloadValue.productID == Self.productID { isUnclear = true }
                continue
            }
            guard transaction.productID == Self.productID, transaction.revocationDate == nil else { continue }
            owned = true
            family = transaction.ownershipType == .familyShared
        }
        await settle(owned: isUnclear && !owned ? nil : owned, familyShared: family) {
            guard case .verified(let app)? = try? await AppTransaction.shared else { return nil }
            return app.originalAppVersion
        }
    }

    /// What the App Store said: `owned` is nil when the purchase could not be read, `firstInstallation` gives nil when there
    /// was no answer. The purchase is kept before the wait for that answer: it may take long, and Pro may be bought meanwhile.
    func settle(owned: Bool?, familyShared: Bool = false, firstInstallation: () async -> String?) async {
        purchased = (owned == true, familyShared)
        hasReadPurchases = owned != nil
        // The original purchase matters only without a purchase of Pro and without an override standing in for it.
        // Asked once: outside the App Store (a build run from Xcode without the StoreKit file) the question
        // shows an Apple Account sign-in.
        if owned != true, testOverride.originalBuild == nil, originalAppVersion == nil, let version = await firstInstallation() {
            originalAppVersion = version
        }
        decide()
    }

    func purchase() async {
        guard let product, !purchasing else { return }
        purchasing = true
        failure = nil
        defer { purchasing = false }
        do {
            switch try await product.purchase() {
            case .success(.verified(let transaction)):
                await transaction.finish()
                pending = false
                await refresh()
            case .success(.unverified(_, let error)):
                failure = String(localized: "The App Store could not confirm the purchase: \(error.localizedDescription)")
            case .pending:
                pending = true
            case .userCancelled:
                break
            @unknown default:
                break
            }
        } catch {
            failure = error.localizedDescription
        }
    }

    /// "Restore purchases": syncs with the App Store, which may ask the person to sign in.
    func restore() async {
        guard !restoring else { return }
        restoring = true
        failure = nil
        defer { restoring = false }
        do {
            try await AppStore.sync()
        } catch {
            failure = error.localizedDescription
        }
        await refresh()
        if !isPro && failure == nil {
            failure = String(localized: "No Spectra Pro purchase was found for this Apple Account.")
        }
    }

    func setTestOverride(_ value: ProTestOverride) {
        guard canOverride else { return }
        testOverride = value
        defaults.set(value == .none ? nil : value.rawValue, forKey: Self.overrideKey)
        decide()
    }

    private func decide() {
        status = Self.status(
            purchased: purchased.0,
            familyShared: purchased.familyShared,
            originalAppVersion: testOverride.originalBuild ?? originalAppVersion,
            forcedPro: testOverride == .pro
        )
    }

    // MARK: - The rule

    /// Pro for a purchase (own or shared), for a copy first installed from a paid build, or a tester's override.
    nonisolated static func status(purchased: Bool, familyShared: Bool = false, originalAppVersion: String?,
                                   forcedPro: Bool = false) -> ProStatus {
        if purchased { return .purchased(familyShared: familyShared) }
        if let originalAppVersion, isEarlierPurchase(originalAppVersion: originalAppVersion) { return .earlierPurchase }
        if forcedPro { return .testing }
        return .free
    }

    /// `originalAppVersion` is the build number (`CFBundleVersion`) the person first installed, not the marketing
    /// version. The sandbox and TestFlight always say "1.0", which is not a whole number and so never counts.
    nonisolated static func isEarlierPurchase(originalAppVersion: String, firstFreemiumBuild: Int = firstFreemiumBuild) -> Bool {
        guard let build = Int(originalAppVersion.trimmingCharacters(in: .whitespaces)) else { return false }
        return build >= 1 && build < firstFreemiumBuild
    }

    /// Sessions History shows without Pro: the last `freeHistoryDays` days.
    nonisolated static func historyCutoff(now: Date = .now, calendar: Calendar = .current) -> Date {
        let today = calendar.startOfDay(for: now)
        return calendar.date(byAdding: .day, value: -(freeHistoryDays - 1), to: today) ?? today
    }
}
