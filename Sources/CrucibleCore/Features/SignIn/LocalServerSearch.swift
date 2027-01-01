import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// A server heard on the local network, before anyone signed in to it.
package struct NearbyServer: Sendable, Hashable, Identifiable {
    package let id: String
    package let name: String
    /// Where to reach it, the likeliest first.
    package let addresses: [URL]
}

/// Finds the Jellyfin and Emby servers at home, so nobody has to type an address.
///
/// Both answer one short question on UDP 7359 with their name and address. The question goes to every machine of this device's own
/// networks one by one: a phone may not shout to all of them at once without a permission Apple grants by hand, and a server hears
/// the one just as well as the other.
package enum LocalServerSearch {
    private struct Said: Decodable {
        let id: String
        let name: String?
        let address: String?
    }

    private static let port: UInt16 = 7359
    private static let questions = ["Who is JellyfinServer?", "who is EmbyServer?"]
    /// A server on the same network answers within milliseconds; one that has to wake a disk or a radio takes longer.
    private static let listening: TimeInterval = 2.5

    /// The servers that answer, each as it is heard.
    package static func servers() -> AsyncStream<NearbyServer> {
        AsyncStream { continuation in
            let task = Task.detached(priority: .userInitiated) {
                search { continuation.yield($0) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func search(heard: (NearbyServer) -> Void) {
        guard let socket = LocalSocket() else { return }
        var known = Set<String>()
        let hosts = LocalSocket.neighbours()
        for question in questions { hosts.forEach { socket.send(question, to: $0, port: port) } }
        let deadline = Date().addingTimeInterval(listening)
        while !Task.isCancelled, case let left = deadline.timeIntervalSinceNow, left > 0 {
            guard let (text, host) = socket.receive(within: min(left, 0.25)), let server = server(text, from: host), known.insert(server.id).inserted else { continue }
            heard(server)
        }
    }

    /// The server in an answer. What it says of its own address is tried first, and then where the answer came from: a server in a
    /// container knows only the address inside it.
    static func server(_ answer: String, from host: String) -> NearbyServer? {
        guard let said = try? JellyfinServer.read(Said.self, from: Data(answer.utf8)), !said.id.isEmpty else { return nil }
        let told = said.address.flatMap(URL.init(string:)).flatMap { $0.host == nil || ConnectionRoute.isContainerBridge($0) ? nil : $0 }
        let heard = URL(string: "http://\(host):\(told?.port ?? ServerKind.jellyfin.port)")
        guard let likeliest = told ?? heard else { return nil }
        return NearbyServer(id: said.id, name: said.name ?? host, addresses: ServerBootstrap.orderedRoutes(primary: likeliest, others: [heard].compactMap { $0 }))
    }
}

/// A UDP socket that asks and listens on the local network.
package final class LocalSocket {
    private let descriptor: Int32

    package init?() {
        #if canImport(Glibc)
        descriptor = socket(AF_INET, Int32(SOCK_DGRAM.rawValue), Int32(IPPROTO_UDP))
        #else
        descriptor = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        #endif
        guard descriptor >= 0 else { return nil }
        var on: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_BROADCAST, &on, socklen_t(MemoryLayout<Int32>.size))
    }

    deinit { close(descriptor) }

    package func send(_ text: String, to host: String, port: UInt16) {
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        guard inet_pton(AF_INET, host, &address.sin_addr) == 1 else { return }
        let bytes = Array(text.utf8)
        withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                _ = sendto(descriptor, bytes, bytes.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
    }

    /// The next answer and the machine it came from, or nil when none came in `seconds`.
    package func receive(within seconds: TimeInterval) -> (text: String, host: String)? {
        var waiting = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
        guard poll(&waiting, 1, Int32(max(1, seconds * 1000))) > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: 4096)
        var sender = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let count = withUnsafeMutablePointer(to: &sender) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(descriptor, &buffer, buffer.count, 0, $0, &length) }
        }
        guard count > 0 else { return nil }
        return (String(decoding: buffer.prefix(count), as: UTF8.self), Self.text(UInt32(bigEndian: sender.sin_addr.s_addr)))
    }

    /// This machine and every other address of the networks it is on, a home's worth of each: the 254 around its own.
    package static func neighbours() -> [String] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [] }
        defer { freeifaddrs(head) }
        var hosts: [String] = []
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let flags = Int32(bitPattern: UInt32(pointer.pointee.ifa_flags))
            guard let address = pointer.pointee.ifa_addr, address.pointee.sa_family == sa_family_t(AF_INET),
                  flags & Int32(IFF_UP) != 0, flags & Int32(IFF_BROADCAST) != 0, flags & Int32(IFF_LOOPBACK) == 0 else { continue }
            let own = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            hosts += around(own)
        }
        return hosts
    }

    /// The addresses that share their first three numbers with `own`, itself included; none for a container network's, where nobody lives.
    static func around(_ own: UInt32) -> [String] {
        guard !(own >> 24 == 172 && (17...31).contains(own >> 16 & 0xFF)) else { return [] }
        return (1...254).map { text(own & 0xFFFF_FF00 | UInt32($0)) }
    }

    private static func text(_ address: UInt32) -> String {
        [24, 16, 8, 0].map { String(address >> UInt32($0) & 0xFF) }.joined(separator: ".")
    }
}
