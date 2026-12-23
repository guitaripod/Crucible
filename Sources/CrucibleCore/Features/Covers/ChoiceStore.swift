import Foundation
#if canImport(os)
import os
#endif

/// One thing a person chose, under a name of its own, with the moment they chose it: what lets the later of two devices win.
/// No value is a choice taken back.
package struct Choice: Codable, Equatable, Sendable {
    package var value: String?
    /// Milliseconds since 1970.
    package var changed: Int64

    package init(value: String?, changed: Int64) {
        self.value = value
        self.changed = changed
    }
}

extension Notification.Name {
    /// Posted on the main thread after a choice changed, here or on another of the person's devices.
    package static let choicesChanged = Notification.Name("crucible.choicesChanged")
}

/// The choices that follow a person to all of their devices. Each device keeps its own copy, one for each Plex Home profile, so
/// nothing waits for a server; `ChoiceSync` hands it to Crucible Server and brings back what the others chose.
package final class ChoiceStore: Sendable {
    package static let shared = ChoiceStore()

    private static let prefix = "choices."

    private struct Kept {
        var profile: String?
        var choices: [String: Choice] = [:]
    }

    nonisolated(unsafe) private let defaults: UserDefaults
    private let currentProfile: @Sendable () -> String
    private let kept = OSAllocatedUnfairLock(initialState: Kept())

    package init(defaults: UserDefaults = .standard, profile: @escaping @Sendable () -> String = { HomeProfiles.active?.id ?? "account" }) {
        self.defaults = defaults
        currentProfile = profile
    }

    package func value(_ name: String) -> String? {
        all[name]?.value
    }

    package var all: [String: Choice] {
        kept.withLock { kept in
            read(&kept)
            return kept.choices
        }
    }

    /// Keeps `value` under `name` as chosen now.
    package func set(_ value: String?, for name: String, now: Date = Date()) {
        set([name: value], now: now)
    }

    /// Keeps several choices as made at one moment, always later than what they replace, so a clock set back cannot lose them.
    package func set(_ values: [String: String?], now: Date = Date()) {
        let changed = kept.withLock { kept in
            read(&kept)
            let new = values.filter { kept.choices[$0.key]?.value != $0.value }
            guard !new.isEmpty else { return false }
            for (name, value) in new {
                let moment = max(Int64(now.timeIntervalSince1970 * 1000), (kept.choices[name]?.changed ?? 0) + 1)
                kept.choices[name] = Choice(value: value, changed: moment)
            }
            write(kept)
            return true
        }
        if changed { announce() }
    }

    /// What this device chose later than `server` did, which the server is still owed.
    package func later(than server: [String: Choice]) -> [String: Choice] {
        all.filter { name, choice in
            guard let theirs = server[name] else { return true }
            return theirs.value != choice.value && choice.changed > theirs.changed
        }
    }

    /// Takes from `server` what was chosen later than here, and the server's moment for what both agree on.
    package func adopt(_ server: [String: Choice]) {
        let changed = kept.withLock { kept in
            read(&kept)
            let before = kept.choices
            for (name, theirs) in server {
                if let mine = kept.choices[name], mine.value != theirs.value, mine.changed > theirs.changed { continue }
                kept.choices[name] = theirs
            }
            guard kept.choices != before else { return false }
            write(kept)
            return kept.choices.contains { before[$0.key]?.value != $0.value.value }
        }
        if changed { announce() }
    }

    /// Reads again, after another profile started watching.
    package func reload() {
        let changed = kept.withLock { kept in
            let before = kept
            kept.profile = nil
            read(&kept)
            return before.profile != nil && before.choices != kept.choices
        }
        if changed { announce() }
    }

    /// Signing out: the next account's choices are its own.
    package func forgetAll() {
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(Self.prefix) || key.hasPrefix(CoverBook.legacyShieldPrefix) {
            defaults.removeObject(forKey: key)
        }
        kept.withLock { $0 = Kept() }
        announce()
    }

    private func read(_ kept: inout Kept) {
        guard kept.profile == nil else { return }
        let profile = currentProfile()
        kept.profile = profile
        kept.choices = defaults.data(forKey: Self.prefix + profile).flatMap { try? JSONDecoder().decode([String: Choice].self, from: $0) } ?? [:]
        guard CoverBook.adoptLegacyShield(profile: profile, into: &kept.choices, defaults: defaults) else { return }
        write(kept)
    }

    private func write(_ kept: Kept) {
        guard let profile = kept.profile, let data = try? JSONEncoder().encode(kept.choices) else { return }
        defaults.set(data, forKey: Self.prefix + profile)
    }

    private func announce() {
        if Thread.isMainThread {
            NotificationCenter.default.post(name: .choicesChanged, object: self)
        } else {
            DispatchQueue.main.async { NotificationCenter.default.post(name: .choicesChanged, object: self) }
        }
    }
}
