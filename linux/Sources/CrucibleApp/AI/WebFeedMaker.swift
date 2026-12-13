import CrucibleCore
import CrucibleWeb
import Foundation
import MidgarCore

/// The instructions of a custom feed's two Linux-only aliases, bundled from `Resources/AI` and kept out of `tools/ai`, the
/// registry the hosted features share.
enum WebFeedInstructions {
    static let plan = "youtube.feed.plan"
    static let pick = "youtube.feed.pick"

    static let bundled: OpenAICompatiblePrompts? = {
        guard let url = Bundle.module.url(forResource: "youtube-feeds", withExtension: "json"), let data = try? Data(contentsOf: url) else { return nil }
        return OpenAICompatiblePrompts(aliasesJSON: data) { alias in
            Bundle.module.url(forResource: alias, withExtension: "txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        }
    }()
}

/// What a custom feed is doing, for the line beside the spinner.
enum WebFeedStep: Equatable {
    case understanding
    case searching
    case choosing
}

/// Why a custom feed came out empty or did not come at all, each with its own next step for the person.
enum WebFeedFailure: Error {
    case notConfigured
    case brain(HostedBrainError)
    case searchFailed(String)
    case nothingFound
    case nothingFits(note: String)

    /// The words the screen shows for this failure.
    var message: String {
        switch self {
        case .notConfigured, .brain(.unavailable): WebFeedCopy.notConfigured
        case .brain(let error): OwnModelCopy.refusal(error)
        case .searchFailed(let text): text
        case .nothingFound: WebFeedCopy.nothingFound
        case .nothingFits(let note): note.isEmpty ? WebFeedCopy.nothingFits : note
        }
    }
}

/// Custom feeds for YouTube. A sentence becomes searches and limits through the person's own model (`youtube.feed.plan`),
/// YouTube's results come through yt-dlp, and the model chooses among them (`youtube.feed.pick`). What reaches the model is
/// the sentence and each result's title, channel, length, views and description; what reaches YouTube is the search words
/// the person's model wrote. Crucible never calls Midgar's hosted model for a feed.
@MainActor
enum WebFeedMaker {
    static func create(request: String, progress: (WebFeedStep) -> Void = { _ in }) async throws(WebFeedFailure) -> WebCustomFeed {
        let sentence = WebFeedText.cleaned(request, limit: WebFeedPrompts.requestLimit)
        let brain = try makeBrain()
        progress(.understanding)
        let reply = try await ask(brain, alias: WebFeedInstructions.plan, input: WebFeedPrompts.planInput(sentence, year: currentYear))
        guard let plan = WebFeedPlan.parse(reply) else { throw .brain(.failed) }
        let picks = try await choose(brain, plan: plan, request: sentence, progress: progress)
        let now = Date()
        let feed = WebCustomFeed(request: sentence, title: plan.title.isEmpty ? WebFeedText.cleaned(sentence, limit: 40) : plan.title,
                                 plan: plan, picks: picks, createdAt: now, refreshedAt: now)
        WebService.shared.library.saveCustomFeed(feed)
        MidgarLog.info("Custom feed \(feed.id) kept \(picks.count) videos for \(plan.queries.count) searches", category: .networking)
        return feed
    }

    static func refresh(_ feed: WebCustomFeed, progress: (WebFeedStep) -> Void = { _ in }) async throws(WebFeedFailure) -> WebCustomFeed {
        let brain = try makeBrain()
        let picks = try await choose(brain, plan: feed.plan, request: feed.request, progress: progress)
        let updated = feed.refreshed(picks: picks, at: Date())
        WebService.shared.library.saveCustomFeed(updated)
        return updated
    }

    private static func choose(_ brain: OpenAICompatibleBrain, plan: WebFeedPlan, request: String,
                               progress: (WebFeedStep) -> Void) async throws(WebFeedFailure) -> [WebFeedPick] {
        progress(.searching)
        let results = try await search(plan)
        let candidates = WebFeedPool.candidates(results, plan: plan)
        guard !candidates.isEmpty else { throw .nothingFound }
        progress(.choosing)
        let reply = try await ask(brain, alias: WebFeedInstructions.pick, input: WebFeedPrompts.pickInput(request, candidates: candidates))
        guard let answer = WebFeedChoice.read(reply, candidates: candidates) else { throw .brain(.failed) }
        guard !answer.picks.isEmpty else { throw .nothingFits(note: answer.note) }
        return answer.picks
    }

    private static func search(_ plan: WebFeedPlan) async throws(WebFeedFailure) -> [[WebEntry]] {
        let addresses = plan.queries.map { plan.searchAddress(for: $0) }
        do {
            return try await withThrowingTaskGroup(of: (Int, [WebEntry]).self) { group in
                for (index, address) in addresses.enumerated() {
                    group.addTask {
                        let listing = try await WebService.shared.listing(address, limit: WebFeedPlan.resultsPerQuery, fresh: true)
                        return (index, listing.entries)
                    }
                }
                var lists = [[WebEntry]](repeating: [], count: addresses.count)
                for try await (index, entries) in group {
                    lists[index] = entries
                }
                return lists
            }
        } catch {
            throw .searchFailed(WebService.message(for: error))
        }
    }

    private static func ask(_ brain: OpenAICompatibleBrain, alias: String, input: String) async throws(WebFeedFailure) -> String {
        do {
            return try await brain.ask(alias: alias, input: input, language: HostedBrain.language)
        } catch {
            throw .brain(error)
        }
    }

    private static func makeBrain() throws(WebFeedFailure) -> OpenAICompatibleBrain {
        guard let prompts = WebFeedInstructions.bundled, let brain = OwnModel.brain(prompts: prompts) else { throw .notConfigured }
        return brain
    }

    private static var currentYear: Int {
        Calendar(identifier: .gregorian).component(.year, from: Date())
    }
}
