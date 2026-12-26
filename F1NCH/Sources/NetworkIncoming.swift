import Darwin
import Foundation

struct IncomingSocket: Hashable {
    let pid: Int32
    let process: String
    let executable: String?
    let localAddress: String
    let localPort: Int
    let remoteAddress: String?
    let remotePort: Int?
    let startedAt: UInt64?

    init(pid: Int32, process: String, executable: String?, localAddress: String,
         localPort: Int, remoteAddress: String?, remotePort: Int?, startedAt: UInt64? = nil) {
        self.pid = pid
        self.process = process
        self.executable = executable
        self.localAddress = localAddress
        self.localPort = localPort
        self.remoteAddress = remoteAddress
        self.remotePort = remotePort
        self.startedAt = startedAt
    }

    var isListener: Bool { remoteAddress == nil && remotePort == nil }

    var isLoopback: Bool {
        let address = remoteAddress ?? localAddress
        var ipv4 = in_addr()
        let unwrapped = address.hasPrefix("::ffff:") ? String(address.dropFirst(7)) : address
        if inet_pton(AF_INET, unwrapped, &ipv4) == 1 {
            return UInt32(bigEndian: ipv4.s_addr) >> 24 == 127
        }
        var ipv6 = in6_addr()
        return inet_pton(AF_INET6, address, &ipv6) == 1
            && withUnsafeBytes(of: ipv6) { $0.prefix(15).allSatisfy { $0 == 0 } && $0[15] == 1 }
    }
}

struct IncomingSnapshot {
    let sockets: [IncomingSocket]
    let sampledAt: Date

    enum ReadError: LocalizedError {
        case processesUnavailable

        var errorDescription: String? { "Couldn’t list local processes." }
    }

    // Run on a background queue. libproc reads only OS-provided socket metadata,
    // and macOS can restrict access to protected or other users’ processes.
    static func read() throws -> Self {
        let pids = try processes()
        var sockets = Set<IncomingSocket>()
        for pid in pids where pid > 0 {
            sockets.formUnion(incomingSockets(pid: pid))
        }
        return Self(sockets: sockets.sorted { lhs, rhs in
            (lhs.pid, lhs.localPort, lhs.localAddress, lhs.remotePort ?? 0, lhs.remoteAddress ?? "")
                < (rhs.pid, rhs.localPort, rhs.localAddress, rhs.remotePort ?? 0, rhs.remoteAddress ?? "")
        }, sampledAt: Date())
    }

    private struct Endpoint: Equatable {
        let address: String
        let port: Int
    }

    private struct TCPSocket {
        let local: Endpoint
        let remote: Endpoint?
        let acceptsIPv4: Bool

        func accepts(on endpoint: Endpoint) -> Bool {
            guard local.port == endpoint.port else { return false }
            if local == endpoint { return true }
            let endpointUsesIPv6 = endpoint.address.contains(":")
            return (local.address == "::" && (endpointUsesIPv6 || acceptsIPv4))
                || (local.address == "0.0.0.0" && !endpointUsesIPv6)
        }
    }

    private static func processes() throws -> [Int32] {
        let type = UInt32(PROC_ALL_PIDS)
        let estimatedBytes = proc_listpids(type, 0, nil, 0)
        guard estimatedBytes > 0 else { throw ReadError.processesUnavailable }
        let stride = MemoryLayout<Int32>.stride
        var capacity = Int(estimatedBytes) / stride + 32
        for _ in 0..<3 {
            var pids = [Int32](repeating: 0, count: capacity)
            let bytes = pids.withUnsafeMutableBytes {
                proc_listpids(type, 0, $0.baseAddress, Int32($0.count))
            }
            guard bytes > 0 else { break }
            let count = Int(bytes) / stride
            if count < capacity { return Array(pids.prefix(count)) }
            capacity *= 2
        }
        throw ReadError.processesUnavailable
    }

    private static func incomingSockets(pid: Int32) -> [IncomingSocket] {
        guard let original = processInfo(pid) else { return [] }
        let sockets = socketDescriptors(pid: pid).compactMap { tcpSocket(pid: pid, fd: $0) }
        let listeners = sockets.filter { $0.remote == nil }
        guard !listeners.isEmpty else { return [] }
        let listenersByPort = Dictionary(grouping: listeners, by: { $0.local.port })

        let executable = executablePath(pid)
        // Protect attribution if a process exited and its PID was reused while reading.
        guard let current = processInfo(pid),
              current.pbi_start_tvsec == original.pbi_start_tvsec,
              current.pbi_start_tvusec == original.pbi_start_tvusec else { return [] }
        let processName = withUnsafeBytes(of: current.pbi_name) {
            String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
        }
        let process = executable.map { URL(fileURLWithPath: $0).lastPathComponent } ?? processName
        // A wall-clock timestamp would discard precision when used as a Date.
        let startedAt = current.pbi_start_tvsec * 1_000_000 + current.pbi_start_tvusec

        // The kernel reports LISTEN and ESTABLISHED here, without a direction
        // for established sockets. Require a listener in this same process, with
        // the same local destination (including wildcard and address family).
        return sockets.compactMap { socket -> IncomingSocket? in
            guard socket.remote == nil
                || listenersByPort[socket.local.port]?.contains(where: { $0.accepts(on: socket.local) }) == true
                else { return nil }
            return IncomingSocket(pid: pid, process: process.isEmpty ? "Unknown process" : process,
                                  executable: executable, localAddress: socket.local.address,
                                  localPort: socket.local.port, remoteAddress: socket.remote?.address,
                                  remotePort: socket.remote?.port, startedAt: startedAt)
        }
    }

    private static func processInfo(_ pid: Int32) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size ? info : nil
    }

    private static func executablePath(_ pid: Int32) -> String? {
        // PROC_PIDPATHINFO_MAXSIZE is defined as 4 * MAXPATHLEN in the SDK.
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        return buffer.withUnsafeMutableBufferPointer {
            guard let pointer = $0.baseAddress, proc_pidpath(pid, pointer, UInt32($0.count)) > 0,
                  let path = String(validatingCString: pointer), path.hasPrefix("/") else { return nil }
            return path
        }
    }

    private static func socketDescriptors(pid: Int32) -> [Int32] {
        let estimatedBytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard estimatedBytes > 0 else { return [] }
        let stride = MemoryLayout<proc_fdinfo>.stride
        var capacity = Int(estimatedBytes) / stride + 16
        for attempt in 0..<3 {
            var files = [proc_fdinfo](repeating: proc_fdinfo(), count: capacity)
            let bytes = files.withUnsafeMutableBytes {
                proc_pidinfo(pid, PROC_PIDLISTFDS, 0, $0.baseAddress, Int32($0.count))
            }
            guard bytes > 0 else { return [] }
            let count = Int(bytes) / stride
            if count < capacity || attempt == 2 {
                return files.prefix(count).compactMap {
                    $0.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) ? $0.proc_fd : nil
                }
            }
            capacity *= 2
        }
        return []
    }

    private static func tcpSocket(pid: Int32, fd: Int32) -> TCPSocket? {
        var result = socket_fdinfo()
        let size = Int32(MemoryLayout<socket_fdinfo>.size)
        guard proc_pidfdinfo(pid, fd, PROC_PIDFDSOCKETINFO, &result, size) == size else { return nil }
        let socket = result.psi
        guard socket.soi_kind == SOCKINFO_TCP,
              socket.soi_family == AF_INET || socket.soi_family == AF_INET6 else { return nil }
        let tcp = socket.soi_proto.pri_tcp
        let listening = tcp.tcpsi_state == TSI_S_LISTEN
        guard listening || tcp.tcpsi_state == TSI_S_ESTABLISHED else { return nil }
        let ip = tcp.tcpsi_ini
        let localPort = Int(UInt16(bigEndian: UInt16(truncatingIfNeeded: ip.insi_lport)))
        guard localPort > 0 else { return nil }

        // An IPv6 socket accepting IPv4 can have an IPv4-only protocol control
        // block. Keep the IPv6 wildcard listener so it can match both families.
        let usesIPv4 = socket.soi_family == AF_INET || ip.insi_vflag == UInt8(INI_IPV4)
        let localAddress = usesIPv4
            ? numericIPv4(ip.insi_laddr.ina_46.i46a_addr4)
            : numericIPv6(ip.insi_laddr.ina_6)
        guard let localAddress else { return nil }
        let local = Endpoint(address: localAddress, port: localPort)
        if listening {
            let acceptsIPv4 = ip.insi_vflag & UInt8(INI_IPV4) != 0
            return TCPSocket(local: local, remote: nil, acceptsIPv4: acceptsIPv4)
        }
        let remotePort = Int(UInt16(bigEndian: UInt16(truncatingIfNeeded: ip.insi_fport)))
        let remoteAddress = usesIPv4
            ? numericIPv4(ip.insi_faddr.ina_46.i46a_addr4)
            : numericIPv6(ip.insi_faddr.ina_6)
        guard remotePort > 0, let remoteAddress else { return nil }
        return TCPSocket(local: local, remote: Endpoint(address: remoteAddress, port: remotePort),
                         acceptsIPv4: false)
    }

    private static func numericIPv4(_ raw: in_addr) -> String? {
        var address = raw
        var output = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        guard inet_ntop(AF_INET, &address, &output, socklen_t(output.count)) != nil else { return nil }
        return String(cString: output)
    }

    private static func numericIPv6(_ raw: in6_addr) -> String? {
        var address = raw
        // The kernel embeds the zone in bytes 2-3 for link-local addresses.
        let scope = withUnsafeMutableBytes(of: &address) { bytes -> UInt16 in
            guard bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80 else { return 0 }
            let zone = (UInt16(bytes[2]) << 8) | UInt16(bytes[3])
            bytes[2] = 0
            bytes[3] = 0
            return zone
        }
        var output = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        guard inet_ntop(AF_INET6, &address, &output, socklen_t(output.count)) != nil else { return nil }
        let text = String(cString: output)
        if text.hasPrefix("::ffff:") { return String(text.dropFirst(7)) }
        return scope == 0 ? text : "\(text)%\(scope)"
    }
}
