import Foundation
import Observation
import UIKit
import LocalChatEngine
import LocalChatKit

/// Shared state of the Assistant tab: the chat store, the on-device engine and the model library.
@MainActor
@Observable
final class AssistantModel {
    /// The saved summaries. Replaced once by `reopenStore()` when the app started while the phone was locked.
    private(set) var store: ChatStore
    /// Grows when `store` is replaced, so screens observing it start over.
    private(set) var storeGeneration = 0
    /// The store in use is a temporary one in memory: the file could not be opened.
    private var storeIsTemporary = false
    private var protectedDataObserver: (any NSObjectProtocol)?
    private var activeObserver: (any NSObjectProtocol)?
    let controller = EngineController()
    let library: ModelLibrary
    let lock = AppLock()
    let web = WebAccess(secrets: KeychainSecretStore(service: Edition.storage.webSecrets))
    /// A query waiting for the user's OK before it goes to the internet.
    var pendingSearch: PendingSearch?
    /// The checks a summary card's step buttons run. Set once by the app.
    var actions: AssistantActions?
    /// The ✨ summary cards: findings at once, the model's plain words under them, buttons instead of a text field.
    /// Set once by the app, with the sources it reads.
    var cards: AssistantCardRunner?

    static weak var shared: AssistantModel?
    /// The system may wake the app before the model exists: its request is parked here.
    static var pendingBackgroundCompletion: (() -> Void)?

    // MARK: - Engines

    /// What the user picked under Engine and model. Automatic unless they chose one.
    var engineChoice: AssistantEngineChoice = AssistantEngineChoice(rawValue: UserDefaults.standard.string(forKey: AssistantEngineChoice.key) ?? "") ?? .automatic {
        didSet {
            guard engineChoice != oldValue else { return }
            UserDefaults.standard.set(engineChoice.rawValue, forKey: AssistantEngineChoice.key)
            Task { await applyEngine() }
        }
    }

    /// Apple's model on this iPhone in the app's language, refreshed by `refreshEngines()`.
    private(set) var appleStatus: AppleModelStatus = AppleModel.status()

    /// Ministral: downloaded (and whether the phone has the memory for it), downloading, or not here.
    var ministralState: MinistralState {
        let comfortable = AssistantSupport.runsHere
        if assistantModelFile != nil { return .downloaded(comfortable: comfortable) }
        if let id = assistantCatalogModel?.id, let download = library.downloads[id] {
            switch download {
            case .downloading, .verifying: return .downloading
            case .paused, .failed: break
            }
        }
        return .notDownloaded(comfortable: comfortable, canDownload: AssistantSupport.fit != .tooBig)
    }

    var selection: EngineSelection {
        AssistantEngineSelector.select(engineChoice, ministral: ministralState, apple: appleStatus)
    }

    /// The engine that writes the next text, or `nil` with `selection` saying why none can.
    var engine: (any AssistantEngine)? {
        switch selection.engine {
        case .ministral: llama
        case .apple: apple
        case nil: nil
        }
    }

    /// The engine's state for the screens: Apple's model has no loading of its own.
    var engineState: EngineController.State { engine?.state ?? controller.state }

    @ObservationIgnored private lazy var llama = LlamaAssistantEngine(controller: controller) { [weak self] in self?.currentModelName }
    @ObservationIgnored private lazy var apple: (any AssistantEngine)? = AppleModel.makeEngine()

    /// Checks Apple's model again: Apple Intelligence may have been turned on or off, or finished its download.
    func refreshEngines() {
        let status = AppleModel.status()
        if status != appleStatus { appleStatus = status }
    }

    /// Loads Ministral when it is the engine, and frees its gigabytes when Apple's model took over.
    func applyEngine() async {
        if selection.engine == .ministral {
            if controller.state == .empty { await loadSelectedModel() }
        } else if controller.state != .empty {
            await controller.unload()
        }
    }

    /// Name of the selected model, for display.
    var currentModelName: String? {
        library.installed.first { $0.fileName == selectedModel }?.displayName
    }

    /// The same, short enough for one line under the chat title.
    var currentModelMenuName: String? {
        library.installed.first { $0.fileName == selectedModel }?.menuName
    }

    /// The one model the assistant runs (chosen by comparing small models on the app's own tasks): the catalog's only
    /// chat model.
    var assistantCatalogModel: CatalogModel? { library.catalog.first { !$0.isEmbedding } }

    /// That model's file, once it is downloaded.
    var assistantModelFile: InstalledModel? {
        guard let wanted = assistantCatalogModel else { return nil }
        return library.installed.first { $0.catalog?.id == wanted.id }
    }

    /// Model files from before the assistant settled on one model: nothing loads them, they only take space.
    var otherModels: [InstalledModel] { library.installed.filter { $0.catalog == nil } }

    /// The assistant's model file, if it is downloaded: one at most.
    var modelFiles: [String] { assistantModelFile.map { [$0.fileName] } ?? [] }
    private(set) var loadError: String?
    /// When the database cannot be opened the tab runs on a temporary in-memory one and says so.
    private(set) var storageWarning: String?

    var selectedModel: String? {
        didSet {
            guard selectedModel != oldValue else { return }
            UserDefaults.standard.set(selectedModel, forKey: Self.selectedModelKey)
        }
    }

    static let selectedModelKey = "assistant.selectedModel"

    init() {
        try? FileManager.default.createDirectory(at: Self.modelsDirectory, withIntermediateDirectories: true)
        let catalogData = Bundle.main.url(forResource: "AssistantModels", withExtension: "json").flatMap { try? Data(contentsOf: $0) }
        let catalog = (try? ModelCatalog.decode(catalogData ?? Data())) ?? []
        library = ModelLibrary(directory: Self.modelsDirectory, catalog: catalog,
                               configuration: ModelLibrary.backgroundConfiguration(identifier: Edition.storage.modelDownloads))
        library.wifiOnly = UserDefaults.standard.object(forKey: "assistant.wifiOnly") as? Bool ?? true

        do {
            store = try ChatStore(url: Self.databaseURL)
        } catch {
            // The file is under Data Protection `complete`: a launch in the background while the phone is locked (a
            // model download finishing) cannot open it. Run on a temporary store and open the file once the phone
            // is unlocked; if it still fails, the file is damaged or unreachable and the tab says so.
            store = (try? ChatStore()) ?? { fatalError("Could not even create a temporary store") }()
            storeIsTemporary = true
            storageWarning = String(localized: "Could not open the saved summaries: \(error.localizedDescription). New summaries will not be saved.")
        }
        selectedModel = UserDefaults.standard.string(forKey: Self.selectedModelKey)

        web.approve = { [weak self] query in await self?.requestSearchApproval(query) }
        library.backgroundEventsCompletion = Self.pendingBackgroundCompletion
        Self.pendingBackgroundCompletion = nil
        Self.shared = self
        Self.removeDossier()
        activeObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshEngines() }
        }
        protectedDataObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reopenStore() }
        }
        library.onInstalledChanged = { [weak self] in
            guard let self else { return }
            Task {
                self.refreshModels()
                await self.applyEngine()
            }
        }
    }

    /// Opens the summaries file if the app is still on the temporary store.
    func reopenStore() {
        guard storeIsTemporary, let opened = try? ChatStore(url: Self.databaseURL) else { return }
        store = opened
        storeIsTemporary = false
        storageWarning = nil
        storeGeneration += 1
    }

    func start() async {
        reopenStore()
        refreshModels()
        await applyEngine()
    }

    /// The dossier the chat used to keep: its notes and the baselines of every device ever seen. Nothing reads it
    /// since the assistant became summary cards, so the file goes at start (it was rewritten on every autosave tick).
    static func removeDossier(in directory: URL = AssistantModel.directory) {
        try? FileManager.default.removeItem(at: directory.appending(path: "assistant_memory.json"))
    }

    /// Where the assistant keeps its model and summaries, a folder of Application Support. Summaries are in plain
    /// SQLite under Data Protection `complete` (see `ChatStore`); the model file is excluded from backups.
    static let directory = URL.applicationSupportDirectory.appending(path: Edition.storage.assistant)
    static let modelsDirectory = directory.appending(path: "Models")
    static let databaseURL = directory.appending(path: "summaries.sqlite")

    private var startup: Task<Void, Never>?
    /// Loads the model the first time anything needs the assistant: the first summary, on whichever screen it is
    /// opened. The tab itself does not need it.
    /// The load runs in a task of its own: a caller that goes away (a screen closed mid-load) does not cancel it,
    /// and every caller waits for the same load instead of finding the engine busy.
    func ensureStarted() async {
        if startup == nil { startup = Task { await start() } }
        await startup?.value
    }

    func refreshModels() {
        refreshEngines()
        library.refreshInstalled()
        updateEmbedder()
        // Always the assistant's own model: a model picked before there was only one is never loaded again.
        let wanted = assistantModelFile?.fileName
        if selectedModel != wanted { selectedModel = wanted }
    }

    /// The model for search by meaning joins the web search as soon as it is installed and leaves when it is deleted.
    /// It is loaded into memory only at the first search.
    private var embedderFile: String?
    private func updateEmbedder() {
        let file = library.embeddingModel?.fileName
        guard file != embedderFile else { return }
        embedderFile = file
        web.embedder = file.map { LazyEmbedder(modelAt: Self.modelsDirectory.appending(path: $0)) }
    }

    /// Shows "Send this query to the internet?" and waits. Closing the sheet without choosing sends nothing.
    private func requestSearchApproval(_ query: String) async -> String? {
        await withCheckedContinuation { continuation in
            pendingSearch = PendingSearch(query: query, resume: continuation)
        }
    }

    /// Erases every summary and folder. Models and settings stay.
    func eraseChats() async throws {
        cards?.forgetAll()
        try await store.deleteEverything()
    }

    func deleteChat(_ id: UUID) async throws {
        cards?.forget(id)
        try await store.deleteChat(id)
    }

    // MARK: - Folders

    private static let summariesFolderKey = "assistant.summariesFolder"
    private static let recordingFolderKey = "assistant.recordingFolder"

    /// The folder every summary card is saved in unless the user chose another. Made on first use.
    func summariesFolder() async -> UUID? {
        if let saved = UserDefaults.standard.string(forKey: Self.summariesFolderKey).flatMap(UUID.init(uuidString:)),
           (try? await store.folders())?.contains(where: { $0.id == saved }) == true {
            return saved
        }
        guard let folder = try? await store.createFolder(name: String(localized: "Summaries")) else { return nil }
        UserDefaults.standard.set(folder.id.uuidString, forKey: Self.summariesFolderKey)
        return folder.id
    }

    /// The folder new summaries go to: the last one the user made or chose, until another is made or chosen.
    /// `nil` means the Summaries folder.
    private(set) var recordingFolderID: UUID? = UserDefaults.standard.string(forKey: recordingFolderKey).flatMap(UUID.init(uuidString:))

    func record(into folder: UUID?) {
        recordingFolderID = folder
        UserDefaults.standard.set(folder?.uuidString, forKey: Self.recordingFolderKey)
    }

    /// Where the next summary is saved: the recording folder while it exists, else Summaries.
    func recordingFolder() async -> UUID? {
        if let id = recordingFolderID {
            if (try? await store.folders())?.contains(where: { $0.id == id }) == true { return id }
            record(into: nil)
        }
        return await summariesFolder()
    }

    /// A new folder that new summaries are saved in from now on.
    @discardableResult
    func startFolder(named name: String) async -> UUID? {
        guard let folder = try? await store.createFolder(name: name) else { return nil }
        record(into: folder.id)
        return folder.id
    }

    /// The name of the folder a summary is in, for its screen's subtitle.
    func folderName(of chat: UUID) async -> String? {
        guard let folder = try? await store.chat(chat)?.folderID else { return nil }
        return (try? await store.folders())?.first { $0.id == folder }?.name
    }

    func setWifiOnly(_ value: Bool) {
        library.wifiOnly = value
        UserDefaults.standard.set(value, forKey: "assistant.wifiOnly")
    }

    /// Deletes a model file. If it is loaded, it is unloaded first.
    func delete(_ file: InstalledModel) async throws {
        if file.fileName == selectedModel {
            await controller.unload()
            selectedModel = nil
        }
        try library.delete(file)
        await applyEngine()
    }

    func loadSelectedModel() async {
        guard let file = selectedModel else { return }
        loadError = nil
        do {
            // 8192, as in LocalChat: app data, web excerpts and check results all ride in the question, and long chats
            // fit without trimming. The cost is KV-cache memory, measured on a Mac: +74 MB for Gemma 4 E2B,
            // +129 MB for Qwen 3.5 4B, +224 MB for Gemma 4 E4B.
            try await controller.load(modelAt: Self.modelsDirectory.appending(path: file), config: EngineConfig(contextLength: 8192))
        } catch {
            loadError = error.localizedDescription
        }
    }
}

/// A request to go to the internet. It can be answered once.
@MainActor
final class PendingSearch: Identifiable {
    let id = UUID()
    let query: String
    private var resume: CheckedContinuation<String?, Never>?

    init(query: String, resume: CheckedContinuation<String?, Never>) {
        self.query = query
        self.resume = resume
    }

    func answer(_ edited: String?) {
        resume?.resume(returning: edited)
        resume = nil
    }
}

/// The system wakes the app when a background model download finishes: tell it the event was handled.
final class SpectraAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        if let model = AssistantModel.shared {
            model.library.backgroundEventsCompletion = completionHandler
        } else {
            AssistantModel.pendingBackgroundCompletion = completionHandler
        }
    }
}
