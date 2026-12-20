import AppKit

/// The test drives the same manual actions as the buttons. Completions remain
/// pending until explicitly delivered so loading and cancellation are visible.
final class RecordingProbe: NetworkDiagnosing {
    private(set) var gateway: String?
    private var pingCompletion: ((NetworkProbeResult) -> Void)?
    private var traceCompletion: ((NetworkTraceResult) -> Void)?
    var isCheckingGateway: Bool { pingCompletion != nil }
    var isTracing: Bool { traceCompletion != nil }
    private(set) var cancellations = 0

    func start(gateway: String, completion: @escaping (NetworkProbeResult) -> Void) {
        self.gateway = gateway
        pingCompletion = completion
    }

    func trace(completion: @escaping (NetworkTraceResult) -> Void) {
        traceCompletion = completion
    }

    func cancel() {
        if isCheckingGateway || isTracing { cancellations += 1 }
        pingCompletion = nil
        traceCompletion = nil
    }

    func finishGateway() throws {
        guard let callback = pingCompletion, let target = gateway else { throw VisualFailure("No gateway request to complete") }
        pingCompletion = nil
        callback(NetworkProbeResult(target: target, transmitted: 4, received: 3, latencyMS: 2.36, jitterMS: 0.41,
                                    lossPercent: 25, message: "Gateway check complete."))
    }

    func finishTrace() throws {
        guard let callback = traceCompletion else { throw VisualFailure("No trace request to complete") }
        traceCompletion = nil
        let hops = [NetworkHop(number: 1, address: "192.0.2.1", latencyMS: 2.36),
                    NetworkHop(number: 2, address: nil, latencyMS: nil),
                    NetworkHop(number: 3, address: "198.51.100.9", latencyMS: 9.20),
                    NetworkHop(number: 4, address: "1.1.1.1", latencyMS: 12.84)]
        callback(NetworkTraceResult(target: "1.1.1.1", hops: hops, reached: true, message: "Destination reached."))
    }
}

extension Tour {
    func exerciseNetworkProbes() async throws {
        try await watch("Choose the IPv6 gateway", 2.2) {
            try pick("Gateway address", represented: "2001:db8:12::1")
        }
        try await watch("Start the IPv4 gateway check", 2.1) {
            try pick("Gateway address", represented: "192.0.2.1")
            try press("Test gateway", in: page)
            try check(probe.isCheckingGateway && probe.gateway == "192.0.2.1", "Gateway button uses the current test route")
        }
        try await watch("Inspect gateway latency, variation and loss", 3.0) { try probe.finishGateway() }
        try await expectNetwork(["25", "2.36", "0.41"])
        try await watch("Start tracing the route", 2.1) {
            try press("Trace to 1.1.1.1", in: page)
            try check(probe.isTracing, "Trace button dispatched")
        }
        let previousCancellations = probe.cancellations
        try await watch("Cancel the active route trace", 1.9) {
            try press("Cancel test", in: page)
            try check(probe.cancellations == previousCancellations + 1 && !probe.isTracing, "Cancelled the outstanding trace")
        }
        try await expectNetwork(["Route trace cancelled."])
        try await watch("Restart the route trace", 1.8) {
            try press("Trace to 1.1.1.1", in: page)
            try check(probe.isTracing, "Can restart after cancellation")
        }
        try await watch("Inspect four hops, including one unanswered probe", 3.1) { try probe.finishTrace() }
        try await expectNetwork(["198.51.100.9", "1.1.1.1", "No reply", "Hop 4"])
    }
}
