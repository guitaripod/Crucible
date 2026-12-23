import Foundation
#if canImport(os)
import os
#endif

extension Notification.Name {
    /// Posted on the main thread after something was covered or shown: a rule, a title's exception, or a tap that shows one
    /// thing for now. Screens draw what they cover again.
    package static let coversChanged = Notification.Name("crucible.coversChanged")
}

/// What is covered and what is not. The rules and the titles that differ from them are choices that follow the person
/// (`ChoiceStore`); what they tapped to see stays open on this device until the app closes.
package final class CoverBook: Sendable {
    package static let shared = CoverBook()

    static let legacyShieldPrefix = "spoiler_shield."
    private static let titlePrefix = "cover.title/"
    private static let everything = "*"
    /// How many titles met on Trakt are remembered as the viewer's own copies before starting over.
    private static let mostKnown = 2000

    private struct Session {
        /// "scores|server/42" for one thing, "*|server/42" for all of a title's.
        var opened: Set<String> = []
        /// The viewer's own copy behind an id another service gave the title.
        var known: [String: CoverSubject] = [:]
    }

    private let store: ChoiceStore
    private let session = OSAllocatedUnfairLock(initialState: Session())

    package init(store: ChoiceStore = .shared) {
        self.store = store
        _ = NotificationCenter.default.addObserver(forName: .choicesChanged, object: store, queue: nil) { _ in Self.announce() }
    }

    // MARK: - Asking

    package func covers(_ topic: CoverTopic, of subject: CoverSubject) -> Bool {
        let subject = known(subject)
        guard !isOpened(topic, of: subject) else { return false }
        return isCoverable(topic, of: subject)
    }

    /// Whether anything about `subject` is covered now.
    package func coversAnything(of subject: CoverSubject) -> Bool {
        known(subject).kind.topics.contains { covers($0, of: subject) }
    }

    /// Whether the rules cover `topic`, whatever was tapped to see it.
    private func isCoverable(_ topic: CoverTopic, of subject: CoverSubject) -> Bool {
        let rule = rule(for: topic)
        let bySettings = rule == .always || (rule == .untilWatched && !subject.isWatched)
        switch exception(for: subject) {
        case .open: return false
        case .shield: return bySettings || (CoverTopic.episodeDetails.contains(topic) && !subject.isWatched)
        case .covered: return bySettings || (topic != .stars && !subject.isWatched)
        case nil: return bySettings
        }
    }

    private func isOpened(_ topic: CoverTopic, of subject: CoverSubject) -> Bool {
        session.withLock { session in
            guard !session.opened.isEmpty else { return false }
            return [topic.rawValue, Self.everything].contains { session.opened.contains(Self.mark($0, subject.id)) }
                || session.opened.contains(Self.mark(Self.everything, subject.title))
        }
    }

    // MARK: - Showing for now

    /// Shows one thing about `subject` until the app closes.
    package func open(_ topic: CoverTopic, of subject: CoverSubject) {
        mark(topic.rawValue, of: subject)
    }

    /// Shows everything about `subject` until the app closes: for a show, its episodes too.
    package func openAll(of subject: CoverSubject) {
        mark(Self.everything, of: subject)
    }

    /// Covers `subject` again after it was shown for now.
    package func close(_ subject: CoverSubject) {
        let id = known(subject).id
        session.withLock { session in session.opened = session.opened.filter { !$0.hasSuffix("|\(id)") } }
        Self.announce()
    }

    /// Whether something about `subject` is on show only for now.
    package func isOpenForNow(_ subject: CoverSubject) -> Bool {
        let subject = known(subject)
        return subject.kind.topics.contains { isCoverable($0, of: subject) && isOpened($0, of: subject) }
    }

    private func mark(_ what: String, of subject: CoverSubject) {
        let id = known(subject).id
        session.withLock { _ = $0.opened.insert(Self.mark(what, id)) }
        Self.announce()
    }

    private static func mark(_ what: String, _ id: String) -> String { "\(what)|\(id)" }

    // MARK: - Rules

    package func rule(for topic: CoverTopic) -> CoverRule {
        guard let rule = store.value(topic.name).flatMap(CoverRule.init(rawValue:)), topic.rules.contains(rule) else { return .shown }
        return rule
    }

    /// Has `topic` follow `rule` from now on, covering again what was tapped to see.
    package func set(_ rule: CoverRule, for topic: CoverTopic) {
        guard rule != self.rule(for: topic) else { return }
        session.withLock { $0.opened = [] }
        store.set(rule.rawValue, for: topic.name)
    }

    /// The preset the rules match, or none once a topic was set on its own.
    package var preset: CoverPreset? {
        CoverPreset.allCases.first { preset in CoverTopic.allCases.allSatisfy { rule(for: $0) == preset.rule(for: $0) } }
    }

    package func apply(_ preset: CoverPreset) {
        session.withLock { $0.opened = [] }
        let changed = CoverTopic.allCases.filter { rule(for: $0) != preset.rule(for: $0) }
        store.set(Dictionary(uniqueKeysWithValues: changed.map { ($0.name, preset.rule(for: $0).rawValue) }))
    }

    package func exception(for subject: CoverSubject) -> CoverException? {
        store.value(Self.name(of: known(subject))).flatMap(CoverException.init(rawValue:))
    }

    package func set(_ exception: CoverException?, for subject: CoverSubject) {
        let subject = known(subject)
        session.withLock { session in session.opened = session.opened.filter { !$0.hasSuffix("|\(subject.id)") && !$0.hasSuffix("|\(subject.title)") } }
        store.set(exception?.rawValue, for: Self.name(of: subject))
        Self.announce()
    }

    /// The name a title's exception is kept under, in the letters Crucible Server takes.
    private static func name(of subject: CoverSubject) -> String {
        let sound = subject.title.unicodeScalars.map { scalar in
            scalar.isASCII && (scalar.properties.isAlphabetic || scalar.properties.numericType != nil || "-._/:".unicodeScalars.contains(scalar)) ? Character(scalar) : "-"
        }
        return String((titlePrefix + String(sound)).prefix(160))
    }

    /// How many shows and movies have an exception of their own.
    package var exceptionCount: Int {
        store.all.filter { $0.key.hasPrefix(Self.titlePrefix) && $0.value.value != nil }.count
    }

    /// Every show and movie follows the rules again.
    package func forgetExceptions() {
        let names = store.all.filter { $0.key.hasPrefix(Self.titlePrefix) && $0.value.value != nil }.keys
        store.set(Dictionary(uniqueKeysWithValues: names.map { ($0, nil) }))
    }

    // MARK: - The viewer's own copy

    /// Remembers that `other`, a title as Trakt names it, is the viewer's `subject`, so its rules, its exception and whether it
    /// was watched count wherever the title turns up.
    package func know(_ other: CoverSubject, as subject: CoverSubject) {
        session.withLock { session in
            if session.known.count >= Self.mostKnown { session.known = [:] }
            session.known[other.id] = subject
        }
    }

    private func known(_ subject: CoverSubject) -> CoverSubject {
        session.withLock { $0.known[subject.id] } ?? subject
    }

    // MARK: - From before

    /// Spoiler Shield used to be a list of shows on each device; those shows become exceptions the person's devices share.
    static func adoptLegacyShield(profile: String, into choices: inout [String: Choice], defaults: UserDefaults) -> Bool {
        let key = legacyShieldPrefix + profile
        guard let shows = defaults.stringArray(forKey: key) else { return false }
        guard shows.isEmpty || ServerBootstrap.savedMachineIdentifier != nil else { return false }
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        for show in shows {
            let name = "\(titlePrefix)\(ServerBootstrap.savedMachineIdentifier ?? "")/\(show)"
            if choices[name] == nil { choices[name] = Choice(value: CoverException.shield.rawValue, changed: now) }
        }
        defaults.removeObject(forKey: key)
        return true
    }

    private static func announce() {
        if Thread.isMainThread {
            NotificationCenter.default.post(name: .coversChanged, object: nil)
        } else {
            DispatchQueue.main.async { NotificationCenter.default.post(name: .coversChanged, object: nil) }
        }
    }
}
