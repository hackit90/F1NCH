import Darwin
import Foundation

/// The telemetry database has a different retention policy. Completed speed
/// tests use their own versioned, per-user archive shared by the app and CLI.
struct SpeedTestHistory {
    static let limit = 150
    let file: URL

    init(file: URL? = nil) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        self.file = file ?? support.appendingPathComponent("Studio Gauge/speed-tests.json")
    }

    private struct Archive: Codable {
        let schemaVersion: Int
        let results: [SpeedTestResult]
    }

    private enum HistoryError: LocalizedError {
        case newerVersion, invalidMeasurement
        var errorDescription: String? {
            switch self {
            case .newerVersion: return "This speed test history uses an unsupported file format."
            case .invalidMeasurement: return "The speed test history contains an invalid measurement."
            }
        }
    }

    func load() throws -> [SpeedTestResult] {
        let data: Data
        do {
            data = try Data(contentsOf: file)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return []
        }
        let archive = try JSONDecoder().decode(Archive.self, from: data)
        guard archive.schemaVersion == 1 else { throw HistoryError.newerVersion }
        return try Self.ordered(archive.results)
    }

    @discardableResult
    func record(_ result: SpeedTestResult) throws -> [SpeedTestResult] {
        try withWriteLock {
            // A retry for the same completion time can supply richer metadata.
            let rows = try Self.ordered([result] + load())
            try save(rows)
            return rows
        }
    }

    @discardableResult
    func removeAll() throws -> [SpeedTestResult] {
        try withWriteLock {
            try save([])
            return []
        }
    }

    private static func ordered(_ results: [SpeedTestResult]) throws -> [SpeedTestResult] {
        var seen = Set<Date>()
        var unique = [SpeedTestResult]()
        for value in results {
            guard value.downloadMbps.isFinite, value.downloadMbps > 0,
                  value.uploadMbps.isFinite, value.uploadMbps > 0,
                  value.finishedAt.timeIntervalSinceReferenceDate.isFinite else { throw HistoryError.invalidMeasurement }
            if seen.insert(value.finishedAt).inserted { unique.append(value) }
        }
        unique.sort { $0.finishedAt > $1.finishedAt }
        return Array(unique.prefix(limit))
    }

    private func withWriteLock<T>(_ body: () throws -> T) throws -> T {
        let dir = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        // The lock file stays in place. Locking the archive inode instead would
        // allow two writers past one another when an atomic rename replaces it.
        let path = file.appendingPathExtension("lock").path
        var descriptor: Int32
        repeat { descriptor = Darwin.open(path, O_RDWR | O_CREAT | O_EXLOCK | O_CLOEXEC, 0o600) }
        while descriptor == -1 && errno == EINTR
        guard descriptor >= 0 else { throw Self.posixError(path) }
        defer { Darwin.close(descriptor) }
        return try body()
    }

    private func save(_ rows: [SpeedTestResult]) throws {
        // Default Date encoding preserves the subsecond precision of the row key.
        let data = try JSONEncoder().encode(Archive(schemaVersion: 1, results: rows))
        let stage = file.deletingLastPathComponent().appendingPathComponent("." + file.lastPathComponent + ".pending")
        // All writers hold the same lock. A partial stage can only belong to
        // an interrupted predecessor, and the archive still has its last commit.
        guard Darwin.unlink(stage.path) == 0 || errno == ENOENT else { throw Self.posixError(stage.path) }
        let fd = Darwin.open(stage.path, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw Self.posixError(stage.path) }
        defer { try? FileManager.default.removeItem(at: stage) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try handle.write(contentsOf: data)
        try handle.synchronize()
        try handle.close()
        guard Darwin.rename(stage.path, file.path) == 0 else { throw Self.posixError(file.path) }
    }

    private static func posixError(_ path: String) -> NSError {
        NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSFilePathErrorKey: path])
    }
}
