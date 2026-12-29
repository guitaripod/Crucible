import Foundation
import MidgarCore

/// Subtitles Crucible Server made: written beside the video in `language`, from the video's own subtitles in another
/// language (`origin` "subtitles") or from its speech, with the stream Plex lists them as once it has looked.
package struct CompanionSubtitles: Decodable, Equatable, Sendable {
    package let language: String
    package let origin: String
    package let cues: Int
    package let file: String
    package let streamId: Int?
    package let seconds: Int
}

/// What Crucible Server is doing for the subtitles right now. `fraction` is how much of the work on the lines is done,
/// translation and check together; the steps around it cannot say how long they take.
package struct SubtitleStep: Decodable, Equatable, Sendable {
    package enum Stage: String, Sendable {
        case reading
        case listening
        case translating
        case checking
        case adding
    }

    /// Nil before the server has said anything, and for a step this version does not know.
    package let stage: Stage?
    package let fraction: Double?

    package static let asking = SubtitleStep(stage: nil)

    package init(stage: Stage?, fraction: Double? = nil) {
        self.stage = stage
        self.fraction = fraction.map { min(max($0, 0), 1) }
    }

    private enum CodingKeys: String, CodingKey {
        case stage
        case fraction
    }

    package init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(stage: try values.decodeIfPresent(String.self, forKey: .stage).flatMap(Stage.init), fraction: try values.decodeIfPresent(Double.self, forKey: .fraction))
    }
}

/// Subtitles made on demand by the paired Crucible Server, for every player. The making belongs to the title and not to the
/// player that asked, so a player closed and opened again, or opened meanwhile, shows it and gets its result.
@MainActor
package final class SubtitleMaking {
    package enum Event: Equatable, Sendable {
        case step(SubtitleStep)
        case made(CompanionSubtitles)
        case failed(CompanionError)
    }

    package typealias Maker = @MainActor (_ ratingKey: String, _ onStep: @escaping @Sendable @MainActor (SubtitleStep) -> Void) async throws(CompanionError) -> CompanionSubtitles

    package static let shared = SubtitleMaking()

    private let maker: Maker
    private var steps = [String: SubtitleStep]()
    private var observers = [UUID: @MainActor (String, Event) -> Void]()

    package init(maker: @escaping Maker = SubtitleMaking.askServer) {
        self.maker = maker
    }

    /// Whether this device can ask: a Crucible Server is paired. A server too old to make subtitles says so when asked.
    package var canOffer: Bool {
        #if DEBUG
        if Self.stagedEnding != nil { return true }
        #endif
        return CompanionClient.paired() != nil
    }

    /// The step the subtitles of `ratingKey` are at, or nil when none are being made.
    package func step(of ratingKey: String) -> SubtitleStep? {
        steps[ratingKey]
    }

    /// Asks the server for subtitles of `ratingKey` in this device's language; the observers hear how it goes. Asked again
    /// meanwhile, it goes on with what is under way.
    package func start(ratingKey: String) {
        guard steps[ratingKey] == nil else { return }
        MidgarLog.notice("Asking Crucible Server for subtitles ratingKey=\(ratingKey)", category: .playback)
        advance(ratingKey, to: .asking)
        Task {
            let event: Event
            do throws(CompanionError) {
                let made = try await maker(ratingKey) { [weak self] step in self?.advance(ratingKey, to: step) }
                MidgarLog.notice("Crucible Server made subtitles ratingKey=\(ratingKey) cues=\(made.cues) stream=\(made.streamId.map(String.init) ?? "none") in \(made.seconds) s", category: .playback)
                event = .made(made)
            } catch {
                MidgarLog.error("Crucible Server could not make subtitles ratingKey=\(ratingKey): \(error)", category: .playback)
                event = .failed(error)
            }
            steps[ratingKey] = nil
            tell(ratingKey, event)
        }
    }

    @discardableResult
    package func addObserver(_ handler: @escaping @MainActor (_ ratingKey: String, _ event: Event) -> Void) -> UUID {
        let token = UUID()
        observers[token] = handler
        return token
    }

    package func removeObserver(_ token: UUID) {
        observers[token] = nil
    }

    private func advance(_ ratingKey: String, to step: SubtitleStep) {
        guard steps[ratingKey] != step else { return }
        steps[ratingKey] = step
        tell(ratingKey, .step(step))
    }

    private func tell(_ ratingKey: String, _ event: Event) {
        observers.values.forEach { $0(ratingKey, event) }
    }

    package static func askServer(_ ratingKey: String, _ onStep: @escaping @Sendable @MainActor (SubtitleStep) -> Void) async throws(CompanionError) -> CompanionSubtitles {
        #if DEBUG
        if let ending = stagedEnding { return try await staged(ending, onStep) }
        #endif
        guard let client = CompanionClient.paired() else { throw .notPaired }
        return try await client.makeSubtitles(item: ratingKey, onStep: onStep)
    }

    #if DEBUG
    /// How `CRUCIBLE_SUBTITLES` has a making of about twenty seconds end without any server, for a screenshot or a UI test:
    /// `fail`, `unlisted` (Plex never listed the file), `old` (a server that names no steps), or the id of a stream to turn on.
    private static let stagedEnding = ProcessInfo.processInfo.environment["CRUCIBLE_SUBTITLES"]

    private static func staged(_ ending: String, _ onStep: @MainActor (SubtitleStep) -> Void) async throws(CompanionError) -> CompanionSubtitles {
        let lines = (0...8).map { SubtitleStep(stage: $0 < 5 ? .translating : .checking, fraction: Double($0) / 8) }
        for step in [SubtitleStep(stage: .listening)] + lines + [SubtitleStep(stage: .adding)] {
            try? await Task.sleep(for: .milliseconds(1800))
            if ending != "old" { onStep(step) }
        }
        try? await Task.sleep(for: .seconds(2))
        if ending == "fail" { throw .failed("The model server did not answer.") }
        return CompanionSubtitles(language: "en", origin: "speech", cues: 312, file: "Episode.en.ass", streamId: Int(ending), seconds: 20)
    }
    #endif
}

/// One player's view of the making of the title on its screen: what its card should show and which stream to turn on. The
/// player says which title it plays; what happens to other titles' subtitles never reaches it.
@MainActor
package final class SubtitleMakingWatch {
    package enum Change: Equatable, Sendable {
        /// Show this on the card.
        case show(SubtitleMakingStatus)
        /// Turn on this stream, then show that it is on.
        case turnOn(streamId: Int)
        /// The title on screen has nothing being made.
        case clear
    }

    private let making: SubtitleMaking
    private let ratingKey: @MainActor () -> String?
    private let onChange: @MainActor (Change) -> Void
    private var token: UUID?

    package init(making: SubtitleMaking = .shared, ratingKey: @escaping @MainActor () -> String?, onChange: @escaping @MainActor (Change) -> Void) {
        self.making = making
        self.ratingKey = ratingKey
        self.onChange = onChange
        token = making.addObserver { [weak self] key, event in self?.heard(event, about: key) }
    }

    deinit {
        guard let token else { return }
        Task { @MainActor [making] in making.removeObserver(token) }
    }

    /// Another title took the screen: its own making shows, or none.
    package func titleChanged() {
        guard let key = ratingKey(), let step = making.step(of: key) else { return onChange(.clear) }
        onChange(.show(.working(step)))
    }

    private func heard(_ event: SubtitleMaking.Event, about key: String) {
        guard key == ratingKey() else { return }
        switch event {
        case .step(let step):
            onChange(.show(.working(step)))
        case .made(let made):
            guard let id = made.streamId else { return onChange(.show(.unlisted)) }
            onChange(.turnOn(streamId: id))
        case .failed(let error):
            onChange(.show(.failed(SubtitleMakingCopy.failure(error))))
        }
    }
}

/// What a player's card says about the subtitles being made.
package enum SubtitleMakingStatus: Equatable, Sendable {
    case working(SubtitleStep)
    /// They are on.
    case ready
    /// They are written, and Plex has not listed them yet.
    case unlisted
    case failed(String)

    package var isWorking: Bool {
        if case .working = self { return true }
        return false
    }

    /// How much of the work is done, or nil while that cannot be known and the card spins instead.
    package var fraction: Double? {
        switch self {
        case .working(let step): step.fraction
        case .ready: 1
        case .unlisted, .failed: nil
        }
    }

    package var percent: String? {
        guard isWorking, let fraction else { return nil }
        return fraction.formatted(.percent.precision(.fractionLength(0)).locale(Formatters.interfaceLocale))
    }

    package var title: String {
        switch self {
        case .working: SubtitleMakingCopy.making
        case .ready: SubtitleMakingCopy.ready
        case .unlisted: SubtitleMakingCopy.unlistedTitle
        case .failed: SubtitleMakingCopy.failedTitle
        }
    }

    package var detail: String? {
        switch self {
        case .working(let step): SubtitleMakingCopy.detail(step.stage)
        case .ready: nil
        case .unlisted: SubtitleMakingCopy.unlistedDetail
        case .failed(let message): message
        }
    }

    /// How long the whole card stays up before it shrinks to its ring (working) or leaves (over).
    package var readingTime: Duration {
        switch self {
        case .working: .seconds(6)
        case .ready: .seconds(4)
        case .unlisted, .failed: .seconds(9)
        }
    }
}

/// The words every player uses to offer subtitles from Crucible Server.
package enum SubtitleMakingCopy {
    /// This device's language by name, in that language's own words where the interface uses it.
    package static var languageName: String {
        let code = Bundle.main.preferredLocalizations.first ?? "en"
        return Formatters.interfaceLocale.localizedString(forLanguageCode: code) ?? code
    }

    package static var offer: String {
        String(localized: "Make Subtitles in \(languageName)", comment: "Player subtitle menu: ask Crucible Server to translate subtitles into the device's language, e.g. Make Subtitles in English")
    }

    package static var offerDetail: String {
        String(localized: "Crucible Server translates them in about a minute", comment: "Player subtitle menu: under Make Subtitles in English")
    }

    package static var making: String {
        String(localized: "Making Subtitles in \(languageName)…", comment: "Player subtitle menu and message while Crucible Server makes subtitles, e.g. Making Subtitles in English…")
    }

    package static var ready: String {
        String(localized: "Subtitles in \(languageName) are on", comment: "Player message once Crucible Server made subtitles and they show, e.g. Subtitles in English are on")
    }

    package static var failedTitle: String {
        String(localized: "Couldn't Make Subtitles", comment: "Alert title when Crucible Server could not make subtitles")
    }

    package static var unlistedTitle: String {
        String(localized: "Subtitles in \(languageName) Are Made", comment: "Player card: Crucible Server wrote the subtitles but Plex has not listed them yet, e.g. Subtitles in English Are Made")
    }

    package static var unlistedDetail: String {
        String(localized: "Plex hasn't listed them yet. Play this again in a few minutes to use them.", comment: "Player card, under Subtitles in English Are Made")
    }

    /// What Crucible Server is doing, in a line under Making Subtitles in English….
    package static func detail(_ stage: SubtitleStep.Stage?) -> String {
        switch stage {
        case nil: String(localized: "Keep watching. They turn on by themselves.", comment: "Player card while Crucible Server makes subtitles, before it says what it is doing")
        case .reading: String(localized: "Reading the subtitles it has", comment: "Player card while Crucible Server makes subtitles: it reads the video's own subtitles in another language")
        case .listening: String(localized: "Listening to what is said", comment: "Player card while Crucible Server makes subtitles: it transcribes the video's speech")
        case .translating: String(localized: "Translating the lines", comment: "Player card while Crucible Server makes subtitles")
        case .checking: String(localized: "Checking every line", comment: "Player card while Crucible Server makes subtitles: it reads the translation again beside the original")
        case .adding: String(localized: "Adding them to Plex", comment: "Player card while Crucible Server makes subtitles: the file is written and Plex is asked to list it")
        }
    }

    /// The menu row's second line while they are being made: the step, and how far it has come where that is known.
    package static func menuDetail(_ step: SubtitleStep) -> String {
        let status = SubtitleMakingStatus.working(step)
        return [status.percent, status.detail].compactMap { $0 }.joined(separator: " · ")
    }

    package static func failure(_ error: CompanionError) -> String {
        if case .refused(let message) = error, message.contains("404") || message.lowercased().contains("not found") {
            return String(localized: "Update Crucible Server to make subtitles.", comment: "Crucible Server error when the server is too old to make subtitles")
        }
        return error.message
    }
}
