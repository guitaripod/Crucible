#if canImport(os)
import os
#endif
import Testing
@testable import CrucibleCore

/// A test that says which servers there are keeps them to itself: the app has one fleet, and the tests beside it sign in and out.
struct FleetTrait: SuiteTrait, TestTrait, TestScoping {
    var isRecursive: Bool { true }

    func provideScope(for test: Test, testCase: Test.Case?, performing function: @Sendable () async throws -> Void) async throws {
        try await ServerFleet.$own.withValue(OSAllocatedUnfairLock(initialState: .mustered(nil))) { try await function() }
    }
}

extension Trait where Self == FleetTrait {
    static var hasItsOwnServers: Self { Self() }
}
