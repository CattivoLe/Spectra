import Foundation
import Testing
import LocalChatEngine
@testable import LocalChatKit
@testable import Spectra
#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - Choosing the engine

struct AssistantEngineSelectionTests {
    private let ready = MinistralState.downloaded(comfortable: true)
    private let tight = MinistralState.downloaded(comfortable: false)
    private let missing = MinistralState.notDownloaded(comfortable: true, canDownload: true)
    private let missingSmallPhone = MinistralState.notDownloaded(comfortable: false, canDownload: true)

    private func pick(_ choice: AssistantEngineChoice, _ ministral: MinistralState, _ apple: AppleModelStatus) -> EngineSelection {
        AssistantEngineSelector.select(choice, ministral: ministral, apple: apple)
    }

    private func pick(_ ministral: MinistralState, _ apple: AppleModelStatus) -> EngineSelection {
        pick(.automatic, ministral, apple)
    }

    @Test func automaticPrefersMinistralWhenItIsDownloadedAndFits() {
        #expect(pick(ready, .available) == .ready(.ministral))
        #expect(pick(ready, .deviceNotEligible) == .ready(.ministral))
        #expect(pick(ready, .unsupportedLanguage("ru")) == .ready(.ministral))
    }

    @Test func automaticFallsBackToAppleWithoutMinistral() {
        #expect(pick(missing, .available) == .ready(.apple))
        // While Ministral downloads, Apple's model writes; the finished download takes over.
        #expect(pick(.downloading, .available) == .ready(.apple))
        // Downloaded on a phone that is tight on memory: Apple's model is the safer one.
        #expect(pick(tight, .available) == .ready(.apple))
    }

    @Test func automaticStillUsesMinistralOnATightPhoneWhenNothingElseCan() {
        // As before there were two engines: the user downloaded it despite the warning.
        #expect(pick(tight, .deviceNotEligible) == .ready(.ministral))
        #expect(pick(tight, .needsNewerSystem) == .ready(.ministral))
    }

    @Test func automaticExplainsWhyNothingCanWrite() {
        guard case .blocked(let blocker) = pick(missingSmallPhone, .notEnabled) else {
            Issue.record("expected a blocker")
            return
        }
        #expect(blocker.apple == .notEnabled)
        #expect(blocker.offersDownload)
        #expect(pick(missing, .notReady).engine == nil)
        #expect(pick(.downloading, .deviceNotEligible).engine == nil)
    }

    @Test func aManualChoiceIsTakenAsItIs() {
        #expect(pick(.apple, ready, .available) == .ready(.apple))
        #expect(pick(.ministral, missing, .available).engine == nil)
        #expect(pick(.ministral, tight, .available) == .ready(.ministral))
        #expect(pick(.apple, ready, .unsupportedLanguage("ru")).engine == nil)
        #expect(pick(.apple, ready, .notEnabled).engine == nil)
    }

    @Test func aBlockerOffersTheDownloadOnlyWhenItHelps() {
        func blocker(_ choice: AssistantEngineChoice, _ ministral: MinistralState, _ apple: AppleModelStatus) -> EngineBlocker {
            EngineBlocker(choice: choice, ministral: ministral, apple: apple)
        }
        #expect(blocker(.automatic, missing, .deviceNotEligible).offersDownload)
        #expect(!blocker(.apple, missing, .notEnabled).offersDownload)
        #expect(!blocker(.automatic, .notDownloaded(comfortable: false, canDownload: false), .deviceNotEligible).offersDownload)
        #expect(!blocker(.automatic, .downloading, .deviceNotEligible).offersDownload)
    }

    @Test func eachReasonHasItsOwnWords() {
        let english = EngineBlocker.appleMessage(.unsupportedLanguage("ru"))
        #expect(english.contains("English"))
        #expect(EngineBlocker(choice: .automatic, ministral: missing, apple: .notEnabled).message.contains("Apple Intelligence"))
        #expect(EngineBlocker(choice: .automatic, ministral: .downloading, apple: .deviceNotEligible).title
                == String(localized: "The model is still downloading"))
        // A phone that can run neither: the memory note, not an Apple Intelligence hint it cannot follow.
        let neither = EngineBlocker(choice: .automatic, ministral: .notDownloaded(comfortable: false, canDownload: false), apple: .deviceNotEligible)
        #expect(neither.message == AssistantSupport.memoryText)
        #expect(neither.title == String(localized: "The model cannot run here"))
    }

    @Test func onlyAppleIntelligencePhonesCountAsAbleToRunIt() {
        #expect(AppleModelStatus.notEnabled.deviceCanRun)
        #expect(AppleModelStatus.unsupportedLanguage("ru").deviceCanRun)
        #expect(!AppleModelStatus.deviceNotEligible.deviceCanRun)
        #expect(!AppleModelStatus.needsNewerSystem.deviceCanRun)
    }
}

// MARK: - Fitting the prompt

struct PromptLimitsTests {
    private func facts(lines: Int) -> CardFacts {
        let data = (0..<lines).map { "host 192.168.1.\($0 % 250) maker TP-Link ports 22 ssh, 80 http, 443 https, 8080 http-alt" }
            .joined(separator: "\n")
        return CardFacts(subject: .lan, title: "Local network",
                         findings: [CardFinding(risk: .critical, text: "Telnet is open on the router.")],
                         steps: [], data: data, deepData: data)
    }

    private var web: SearchPayload {
        SearchPayload(query: "TP-Link Archer C6", provider: "Test",
                      results: (0..<8).map { SearchResult(title: "Result \($0)", url: URL(string: "https://example.com/\($0)")!,
                                                          snippet: String(repeating: "A known problem of this router. ", count: 30)) })
    }

    @Test func ministralReadsThePromptAsBefore() {
        let card = facts(lines: 300)
        let user = CardPrompts.user(card, action: .deep, web: web)
        #expect(user == CardPrompts.user(card, action: .deep, web: web, limits: .full))
        // The whole data, no shortening line.
        #expect(user.contains(card.deepData))
        #expect(!user.contains("left out to fit"))
        #expect(PromptLimits.full.web == 2600 && PromptLimits.full.webShort == 1300 && PromptLimits.full.check == 1600)
    }

    @Test func appleModelsPromptFitsItsWindow() {
        for action in CardAction.allCases where action != .check {
            let system = CardPrompts.system(action, kind: .lan, web: true)
            let limits = PromptLimits.fitting(contextTokens: 4096, responseTokens: action.maxTokens, instructions: system)
            let user = CardPrompts.user(facts(lines: 400), action: action, web: web, limits: limits)
            let tokens = Double(system.count + user.count) / PromptLimits.charactersPerToken
            #expect(Int(tokens) + action.maxTokens + PromptLimits.overheadTokens <= 4096, "\(action) is \(Int(tokens)) prompt tokens")
            #expect(user.contains("left out to fit"))
            #expect(user.contains("<web>"))
        }
    }

    @Test func aSmallCardIsNotCut() {
        let card = facts(lines: 5)
        let system = CardPrompts.system(.summary, kind: .lan)
        let limits = PromptLimits.fitting(contextTokens: 4096, responseTokens: CardAction.summary.maxTokens, instructions: system)
        #expect(CardPrompts.user(card, action: .summary, limits: limits) == CardPrompts.user(card, action: .summary))
    }

    @Test func theCheckAndWhatWasSaidAreCutToo() {
        let check = CardCheck(title: "Port scan", result: String(repeating: "port 80 open\n", count: 500), tool: "scanPorts")
        let limits = PromptLimits.fitting(contextTokens: 4096, responseTokens: 200, instructions: String(repeating: "x", count: 1500))
        let user = CardPrompts.user(facts(lines: 3), action: .check, check: check, earlier: String(repeating: "said ", count: 400), limits: limits)
        #expect(user.count < limits.check + limits.earlier + 300)
        #expect(user.hasSuffix("What did this check show?"))
    }

    @Test func clippingKeepsTheStartAndSaysHowMuchIsGone() {
        let text = (1...100).map { "line \($0)" }.joined(separator: "\n")
        let clipped = CardPrompts.clip(text, to: 100)
        #expect(clipped.hasPrefix("line 1\nline 2\n"))
        // Cut at a line end, never inside a line.
        let kept = clipped.components(separatedBy: "\n[…")[0]
        #expect(kept.split(separator: "\n").allSatisfy { $0.hasPrefix("line ") && Int($0.dropFirst(5)) != nil })
        let left = 100 - kept.split(separator: "\n").count
        #expect(clipped.hasSuffix("[… \(left) more lines left out to fit the model]"))
        #expect(CardPrompts.clip(text, to: nil) == text)
        #expect(CardPrompts.clip("short", to: 100) == "short")
    }

    @Test func aRetryCutsByHowFarOverItWent() {
        let limits = PromptLimits(data: 6000, web: 2000, webShort: 1000, check: 1000, earlier: 400)
        let over = CardGeneration.retryLimits(after: AssistantEngineError.contextTooLong(tokens: 8192, context: 4096), limits: limits, hadWeb: true)
        #expect(over?.data == Int(6000 * 0.425))
        // The model did not say by how much (iOS 26.0–26.3): 60 %.
        let unknown = CardGeneration.retryLimits(after: AssistantEngineError.contextTooLong(tokens: 0, context: 0), limits: limits, hadWeb: true)
        #expect(unknown?.web == 1200)
        // Only just over: still at least a fifth off.
        let barely = CardGeneration.retryLimits(after: AssistantEngineError.contextTooLong(tokens: 4100, context: 4096), limits: limits, hadWeb: true)
        #expect(barely?.data == 4800)
        #expect(CardGeneration.retryLimits(after: AssistantEngineError.unsupportedLanguage, limits: limits, hadWeb: true) == limits.withoutWeb)
        #expect(CardGeneration.retryLimits(after: AssistantEngineError.unsupportedLanguage, limits: limits, hadWeb: false) == nil)
        #expect(CardGeneration.retryLimits(after: AssistantEngineError.guardrail, limits: limits, hadWeb: true) == nil)
    }
}

// MARK: - Generation through a stub engine

/// An engine that answers from a script: each send takes the next step, records the messages.
@MainActor
private final class StubEngine: AssistantEngine {
    enum Step {
        case text([String])
        case fail(Error)
    }

    var steps: [Step]
    var stopReason = StopReason.endOfTurn
    var sent: [[ChatMessage]] = []
    var limits = PromptLimits.fitting(contextTokens: 4096, responseTokens: 700, instructions: String(repeating: "x", count: 2000))
    private(set) var state: EngineController.State = .ready

    init(_ steps: [Step]) { self.steps = steps }

    var kind: AssistantEngineKind { .apple }
    var modelName: String { "Stub" }
    func limits(instructions: String, maxResponseTokens: Int) -> PromptLimits { limits }
    func stop() {}

    func send(messages: [ChatMessage], params: GenerationParams) -> AsyncThrowingStream<GenerationEvent, Error> {
        sent.append(messages)
        let stopReason = stopReason
        let step = steps.isEmpty ? .text([]) : steps.removeFirst()
        return AsyncThrowingStream { continuation in
            switch step {
            case .text(let pieces):
                for piece in pieces { continuation.yield(.text(piece)) }
                continuation.yield(.finished(GenerationStats(promptTokens: 0, generatedTokens: pieces.count, timeToFirstTokenSeconds: 0,
                                                             generationSeconds: 0, stopReason: stopReason)))
                continuation.finish()
            case .fail(let error):
                continuation.finish(throwing: error)
            }
        }
    }
}

@MainActor
struct CardGenerationTests {
    private let facts = CardFacts(subject: .lan, title: "Local network", findings: [CardFinding(risk: .critical, text: "Telnet is open.")], steps: [],
                                  data: (0..<400).map { "host 10.0.0.\($0 % 250) ports 22, 80, 443" }.joined(separator: "\n"), deepData: "")

    private var web: SearchPayload {
        SearchPayload(query: "router", provider: "Test",
                      results: [SearchResult(title: "Роутер", url: URL(string: "https://example.ru/")!, snippet: "Известная уязвимость роутера.")])
    }

    private func build(_ limits: PromptLimits) -> [ChatMessage] {
        [ChatMessage(.system, CardPrompts.system(.details, kind: .lan, web: true)),
         ChatMessage(.user, CardPrompts.user(facts, action: .details, web: limits.includesWeb ? web : nil, limits: limits))]
    }

    @Test func aTextStoppedByAnyLimitIsCut() async {
        for (reason, isCut) in [(StopReason.endOfTurn, false), (.maxTokens, true), (.contextFull, true), (.cancelled, false)] {
            let engine = StubEngine([.text(["Your network"])])
            engine.stopReason = reason
            let outcome = await CardGeneration.run(engine: engine, params: GenerationParams(maxTokens: 450), build: build) { _ in }
            #expect(outcome.cut == isCut, "\(reason)")
        }
    }

    @Test func textArrivesWholeSoFar() async {
        let engine = StubEngine([.text(["Your ", "network ", "is fine."])])
        var seen: [String] = []
        let outcome = await CardGeneration.run(engine: engine, params: GenerationParams(maxTokens: 450), build: build) { seen.append($0) }
        #expect(seen == ["Your ", "Your network ", "Your network is fine."])
        #expect(outcome.text == "Your network is fine.")
        #expect(outcome.state == .done)
        #expect(outcome.attempts == 1)
    }

    @Test func aPromptThatDidNotFitIsSentAgainShorter() async {
        let engine = StubEngine([.fail(AssistantEngineError.contextTooLong(tokens: 6000, context: 4096)), .text(["Fits now."])])
        let outcome = await CardGeneration.run(engine: engine, params: GenerationParams(maxTokens: 450), build: build) { _ in }
        #expect(outcome.state == .done)
        #expect(outcome.text == "Fits now.")
        #expect(engine.sent.count == 2)
        #expect(engine.sent[1][1].content.count < engine.sent[0][1].content.count)
        // The instructions stay whole: only the data is cut.
        #expect(engine.sent[1][0].content == engine.sent[0][0].content)
    }

    @Test func itGivesUpAfterThreeTriesWithAClearMessage() async {
        let tooLong = AssistantEngineError.contextTooLong(tokens: 0, context: 0)
        let engine = StubEngine([.fail(tooLong), .fail(tooLong), .fail(tooLong), .text(["never"])])
        let outcome = await CardGeneration.run(engine: engine, params: GenerationParams(maxTokens: 450), build: build) { _ in }
        #expect(outcome.state == .failed)
        #expect(outcome.attempts == CardGeneration.maxAttempts)
        #expect(outcome.text == tooLong.localizedDescription)
    }

    @Test func pagesInAnotherLanguageAreLeftOut() async {
        let engine = StubEngine([.fail(AssistantEngineError.unsupportedLanguage), .text(["Without the web."])])
        let outcome = await CardGeneration.run(engine: engine, params: GenerationParams(maxTokens: 450), build: build) { _ in }
        #expect(engine.sent[0][1].content.contains("<web>"))
        #expect(!engine.sent[1][1].content.contains("<web>"))
        #expect(outcome.droppedWeb)
        #expect(outcome.state == .done)
    }

    @Test func aGuardrailIsExplainedNotRetried() async {
        let engine = StubEngine([.fail(AssistantEngineError.guardrail), .text(["never"])])
        let outcome = await CardGeneration.run(engine: engine, params: GenerationParams(maxTokens: 450), build: build) { _ in }
        #expect(engine.sent.count == 1)
        #expect(outcome.state == .failed)
        #expect(outcome.text == AssistantEngineError.guardrail.localizedDescription)
    }

    @Test func ministralGetsTheFullPromptOnce() async {
        let engine = StubEngine([.text(["ok"])])
        engine.limits = .full
        _ = await CardGeneration.run(engine: engine, params: GenerationParams(maxTokens: 450), build: build) { _ in }
        #expect(engine.sent.count == 1)
        #expect(engine.sent[0] == build(.full))
    }
}

// MARK: - Apple's errors

#if canImport(FoundationModels)
struct AppleModelErrorTests {
    @Test func frameworkErrorsBecomeTheCardsOwn() throws {
        guard #available(iOS 26.0, *) else { return }
        let context = LanguageModelSession.GenerationError.Context(debugDescription: "test")
        func mapped(_ error: Error) -> AssistantEngineError? { AppleModelEngine.engineError(error) as? AssistantEngineError }
        #expect(mapped(LanguageModelSession.GenerationError.exceededContextWindowSize(context)) == .contextTooLong(tokens: 0, context: 0))
        #expect(mapped(LanguageModelSession.GenerationError.guardrailViolation(context)) == .guardrail)
        #expect(mapped(LanguageModelSession.GenerationError.unsupportedLanguageOrLocale(context)) == .unsupportedLanguage)
        #expect(mapped(LanguageModelSession.GenerationError.rateLimited(context)) == .rateLimited)
        #expect(mapped(LanguageModelSession.GenerationError.refusal(.init(transcriptEntries: []), context)) == .refusal)
        if #available(iOS 27.0, *) {
            let over = LanguageModelError.contextSizeExceeded(.init(contextSize: 4096, tokenCount: 5000, debugDescription: "test"))
            #expect(mapped(over) == .contextTooLong(tokens: 5000, context: 4096))
        }
        // The iOS 26.3 simulator without the model's files: a bare NSError of the framework's domain.
        let bare = NSError(domain: "FoundationModels.LanguageModelSession.GenerationError", code: -1)
        #expect(mapped(bare) == .unavailable)
        // Anything else passes through as it is.
        #expect(mapped(URLError(.notConnectedToInternet)) == nil)
    }
}
#endif
