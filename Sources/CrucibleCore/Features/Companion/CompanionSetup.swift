import Foundation

/// Setting Crucible Server up as the guided screen walks it: get it onto the computer with Plex, pair this device, done.
/// The screen finds the server by itself once it answers beside Plex, so the first step ticks without being told.
package struct CompanionSetup: Equatable, Sendable {
    package enum Step: Int, CaseIterable, Sendable {
        case install, pair, done

        /// The step's name in a note about where setting up stopped.
        package var name: String {
            switch self {
            case .install: "install"
            case .pair: "pair"
            case .done: "done"
            }
        }
    }

    /// Where a step stands: behind the viewer, the one to do now, or still ahead.
    package enum Phase: Equatable, Sendable {
        case finished, now, ahead
    }

    /// A server that answers beside Plex and has not been paired with yet.
    package struct Found: Equatable, Sendable {
        package var name: String
        package var version: String

        package init(name: String, version: String) {
            self.name = name
            self.version = version
        }
    }

    package var found: Found?
    /// The name of the server this device paired with.
    package var paired: String?

    package init(found: Found? = nil, paired: String? = nil) {
        self.found = found
        self.paired = paired
    }

    /// The step to do now. Pairing from a scanned code needs no server found first, so being paired settles everything.
    package var current: Step {
        if paired != nil { return .done }
        return found == nil ? .install : .pair
    }

    package func phase(of step: Step) -> Phase {
        if paired != nil { return .finished }
        if step.rawValue < current.rawValue { return .finished }
        return step == current ? .now : .ahead
    }
}

/// The code `crucible-server setup` prints under its QR code, as someone types it: 26 letters and digits in fours.
package enum PairingCode {
    package static let length = 26
    private static let alphabet = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
    /// The digits the code never uses, read as the letters they are mistaken for.
    private static let lookalikes: [Character: Character] = ["0": "O", "1": "I", "8": "B"]

    /// The code's own characters in what was typed or pasted, in capitals, without the dashes.
    package static func cleaned(_ typed: String) -> String {
        String(typed.uppercased().compactMap { lookalikes[$0] ?? (alphabet.contains($0) ? $0 : nil) }.prefix(length))
    }

    /// What the field shows for what was typed: `KQ7M-2XRD-…`, as the terminal prints it.
    package static func formatted(_ typed: String) -> String {
        let characters = Array(cleaned(typed))
        return stride(from: 0, to: characters.count, by: 4).map { String(characters[$0..<min($0 + 4, characters.count)]) }.joined(separator: "-")
    }

    /// Whether every character of a code is there, so pairing can start without another tap.
    package static func isComplete(_ typed: String) -> Bool {
        let code = cleaned(typed)
        return code.count == length && Base32.decode(code)?.count == 16
    }
}

/// Whether setting Crucible Server up was easy, as the viewer says after pairing.
package enum SetupVerdict: String, Sendable {
    case easy, hard
}

/// A note to Marcus about setting Crucible Server up, as a mail the viewer writes and sends themselves.
package enum CompanionSetupFeedback {
    package static let address = LiveTVCopy.feedbackAddress
    package static let subject = "Crucible Server setup"

    /// A mail with nothing written yet over one line of what the app knows about where setup stands: the version, the
    /// step, and whether the server was found. Nothing about the library or the person.
    package static func mail(_ setup: CompanionSetup, verdict: SetupVerdict? = nil, device: String) -> URL? {
        let facts = ["Crucible \(AppInfo.versionSummary)", device, "step: \(setup.current.name)", "server found: \(setup.found == nil && setup.paired == nil ? "no" : "yes")"]
            + (verdict.map { ["setup was \($0.rawValue)"] } ?? [])
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = address
        components.queryItems = [URLQueryItem(name: "subject", value: subject), URLQueryItem(name: "body", value: "\n\n\n" + facts.joined(separator: " · "))]
        return components.url
    }
}

/// The words of the guided setup.
package enum CompanionSetupCopy {
    package static let installTitle = String(localized: "Start it on the computer with Plex", comment: "Crucible Server setup, step 1 title")
    package static let installBody = String(
        localized: "One line does it, and it asks you nothing.",
        comment: "Crucible Server setup, step 1: the install command shown below is all the computer needs"
    )
    package static let sendHint = String(
        localized: "Send the instructions to that computer.",
        comment: "Crucible Server setup, step 1, first thing to do, above the button Send to My Computer"
    )
    package static let terminalHint = String(
        localized: "Open Terminal there. On a Mac, press ⌘ and Space, type Terminal and press Return.",
        comment: "Crucible Server setup, step 1, second thing to do: how to open the Terminal app on the computer"
    )
    package static let pasteHint = String(
        localized: "Paste this line and press Return.",
        comment: "Crucible Server setup, step 1, third thing to do, above the install command"
    )
    package static let copy = String(localized: "Copy", comment: "Button that copies the Crucible Server install command")
    package static let copied = String(localized: "Copied", comment: "Shown on the Copy button right after the Crucible Server install command was copied")
    package static let send = String(localized: "Send to My Computer", comment: "Button that shares the Crucible Server install command, by AirDrop, Mail or Messages, to the computer with Plex")
    package static let platforms = String(
        localized: "For a Mac or a Linux computer. Plex on Windows or a NAS runs it with Docker.",
        comment: "Crucible Server setup, step 1 footnote: which computers the install command works on"
    )
    package static let dockerSteps = String(localized: "Docker Instructions", comment: "Link to how to run Crucible Server with Docker")
    package static let pairTitle = String(localized: "Scan the code on its screen", comment: "Crucible Server setup, step 2 title")
    package static let pairBody = String(
        localized: "A moment later that window shows a square code. Scan it and you're done. Nothing to type, nothing to choose.",
        comment: "Crucible Server setup, step 2: the computer shows a QR code, and scanning it finishes setup"
    )
    package static let typeInstead = String(
        localized: "Or type the letters under the code.",
        comment: "Crucible Server setup, step 2, above the field for typing the pairing code instead of scanning it"
    )
    package static let scan = String(localized: "Scan Code", comment: "Button that opens the camera to scan Crucible Server's pairing code")
    package static let scanHint = String(localized: "Point the camera at the code on the computer's screen.", comment: "Shown over the camera while scanning Crucible Server's pairing code")
    package static let notACode = String(localized: "That isn't a Crucible Server code.", comment: "Shown when the scanned QR code is something else")
    package static let cameraOff = String(localized: "Crucible isn't allowed to use the camera. Allow it in Settings, or type the letters under the code.", comment: "Alert when Scan Code is tapped and camera access was denied")
    package static let doneTitle = String(localized: "You're set", comment: "Crucible Server setup, last step title, after pairing worked")
    package static let doneBody = String(
        localized: "Skips now land on the exact frame, and a show you're partway through offers a Previously On.",
        comment: "Crucible Server setup, last step: what changed now that the server is paired"
    )
    package static let feedbackQuestion = String(localized: "How was setting it up?", comment: "Question after Crucible Server was set up, above the buttons Easy and Hard")
    package static let easy = String(localized: "Easy", comment: "Answer to How was setting it up?")
    package static let hard = String(localized: "Hard", comment: "Answer to How was setting it up?")
    package static let thanks = String(localized: "Thanks for telling me.", comment: "Shown after answering How was setting it up?")
    package static let tellMore = String(localized: "Tell Me What Went Wrong", comment: "Button that opens a mail to the developer after answering that setup was hard")
    package static let stuck = String(localized: "Stuck? Tell Me Where", comment: "Button under the Crucible Server setup steps that opens a mail to the developer")
    package static let done = String(localized: "Done", comment: "Button that closes the Crucible Server setup after pairing")

    /// "Waiting for it to answer beside arch…", while the screen looks for the server at the Plex server's address.
    package static func looking(_ plex: String) -> String {
        String(localized: "Waiting for it to answer beside \(plex)…", comment: "Crucible Server setup, step 1 status while the app looks for the server; the name is the Plex server's, e.g. Waiting for it to answer beside arch…")
    }

    /// "Found on arch · 0.9.0", once the server answers.
    package static func found(_ found: CompanionSetup.Found) -> String {
        String(localized: "Found on \(found.name) · \(found.version)", comment: "Crucible Server setup, step 1 status once the server answers: its computer's name and its version, e.g. Found on arch · 0.9.0")
    }
}
