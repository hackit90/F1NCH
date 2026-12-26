import Darwin
import Foundation

private enum Loopback {
    case ipv4, ipv6, mappedIPv4

    var family: Int32 { self == .ipv4 ? AF_INET : AF_INET6 }
    var expected: String { self == .ipv6 ? "::1" : "127.0.0.1" }

    func withAddress(port: UInt16, _ action: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
        switch self {
        case .ipv4:
            var addr = sockaddr_in()
            let size = socklen_t(MemoryLayout<sockaddr_in>.size)
            addr.sin_len = UInt8(size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = port.bigEndian
            precondition(inet_pton(AF_INET, expected, &addr.sin_addr) == 1)
            return withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { action($0, size) }
            }
        case .ipv6, .mappedIPv4:
            var addr = sockaddr_in6()
            let size = socklen_t(MemoryLayout<sockaddr_in6>.size)
            addr.sin6_len = UInt8(size)
            addr.sin6_family = sa_family_t(AF_INET6)
            addr.sin6_port = port.bigEndian
            precondition(inet_pton(AF_INET6, self == .ipv6 ? "::1" : "::ffff:127.0.0.1", &addr.sin6_addr) == 1)
            return withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { action($0, size) }
            }
        }
    }

    func openTCP() -> Int32 {
        let fd = socket(family, SOCK_STREAM, IPPROTO_TCP)
        precondition(fd >= 0, "Could not open loopback socket")
        if family == AF_INET6 {
            var ipv6Only: Int32 = self == .ipv6 ? 1 : 0
            let optionSize = socklen_t(MemoryLayout<Int32>.size)
            precondition(setsockopt(fd, IPPROTO_IPV6, IPV6_V6ONLY, &ipv6Only, optionSize) == 0)
        }
        return fd
    }

    func bindTCP(_ fd: Int32, port: UInt16 = 0) {
        precondition(withAddress(port: port) { bind(fd, $0, $1) } == 0, "Loopback bind failed")
    }

    func connectTCP(_ fd: Int32, port: UInt16) {
        precondition(withAddress(port: port) { connect(fd, $0, $1) } == 0, "Loopback connect failed")
    }
}

private func port(of fd: Int32) -> UInt16 {
    var addr = sockaddr_storage()
    var size = socklen_t(MemoryLayout<sockaddr_storage>.size)
    let result = withUnsafeMutablePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &size) }
    }
    precondition(result == 0)
    let family = addr.ss_family
    return withUnsafePointer(to: &addr) {
        if family == AF_INET {
            return $0.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt16(bigEndian: $0.pointee.sin_port) }
        }
        return $0.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { UInt16(bigEndian: $0.pointee.sin6_port) }
    }
}

private func acceptTCP(_ fd: Int32) -> Int32 {
    var pending = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
    precondition(poll(&pending, 1, 2_000) == 1 && (pending.revents & Int16(POLLIN) != 0),
                 "Expected a loopback client")
    let peer = accept(fd, nil, nil)
    precondition(peer >= 0)
    return peer
}

private func ownSockets() throws -> [IncomingSocket] {
    try IncomingSnapshot.read().sockets.filter { $0.pid == getpid() }
}

private func checkConnection(_ serverAddress: Loopback, clientAddress: Loopback) throws {
    let server = serverAddress.openTCP()
    serverAddress.bindTCP(server)
    let serverPort = port(of: server)
    let beforeListen = try ownSockets()
    precondition(!beforeListen.contains { $0.localPort == Int(serverPort) })
    precondition(listen(server, 2) == 0)
    let copy = dup(server)
    precondition(copy >= 0)

    let listening = try ownSockets().filter { $0.localPort == Int(serverPort) }
    precondition(listening.count == 1, "Duplicate descriptors must represent one listener")
    let listener = listening[0]
    precondition(listener.isListener && listener.remotePort == nil && listener.remoteAddress == nil)
    precondition(listener.localAddress == serverAddress.expected && listener.isLoopback)
    let expectedPath = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath().path
    let actualPath = listener.executable.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path }
    precondition(actualPath == expectedPath, "Expected the listener’s actual executable")
    precondition(listener.process == URL(fileURLWithPath: expectedPath).lastPathComponent)

    let client = clientAddress.openTCP()
    clientAddress.connectTCP(client, port: serverPort)
    let peer = acceptTCP(server)
    let clientPort = port(of: client)
    let established = try ownSockets()
    let inbound = established.filter { $0.localPort == Int(serverPort) && !$0.isListener }
    precondition(inbound.count == 1, "Expected one accepted connection")
    precondition(inbound[0].remotePort == Int(clientPort) && inbound[0].isLoopback)
    precondition(inbound[0].localAddress == serverAddress.expected && inbound[0].remoteAddress == clientAddress.expected)
    precondition(listener.startedAt != nil && listener.startedAt == inbound[0].startedAt,
                 "Process start token must match across snapshots")
    precondition(!established.contains { $0.localPort == Int(clientPort) && $0.remotePort == Int(serverPort) },
                 "The client side of the same connection is outbound")

    // Close the peer while leaving the accepted descriptor open. Even if the
    // kernel is still processing the FIN, a subsequent snapshot must omit it.
    close(client)
    var disconnected = false
    for _ in 0..<20 {
        let remaining = try ownSockets()
        precondition(remaining.contains { $0.localPort == Int(serverPort) && $0.isListener })
        if !remaining.contains(where: { $0.localPort == Int(serverPort) && !$0.isListener }) {
            disconnected = true
            break
        }
        Thread.sleep(forTimeInterval: 0.01)
    }
    precondition(disconnected, "A disconnected peer remained in the snapshot")
    close(peer)
    close(copy)
    close(server)
    let closed = try ownSockets()
    precondition(!closed.contains { $0.localPort == Int(serverPort) })
}

private func checkUnrelatedOutbound() throws {
    let unrelated = Loopback.ipv6.openTCP()
    defer { close(unrelated) }
    Loopback.ipv6.bindTCP(unrelated)
    let sharedPort = port(of: unrelated)
    precondition(listen(unrelated, 2) == 0)

    let client = Loopback.ipv4.openTCP()
    defer { close(client) }
    Loopback.ipv4.bindTCP(client, port: sharedPort)
    let server = Loopback.ipv4.openTCP()
    defer { close(server) }
    Loopback.ipv4.bindTCP(server)
    let serverPort = port(of: server)
    precondition(listen(server, 2) == 0)

    Loopback.ipv4.connectTCP(client, port: serverPort)
    let peer = acceptTCP(server)
    defer { close(peer) }
    let sockets = try ownSockets()
    let sharingPort = sockets.filter { $0.localPort == Int(sharedPort) }
    precondition(sharingPort.count == 1 && sharingPort[0].isListener && sharingPort[0].localAddress == "::1",
                 "An IPv6 listener cannot justify an outbound IPv4 connection with the same local port")
    precondition(sockets.contains { $0.localPort == Int(serverPort) && $0.remotePort == Int(sharedPort) })
}

do {
    try checkConnection(.ipv4, clientAddress: .ipv4)
    try checkConnection(.ipv6, clientAddress: .ipv6)
    try checkConnection(.mappedIPv4, clientAddress: .ipv4)
    try checkUnrelatedOutbound()
    print("PASS IPv4, IPv6, IPv4-mapped IPv6, executable attribution, deduplication, disconnect, and outbound filtering")
} catch {
    fatalError("Could not read local socket metadata")
}
