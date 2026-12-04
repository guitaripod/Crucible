import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A stub URL protocol that answers its task once. swift-corelibs-foundation's `URLSessionTask.cancel()` reports the
/// cancellation to the protocol's client on the session's queue, after the stub may already have answered and the finished
/// task left the session's registry, and the session traps on a task it no longer knows (`TaskRegistry.swift:118`): a Swift
/// task cancelled while its stubbed request was answering took the whole Linux Core run down. Once a stub has answered, its
/// client reads as nil there, so that late report goes nowhere.
class StubURLProtocol: URLProtocol {
    private let answering = NSRecursiveLock()
    private var answered = false

    /// Gives `answer` the client, unless the task was already answered or no longer has one.
    func answerOnce(_ answer: (URLProtocolClient) -> Void) {
        answering.lock()
        defer { answering.unlock() }
        guard !answered, let client else { return }
        answer(client)
        answered = true
    }

    #if canImport(FoundationNetworking)
    override var client: URLProtocolClient? {
        get {
            answering.lock()
            defer { answering.unlock() }
            return answered ? nil : super.client
        }
        set { super.client = newValue }
    }
    #endif
}
