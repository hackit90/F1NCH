import AppKit

/// Only the test drives these callbacks. This fixture never sends network traffic.
final class RecordingSpeedTest: SpeedTesting {
    typealias Completion = (Result<SpeedTestResult, Error>) -> Void
    private var active: Completion?
    private var progress: ((SpeedTestProgress) -> Void)?
    private var cancelled: Completion?
    private var staleProgress: ((SpeedTestProgress) -> Void)?
    private(set) var starts = 0
    private(set) var cancellations = 0
    var isRunning: Bool { active != nil }

    func start(progress: @escaping (SpeedTestProgress) -> Void, completion: @escaping Completion) {
        starts += 1
        self.progress = progress
        active = completion
    }

    func cancel() {
        if let active {
            cancellations += 1
            cancelled = active
            staleProgress = progress
        }
        active = nil
        progress = nil
    }

    func send(_ point: SpeedTestProgress) throws {
        guard let progress else { throw VisualFailure("No active test to receive a measurement") }
        progress(point)
    }

    func succeed(baseline: Bool = false) throws {
        guard let action = active else { throw VisualFailure("The speed test did not start") }
        active = nil
        progress = nil
        var result = SpeedTestResult(downloadMbps: baseline ? 328.8 : 487.3, uploadMbps: baseline ? 65.2 : 92.5,
                                     idleLatencyMS: baseline ? 18.5 : 14.2, downloadLatencyMS: 31.7,
                                     uploadLatencyMS: 45.9, receivedBytes: 134_217_728, sentBytes: 41_943_040,
                                     interfaceName: "en0", finishedAt: Date())
        result.idleJitterMS = baseline ? 3.1 : 1.8
        result.provider = "Cloudflare"
        result.endpoint = "speed.cloudflare.com"
        action(.success(result))
    }

    func fail() throws {
        guard let action = active else { throw VisualFailure("The speed test did not start") }
        active = nil
        progress = nil
        action(.failure(VisualFailure("The network disconnected during the test.")))
    }

    func finishCancelledRequest() {
        staleProgress?(SpeedTestProgress(phase:.upload, elapsed:39, phaseFraction:0.97, mbps:9999,
                                         latencyMS:nil, receivedBytes:4096, sentBytes:4096))
        staleProgress = nil
        cancelled?(.failure(VisualFailure("Stale test callback")))
        cancelled = nil
    }
}

extension Tour {
    func startSpeedTest() throws {
        let previous = speedTester.starts
        try press("Start speed test", in: page)
        try check(speedTester.isRunning && speedTester.starts == previous + 1, "One manual action starts one test")
        let cancel = try element("Cancel speed test", in: page, as: NSButton.self)
        try check(cancel.isEnabled, "Speed measurement can be cancelled")
    }

    func speedTour() async throws {
        try await watch("Speed Test · inspect the manual measurement", 3.0) {
            try networkTab(4)
            try networkControlsFit()
            try check(!speedTester.isRunning, "Opening Speed Test does not transfer data")
        }
        try await watch("Start a speed measurement", 2.4) { try startSpeedTest() }
        try await watch("Inspect download, upload and latency", 3.4) { try speedTester.succeed() }
        try await expectNetwork(["487", "92", "14"])
        try await watch("Copy the speed test result", 2.0) {
            testPasteboard.clearContents()
            try press("Copy result", in: page)
            let text = testPasteboard.string(forType: .string) ?? ""
            try check(text.contains("487") && text.contains("92"), "Copied result includes both measured rates")
        }
        try await watch("Repeat the measurement", 1.6) { try startSpeedTest() }
        let previous = speedTester.cancellations
        try await watch("Cancel the active speed measurement", 2.4) {
            try press("Cancel speed test", in: page)
            try check(!speedTester.isRunning && speedTester.cancellations == previous + 1, "Cancelled the requested measurement")
            speedTester.finishCancelledRequest()
        }
        try check(!allVisibleText().contains("Stale test callback"), "Cancelled measurements cannot overwrite the result")
        try await watch("Retry after cancelling", 1.7) { try startSpeedTest() }
        try await watch("Inspect a connection failure", 2.5) { try speedTester.fail() }
        try await expectNetwork(["disconnected"])
        try await watch("Retry the failed measurement", 1.8) { try startSpeedTest() }
        try await watch("Recover and display the completed result", 2.6) { try speedTester.succeed() }
        try await expectNetwork(["487", "92"])
        try await watch("Start a measurement before leaving the page", 1.5) { try startSpeedTest() }
        let beforeLeaving = speedTester.cancellations
        try await watch("Leave Speed Test to stop active measurement", 2.2) { try networkTab(1) }
        try check(speedTester.cancellations == beforeLeaving + 1 && !speedTester.isRunning, "Leaving Speed Test cancels in-flight work")
    }
}

extension Tour {
    /// Run after the last movie frame: a minimized window has no frame to
    /// capture. Verify the real AppKit notifications rather than faking them.
    func verifySpeedWindowLifecycle() async throws {
        dashboard.present()
        try nav(.network)
        try networkTab(4)
        let deadline = clock.systemUptime + 4
        let start = try element("Start speed test", in: page, as: NSButton.self)
        while !start.isEnabled && clock.systemUptime < deadline { try await Task.sleep(nanoseconds: 50_000_000) }
        try startSpeedTest()
        window.miniaturize(nil)
        try await Task.sleep(nanoseconds: 450_000_000)
        try check(window.isMiniaturized && speedTester.isRunning, "A manually started test survives window minimization")
        try speedTester.succeed()
        window.deminiaturize(nil)
        window.makeKeyAndOrderFront(nil)
        try await expectNetwork(["487", "92", "Test complete"])
        while !start.isEnabled && clock.systemUptime < deadline { try await Task.sleep(nanoseconds: 50_000_000) }
        try startSpeedTest()
        let before = speedTester.cancellations
        window.performClose(nil)
        try check(speedTester.cancellations == before + 1 && !speedTester.isRunning, "Closing the window cancels the measurement")
        print("PASS: minimized speed test completes, and closing the dashboard cancels an active measurement.")
    }
}
