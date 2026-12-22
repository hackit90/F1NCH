import Foundation
import SQLite3

/// The chart keeps its most recent ten minutes at the sampling cadence. Older points are
/// sample-weighted minute means. A missing measurement contributes nothing to its mean.
final class History {
    private struct Average: Codable {
        var sum: Double = 0
        var count: Int = 0

        mutating func add(_ value: Double?) {
            guard let value, value.isFinite else { return }
            sum += value
            count += 1
        }

        var value: Double? { count > 0 ? sum / Double(count) : nil }

        var bytes: UInt64? {
            value.flatMap { UInt64(exactly: $0.rounded()) }
        }
    }

    private struct DetailMinute: Codable {
        var user = Average()
        var system = Average()
        var wired = Average()
        var compressed = Average()
        var cpuTemperature = Average()
        var gpuTemperature = Average()
        var power = Average()
        var battery = Average()
        var uptime = Average()

        mutating func add(_ detail: SystemDetail) {
            user.add(detail.cpuUserPercent)
            system.add(detail.cpuSystemPercent)
            wired.add(detail.wiredBytes.map { Double($0) })
            compressed.add(detail.compressedBytes.map { Double($0) })
            cpuTemperature.add(detail.cpuTemperatureCelsius)
            gpuTemperature.add(detail.gpuTemperatureCelsius)
            power.add(detail.systemPowerWatts)
            battery.add(detail.batteryPercent)
            uptime.add(detail.uptimeSeconds)
        }

        var value: SystemDetail? {
            guard let up = uptime.value else { return nil }
            var data = SystemDetail(uptimeSeconds: up)
            data.cpuUserPercent = user.value
            data.cpuSystemPercent = system.value
            data.wiredBytes = wired.bytes
            data.compressedBytes = compressed.bytes
            data.cpuTemperatureCelsius = cpuTemperature.value
            data.gpuTemperatureCelsius = gpuTemperature.value
            data.systemPowerWatts = power.value
            data.batteryPercent = battery.value
            return data
        }
    }

    private struct Minute: Codable {
        var timestamp = Average()
        var cpu = Average()
        var gpu = Average()
        var memory = Average()
        var capacity: UInt64 = 0
        var swap = Average()
        var diskRead = Average()
        var diskWrite = Average()
        var received = Average()
        var sent = Average()
        var load = [Average(), Average(), Average()]
        var details: DetailMinute?

        mutating func add(_ sample: SystemSample) {
            if let detail = sample.detail {
                if details == nil { details = DetailMinute() }
                details?.add(detail)
            }
            timestamp.add(sample.timestamp.timeIntervalSince1970)
            cpu.add(sample.cpuPercent)
            gpu.add(sample.gpuPercent)
            memory.add(sample.memoryUsedBytes.map { Double($0) })
            capacity = sample.memoryTotalBytes
            swap.add(sample.swapUsedBytes.map { Double($0) })
            diskRead.add(sample.diskReadBytesPerSecond)
            diskWrite.add(sample.diskWriteBytesPerSecond)
            received.add(sample.networkInBytesPerSecond)
            sent.add(sample.networkOutBytesPerSecond)
            for index in sample.loadAverage.indices.prefix(load.count) {
                load[index].add(sample.loadAverage[index])
            }
        }

        var sample: SystemSample? {
            guard let time = timestamp.value, time.isFinite else { return nil }
            var point = SystemSample(
                timestamp: Date(timeIntervalSince1970: time),
                cpuPercent: cpu.value, gpuPercent: gpu.value,
                memoryUsedBytes: memory.bytes, memoryTotalBytes: capacity,
                swapUsedBytes: swap.bytes,
                diskReadBytesPerSecond: diskRead.value, diskWriteBytesPerSecond: diskWrite.value,
                networkInBytesPerSecond: received.value, networkOutBytesPerSecond: sent.value,
                loadAverage: load.compactMap(\.value), processes: [], isMinuteAverage: true
            )
            point.detail = details?.value
            return point
        }
    }

    private let queue = DispatchQueue(label: "F1NCH.History", qos: .utility)
    private let file: URL
    private var database: OpaquePointer?
    // Mutable aggregates are needed for the live ten-minute window and failed writes.
    // Older readings are immutable, kept only while a longer chart is requested.
    private var minutes: [Int64: Minute] = [:]
    private var dirty = Set<Int64>()
    private var raw: [SystemSample] = []
    private var savedPrefix: SystemSample?
    private var newest: Int64
    private var recentStart: Int64 { newest - 10 }
    private var archive: [SystemSample] = []
    private var archiveStart: Int64?
    private var recordWarning: String?
    private var readFailure: Error?
    private var retryAfter: TimeInterval = 0
    private var retryDelay: TimeInterval = 2
    private var needsRecentRead = false
    // Only needed if the previous session's final minute was locked at launch.
    private var pendingPrefix: [SystemSample] = []
    var loadWarning: String? {
        queue.sync { readFailure?.localizedDescription ?? recordWarning }
    }

    init(file: URL, now: Date = Date()) {
        self.file = file
        newest = Int64(floor(now.timeIntervalSince1970 / 60))
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        needsRecentRead = true
        queue.sync { restoreRecent() }
    }

    deinit {
        if let database { sqlite3_close(database) }
    }

    private func key(for date: Date) -> Int64 {
        Int64(floor(date.timeIntervalSince1970 / 60))
    }

    private func attemptRead(force: Bool = false, _ action: () throws -> Void) -> Bool {
        guard force || ProcessInfo.processInfo.systemUptime >= retryAfter else { return false }
        do {
            try action()
            readFailure = nil
            retryAfter = 0
            retryDelay = 2
            return true
        } catch {
            readFailure = error
            retryAfter = ProcessInfo.processInfo.systemUptime + retryDelay
            retryDelay = min(60, retryDelay * 2)
            return false
        }
    }

    private func restoreRecent(force: Bool = false) {
        guard needsRecentRead else { return }
        let prefix = pendingPrefix.first.map { key(for: $0.timestamp) }
        var restored: [Int64: Minute] = [:]
        guard attemptRead(force: force, {
            _ = try connection()
            try read(recentStart...newest, includingDirty: prefix) { key, minute, _ in restored[key] = minute }
            if let prefix, prefix < recentStart, dirty.contains(prefix) {
                // The outage outlasted the raw window. Keep the original sample
                // weights when extending this one overlapping minute.
                try read(prefix...prefix, includingDirty: prefix) { key, minute, _ in restored[key] = minute }
            }
        }) else { return }
        if let prefix, let first = pendingPrefix.first, var minute = restored.removeValue(forKey: prefix),
           let previous = minute.sample, previous.timestamp < first.timestamp {
            if raw.first?.timestamp == first.timestamp { savedPrefix = previous }
            for point in pendingPrefix { minute.add(point) }
            minutes[prefix] = minute
        }
        minutes.merge(restored) { _, restored in restored }
        pendingPrefix = []
        needsRecentRead = false
    }

    func releaseChartCache() {
        queue.sync {
            archive = []
            archiveStart = nil
            if let database { sqlite3_db_release_memory(database) }
        }
    }

    private func shiftWindow(to minute: Int64) {
        let oldStart = recentStart
        let oldEnd = newest
        newest = minute
        let oldest = newest - 1440
        if minute < oldEnd {
            // A clock correction can move back before the live window. Recover any
            // earlier stored aggregates and discard later cached/unsaved observations.
            archive = []
            archiveStart = nil
            minutes = minutes.filter { $0.key >= oldest && $0.key <= minute }
            dirty = dirty.filter { $0 >= oldest && $0 <= minute }
            if database != nil || needsRecentRead {
                needsRecentRead = true
                restoreRecent()
            }
            return
        }
        // Advance a cached chart with the minute just compacted, even if it hasn't
        // been saved yet. Never synthesize observations to fill gaps after sleep.
        if let start = archiveStart {
            // Keep a one-hour chart at one hour, even when open all day.
            let nextStart = max(oldest, start + (minute-oldEnd))
            let first = max(nextStart, oldStart)
            let end = min(recentStart, oldEnd+1)
            if first < end {
                for key in first..<end {
                    if let point = minutes[key]?.sample { archive.append(point) }
                }
            }
            archiveStart = nextStart
            let expired = archive.prefix { key(for: $0.timestamp) < nextStart }.count
            if expired > 0 { archive.removeFirst(expired) }
        }
        if minute == oldEnd+1 {
            if !dirty.contains(oldStart) { minutes.removeValue(forKey: oldStart) }
            if dirty.remove(oldest-1) != nil { minutes.removeValue(forKey: oldest-1) }
        } else {
            dirty = dirty.filter { $0 >= oldest }
            minutes = minutes.filter { $0.key >= recentStart || dirty.contains($0.key) }
        }
    }

    func append(_ sample: SystemSample) {
        queue.sync {
            let minute = key(for: sample.timestamp)
            if minute != newest { shiftWindow(to: minute) }
            if let last = raw.last, last.timestamp > sample.timestamp {
                // Wall time moved backwards. Rebuild the overlapping minute without
                // samples from the part of the timeline that is now in the future.
                raw.removeAll { $0.timestamp >= sample.timestamp }
                pendingPrefix.removeAll { $0.timestamp >= sample.timestamp }
                savedPrefix = nil
                minutes.removeValue(forKey: minute)
                for point in raw where key(for: point.timestamp) == minute {
                    minutes[minute, default: Minute()].add(point)
                }
            }
            // The previous session may already have samples in this minute. Keep its
            // point on screen while the new session supplies higher-resolution points.
            if raw.isEmpty, let previous = minutes[minute]?.sample {
                if previous.timestamp < sample.timestamp {
                    savedPrefix = previous
                } else {
                    // A clock rollback crossed a restart. The saved mean includes
                    // future observations and cannot be split back into samples.
                    minutes.removeValue(forKey: minute)
                }
            }
            minutes[minute, default: Minute()].add(sample)
            dirty.insert(minute)
            var point = SystemSample(
                timestamp: sample.timestamp, cpuPercent: sample.cpuPercent, gpuPercent: sample.gpuPercent,
                memoryUsedBytes: sample.memoryUsedBytes, memoryTotalBytes: sample.memoryTotalBytes,
                swapUsedBytes: sample.swapUsedBytes,
                diskReadBytesPerSecond: sample.diskReadBytesPerSecond,
                diskWriteBytesPerSecond: sample.diskWriteBytesPerSecond,
                networkInBytesPerSecond: sample.networkInBytesPerSecond,
                networkOutBytesPerSecond: sample.networkOutBytesPerSecond,
                loadAverage: sample.loadAverage, processes: []
            )
            if var detail = sample.detail {
                detail.cores = []
                detail.interfaces = []
                detail.fans = []
                detail.hardwareSensors = nil
                detail.volumes = nil
                point.detail = detail
            }
            if needsRecentRead, pendingPrefix.first.map({ key(for: $0.timestamp) == minute }) ?? raw.isEmpty {
                pendingPrefix.append(point)
            }
            raw.append(point)
            if let first = raw.firstIndex(where: { key(for: $0.timestamp) >= recentStart }), first > 0 {
                raw.removeFirst(first)
            }
            if raw.count > 3600 { raw.removeFirst(raw.count - 3600) }
            if let savedPrefix, let first = raw.first, key(for: savedPrefix.timestamp) != key(for: first.timestamp) {
                self.savedPrefix = nil
            }
        }
    }

    // The archive covers [archiveStart, recentStart). Expanding an hour to a day
    // only decodes the missing prefix. Rows inside that span may have real gaps.
    private func extendArchive(to earliest: Int64) {
        let end = archiveStart ?? recentStart
        guard earliest < end else { return }
        let range = earliest...(end-1)
        var older: [SystemSample] = []
        // Never commit a partial range to the cache. A later request can retry
        // exactly the missing prefix while the warm suffix remains usable.
        guard !needsRecentRead, attemptRead({
            try read(range) { _, _, point in older.append(point) }
        }) else { return }
        // Pending writes take precedence over any earlier version on disk.
        if dirty.contains(where: range.contains) {
            for minute in dirty where range.contains(minute) {
                if let sample = minutes[minute]?.sample { older.append(sample) }
            }
            older.sort { $0.timestamp < $1.timestamp }
        }
        older.append(contentsOf: archive)
        archive = older
        archiveStart = earliest
    }

    func values(at now: Date, duration: TimeInterval = 24 * 60 * 60) -> [SystemSample] {
        queue.sync {
            let cutoff = now.addingTimeInterval(-min(max(0, duration), 24 * 60 * 60))
            let earliest = max(newest-1440, key(for: cutoff))
            restoreRecent()
            extendArchive(to: earliest)
            var result: [SystemSample] = []
            let missingEnd = archiveStart ?? recentStart
            if earliest < missingEnd {
                for key in dirty.sorted() where key >= earliest && key < missingEnd {
                    if let point = minutes[key]?.sample, point.timestamp >= cutoff, point.timestamp <= now {
                        result.append(point)
                    }
                }
            }
            let history = archive.drop { $0.timestamp < cutoff }
            result.reserveCapacity(history.count + raw.count + 11)
            if let last = history.last, last.timestamp <= now {
                result.append(contentsOf: history)
            } else {
                result.append(contentsOf: history.prefix { $0.timestamp <= now })
            }
            let firstRaw = raw.first.map { key(for: $0.timestamp) } ?? newest+1
            let start = max(earliest, recentStart)
            if start < firstRaw {
                for key in start..<firstRaw {
                    if let point = minutes[key]?.sample, point.timestamp >= cutoff, point.timestamp <= now {
                        result.append(point)
                    }
                }
            }
            if let savedPrefix, savedPrefix.timestamp >= cutoff, savedPrefix.timestamp <= now {
                result.append(savedPrefix)
            }
            result.append(contentsOf: raw.drop { $0.timestamp < cutoff }.prefix { $0.timestamp <= now })
            return result
        }
    }

    private func issue(_ message: String, database: OpaquePointer? = nil) -> NSError {
        let detail = database.map { ": " + String(cString: sqlite3_errmsg($0)) } ?? ""
        return NSError(domain: "F1NCH.History", code: 1, userInfo: [
            NSLocalizedDescriptionKey: message + detail
        ])
    }

    private func connection() throws -> OpaquePointer {
        if let database { return database }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        var handle: OpaquePointer?
        guard sqlite3_open(file.path, &handle) == SQLITE_OK, let handle else {
            let error = issue("Could not open history", database: handle)
            sqlite3_close(handle)
            throw error
        }
        sqlite3_busy_timeout(handle, 1500)
        do {
            // The chart cache already holds decoded points. Avoid also pinning a
            // second full day as SQLite pages after an export or a range change.
            try execute("PRAGMA cache_size=-128", in: handle)
            try execute("CREATE TABLE IF NOT EXISTS minute_v1 (minute INTEGER PRIMARY KEY, payload BLOB NOT NULL)", in: handle)
        } catch {
            sqlite3_close(handle)
            throw error
        }
        database = handle
        return handle
    }

    private func execute(_ sql: String, in db: OpaquePointer) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
            throw issue("Could not update history", database: db)
        }
    }

    private func prepare(_ sql: String, in db: OpaquePointer) throws -> OpaquePointer {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw issue("Could not prepare history query", database: db)
        }
        return statement
    }

    private func read(_ range: ClosedRange<Int64>, includingDirty: Int64? = nil,
                      consume: (Int64, Minute, SystemSample) -> Void) throws {
        guard let db = database else { return }
        let statement = try prepare("SELECT minute, payload FROM minute_v1 WHERE minute BETWEEN ? AND ? ORDER BY minute", in: db)
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int64(statement, 1, range.lowerBound)
        sqlite3_bind_int64(statement, 2, range.upperBound)
        let decoder = JSONDecoder()
        var unreadable = 0
        var code = sqlite3_step(statement)
        while code == SQLITE_ROW {
            defer { code = sqlite3_step(statement) }
            let key = sqlite3_column_int64(statement, 0)
            if dirty.contains(key), key != includingDirty { continue }
            guard let bytes = sqlite3_column_blob(statement, 1),
                  let minute = try? decoder.decode(Minute.self, from: Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 1)))),
                  let point = minute.sample, minute.load.count == 3,
                  floor(point.timestamp.timeIntervalSince1970 / 60) == Double(key) else {
                unreadable += 1
                continue
            }
            consume(key, minute, point)
        }
        guard code == SQLITE_DONE else { throw issue("Could not read history", database: db) }
        if unreadable > 0 { recordWarning = "Skipped unreadable history records: \(unreadable)." }
    }

    func save(completedOnly: Bool = false) throws {
        try queue.sync {
            // Periodic saves skip the in-progress minute. A quit or explicit flush
            // also writes its partial sums so the next session can extend them.
            guard !dirty.isEmpty, !(completedOnly && dirty.count == 1 && dirty.contains(newest)) else { return }
            // Don't replace a prior session's aggregates with only the samples
            // collected during a failed initial read. Quit gets one final try.
            restoreRecent(force: !completedOnly)
            if needsRecentRead, let readFailure { throw readFailure }
            let db = try connection()
            try execute("BEGIN IMMEDIATE", in: db)
            do {
                let statement = try prepare("INSERT OR REPLACE INTO minute_v1 (minute, payload) VALUES (?, ?)", in: db)
                defer { sqlite3_finalize(statement) }
                let encoder = JSONEncoder()
                for key in dirty where !completedOnly || key != newest {
                    guard let minute = minutes[key] else { continue }
                    let payload = try encoder.encode(minute)
                    sqlite3_reset(statement)
                    sqlite3_bind_int64(statement, 1, key)
                    // SQLite finishes reading the bound bytes during step, while Data owns them.
                    let code = payload.withUnsafeBytes { buffer -> Int32 in
                        let bind = sqlite3_bind_blob(statement, 2, buffer.baseAddress, Int32(buffer.count), nil)
                        guard bind == SQLITE_OK else { return bind }
                        let result = sqlite3_step(statement)
                        sqlite3_clear_bindings(statement)
                        return result
                    }
                    guard code == SQLITE_DONE else { throw issue("Could not store history", database: db) }
                }
                let prune = try prepare("DELETE FROM minute_v1 WHERE minute < ? OR minute > ?", in: db)
                defer { sqlite3_finalize(prune) }
                sqlite3_bind_int64(prune, 1, newest - 1440)
                sqlite3_bind_int64(prune, 2, newest)
                guard sqlite3_step(prune) == SQLITE_DONE else { throw issue("Could not expire history", database: db) }
                try execute("COMMIT", in: db)
                for key in dirty where key < recentStart { minutes.removeValue(forKey: key) }
                dirty = completedOnly && dirty.contains(newest) ? [newest] : []
            } catch {
                _ = sqlite3_exec(db, "ROLLBACK", nil, nil, nil)
                throw error
            }
        }
    }
}
