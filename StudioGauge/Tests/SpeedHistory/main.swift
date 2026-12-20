import Foundation

func check(_ condition: Bool, _ message: String) {
    if !condition { fatalError(message) }
}

func measurement(_ seconds: Double, bits: Int = 2_000_000) -> SpeedTestResult {
    SpeedTestResult(downloadMbps: Double(bits) / 1_000_000, uploadMbps: 3, idleLatencyMS: 8,
                    downloadLatencyMS: nil, uploadLatencyMS: nil, receivedBytes: nil,
                    sentBytes: nil, interfaceName: nil, finishedAt: Date(timeIntervalSinceReferenceDate: seconds),
                    idleJitterMS: 1.5, provider: "Fixture", endpoint: "test.invalid")
}

let args = CommandLine.arguments
if args.count == 4, args[1] == "--writer", let index = Int(args[3]) {
    let store = SpeedTestHistory(file: URL(fileURLWithPath: args[2]))
    for n in 0..<12 { try store.record(measurement(Double(index * 12 + n))) }
    exit(0)
}

let fm = FileManager.default
let root = fm.temporaryDirectory.appendingPathComponent("Fluxfinch-speed-history-" + UUID().uuidString)
defer { try? fm.removeItem(at: root) }
let file = root.appendingPathComponent("sub/speed-tests.json")
let history = SpeedTestHistory(file: file)
check(try history.load().isEmpty && !fm.fileExists(atPath: root.path), "First read should need no writes")

try history.record(measurement(13.123_456_7))
try history.record(measurement(13.123_456_8))
try history.record(measurement(6))
let replaced = try history.record(measurement(13.123_456_7, bits: 9_000_000))
check(replaced.count == 3 && replaced.map(\.finishedAt.timeIntervalSinceReferenceDate) == [13.123_456_8, 13.123_456_7, 6],
      "Sort newest first, retain distinct subsecond completions and coalesce duplicate submissions")
check(try SpeedTestHistory(file: file).load()[1].downloadMbps == 9, "A later instance sees the upserted measurement")
let rich = try history.load()[1]
check(rich.provider == "Fixture" && rich.endpoint == "test.invalid" && rich.idleJitterMS == 1.5,
      "A successful run retains provider, endpoint and measured jitter")
let mode = try fm.attributesOfItem(atPath: file.path)[.posixPermissions] as! NSNumber
check(mode.intValue == 0o600, "Personal result history is private to the current account")

let stale = file.deletingLastPathComponent().appendingPathComponent(".speed-tests.json.pending")
try Data("partial write".utf8).write(to: stale)
check(try history.load().count == 3, "An interrupted write leaves readers on the previous commit")
try history.record(measurement(8))
check(!fm.fileExists(atPath: stale.path), "A new writer cleans up an interrupted temporary write")

let previous = Data(#"{"schemaVersion":1,"results":[{"downloadMbps":20,"uploadMbps":30,"finishedAt":7}]}"#.utf8)
try previous.write(to: file, options: .atomic)
let compatible = try history.load()
check(compatible.count == 1 && compatible[0].idleLatencyMS == nil && compatible[0].interfaceName == nil,
      "Older sparse measurements can be read without optional metadata")
for damaged in [Data("bad".utf8), Data(#"{"schemaVersion":99,"results":[]}"#.utf8),
                Data(#"{"schemaVersion":1,"results":[{"downloadMbps":-2,"uploadMbps":30,"finishedAt":7}]}"#.utf8)] {
    try damaged.write(to: file, options: .atomic)
    do { try history.record(measurement(5)); fatalError("Unexpected write over unreadable history") }
    catch { check(try Data(contentsOf: file) == damaged, "An unsuccessful record preserves the original bytes") }
}
check(try history.removeAll().isEmpty && history.load().isEmpty, "Explicit clear recovers an unusable history")

let instances = 8
let children: [Process] = try (0..<instances).map { i in
    let p = Process()
    p.executableURL = URL(fileURLWithPath: args[0])
    p.arguments = ["--writer", file.path, String(i)]
    try p.run()
    return p
}
repeat {
    let current = try history.load()
    check(Set(current.map(\.finishedAt)).count == current.count, "Readers always see a complete snapshot")
    Thread.sleep(forTimeInterval: 0.001)
} while children.contains { $0.isRunning }
for p in children { p.waitUntilExit(); check(p.terminationStatus == 0, "A concurrent writer failed") }
let written = try history.load()
check(written.count == instances * 12 && written.first?.finishedAt.timeIntervalSinceReferenceDate == 95,
      "Every successful cross-process write survives, even for simultaneous first writes")

for index in 96...190 { try history.record(measurement(Double(index))) }
let retained = try history.load()
check(retained.count == 150 && retained.first?.finishedAt.timeIntervalSinceReferenceDate == 190 &&
      retained.last?.finishedAt.timeIntervalSinceReferenceDate == 41, "Keep the newest 150 finished runs")
try history.record(measurement(-500))
check(try history.load().last?.finishedAt.timeIntervalSinceReferenceDate == 41, "Out-of-order writes obey retention")
check(try history.removeAll().isEmpty && SpeedTestHistory(file: file).load().isEmpty, "Clear persists across launches")
print("PASS subsecond deduplication, metadata compatibility, atomic private writes, missing/corrupt/newer archives, 8 simultaneous writer processes, bounded retention and clearing")
