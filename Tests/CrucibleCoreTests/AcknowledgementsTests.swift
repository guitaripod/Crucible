@testable import CrucibleCore
import Foundation
import Testing

/// What the licences of the software in the app ask for: their texts in the app, and the source of the very version it is built with.
struct AcknowledgementsTests {
    private let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    @Test func everyLicenseTextIsThere() throws {
        let carried = try Set(FileManager.default.contentsOfDirectory(atPath: root.appending(path: "Resources/Licenses").path))
        let named = Set(AppInfo.acknowledgements.flatMap(\.texts).map { "\($0).txt" })
        #expect(named == carried)
        #expect(AppInfo.acknowledgements.allSatisfy { !$0.texts.isEmpty })
    }

    @Test func theEngineIsNamedInTheVersionTheAppIsBuiltWith() throws {
        let manifest = try String(contentsOf: root.appending(path: "Package.swift"), encoding: .utf8)
        let version = try #require(manifest.firstMatch(of: /AetherEngine[^\n]*exact: "([0-9.]+)"/)?.1)
        let engine = try #require(AppInfo.acknowledgements.first { $0.name == "AetherEngine" })
        #expect(engine.url.lastPathComponent == version)
    }

    @Test func bothAppsCarryTheTexts() throws {
        for project in ["ios/project.yml", "tv/project.yml"] {
            let text = try String(contentsOf: root.appending(path: project), encoding: .utf8)
            #expect(text.contains("- path: ../Resources/Licenses"))
            #expect(text.contains("- path: ../LICENSE"))
        }
    }
}
