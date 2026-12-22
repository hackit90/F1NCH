import Foundation
import SQLite3

func test(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() { fatalError(message) }
}
func sample(_ time: Date, _ cpu: Double?, _ gpu: Double?, _ memory: UInt64? = 2000) -> SystemSample {
    SystemSample(timestamp: time, cpuPercent: cpu, gpuPercent: gpu,
                 memoryUsedBytes: memory, memoryTotalBytes: 8000, swapUsedBytes: nil,
                 diskReadBytesPerSecond: nil, diskWriteBytesPerSecond: 42,
                 networkInBytesPerSecond: nil, networkOutBytesPerSecond: 300,
                 loadAverage: [1, 2, 3], processes: [])
}

let base = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970 / 60) * 60 - 60)
let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
defer { try? FileManager.default.removeItem(at: directory) }
let file = directory.appendingPathComponent("history.sqlite3")
var first: History? = History(file: file)
let stale = base.addingTimeInterval(-60 * 61 * 24)
let previous = base.addingTimeInterval(-60 * 12)
first!.append(sample(stale, 99, nil))
first!.append(sample(previous.addingTimeInterval(1), 5, nil))
first!.append(sample(previous.addingTimeInterval(3), 15, 9))
first!.append(sample(base.addingTimeInterval(1), 2, 2, 1000))
first!.append(sample(base.addingTimeInterval(3), 4, nil, nil))
var view = first!.values(at: base.addingTimeInterval(10))
test(view.count == 3, "24h retention, per-minute compaction, gaps, and recent raw")
test(view.first!.cpuPercent == 10 && view.first!.gpuPercent == 9 && view.first!.swapUsedBytes == nil, "sparse means")
test(view.map(\.cpuPercent) == [10, 2, 4], "ordered output")
try first!.save()
first = nil
var second: History? = History(file: file)
test(second!.loadWarning == nil, "file must load")
view = second!.values(at: base.addingTimeInterval(10))
test(view.count == 2 && view.last!.cpuPercent == 3, "restart means")
test(view.last!.memoryUsedBytes == 1000, "missing bytes should be excluded")
second!.append(sample(base.addingTimeInterval(8), 12, nil, 3000))
view = second!.values(at: base.addingTimeInterval(10))
test(view.count == 3 && view.map(\.cpuPercent) == [10, 3, 12], "preserve saved partial minute plus raw")
try second!.save()
second = nil
let third = History(file: file)
view = third.values(at: base.addingTimeInterval(10))
test(view.count == 2 && view.last!.cpuPercent == 6 && view.last!.gpuPercent == 2 && view.last!.memoryUsedBytes == 2000,
     "per-metric sums and counts across restart")
try third.save()
let footprint = try Data(contentsOf: file).count
test(footprint < 100_000, "small bounded file")
test(!String(decoding: try! Data(contentsOf: file), as: UTF8.self).contains("processes"), "no process records persisted")
let corrupt = directory.appendingPathComponent("invalid.sqlite3")
try Data("invalid database".utf8).write(to: corrupt)
let broken = History(file: corrupt)
test(broken.loadWarning != nil, "unreadable history reported")
broken.append(sample(base, 23, 4))
test(broken.values(at: base).count == 1, "in-memory tracking survives unreadable file")
do { try broken.save(); fatalError("save should report corruption") } catch { }
print("PASS retention, gaps, recent detail, partial-minute restart, missing measurements, privacy, file warnings (\(footprint) bytes)")
let fullFile = directory.appendingPathComponent("day.sqlite3")
var full: History? = History(file: fullFile)
let start = base.addingTimeInterval(-48 * 60 * 60)
let marker = "CONFIDENTIAL_WORKLOAD_12345"
for minute in 0...2880 {
    let record = SystemSample(timestamp: start.addingTimeInterval(Double(minute * 60)), cpuPercent: 20,
                              gpuPercent: 4, memoryUsedBytes: 2000, memoryTotalBytes: 8000, swapUsedBytes: 50,
                              diskReadBytesPerSecond: 4.5, diskWriteBytesPerSecond: 9, networkInBytesPerSecond: 50,
                              networkOutBytesPerSecond: 51, loadAverage: [1, 2, 3],
                              processes: [ProcessSample(pid: 12345, name: marker, cpuPercent: 77, residentBytes: 8877)])
    full!.append(record)
}
try full!.save()
var day = full!.values(at: base)
test(day.count == 1441, "48 hours compacts to 24 hours")
test(day.allSatisfy { $0.processes.isEmpty && $0.readableProcessCount == 0 }, "process lists dropped in memory")
test(!String(decoding: try! Data(contentsOf: fullFile), as: UTF8.self).contains(marker), "sensitive name absent")
full = nil
// Anchor the retained horizon so the test is stable across a wall-clock minute.
let fullReload = History(file: fullFile, now: base)
test(fullReload.loadWarning == nil, "24 hours data reload")
day = fullReload.values(at: base)
test(day.count == 1441, "24 hours include both boundaries after reload")
let startTime = Date()
for _ in 0..<100 { _ = fullReload.values(at: base) }
print("PASS full-day reload and redaction. Chart snapshot mean = \(-startTime.timeIntervalSinceNow * 10) ms; DB = \((try Data(contentsOf: fullFile)).count) bytes")
let clock = History(file: directory.appendingPathComponent("clock.sqlite3"))
clock.append(sample(base, 10, nil))
clock.append(sample(base.addingTimeInterval(8), 80, nil))
clock.append(sample(base.addingTimeInterval(4), 20, nil))
test(clock.values(at: base.addingTimeInterval(20)).map(\.cpuPercent) == [10, 20], "rollback removes future raw")
try clock.save()
let clockReload = History(file: directory.appendingPathComponent("clock.sqlite3"))
test(clockReload.values(at: base.addingTimeInterval(20)).first?.cpuPercent == 15, "rollback removes future from persisted minute")
clockReload.append(sample(base.addingTimeInterval(1), 8, nil))
try clockReload.save()
let afterRestartRollback = History(file: directory.appendingPathComponent("clock.sqlite3"))
test(afterRestartRollback.values(at: base.addingTimeInterval(1)).map(\.cpuPercent) == [8],
     "clock rollback across restart must not blend the new point with future observations")
print("PASS backwards clock correction")

// A damaged record should leave the surrounding minutes available. A syntactically
// valid enormous timestamp must be rejected before converting to an integer key.
let partialFile = directory.appendingPathComponent("damaged-row.sqlite3")
var partial: History? = History(file: partialFile)
let firstDate = base.addingTimeInterval(-240)
for i in 0..<4 { partial!.append(sample(firstDate.addingTimeInterval(Double(i * 60)), Double(i), nil)) }
try partial!.save()
partial = nil
var connection: OpaquePointer?
test(sqlite3_open(partialFile.path, &connection) == SQLITE_OK, "open fixture")
let row = Int64(firstDate.timeIntervalSince1970 / 60)
let damage = """
UPDATE minute_v1 SET payload=x'7b' WHERE minute=\(row+1);
UPDATE minute_v1 SET payload=json_set(CAST(payload AS TEXT),'$.timestamp.sum',1.0e100) WHERE minute=\(row+2);
"""
test(sqlite3_exec(connection, damage, nil, nil, nil) == SQLITE_OK, "edit temporary database")
sqlite3_close(connection)
let recovered = History(file: partialFile)
test(recovered.loadWarning != nil && recovered.values(at: base).map(\.cpuPercent) == [0, 3], "preserve good minutes around corrupt rows")
recovered.append(sample(base, 4, nil))
try recovered.save()
test(History(file: partialFile).values(at: base).map(\.cpuPercent) == [0,3,4], "new samples remain durable")
print("PASS recovery of healthy minutes around malformed and out-of-range history rows")

// A v1 minute has no detailed payload. A v2 sample in the same minute can add
// trends without assigning observations to the time before the upgrade.
let upgradedFile = directory.appendingPathComponent("upgrade.sqlite3")
let legacy = History(file: upgradedFile)
legacy.append(sample(base, 10, 30))
try legacy.save()
var v2: History? = History(file: upgradedFile)
test(v2!.values(at: base).first?.detail == nil, "legacy minute has no v2 measurements")
var upgradedPoint = sample(base.addingTimeInterval(10), 20, 40)
var detail = SystemDetail(uptimeSeconds: 86_400)
detail.cpuUserPercent = 12
detail.cpuSystemPercent = 8
detail.wiredBytes = 64_000
detail.compressedBytes = 32_000
detail.systemPowerWatts = 35
detail.cpuTemperatureCelsius = 49
detail.cores = [CoreUsage(index: 0, percent: 11)]
let privateVolume = "PRIVATE_VOLUME_5678"
detail.volumes = [VolumeReading(id: privateVolume, name: privateVolume, availableBytes: 100, totalBytes: 400, isRemovable: true)]
detail.interfaces = [InterfaceUsage(name: "en-test", inBytesPerSecond: 1, outBytesPerSecond: 1)]
upgradedPoint.detail = detail
v2!.append(upgradedPoint)
let recent = v2!.values(at: upgradedPoint.timestamp).last!
test(recent.detail?.cores.isEmpty == true && recent.detail?.interfaces.isEmpty == true, "live detail stays out of chart history")
test(recent.detail?.volumes == nil, "omit volume identity in tray history")
test(fullReload.values(at: base, duration: 600).allSatisfy { base.timeIntervalSince($0.timestamp) <= 600 }, "seed only ten minutes of observations")
try v2!.save()
test(!String(decoding: try! Data(contentsOf: upgradedFile), as: UTF8.self).contains(privateVolume), "volume identity absent from SQLite")
v2 = nil
let afterUpgrade = History(file: upgradedFile).values(at: upgradedPoint.timestamp).last!
test(afterUpgrade.cpuPercent == 15 && afterUpgrade.detail?.cpuUserPercent == 12 && afterUpgrade.detail?.systemPowerWatts == 35, "legacy and v2 share minute safely")
test(afterUpgrade.detail?.wiredBytes == 64_000 && afterUpgrade.detail?.compressedBytes == 32_000, "byte counts retain their numeric values")
test(afterUpgrade.detail?.cpuTemperatureCelsius == 49 && afterUpgrade.detail?.gpuTemperatureCelsius == nil, "sensor history preserves missing values")
print("PASS upgrade from a v1 minute and optional sensor trends")

// An unreadable row outside a requested range makes accidental full-day decoding
// observable without exposing any internal counters in the production app.
func executeSQL(_ sql: String, file: URL) {
    var db: OpaquePointer?
    test(sqlite3_open(file.path, &db) == SQLITE_OK, "open isolated database")
    defer { sqlite3_close(db) }
    test(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK, "edit isolated database")
}
let oldKey = Int64(base.timeIntervalSince1970 / 60) - 120
executeSQL("""
    CREATE TABLE original AS SELECT * FROM minute_v1 WHERE minute = \(oldKey);
    UPDATE minute_v1 SET payload=x'7b' WHERE minute = \(oldKey);
    """, file: fullFile)
let cold = History(file: fullFile, now: base)
test(cold.values(at: base, duration: 600).count == 11 && cold.loadWarning == nil,
     "a menu-bar seed must not decode rows from two hours ago")
let hour = cold.values(at: base, duration: 3600)
test(hour.count == 61 && cold.loadWarning == nil, "requesting an hour reads only that hour")
let damagedDay = cold.values(at: base)
test(damagedDay.count == day.count-1 && cold.loadWarning != nil, "report damage once its range is requested")
executeSQL("INSERT OR REPLACE INTO minute_v1 SELECT * FROM original; DROP TABLE original", file: fullFile)
test(cold.values(at: base).count == damagedDay.count, "warm snapshots reuse the decoded archive")
cold.releaseChartCache()
test(cold.values(at: base).count == day.count, "a released archive reads the repaired copy from disk")
let beginSeed = Date()
for _ in 0..<20 {
    let tray = History(file: fullFile, now: base)
    test(tray.values(at: base, duration: 600).count == 11, "menu seed preserves the lower boundary")
}
print("PASS bounded reads, lazy corruption handling, warm archive reuse and release. Mean cold ten-minute seed = \(-beginSeed.timeIntervalSinceNow * 50) ms")

// Count actual writes, including replacements, during normal sampling and shutdown.
let flushFile = directory.appendingPathComponent("flush.sqlite3")
let rolling = History(file: flushFile)
let initial = base.addingTimeInterval(-90 * 60)
rolling.append(sample(initial, 20, nil))
try rolling.save(completedOnly: true)
test(!FileManager.default.fileExists(atPath: flushFile.path), "do not write a pending minute")
rolling.append(sample(initial.addingTimeInterval(5), 40, nil))
rolling.append(sample(initial.addingTimeInterval(60), 1, nil))
try rolling.save(completedOnly: true)
let committed = History(file: flushFile).values(at: base)
test(committed.count == 1 && committed.first?.cpuPercent == 30, "only a completed minute is durable before quit")
executeSQL("""
    CREATE TABLE writes (minute INTEGER PRIMARY KEY);
    CREATE TRIGGER count_writes AFTER INSERT ON minute_v1 BEGIN
        SELECT CASE WHEN EXISTS (SELECT 1 FROM writes WHERE minute = new.minute)
            THEN RAISE(ABORT,'duplicate write') END;
        INSERT INTO writes VALUES (new.minute);
    END;
    """, file: flushFile)
for minute in 1...90 {
    let time = initial.addingTimeInterval(Double(60*minute))
    if minute > 1 { rolling.append(sample(time, Double(minute), nil)) }
    try rolling.save(completedOnly: true)
    rolling.append(sample(time.addingTimeInterval(10), Double(minute), nil))
    try rolling.save(completedOnly: true)
    let points = rolling.values(at: time.addingTimeInterval(10), duration: 3600)
    test(points.map(\.timestamp) == points.map(\.timestamp).sorted(), "rolling chart is ordered")
    test(points.last?.cpuPercent == Double(minute), "latest sample visible before flush")
    if minute == 70 { rolling.releaseChartCache() }
    if minute > 60 {
        test(points.first?.cpuPercent == Double(minute-59), "steady hour expires the correct boundary")
    }
}
try rolling.save()
try rolling.save()
let rolled = History(file: flushFile).values(at: base.addingTimeInterval(10))
test(rolled.count == 91 && rolled.last?.cpuPercent == 90, "normal quit retains the final partial minute")
executeSQL("DROP TRIGGER count_writes", file: flushFile)
let jump = base.addingTimeInterval(3 * 3600)
rolling.append(sample(jump, 95, 1))
test(rolling.values(at: jump, duration: 3600).count == 1, "sleep does not add points to the warm chart")
test(rolling.values(at: jump).count == 92, "expanding after a gap recovers earlier minutes")
rolling.append(sample(base.addingTimeInterval(20), 50, nil))
try rolling.save()
let rolledBack = History(file: flushFile).values(at: base.addingTimeInterval(20))
test(rolledBack.count == 91 && rolledBack.last?.cpuPercent == 50, "cross-window rollback drops future points")
print("PASS exactly one write per completed minute, partial flush, range changes, rolling cache, sleep and rollback")

// A busy archive must not turn a failed expansion into a cached gap. Keep the
// warm hour visible and retry the same request after the backoff, without a
// manual cache release or dashboard restart.
func withExclusiveLock(_ file: URL, _ body: () -> Void) {
    var db: OpaquePointer?
    test(sqlite3_open(file.path, &db) == SQLITE_OK, "open second writer")
    defer { sqlite3_close(db) }
    test(sqlite3_exec(db, "BEGIN EXCLUSIVE", nil, nil, nil) == SQLITE_OK, "lock history")
    body()
    test(sqlite3_exec(db, "ROLLBACK", nil, nil, nil) == SQLITE_OK, "release history")
}
let busy = History(file: fullFile, now: base)
let warmHour = busy.values(at: base, duration: 3600).map(\.timestamp)
withExclusiveLock(fullFile) {
    test(busy.values(at: base).map(\.timestamp) == warmHour && busy.loadWarning != nil,
         "failed expansion preserves the cached hour and reports the lock")
    let start = ProcessInfo.processInfo.systemUptime
    test(busy.values(at: base).map(\.timestamp) == warmHour, "no partial or duplicate reads during backoff")
    test(ProcessInfo.processInfo.systemUptime - start < 1, "avoid another SQLite busy timeout during backoff")
}
Thread.sleep(forTimeInterval: 2.1)
test(busy.values(at: base).map(\.timestamp) == day.map(\.timestamp) && busy.loadWarning == nil,
     "retry restores every point exactly once and clears the transient warning")
print("PASS locked archive expansion, backoff and complete recovery")

// A lock at startup must not turn a partial minute into a replacement of the
// previous session's totals. A final save retries even during read backoff.
let startupFile = directory.appendingPathComponent("busy-at-launch.sqlite3")
let priorSession = History(file: startupFile, now: base)
priorSession.append(sample(base.addingTimeInterval(-60), 5, nil))
priorSession.append(sample(base, 10, nil))
priorSession.append(sample(base.addingTimeInterval(2), 20, 9))
try priorSession.save()
var launched: History!
let resumedAt = base.addingTimeInterval(7)
withExclusiveLock(startupFile) {
    launched = History(file: startupFile, now: resumedAt)
    test(launched.loadWarning != nil, "warn on an inaccessible database at launch")
    launched.append(sample(resumedAt, 30, nil))
    test(launched.values(at: resumedAt).map(\.cpuPercent) == [30], "keep fresh samples while storage is unavailable")
}
try launched.save()
test(launched.loadWarning == nil && launched.values(at: resumedAt).map(\.cpuPercent) == [5,15,30],
     "recover previous observations and live samples separately")
let restart = History(file: startupFile, now: resumedAt).values(at: resumedAt)
test(restart.map(\.cpuPercent) == [5,20] && restart.last?.gpuPercent == 9,
     "recovered partial minute preserves original sample counts and sparse measurements")
print("PASS startup lock, live collection and safe partial-minute recovery on quit")

let late = base.addingTimeInterval(12 * 60)
withExclusiveLock(startupFile) {
    launched = History(file: startupFile, now: base.addingTimeInterval(15))
    launched.append(sample(base.addingTimeInterval(15), 40, nil))
    launched.append(sample(base.addingTimeInterval(20), 50, nil))
    launched.append(sample(late, 60, nil))
    test(launched.values(at: late).map(\.cpuPercent) == [45,60],
         "an unavailable archive still exposes compacted, unsaved minutes")
}
try launched.save()
test(launched.values(at: late).map(\.cpuPercent) == [5,30,60],
     "the prefix from the old session survives a lock longer than the raw window")
test(History(file: startupFile, now: late).values(at: late).map(\.cpuPercent) == [5,30,60],
     "the merged minute reaches disk exactly once")
print("PASS recovery after the raw window has advanced")
