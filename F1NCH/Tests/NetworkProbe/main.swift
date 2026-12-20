import Foundation

let target = "192.0.2.1"
let partial = NetworkProbe.pingResult("""
    4 packets transmitted, 3 packets received, 25.0% packet loss
    round-trip min/avg/max/stddev = 0.100/1.250/2.500/0.726 ms
    """, target: target)
precondition(partial.lossPercent == 25 && partial.latencyMS == 1.25 && partial.jitterMS == 0.726)
let silent = NetworkProbe.pingResult("4 packets transmitted, 0 packets received, 100.0% packet loss", target: target)
precondition(silent.lossPercent == 100 && silent.latencyMS == nil)
let failed = NetworkProbe.pingResult("ping: sendto: No route to host", target: target, failure: "No route to host")
precondition(failed.lossPercent == nil && failed.message == "No route to host")
let one = NetworkProbe.pingResult("""
    4 packets transmitted, 1 packets received, 75.0% packet loss
    round-trip min/avg/max/std-dev = 8.777/8.777/8.777/0.000 ms
    """, target: "::1")
precondition(one.latencyMS == 8.777 && one.jitterMS == nil)
precondition(NetworkProbe.family(of: "fe80::1%lo0") == AF_INET6)
for invalid in ["", "example.com", "-n", "1.1.1.1%lo0", "fe80::1%no-such-link", "fe80::1%", "::1%lo0%lo0"] {
    precondition(NetworkProbe.family(of: invalid) == nil)
}

let trace = NetworkProbe.traceResult("""
    traceroute to 1.1.1.1 (1.1.1.1), 12 hops max, 40 byte packets
     1  192.0.2.1  1.492 ms
     2  *
     3  1.1.1.1  12.682 ms
    """)
precondition(trace.reached && trace.hops.count == 3 && trace.hops[1].address == nil && trace.hops[2].latencyMS == 12.682)
for note in ["!", "!P"] { precondition(NetworkProbe.traceResult("2 1.1.1.1 3.1 ms \(note)").reached) }
let filtered = NetworkProbe.traceResult("4 192.0.2.4 1.333 ms !H")
precondition(!filtered.reached && filtered.hops.last?.note == "!H")
let partialRoute = NetworkProbe.traceResult("1 192.0.2.1 1.462 ms\n2 *", failure: "Timed out")
precondition(!partialRoute.reached && partialRoute.hops.count == 2 && partialRoute.message == "Timed out")
print("PASS packet loss, IPv4 and IPv6 summaries, undefined statistics, scoped addresses, silent hops and ICMP markers")

let probe = NetworkProbe()
probe.start(gateway: "127.0.0.1") { _ in fatalError("Canceled request delivered a stale result") }
probe.cancel()
var result: NetworkProbeResult?
probe.start(gateway: "::1") { result = $0 }
let until = Date().addingTimeInterval(12)
while result == nil && Date() < until { RunLoop.main.run(until: Date().addingTimeInterval(0.025)) }
precondition(result?.transmitted == 4 && result?.received == 4 && result?.latencyMS != nil)
print("PASS cancellation and replacement with a real IPv6 loopback ping")
