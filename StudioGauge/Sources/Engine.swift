import Foundation
import os.log

final class MonitorEngine {
    private let queue = DispatchQueue(label: "studio.gauge.sampling", qos: .utility)
    private let history: History
    private var sampler = Sampler()
    private var timer: DispatchSourceTimer?
    private var timerGeneration = 0
    private var previousTick: Date?
    private var lastSave: Date?
    private var needsHistory = false
    private var needsProcesses = false
    private var storageIssue: String?
    var onSample: ((SystemSample, [SystemSample], String?) -> Void)?
    var onProcessPreview: ((ProcessSnapshot) -> Void)?

    init(file: URL? = nil) {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        history = History(file: file ?? root.appendingPathComponent("Studio Gauge/history.sqlite3"))
    }

    func start(interval requested: Double) {
        let interval = requested == 5 ? 5.0 : 10.0
        queue.async { [self] in
            timer?.cancel()
            timerGeneration += 1
            let generation = timerGeneration
            let source = DispatchSource.makeTimerSource(queue: queue)
            source.setEventHandler { [weak self] in
                guard let self, self.timerGeneration == generation else { return }
                self.tick(interval: interval)
                // One deadline after each sample avoids bursts after a blocked queue or wake.
                self.timer?.schedule(deadline: .now() + interval, leeway: .milliseconds(250))
            }
            source.schedule(deadline: previousTick == nil ? .now() : .now() + interval, leeway: .milliseconds(250))
            timer = source
            source.resume()
        }
    }

    private func tick(interval: Double) {
        let now = Date()
        if let last = previousTick, now.timeIntervalSince(last) > 3 * interval || now < last {
            sampler = Sampler()
        }
        previousTick = now
        let sample = sampler.sample(includeProcesses: needsProcesses, allProcesses: needsProcesses)
        history.append(sample)
        if lastSave.map({ now.timeIntervalSince($0) >= 60 || now < $0 }) ?? true {
            save()
            lastSave = now
        }
        let values = needsHistory ? history.values(at: sample.timestamp) : []
        let issue = storageIssue ?? history.loadWarning
        DispatchQueue.main.async { self.onSample?(sample, values, issue) }
    }

    private func save() {
        do {
            try history.save()
            storageIssue = nil
        } catch {
            storageIssue = "History could not be saved: " + error.localizedDescription
            os_log("Saving history failed: %{public}@", log: .default, type: .error, error.localizedDescription)
        }
    }

    func setDemand(history: Bool, processes: Bool) {
        queue.async {
            self.needsHistory = history
            guard self.needsProcesses != processes else { return }
            self.needsProcesses = processes
            if processes {
                // Populate the table on entry without adding a spurious system sample to history.
                let preview = self.sampler.scanProcesses(all: true)
                DispatchQueue.main.async { self.onProcessPreview?(preview) }
            } else {
                self.sampler.resetProcessTiming()
            }
        }
    }

    func readHistory(duration: TimeInterval = 24 * 60 * 60, _ completion: @escaping ([SystemSample]) -> Void) {
        queue.async {
            let points = self.history.values(at: Date(), duration: duration)
            DispatchQueue.main.async { completion(points) }
        }
    }

    func stop() {
        queue.sync {
            timerGeneration += 1
            timer?.cancel()
            timer = nil
            save()
        }
    }

    func export(to url: URL, completion: @escaping (Error?) -> Void) {
        queue.async {
            let points = self.history.values(at: Date())
            let dates = ISO8601DateFormatter()
            dates.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            var lines = ["time_utc,resolution,cpu_percent,gpu_percent,memory_used_bytes,memory_total_bytes,swap_used_bytes,disk_read_bytes_per_second,disk_write_bytes_per_second,network_in_bytes_per_second,network_out_bytes_per_second,cpu_user_percent,cpu_system_percent,wired_bytes,compressed_bytes,cpu_temp_c,gpu_temp_c,system_power_w,battery_percent,load_1m,load_5m,load_15m"]
            func number<T: LosslessStringConvertible>(_ value: T?) -> String {
                value.map(String.init) ?? ""
            }
            for p in points {
                let d = p.detail
                var fields = [dates.string(from: p.timestamp), p.isMinuteAverage ? "minute_mean" : "sample"]
                fields += [number(p.cpuPercent), number(p.gpuPercent), number(p.memoryUsedBytes), number(p.memoryTotalBytes), number(p.swapUsedBytes)]
                fields += [p.diskReadBytesPerSecond, p.diskWriteBytesPerSecond, p.networkInBytesPerSecond, p.networkOutBytesPerSecond].map(number)
                fields += [number(d?.cpuUserPercent), number(d?.cpuSystemPercent), number(d?.wiredBytes), number(d?.compressedBytes)]
                fields += [d?.cpuTemperatureCelsius, d?.gpuTemperatureCelsius, d?.systemPowerWatts, d?.batteryPercent].map(number)
                fields += (0..<3).map { p.loadAverage.indices.contains($0) ? String(p.loadAverage[$0]) : "" }
                lines.append(fields.joined(separator: ","))
            }
            do {
                try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
                DispatchQueue.main.async { completion(nil) }
            } catch {
                DispatchQueue.main.async { completion(error) }
            }
        }
    }
}
