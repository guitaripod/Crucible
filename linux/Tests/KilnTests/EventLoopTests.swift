import Glibc
import Testing
@testable import Kiln

@Suite("Event loop")
@MainActor
struct EventLoopTests {
    /// Closing the player on a key press removes libmpv's wakeup source in the middle of a turn; that source's handler must
    /// not run later in the same turn, or it reads the freed player.
    @Test func aSourceRemovedByAnEarlierHandlerDoesNotRunInTheSameTurn() throws {
        let first = try ReadablePipe()
        let second = try ReadablePipe()
        defer {
            first.close()
            second.close()
        }
        let loop = EventLoop()
        var secondRan = false
        loop.add(fd: first.read) { readable in
            if readable { loop.remove(fd: second.read) }
        }
        loop.add(fd: second.read) { _ in secondRan = true }
        loop.runOnce(timeoutMilliseconds: 100)
        #expect(!secondRan)
    }

    @Test func everyRegisteredSourceRunsEachTurn() throws {
        let first = try ReadablePipe()
        let second = try ReadablePipe()
        defer {
            first.close()
            second.close()
        }
        let loop = EventLoop()
        var readableRuns = 0
        loop.add(fd: first.read) { if $0 { readableRuns += 1 } }
        loop.add(fd: second.read) { if $0 { readableRuns += 1 } }
        loop.runOnce(timeoutMilliseconds: 100)
        #expect(readableRuns == 2)
    }
}

/// A pipe with one byte already written, so its read end polls readable.
private struct ReadablePipe {
    let read: Int32
    let write: Int32

    init() throws {
        var ends: [Int32] = [0, 0]
        guard pipe(&ends) == 0 else { throw PipeError() }
        read = ends[0]
        write = ends[1]
        var byte: UInt8 = 1
        _ = Glibc.write(write, &byte, 1)
    }

    func close() {
        Glibc.close(read)
        Glibc.close(write)
    }
}

private struct PipeError: Error {}
