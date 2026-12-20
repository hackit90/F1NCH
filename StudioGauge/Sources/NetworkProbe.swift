import Darwin
import Foundation

struct NetworkProbeResult: Codable {
    let target: String
    let transmitted: Int
    let received: Int
    let latencyMS: Double?
    let jitterMS: Double?
    let lossPercent: Double?
    let message: String
}

struct NetworkHop: Codable {
    let number: Int
    let address: String?
    let latencyMS: Double?
    var note: String? = nil
}

struct NetworkTraceResult: Codable {
    let target: String
    let hops: [NetworkHop]
    let reached: Bool
    let message: String
}

final class NetworkProbe {
    static let traceTarget = "1.1.1.1"
    static let hopLimit = 12
    private var running: Process?
    private var deadline: DispatchWorkItem?
    private var timedOut = false

    // Call on the main thread. Only the exit handler reads the bounded output of
    // these two commands, so neither packet timeouts nor IO block the AppKit loop.
    func start(gateway: String, completion: @escaping (NetworkProbeResult) -> Void) {
        cancel()
        guard let family = Self.family(of: gateway) else {
            completion(Self.pingResult("", target: gateway, failure: "No usable numeric gateway."))
            return
        }
        let v6 = family == AF_INET6
        let args = v6 ? ["-n", "-q", "-c", "4"] : ["-n", "-q", "-c", "4", "-W", "1000", "-t", "7"]
        run(v6 ? "/sbin/ping6" : "/sbin/ping", args + [gateway], seconds: 8) { output, error in
            completion(Self.pingResult(output, target: gateway, failure: error))
        }
    }

    func trace(completion: @escaping (NetworkTraceResult) -> Void) {
        cancel()
        run("/usr/sbin/traceroute", ["-n", "-q", "1", "-w", "1", "-m", String(Self.hopLimit), Self.traceTarget],
            seconds: 17) { output, error in
            completion(Self.traceResult(output, failure: error))
        }
    }

    func cancel() {
        deadline?.cancel()
        deadline = nil
        let old = running
        running = nil
        if let old, old.isRunning { old.interrupt() }
    }

    deinit {
        deadline?.cancel()
        if let running, running.isRunning { running.interrupt() }
    }

    // A link-local IPv6 router may have a zone suffix, e.g. fe80::1%en0.
    static func family(of target: String) -> Int32? {
        guard !target.isEmpty, !target.utf8.contains(0) else { return nil }
        var v4 = in_addr()
        if inet_pton(AF_INET, target, &v4) == 1 { return AF_INET }
        let parts = target.split(separator: "%", omittingEmptySubsequences: false)
        guard parts.count == 1 || (parts.count == 2 && if_nametoindex(String(parts[1])) != 0) else { return nil }
        var v6 = in6_addr()
        return inet_pton(AF_INET6, String(parts[0]), &v6) == 1 ? AF_INET6 : nil
    }

    private func run(_ executable: String, _ args: [String], seconds: Double,
                     completion: @escaping (String, String?) -> Void) {
        let child = Process()
        let pipe = Pipe()
        child.executableURL = URL(fileURLWithPath: executable)
        child.arguments = args
        child.environment = ["LC_ALL": "C"]
        child.standardInput = FileHandle.nullDevice
        child.standardOutput = pipe
        child.standardError = pipe
        child.terminationHandler = { [weak self] finished in
            let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            DispatchQueue.main.async {
                guard let self, self.running === finished else { return }
                self.deadline?.cancel()
                self.deadline = nil
                self.running = nil
                let error: String?
                if self.timedOut { error = "The check reached its time limit." }
                else if finished.terminationStatus != 0 {
                    error = text.split(whereSeparator: \.isNewline).first(where: { $0.hasPrefix("ping:") || $0.hasPrefix("ping6:") || $0.hasPrefix("traceroute:") }).map(String.init) ?? "The check did not complete."
                } else { error = nil }
                completion(text, error)
            }
        }
        do {
            try child.run()
        } catch {
            completion("", error.localizedDescription)
            return
        }
        running = child
        timedOut = false
        let timer = DispatchWorkItem { [weak self, weak child] in
            guard let self, let child, self.running === child, child.isRunning else { return }
            self.timedOut = true
            child.interrupt()
        }
        deadline = timer
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: timer)
    }

    static func pingResult(_ text: String, target: String, failure: String? = nil) -> NetworkProbeResult {
        let lines = text.split(whereSeparator: \.isNewline)
        let summary = lines.first { $0.contains("packets transmitted") || $0.contains("packet transmitted") }
        let fields = summary?.split(separator: ",") ?? []
        func count(_ i: Int) -> Int? {
            guard fields.indices.contains(i) else { return nil }
            return fields[i].split(whereSeparator: \.isWhitespace).first.flatMap { Int($0) }
        }
        let sent = count(0) ?? 0, received = count(1) ?? 0
        let stats = lines.first(where: { $0.hasPrefix("round-trip") })?.components(separatedBy: " = ").last?
            .split(whereSeparator: \.isWhitespace).first?.split(separator: "/").compactMap { Double($0) } ?? []
        let valid = sent > 0 && received >= 0 && received <= sent
        let pct = valid ? 100 * Double(sent - received) / Double(sent) : nil
        let message: String
        if valid && received == 0 { message = "No echo replies. The router may filter ICMP." }
        else if let failure { message = failure }
        else if valid { message = "Gateway check complete." }
        else { message = "No packet statistics available." }
        return NetworkProbeResult(target: target, transmitted: sent, received: received,
                                  latencyMS: stats.count == 4 ? stats[1] : nil,
                                  jitterMS: stats.count == 4 && received >= 2 ? stats[3] : nil,
                                  lossPercent: pct, message: message)
    }

    static func traceResult(_ text: String, failure: String? = nil) -> NetworkTraceResult {
        let hops: [NetworkHop] = text.split(whereSeparator: \.isNewline).compactMap { line in
            let words = line.split(whereSeparator: \.isWhitespace)
            guard words.count >= 2, let number = Int(words[0]), (1...hopLimit).contains(number) else { return nil }
            if words[1] == "*" { return NetworkHop(number: number, address: nil, latencyMS: nil) }
            let address = String(words[1])
            guard family(of: address) == AF_INET else { return nil }
            let latency = words.firstIndex(of: "ms").flatMap { $0 > 1 ? Double(words[$0-1]) : nil }
            let marker = words.first(where: { $0.hasPrefix("!") }).map(String.init)
            return NetworkHop(number: number, address: address, latencyMS: latency, note: marker)
        }
        // Apple's traceroute also treats a low-TTL final reply (!) and a
        // protocol-unreachable reply (!P) from the destination as arrival.
        let reached = hops.last.map {
            $0.address == traceTarget && ($0.note == nil || $0.note == "!" || $0.note == "!P")
        } ?? false
        let message: String
        if reached, let note = hops.last?.note { message = "Destination replied (\(note))." }
        else if reached { message = "Destination reached." }
        else if let failure { message = failure }
        else if let marker = hops.last?.note { message = "A router returned an ICMP status (\(marker))." }
        else { message = "Destination did not reply within the hop limit." }
        return NetworkTraceResult(target: traceTarget, hops: hops, reached: reached, message: message)
    }
}
