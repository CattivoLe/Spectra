import Foundation
import LocalChatEngine
import UIKit
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Apple's on-device model as seen from iOS 18: whether it can write here, in the app's language.
nonisolated enum AppleModel {
    /// Checked when the tab opens, when the app comes back to the screen and before each text: Apple Intelligence
    /// can be turned on or off, and its model downloaded, while the app runs.
    static func status(locale: Locale = .current) -> AppleModelStatus {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            let model = SystemLanguageModel.default
            switch model.availability {
            case .available:
                // Checked on macOS 26.6 and in the iOS 27.2 SDK: Russian is not among `supportedLanguages`.
                guard model.supportsLocale(locale) else {
                    return .unsupportedLanguage(locale.language.languageCode?.identifier ?? locale.identifier)
                }
                return .available
            case .unavailable(.appleIntelligenceNotEnabled):
                return .notEnabled
            case .unavailable(.modelNotReady):
                return .notReady
            case .unavailable:
                return .deviceNotEligible
            }
        }
        #endif
        return .needsNewerSystem
    }

    /// The engine, on systems that have it. `nil` before iOS 26.
    @MainActor
    static func makeEngine() -> (any AssistantEngine)? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) { return AppleModelEngine() }
        #endif
        return nil
    }
}

#if canImport(FoundationModels)
/// Summary texts from Apple's on-device model (Foundation Models). Nothing to download or load: the system keeps the
/// model. Each text is a fresh session with the card's system prompt as instructions and its user turn as the prompt,
/// like Ministral's fresh short generations. The window is 4096 tokens for instructions, prompt and answer together,
/// so the card's data is cut to fit (`PromptLimits.fitting`), counted exactly where iOS can count (26.4 and later).
///
/// The web search is not handed to the model as a `Tool`: the app makes the query itself from the maker and model
/// (never a name or an address), the user approves it, and the pages are read before the model starts, exactly as for
/// Ministral. A tool would let the model write the query (from names that may be hostile) and would spend the small
/// window on the tool's schema and its results.
@available(iOS 26.0, *)
@MainActor
final class AppleModelEngine: AssistantEngine {
    /// The card's text is the app's measurements put into words: the transformation guardrails fit that (the default
    /// ones stop ordinary security words — open ports, default passwords, trackers — more often, as tried on macOS).
    private let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
    private(set) var state: EngineController.State = .ready
    private var generation: Task<Void, Never>?
    private var observer: (any NSObjectProtocol)?

    init() {
        // As with Ministral: a text stops when the app leaves the screen (the system limits background requests
        // anyway); what was written stays and "Continue" picks it up.
        observer = NotificationCenter.default.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        }
        LanguageModelSession(model: model).prewarm()
    }

    var kind: AssistantEngineKind { .apple }
    var modelName: String { AssistantEngineKind.apple.title }

    func limits(instructions: String, maxResponseTokens: Int) -> PromptLimits {
        PromptLimits.fitting(contextTokens: model.contextSize, responseTokens: maxResponseTokens, instructions: instructions)
    }

    func send(messages: [ChatMessage], params: GenerationParams) -> AsyncThrowingStream<GenerationEvent, Error> {
        AsyncThrowingStream { continuation in
            guard state != .generating else {
                continuation.finish(throwing: EngineError.busy)
                return
            }
            state = .generating
            let instructions = messages.filter { $0.role == .system }.map(\.content).joined(separator: "\n\n")
            let prompt = messages.filter { $0.role != .system }.map(\.content).joined(separator: "\n\n")
            let model = model
            let task = Task { @MainActor [weak self] in
                defer {
                    if self?.state == .generating { self?.state = .ready }
                    continuation.finish()
                }
                let started = ContinuousClock.now
                do {
                    let promptTokens = try await Self.checkFits(model: model, instructions: instructions, prompt: prompt,
                                                                responseTokens: params.maxTokens)
                    let session = LanguageModelSession(model: model, instructions: instructions)
                    let options = GenerationOptions(temperature: Double(params.temperature), maximumResponseTokens: params.maxTokens)
                    var written = ""
                    var firstToken: Duration?
                    for try await snapshot in session.streamResponse(to: prompt, options: options) {
                        let text = snapshot.content
                        // The snapshot is the whole text so far: hand on only what is new.
                        let common = text.commonPrefix(with: written)
                        let piece = String(text.dropFirst(common.count))
                        written = text
                        guard !piece.isEmpty else { continue }
                        if firstToken == nil { firstToken = ContinuousClock.now - started }
                        continuation.yield(.text(piece))
                    }
                    let total = ContinuousClock.now - started
                    let generated = await Self.countTokens(model: model, text: written)
                    let first = firstToken ?? total
                    let stats = GenerationStats(
                        promptTokens: promptTokens ?? 0, generatedTokens: generated ?? 0,
                        timeToFirstTokenSeconds: first.seconds, generationSeconds: (total - first).seconds,
                        // The stream does not say why it ended: at the limit, it was most likely cut there.
                        stopReason: (generated ?? 0) >= params.maxTokens - 1 ? .maxTokens : .endOfTurn
                    )
                    continuation.yield(.finished(stats))
                } catch is CancellationError {
                    continuation.finish(throwing: CancellationError())
                } catch {
                    continuation.finish(throwing: Task.isCancelled ? CancellationError() : Self.engineError(error))
                }
            }
            generation = task
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func stop() {
        generation?.cancel()
        generation = nil
    }

    /// Counts the prompt where iOS can (26.4 and later) and says early, without starting, when it will not fit.
    /// Returns the prompt's tokens, or `nil` when they cannot be counted.
    private static func checkFits(model: SystemLanguageModel, instructions: String, prompt: String, responseTokens: Int) async throws -> Int? {
        guard #available(iOS 26.4, *) else { return nil }
        guard let instructionTokens = try? await model.tokenCount(for: Instructions(instructions)),
              let promptTokens = try? await model.tokenCount(for: Prompt(prompt)) else { return nil }
        let needed = instructionTokens + promptTokens + responseTokens
        if needed > model.contextSize {
            throw AssistantEngineError.contextTooLong(tokens: needed, context: model.contextSize)
        }
        return instructionTokens + promptTokens
    }

    private static func countTokens(model: SystemLanguageModel, text: String) async -> Int? {
        guard #available(iOS 26.4, *), !text.isEmpty else { return nil }
        return try? await model.tokenCount(for: Prompt(text))
    }

    /// The framework's errors as the card's: iOS 27 throws `LanguageModelError`, iOS 26 `GenerationError`.
    static func engineError(_ error: Error) -> Error {
        if error is AssistantEngineError { return error }
        #if compiler(>=6.4)  // The iOS 27 SDK
        if #available(iOS 27.0, *), let error = error as? LanguageModelError {
            switch error {
            case .contextSizeExceeded(let info): return AssistantEngineError.contextTooLong(tokens: info.tokenCount, context: info.contextSize)
            case .guardrailViolation: return AssistantEngineError.guardrail
            case .refusal: return AssistantEngineError.refusal
            case .unsupportedLanguageOrLocale: return AssistantEngineError.unsupportedLanguage
            case .rateLimited: return AssistantEngineError.rateLimited
            default: return error
            }
        }
        #endif
        if let error = error as? LanguageModelSession.GenerationError {
            switch error {
            case .exceededContextWindowSize: return AssistantEngineError.contextTooLong(tokens: 0, context: 0)
            case .guardrailViolation: return AssistantEngineError.guardrail
            case .refusal: return AssistantEngineError.refusal
            case .unsupportedLanguageOrLocale: return AssistantEngineError.unsupportedLanguage
            case .rateLimited, .concurrentRequests: return AssistantEngineError.rateLimited
            case .assetsUnavailable: return AssistantEngineError.unavailable
            default: return error
            }
        }
        // The model's files missing or not ready (seen in the iOS 26.3 simulator, whose availability still says
        // `.available`): the error arrives as a bare NSError of the framework's domain, not as one of its cases.
        if (error as NSError).domain.hasPrefix("FoundationModels") { return AssistantEngineError.unavailable }
        return error
    }
}

private extension Duration {
    var seconds: Double { Double(components.seconds) + Double(components.attoseconds) / 1e18 }
}
#endif
