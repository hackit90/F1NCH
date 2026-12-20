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

    private let queue = DispatchQueue(label: "StudioGauge.History", qos: .utility)
    private let file: URL
    private var database: OpaquePointer?
    private var minutes: [Int64: Minute] = [:]
    private var dirty = Set<Int64>()
    private var raw: [SystemSample] = []
    private var savedPrefix: SystemSample?
    private var previousMinute: Int64?
    private(set) var loadWarning: String?

    init(file: URL) {
        self.file = file
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        do {
            try queue.sync { try load() }
        } catch {
            loadWarning = error.localizedDescription
        }
    }

    deinit {
        if let database { sqlite3_close(database) }
    }

    private func key(for date: Date) -> Int64 {
        Int64(floor(date.timeIntervalSince1970 / 60))
    }

    func append(_ sample: SystemSample) {
        queue.sync {
            let minute = key(for: sample.timestamp)
            if let last = raw.last, last.timestamp > sample.timestamp {
                // Wall time moved backwards. Rebuild the overlapping minute without
                // samples from the part of the timeline that is now in the future.
                raw.removeAll { $0.timestamp >= sample.timestamp }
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
            raw.append(point)
            let rawFloor = minute - 10
            if let first = raw.firstIndex(where: { key(for: $0.timestamp) >= rawFloor }), first > 0 {
                raw.removeFirst(first)
            }
            if raw.count > 3600 { raw.removeFirst(raw.count - 3600) }
            if let savedPrefix, let first = raw.first, key(for: savedPrefix.timestamp) != key(for: first.timestamp) {
                self.savedPrefix = nil
            }
            if previousMinute != minute {
                let oldest = minute - 1440
                for old in minutes.keys.filter({ $0 < oldest || $0 > minute }) {
                    minutes.removeValue(forKey: old)
                    dirty.remove(old)
                }
                previousMinute = minute
            }
        }
    }

    func values(at now: Date, duration: TimeInterval = 24 * 60 * 60) -> [SystemSample] {
        queue.sync {
            let cutoff = now.addingTimeInterval(-min(max(0, duration), 24 * 60 * 60))
            let earliest = key(for: cutoff)
            let firstRaw = raw.first.map { key(for: $0.timestamp) }
            var result = minutes.keys.filter { $0 >= earliest }.sorted().compactMap { key -> SystemSample? in
                if let firstRaw, key >= firstRaw { return nil }
                guard let point = minutes[key]?.sample, point.timestamp >= cutoff, point.timestamp <= now else { return nil }
                return point
            }
            if let savedPrefix, savedPrefix.timestamp >= cutoff, savedPrefix.timestamp <= now {
                result.append(savedPrefix)
            }
            result.append(contentsOf: raw.filter { $0.timestamp >= cutoff && $0.timestamp <= now })
            return result
        }
    }

    private func issue(_ message: String, database: OpaquePointer? = nil) -> NSError {
        let detail = database.map { ": " + String(cString: sqlite3_errmsg($0)) } ?? ""
        return NSError(domain: "StudioGauge.History", code: 1, userInfo: [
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

    private func load() throws {
        let db = try connection()
        let statement = try prepare("SELECT minute, payload FROM minute_v1 WHERE minute BETWEEN ? AND ?", in: db)
        defer { sqlite3_finalize(statement) }
        let current = key(for: Date())
        sqlite3_bind_int64(statement, 1, current - 1440)
        sqlite3_bind_int64(statement, 2, current)
        let decoder = JSONDecoder()
        var unreadable = 0
        var code = sqlite3_step(statement)
        while code == SQLITE_ROW {
            defer { code = sqlite3_step(statement) }
            let key = sqlite3_column_int64(statement, 0)
            guard let bytes = sqlite3_column_blob(statement, 1),
                  let minute = try? decoder.decode(Minute.self, from: Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 1)))),
                  let point = minute.sample, minute.load.count == 3,
                  floor(point.timestamp.timeIntervalSince1970 / 60) == Double(key) else {
                unreadable += 1
                continue
            }
            minutes[key] = minute
        }
        guard code == SQLITE_DONE else { throw issue("Could not read history", database: db) }
        if unreadable > 0 { loadWarning = "Skipped unreadable history records: \(unreadable)." }
    }

    func save() throws {
        try queue.sync {
            guard !dirty.isEmpty, let newest = minutes.keys.max() else { return }
            let db = try connection()
            try execute("BEGIN IMMEDIATE", in: db)
            do {
                let statement = try prepare("INSERT OR REPLACE INTO minute_v1 (minute, payload) VALUES (?, ?)", in: db)
                defer { sqlite3_finalize(statement) }
                let encoder = JSONEncoder()
                for key in dirty {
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
                dirty.removeAll(keepingCapacity: true)
            } catch {
                _ = sqlite3_exec(db, "ROLLBACK", nil, nil, nil)
                throw error
            }
        }
    }
}
