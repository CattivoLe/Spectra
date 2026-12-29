import SwiftUI

/// A part of the app an edition may keep for those who bought it. Shared code asks `edition.allows(_:)`; told no, it
/// puts the feature into the binding of `unlockSheet`, and the edition explains how to get it. The Full edition
/// allows everything.
nonisolated enum Feature: String, CaseIterable, Identifiable, Sendable {
    /// In the order the edition's screen about them lists them: first what is of use after a checkup.
    case checkupReport, checkupReminders, fullHistory, assistant, traceMap, export, unlimitedSites, fullPortScan, appLock

    var id: String { rawValue }
}

extension View {
    /// The edition's screen about a locked feature, shown while `feature` is set.
    func unlockSheet(_ feature: Binding<Feature?>) -> some View {
        sheet(item: feature) { Edition.UnlockScreen(feature: $0) }
    }

    /// The edition's page about the app (what it is, its purchase, policy), opened by `Edition.InfoButtons`.
    func infoSheet(_ page: Binding<Edition.InfoPage?>) -> some View {
        sheet(item: page) { $0.screen }
    }
}

/// The names an edition keeps its data under. The Store edition is an update of an app that was called something
/// else, so its names are old ones; changing any of them loses what people have saved.
nonisolated struct StorageNames: Sendable {
    /// In Application Support.
    var history: String
    /// The checkups, in Application Support too. New in both editions, so the name is the same.
    var checkups: String
    /// The check of a hotel room, next to them and the same in both editions.
    var stays: String
    /// The folder in Application Support with the assistant's models and `summaries.sqlite`.
    var assistant: String
    /// The keychain service of the web search keys.
    var webSecrets: String
    /// The background download session of the assistant's model.
    var modelDownloads: String
    /// What marks a saved summary's subject.
    var cardPrefix: String
    /// The throwaway Bonjour service that asks for local network access; also in the edition's Info.plist.
    var localNetworkProbe: String
    /// The App Group whose folder the app and its widget share; also in the entitlements of both.
    var appGroup: String
}
