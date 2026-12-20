import Foundation

func require(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() { fatalError(message) }
}

require(SpeedTestStatistics.percentile([22, 5, 12], 0.5) == 12, "median")
require(SpeedTestStatistics.percentile([10, 20], 0.9) == 19, "interpolated p90")
require(SpeedTestStatistics.jitter([15, 21, 17]) == 5, "ordered jitter")
require(SpeedTestStatistics.jitter([15]) == nil, "sparse jitter")

let endpoint = URL(string: CommandLine.arguments[1])!
let plan = SpeedTestPlan(idleProbes: 3, sizes: [32_000, 96_000, 192_000], flows: 2, targetDuration: 0.65, timeout: 15)
func wait(_ seconds: TimeInterval, for condition: () -> Bool) {
    let end = Date().addingTimeInterval(seconds)
    while !condition(), end.timeIntervalSinceNow > 0 {
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
    }
    require(condition(), "expected callback")
}

var events = [SpeedTestProgress]()
var outcome: Result<SpeedTestResult, Error>?
let test = InternetSpeedTest(endpoint: endpoint, plan: plan)
test.start(progress: {
    require(Thread.isMainThread, "main-thread progress")
    events.append($0)
}) {
    require(Thread.isMainThread, "main-thread result")
    outcome = $0
}
wait(15) { outcome != nil }
let result = try outcome!.get()
let expectedBytes: Int64 = 640_000
require(result.receivedBytes == expectedBytes && result.sentBytes == expectedBytes, "batch payload accounting")
require(result.idleLatencyMS != nil && result.idleJitterMS != nil && result.downloadLatencyMS != nil, "real baseline and download-load probes")
require(result.endpoint?.hasSuffix(" · TST") == true, "edge metadata")
require(result.downloadMbps > 0 && result.uploadMbps > 0, "successful positive rates")
for phase in SpeedTestPhase.allCases {
    let phaseEvents = events.filter { $0.phase == phase }
    require(phaseEvents.first?.phaseFraction == 0 && phaseEvents.last?.phaseFraction == 1, "phase boundaries")
    require(zip(phaseEvents, phaseEvents.dropFirst()).allSatisfy { $0.phaseFraction <= $1.phaseFraction }, "phase progress is monotonic")
}
require(zip(events, events.dropFirst()).allSatisfy {
    $0.elapsed <= $1.elapsed && $0.receivedBytes <= $1.receivedBytes && $0.sentBytes <= $1.sentBytes
}, "live timestamps and bytes increase monotonically")
require(events.contains { $0.phase == .download && $0.mbps != nil && $0.receivedBytes < expectedBytes }, "live rate before completion")

for path in ["reject", "short", "redirect"] {
    let failed = InternetSpeedTest(endpoint: endpoint.appendingPathComponent(path), plan: plan)
    outcome = nil
    failed.start(progress: { _ in }) { outcome = $0 }
    wait(15) { outcome != nil }
    require((try? outcome!.get()) == nil, "refuse invalid, redirected or truncated responses")
}
let fastDeadline = SpeedTestPlan(idleProbes: 3, sizes: [32_000], flows: 1, targetDuration: 1, timeout: 0.12)
let timeout = InternetSpeedTest(endpoint: endpoint.appendingPathComponent("slow"), plan: fastDeadline)
outcome = nil
timeout.start(progress: { _ in }) { outcome = $0 }
wait(3) { outcome != nil }
guard case .failure(let timeoutError)? = outcome, (timeoutError as? SpeedTestError) == .timedOut else { fatalError("timeout") }

outcome = nil
let cancelled = InternetSpeedTest(endpoint: endpoint.appendingPathComponent("slow"), plan: plan)
var cancelledEvents = 0
cancelled.start(progress: { _ in cancelledEvents += 1 }) { _ in fatalError("cancelled completion") }
wait(2) { cancelledEvents == 1 }
cancelled.cancel()
RunLoop.main.run(until: Date().addingTimeInterval(1))
require(cancelledEvents == 1, "cancelled progress")
print("PASS: HTTPS measurement logic against loopback HTTP fixture, statistics, live phases and bytes, HTTP errors, deadline and cancellation")
