import Foundation
import Testing
@testable import CrucibleCore

struct CompanionSetupTests {
    private let server = CompanionServer(name: "arch", hosts: ["192.168.1.10:32500"], fingerprint: String(repeating: "a", count: 64), token: "t", deviceID: "d")

    @Test func walksFromInstallingToPairingToDone() {
        var setup = CompanionSetup()
        #expect(setup.current == .install)
        #expect(CompanionSetup.Step.allCases.map(setup.phase) == [.now, .ahead, .ahead])

        setup.found = .init(name: "arch", version: "0.9.0")
        #expect(setup.current == .pair)
        #expect(CompanionSetup.Step.allCases.map(setup.phase) == [.finished, .now, .ahead])

        setup.paired = "arch"
        #expect(setup.current == .done)
        #expect(CompanionSetup.Step.allCases.map(setup.phase) == [.finished, .finished, .finished])
    }

    @Test func aScannedCodePairsWithoutTheServerBeingFoundFirst() {
        let setup = CompanionSetup(paired: "arch")
        #expect(setup.current == .done)
        #expect(setup.phase(of: .install) == .finished)
    }

    @Test func aTypedCodeShowsInFoursAsTheTerminalPrintsIt() {
        #expect(PairingCode.formatted("kq7m2xrd") == "KQ7M-2XRD")
        #expect(PairingCode.formatted("kq7m-2x") == "KQ7M-2X")
        #expect(PairingCode.formatted("KQ7M 2XRD a") == "KQ7M-2XRD-A")
        #expect(PairingCode.formatted("") == "")
        #expect(PairingCode.formatted("k0 18 9!") == "KOIB")
    }

    @Test func aCodeIsCompleteAtItsLastCharacterAndNeverLonger() {
        let secret = Data((0..<16).map { UInt8($0 * 7 + 3) })
        let code = Base32.encode(secret)
        #expect(code.count == PairingCode.length)
        #expect(PairingCode.isComplete(code))
        #expect(PairingCode.isComplete(PairingCode.formatted(code.lowercased())))
        #expect(!PairingCode.isComplete(String(code.dropLast())))
        #expect(PairingCode.cleaned(code + "ABCD") == code)
        #expect(CompanionInvite(code: PairingCode.cleaned(PairingCode.formatted(code)), hosts: ["192.168.1.10:32500"])?.secret == secret)
    }

    @Test func aNoteCarriesWhereSetupStandsAndNothingElse() throws {
        let stuck = try #require(CompanionSetupFeedback.mail(CompanionSetup(found: .init(name: "arch", version: "0.9.0")), device: "iPhone"))
        let items = try #require(URLComponents(url: stuck, resolvingAgainstBaseURL: false)?.queryItems)
        let body = try #require(items.first { $0.name == "body" }?.value)
        #expect(stuck.scheme == "mailto")
        #expect(items.first { $0.name == "subject" }?.value == CompanionSetupFeedback.subject)
        #expect(body.contains("step: pair") && body.contains("server found: yes") && body.contains("iPhone"))
        #expect(!body.contains("arch"))

        let hard = try #require(CompanionSetupFeedback.mail(CompanionSetup(paired: "arch"), verdict: .hard, device: "iPad"))
        #expect(hard.absoluteString.removingPercentEncoding?.contains("setup was hard") == true)
        let fresh = try #require(CompanionSetupFeedback.mail(CompanionSetup(), device: "iPhone"))
        #expect(fresh.absoluteString.removingPercentEncoding?.contains("server found: no") == true)
    }

    @Test func theCardSaysWhetherTheServerAnswersAndWhatItKeeps() {
        #expect(ServerCard(server: server) == ServerCard(name: "arch", health: .asking, status: CompanionCopy.checking))

        var overview = CrucibleServerOverview(server: server, brain: CompanionBrain(model: "gemma4-26b", reachable: true),
                                              overview: CompanionOverview(started: 1, owner: true, device: "d", recaps: 14))
        var card = ServerCard(overview)
        #expect(card.health == .ready)
        #expect(card.status == CompanionCopy.ready(model: "gemma4-26b"))
        #expect(card.tallies == ["14 \(ServerOverviewCopy.recapsWritten)"])
        #expect(card.spokenLabel.hasPrefix("arch, "))

        overview.brain = CompanionBrain(model: "gemma4-26b", reachable: false)
        card = ServerCard(overview)
        #expect(card.health == .trouble && card.status == ServerCardCopy.modelSilent)

        overview.brain = CompanionBrain(model: nil, reachable: false)
        #expect(ServerCard(overview).health == .ready)

        overview.failure = .unreachable
        card = ServerCard(overview)
        #expect(card.health == .trouble && card.status == ServerCardCopy.notAnswering)

        overview = CrucibleServerOverview(server: server)
        #expect(ServerCard(overview).health == .asking)
        #expect(ServerCard(overview).tallies.isEmpty)
    }
}
