import Foundation
import LocalChatEngine

// The assistant has two engines: Ministral 3B through llama.cpp (a 2.1 GB download, iPhones with 6 GB of memory) and
// Apple's on-device model (Foundation Models: nothing to download, iPhones with Apple Intelligence on iOS 26 and
// later). Summary cards, "More detail" and "Deep analysis" go through `AssistantEngine` and do not know which one
// answers. Which one is picked: `AssistantEngineSelector`.

/// One engine the assistant can write with.
nonisolated enum AssistantEngineKind: String, CaseIterable, Sendable {
    case ministral
    case apple

    var title: String {
        switch self {
        case .ministral: "Ministral 3 3B"
        case .apple: "Apple Intelligence"
        }
    }
}

/// What the user picked in the assistant's settings. Kept in UserDefaults under `assistant.engine`.
nonisolated enum AssistantEngineChoice: String, CaseIterable, Sendable {
    case automatic
    case ministral
    case apple

    static let key = "assistant.engine"

    var engine: AssistantEngineKind? {
        switch self {
        case .automatic: nil
        case .ministral: .ministral
        case .apple: .apple
        }
    }
}

/// Where Apple's on-device model stands on this iPhone, in the app's language.
nonisolated enum AppleModelStatus: Equatable, Sendable {
    case available
    /// iOS older than 26: there is no Foundation Models framework.
    case needsNewerSystem
    case deviceNotEligible
    /// The iPhone can run Apple Intelligence, but it is off in Settings.
    case notEnabled
    /// Apple Intelligence is on and still downloading its model.
    case notReady
    /// The model runs, but not in the app's language (a language code: "ru"). Russian input makes it throw
    /// `unsupportedLanguageOrLocale`, and asked to answer in Russian about English data it writes broken Russian:
    /// the engine is not offered until Apple adds the language.
    case unsupportedLanguage(String)

    /// The iPhone has, or can turn on, Apple Intelligence.
    var deviceCanRun: Bool {
        switch self {
        case .available, .notEnabled, .notReady, .unsupportedLanguage: true
        case .needsNewerSystem, .deviceNotEligible: false
        }
    }
}

/// Ministral's state on this iPhone.
nonisolated enum MinistralState: Equatable, Sendable {
    /// Downloaded. `comfortable`: the phone has 6 GB of memory or more (`ModelCatalog.fit`); on less the user
    /// downloaded it despite the warning, and it is used only when nothing else can write.
    case downloaded(comfortable: Bool)
    case downloading
    /// `canDownload` is false when the file does not fit in memory at all.
    case notDownloaded(comfortable: Bool, canDownload: Bool)
}

nonisolated enum EngineSelection: Equatable, Sendable {
    case ready(AssistantEngineKind)
    /// No engine can write: the card shows its findings and the reason.
    case blocked(EngineBlocker)

    var engine: AssistantEngineKind? {
        if case .ready(let kind) = self { return kind }
        return nil
    }
}

/// Why no engine writes, with what the user can do about it.
nonisolated struct EngineBlocker: Equatable, Sendable {
    var choice: AssistantEngineChoice
    var ministral: MinistralState
    var apple: AppleModelStatus

    /// Downloading Ministral would help: it is not on the phone and fits in memory.
    var offersDownload: Bool {
        guard choice != .apple, case .notDownloaded(_, true) = ministral else { return false }
        return true
    }
}

/// Picks the engine. Automatic: Ministral when it is downloaded and the phone has the memory for it; else Apple's
/// model when it is available in the app's language; else Ministral downloaded on a phone that is tight on memory
/// (as before there were two engines); else nothing, and a reason. A manual choice is taken as it is, or explained.
nonisolated enum AssistantEngineSelector {
    static func select(_ choice: AssistantEngineChoice, ministral: MinistralState, apple: AppleModelStatus) -> EngineSelection {
        let blocked = EngineSelection.blocked(EngineBlocker(choice: choice, ministral: ministral, apple: apple))
        switch choice {
        case .ministral:
            if case .downloaded = ministral { return .ready(.ministral) }
            return blocked
        case .apple:
            return apple == .available ? .ready(.apple) : blocked
        case .automatic:
            if ministral == .downloaded(comfortable: true) { return .ready(.ministral) }
            if apple == .available { return .ready(.apple) }
            if case .downloaded = ministral { return .ready(.ministral) }
            return blocked
        }
    }
}

extension EngineBlocker {
    /// The headline of the Assistant tab when no engine can write.
    var title: String {
        if ministral == .downloading || apple == .notReady && choice != .ministral {
            return String(localized: "The model is still downloading")
        }
        if offersDownload { return String(localized: "No model yet") }
        return String(localized: "The model cannot run here")
    }

    /// What is wrong and what to do, in one or two sentences.
    var message: String {
        switch choice {
        case .apple: return Self.appleMessage(apple)
        case .ministral: return ministralMessage
        case .automatic:
            if ministral == .downloading {
                return String(localized: "Summaries will use the model as soon as the download finishes. Meanwhile they show the app's findings.")
            }
            switch apple {
            case .notReady:
                return String(localized: "Apple Intelligence is still downloading its model: summaries will use it once it is ready. Or download the assistant's own model.")
            case .notEnabled:
                return String(localized: "Turn on Apple Intelligence in Settings → Apple Intelligence & Siri: the assistant then works without a download. Or download the assistant's own model.")
            case .unsupportedLanguage:
                return Self.appleMessage(apple) + " " + ministralMessage
            case .available, .needsNewerSystem, .deviceNotEligible:
                return ministralMessage
            }
        }
    }

    private var ministralMessage: String {
        switch ministral {
        case .downloaded:
            return ""
        case .downloading:
            return String(localized: "Summaries will use the model as soon as the download finishes. Meanwhile they show the app's findings.")
        case .notDownloaded(true, _):
            return String(localized: "The assistant runs a language model on this phone: nothing you ask leaves it. Download it once to start.")
        case .notDownloaded(false, _):
            return AssistantSupport.memoryText
        }
    }

    static func appleMessage(_ status: AppleModelStatus) -> String {
        switch status {
        case .available:
            return ""
        case .needsNewerSystem:
            return String(localized: "Apple Intelligence needs iOS 26 or later on an iPhone that supports it.")
        case .deviceNotEligible:
            return String(localized: "This iPhone does not support Apple Intelligence.")
        case .notEnabled:
            return String(localized: "Apple Intelligence is off: turn it on in Settings → Apple Intelligence & Siri.")
        case .notReady:
            return String(localized: "Apple Intelligence is still downloading its model: summaries will use it once it is ready.")
        case .unsupportedLanguage(let code):
            let language = Locale.current.localizedString(forLanguageCode: code) ?? code
            return String(localized: "Apple's on-device model does not support \(language) yet. To use it, switch Spectra to English: Settings → Apps → Spectra → Language.")
        }
    }
}

/// One engine behind the summary cards. The card waits for `.ready`, sends one system and one user message and
/// reads the text as it comes.
@MainActor
protocol AssistantEngine: AnyObject {
    var kind: AssistantEngineKind { get }
    /// The name saved with a text, so a saved card says which model wrote it.
    var modelName: String { get }
    var state: EngineController.State { get }
    /// How much of the card's data one prompt may carry, given its instructions and the length of the answer.
    func limits(instructions: String, maxResponseTokens: Int) -> PromptLimits
    func send(messages: [ChatMessage], params: GenerationParams) -> AsyncThrowingStream<GenerationEvent, Error>
    func stop()
}

/// Errors of an engine, in words a person can act on. Apple's model reports them in its own types; they are
/// turned into these so the card can retry or explain.
nonisolated enum AssistantEngineError: Error, Equatable, LocalizedError {
    /// The prompt and the answer do not fit the model's window. `tokens` 0: the model did not say how much.
    case contextTooLong(tokens: Int, context: Int)
    /// The system's safety filter stopped the text.
    case guardrail
    /// The model declined to answer.
    case refusal
    /// Something in the prompt is in a language the model does not read.
    case unsupportedLanguage
    /// The system is limiting requests (the app went to the background, or too many in a row).
    case rateLimited
    /// The model went away between the choice and the request (Apple Intelligence turned off, its files removed).
    case unavailable

    var errorDescription: String? {
        switch self {
        case .contextTooLong:
            String(localized: "There is too much data for Apple's model even after shortening it. Ministral reads more: Assistant tab → ⋯ → Engine and model.")
        case .guardrail:
            String(localized: "Apple's safety filter stopped this text. The findings above are complete; try More detail, or switch to Ministral in Engine and model.")
        case .refusal:
            String(localized: "Apple's model declined to write about this. The findings above are complete.")
        case .unsupportedLanguage:
            String(localized: "Apple's model could not read part of the data: it is in a language the model does not support.")
        case .rateLimited:
            String(localized: "The system is busy and asked to wait. Try again in a moment, with Spectra on screen.")
        case .unavailable:
            String(localized: "Apple's model did not answer: Apple Intelligence may still be preparing it. Try again later, or download Ministral under Assistant tab → ⋯ → Engine and model.")
        }
    }
}

/// How much of a card one prompt carries, in characters. `.full` is what Ministral reads (an 8192-token window):
/// the data whole, the web and check blocks as they always were, so its prompts and its prompt cache do not change.
nonisolated struct PromptLimits: Equatable, Sendable {
    /// The card's `data` or `deepData`. `nil`: all of it.
    var data: Int?
    var web: Int
    var webShort: Int
    var check: Int
    var earlier: Int

    static let full = PromptLimits(data: nil, web: CardPrompts.webBudget, webShort: CardPrompts.webBudgetShort,
                                   check: CardPrompts.checkBudget, earlier: 600)

    /// Characters per token assumed for the app's data: English with addresses, MACs and port lists splits into
    /// more tokens than prose. Under it the prompt fits; when it does not, the engine says so and the card retries.
    static let charactersPerToken = 3.0
    /// The chat template's own tokens around instructions and prompt.
    static let overheadTokens = 120
    /// Below this the data says too little to be worth a text.
    static let minimumData = 600

    /// Limits for a window of `contextTokens`, of which the answer takes `responseTokens` and the instructions their
    /// share. The rest goes to the web (at most a third), the check (at most a quarter) and the data.
    static func fitting(contextTokens: Int, responseTokens: Int, instructions: String) -> PromptLimits {
        let instructionTokens = Int((Double(instructions.count) / charactersPerToken).rounded(.up))
        let promptTokens = max(0, contextTokens - responseTokens - instructionTokens - overheadTokens)
        let budget = Int(Double(promptTokens) * charactersPerToken)
        let web = min(CardPrompts.webBudget, budget / 3)
        let check = min(CardPrompts.checkBudget, budget / 4)
        let earlier = min(600, budget / 10)
        // The findings and the frame around the blocks take a few hundred characters of their own.
        let data = max(minimumData, budget - web - 400)
        return PromptLimits(data: data, web: web, webShort: min(CardPrompts.webBudgetShort, web), check: check, earlier: earlier)
    }

    /// The same limits, each cut to `factor` of itself: a second try after the model said the prompt did not fit.
    func scaled(_ factor: Double) -> PromptLimits {
        func cut(_ value: Int) -> Int { Int(Double(value) * factor) }
        return PromptLimits(data: data.map { max(Self.minimumData / 2, cut($0)) }, web: cut(web), webShort: cut(webShort),
                            check: cut(check), earlier: cut(earlier))
    }

    /// Without the web block: when the model cannot read the language of the pages found.
    var withoutWeb: PromptLimits {
        var copy = self
        copy.web = 0
        copy.webShort = 0
        return copy
    }

    var includesWeb: Bool { web > 0 }
}

/// Ministral through llama.cpp: the engine controller the assistant had before, as it was.
@MainActor
final class LlamaAssistantEngine: AssistantEngine {
    let controller: EngineController
    private let name: () -> String?

    init(controller: EngineController, name: @escaping () -> String?) {
        self.controller = controller
        self.name = name
    }

    var kind: AssistantEngineKind { .ministral }
    var modelName: String { name() ?? AssistantEngineKind.ministral.title }
    var state: EngineController.State { controller.state }

    func limits(instructions: String, maxResponseTokens: Int) -> PromptLimits { .full }

    func send(messages: [ChatMessage], params: GenerationParams) -> AsyncThrowingStream<GenerationEvent, Error> {
        controller.send(messages: messages, params: params)
    }

    func stop() { controller.stop() }
}

/// One card text through an engine: the prompt cut to the engine's limits, and tried again when the engine says it
/// did not fit (shorter) or could not read the web pages' language (without them).
@MainActor
enum CardGeneration {
    struct Outcome {
        var text = ""
        var state: CardEntry.State = .done
        /// Stopped by a length limit, most likely in the middle of a sentence: see `AssistantText.finished`.
        var cut = false
        var stats: GenerationStats?
        /// The web block was left out on the last try.
        var droppedWeb = false
        var attempts = 0
    }

    static let maxAttempts = 3

    /// `build` makes the messages for given limits; `onText` gets the whole text so far after each piece.
    static func run(engine: any AssistantEngine, params: GenerationParams, build: (PromptLimits) -> [ChatMessage],
                    onText: (String) -> Void) async -> Outcome {
        let first = build(.full)
        let instructions = first.first { $0.role == .system }?.content ?? ""
        var limits = engine.limits(instructions: instructions, maxResponseTokens: params.maxTokens)
        var outcome = Outcome()
        while outcome.attempts < maxAttempts {
            outcome.attempts += 1
            let messages = limits == .full ? first : build(limits)
            var text = ""
            do {
                for try await event in engine.send(messages: messages, params: params) {
                    switch event {
                    case .text(let piece):
                        text += piece
                        onText(text)
                    case .finished(let stats):
                        outcome.stats = stats
                        outcome.cut = stats.stopReason == .maxTokens || stats.stopReason == .contextFull
                        if stats.stopReason == .cancelled { outcome.state = .stopped }
                    }
                }
                outcome.text = text
                if Task.isCancelled { outcome.state = .stopped }
                return outcome
            } catch {
                outcome.text = text
                if Task.isCancelled || error is CancellationError {
                    outcome.state = .stopped
                    return outcome
                }
                let nothingWritten = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                let hadWeb = messages.contains { $0.content.contains("<web>") }
                if nothingWritten, outcome.attempts < maxAttempts,
                   let retry = retryLimits(after: error, limits: limits, hadWeb: hadWeb) {
                    if hadWeb && !retry.includesWeb { outcome.droppedWeb = true }
                    limits = retry
                    continue
                }
                outcome.state = .failed
                if nothingWritten { outcome.text = error.localizedDescription }
                return outcome
            }
        }
        return outcome
    }

    /// Shorter limits after "the prompt did not fit", web left out after "unsupported language"; `nil`: no retry.
    static func retryLimits(after error: Error, limits: PromptLimits, hadWeb: Bool) -> PromptLimits? {
        switch error as? AssistantEngineError {
        case .contextTooLong(let tokens, let context):
            // Cut by how far over it went when the model said, else to 60 %; never less than a fifth off.
            let factor = tokens > context && context > 0 ? min(0.8, Double(context) / Double(tokens) * 0.85) : 0.6
            return limits.scaled(factor)
        case .unsupportedLanguage:
            return hadWeb && limits.includesWeb ? limits.withoutWeb : nil
        default:
            return nil
        }
    }
}
