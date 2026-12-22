import Darwin
import Foundation
import IOKit

struct ProcessSample: Codable, Identifiable {
    let pid: Int32
    var id: Int32 { pid }
    let name: String
    let cpuPercent: Double?
    let residentBytes: UInt64?
    // Match process lifetimes across live rankings. Keep the CLI payload unchanged.
    var started: String? = nil
    private enum CodingKeys: String, CodingKey { case pid, name, cpuPercent, residentBytes }
}

struct ProcessSnapshot {
    let rows: [ProcessSample]
    let readable: Int
    let listed: Int

    static let empty = ProcessSnapshot(rows: [], readable: 0, listed: 0)
}

struct MemoryBreakdown {
    let used: UInt64
    let total: UInt64
    var remaining: UInt64 { total - used }
    var fraction: Double { Double(used) / Double(total) }

    init?(used: UInt64?, total: UInt64) {
        guard let used, total > 0, used <= total else { return nil }
        self.used = used
        self.total = total
    }
}

struct SystemSample: Codable {
    let timestamp: Date
    let cpuPercent: Double?
    let gpuPercent: Double?
    let memoryUsedBytes: UInt64?
    let memoryTotalBytes: UInt64
    let swapUsedBytes: UInt64?
    let diskReadBytesPerSecond: Double?
    let diskWriteBytesPerSecond: Double?
    let networkInBytesPerSecond: Double?
    let networkOutBytesPerSecond: Double?
    let loadAverage: [Double]
    var processes: [ProcessSample]
    var isMinuteAverage: Bool = false
    var readableProcessCount: Int = 0
    var listedProcessCount: Int = 0
    var detail: SystemDetail? = nil

    var memoryBreakdown: MemoryBreakdown? {
        MemoryBreakdown(used: memoryUsedBytes, total: memoryTotalBytes)
    }

    mutating func setProcesses(_ snapshot: ProcessSnapshot) {
        processes = snapshot.rows
        readableProcessCount = snapshot.readable
        listedProcessCount = snapshot.listed
    }
}

private struct ByteCounts {
    let input: UInt64
    let output: UInt64
}

private struct ProcessClock {
    let started: String
    let cpuSeconds: Double
}

// Use one sampler on a serial queue so that each delta has a matching baseline.
final class Sampler {
    private let host = mach_host_self()
    private let physicalMemory = ProcessInfo.processInfo.physicalMemory
    private let pageSize = UInt64(getpagesize())
    private let secondsPerTick: Double
    private var previousClock: (active: UInt64, continuous: UInt64)?
    private let processorTelemetry = ProcessorTelemetry()
    private var slowTelemetry = SlowTelemetry()
    private var previousDisks = [UInt64: ByteCounts]()
    private var previousInterfaces = [String: ByteCounts]()
    private var previousProcesses = [Int32: ProcessClock]()
    private var previousProcessTime: (active: UInt64, continuous: UInt64)?

    init() {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        secondsPerTick = Double(info.numer) / Double(info.denom) / 1_000_000_000
    }

    deinit {
        mach_port_deallocate(mach_task_self_, host)
    }

    func sensorInventory() -> [HardwareSensorReading] { slowTelemetry.sensorInventory() }
    func releaseSensorInventory() { slowTelemetry.releaseSensorInventory() }

    func sample(includeProcesses: Bool = true, allProcesses: Bool = false,
                includeSensorInventory: Bool = true) -> SystemSample {
        let now = mach_absolute_time()
        let continuousNow = mach_continuous_time()
        let seconds = Self.rateInterval(active: now, continuous: continuousNow, previous: previousClock, secondsPerTick: secondsPerTick)
        // Even a short sleep can replace hardware services without a missed timer tick.
        if previousClock != nil && seconds == nil { slowTelemetry = SlowTelemetry() }
        previousClock = (now, continuousNow)
        let timestamp = Date()

        let uptime = Double(continuousNow) * secondsPerTick
        var detail = SystemDetail(uptimeSeconds: uptime)
        let cpu = processorTelemetry.update(host: host, hasBaseline: seconds != nil, detail: &detail)
        let gpu = gpuUsage()
        let usedMemory = memoryUsed(detail: &detail)
        detail.memoryPressure = systemMemoryPressure()
        slowTelemetry.update(uptime: uptime, detail: &detail, includeSensorInventory: includeSensorInventory)
        let swap = swapUsed()
        let disks = diskCounters()
        var diskRates = TransferRates()
        for (key, counters) in disks {
            diskRates.add(deviceRate(counters, old: previousDisks[key], seconds: seconds))
        }
        previousDisks = disks
        let interfaces = networkCounters()
        var networkRates = TransferRates()
        detail.interfaces = interfaces.map { name, counters in
            let rate = deviceRate(counters, old: previousInterfaces[name], seconds: seconds)
            networkRates.add(rate)
            return InterfaceUsage(name: name, inBytesPerSecond: rate?.input, outBytesPerSecond: rate?.output)
        }
        detail.interfaces.sort {
            let lhs = ($0.inBytesPerSecond ?? 0) + ($0.outBytesPerSecond ?? 0)
            let rhs = ($1.inBytesPerSecond ?? 0) + ($1.outBytesPerSecond ?? 0)
            return lhs == rhs ? $0.name.localizedStandardCompare($1.name) == .orderedAscending : lhs > rhs
        }
        previousInterfaces = interfaces
        let processList = includeProcesses ? scanProcesses(all: allProcesses) : .empty
        if !includeProcesses && previousProcessTime != nil { resetProcessTiming() }

        var loads = [Double](repeating: 0, count: 3)
        let loadCount = getloadavg(&loads, Int32(loads.count))
        return SystemSample(
            timestamp: timestamp, cpuPercent: cpu, gpuPercent: gpu,
            memoryUsedBytes: usedMemory, memoryTotalBytes: physicalMemory, swapUsedBytes: swap,
            diskReadBytesPerSecond: diskRates.input, diskWriteBytesPerSecond: diskRates.output,
            networkInBytesPerSecond: networkRates.input, networkOutBytesPerSecond: networkRates.output,
            loadAverage: loadCount == loads.count ? loads : Array(loads.prefix(max(0, Int(loadCount)))),
            processes: processList.rows, readableProcessCount: processList.readable,
            listedProcessCount: processList.listed, detail: detail
        )
    }

    static func rateInterval(active: UInt64, continuous: UInt64,
                             previous: (active: UInt64, continuous: UInt64)?, secondsPerTick: Double) -> Double? {
        guard let previous, active > previous.active, continuous >= previous.continuous else { return nil }
        let activeTicks = active - previous.active
        let elapsedTicks = continuous - previous.continuous
        // Continuous time includes sleep; uptime excludes it. Refresh counter
        // baselines after wake rather than charging pre-sleep work to the new sample.
        if elapsedTicks > activeTicks && Double(elapsedTicks - activeTicks) * secondsPerTick > 1 { return nil }
        return Double(activeTicks) * secondsPerTick
    }

    private func memoryUsed(detail: inout SystemDetail) -> UInt64? {
        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: stats) / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard status == KERN_SUCCESS else { return nil }
        detail.wiredBytes = UInt64(stats.wire_count) * pageSize
        detail.compressedBytes = UInt64(stats.compressor_page_count) * pageSize
        let anonymous = UInt64(stats.internal_page_count - min(stats.purgeable_count, stats.internal_page_count))
        let pages = anonymous + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)
        return min(physicalMemory, pages * pageSize)
    }

    private func swapUsed() -> UInt64? {
        var stats = xsw_usage()
        var length = MemoryLayout.size(ofValue: stats)
        guard sysctlbyname("vm.swapusage", &stats, &length, nil, 0) == 0 else { return nil }
        return stats.xsu_used
    }

    private func gpuUsage() -> Double? {
        var peak: Double?
        registryProperties(deviceClass: "IOAccelerator", key: "PerformanceStatistics") { _, properties in
            if let value = Self.gpuPercent(properties) { peak = max(peak ?? value, value) }
        }
        return peak
    }

    static func gpuPercent(_ properties: NSDictionary) -> Double? {
        // Some Intel integrated drivers report the same per-device metric as GPU Activity(%).
        for key in ["Device Utilization %", "GPU Activity(%)"] {
            if let value = (properties[key] as? NSNumber)?.doubleValue, (0...100).contains(value) { return value }
        }
        return nil
    }

    private func diskCounters() -> [UInt64: ByteCounts] {
        var devices = [UInt64: ByteCounts]()
        registryProperties(deviceClass: "IOBlockStorageDriver", key: "Statistics") { id, properties in
            if let read = properties["Bytes (Read)"] as? NSNumber,
               let written = properties["Bytes (Write)"] as? NSNumber {
                devices[id] = ByteCounts(input: read.uint64Value, output: written.uint64Value)
            }
        }
        return devices
    }

    // Re-enumerate hot-pluggable devices. Read the keys in place instead of
    // bridging and retaining a full Swift dictionary for every driver.
    private func registryProperties(deviceClass: String, key: String, visit: (UInt64, NSDictionary) -> Void) {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(deviceClass), &iterator) == KERN_SUCCESS else {
            return
        }
        defer { IOObjectRelease(iterator) }
        while true {
            let device = IOIteratorNext(iterator)
            guard device != 0 else { break }
            defer { IOObjectRelease(device) }
            var id: UInt64 = 0
            if IORegistryEntryGetRegistryEntryID(device, &id) == KERN_SUCCESS,
               let value = IORegistryEntryCreateCFProperty(device, key as CFString, kCFAllocatorDefault, 0),
               let properties = value.takeRetainedValue() as? NSDictionary {
                visit(id, properties)
            }
        }
    }

    private func networkCounters() -> [String: ByteCounts] {
        var mib = [CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_IFALLDATA, 0, IFDATA_GENERAL]
        let levels = UInt32(mib.count)
        let stride = MemoryLayout<ifmibdata>.stride
        var size = 0
        guard sysctl(&mib, levels, nil, &size, nil, 0) == 0 else { return [:] }
        var interfaces = [ifmibdata](repeating: ifmibdata(), count: size / stride + 8)
        size = interfaces.count * stride
        guard sysctl(&mib, levels, &interfaces, &size, nil, 0) == 0 else { return [:] }
        var result = [String: ByteCounts]()
        for row in interfaces.prefix(size / stride) {
            let name = fixedString(row.ifmd_name)
            // enN covers this Mac's wired, Wi-Fi, Thunderbolt and USB Ethernet ports.
            guard name.hasPrefix("en"), UInt32(name.dropFirst(2)) != nil else { continue }
            result[name] = ByteCounts(input: row.ifmd_data.ifi_ibytes, output: row.ifmd_data.ifi_obytes)
        }
        return result
    }

    private func deviceRate(_ value: ByteCounts, old: ByteCounts?, seconds: Double?) -> (input: Double, output: Double)? {
        guard let seconds, seconds > 0, let old, value.input >= old.input, value.output >= old.output else { return nil }
        return (Double(value.input - old.input) / seconds, Double(value.output - old.output) / seconds)
    }

    private struct TransferRates {
        var input: Double?
        var output: Double?

        mutating func add(_ rate: (input: Double, output: Double)?) {
            guard let rate else { return }
            input = (input ?? 0) + rate.input
            output = (output ?? 0) + rate.output
        }
    }

    func resetProcessTiming() {
        previousProcessTime = nil
        previousProcesses.removeAll()
    }

    func scanProcesses(all: Bool) -> ProcessSnapshot {
        let now = (active: mach_absolute_time(), continuous: mach_continuous_time())
        let seconds = Self.rateInterval(active: now.active, continuous: now.continuous,
                                        previous: previousProcessTime, secondsPerTick: secondsPerTick)
        previousProcessTime = now
        // The OS-provided ps can read system services that restrict direct libproc access.
        // Only kernel-provided executable names are requested. Never request arguments.
        let ps = Process()
        let output = Pipe()
        ps.executableURL = URL(fileURLWithPath: "/bin/ps")
        ps.arguments = ["-Awwco", "pid=,time=,rss=,lstart=,comm="]
        ps.environment = ["LC_ALL": "C", "TZ": "UTC"]
        ps.standardOutput = output
        ps.standardError = FileHandle.nullDevice
        let exited = DispatchSemaphore(value: 0)
        ps.terminationHandler = { _ in exited.signal() }
        do {
            try ps.run()
        } catch {
            resetProcessTiming()
            return .empty
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        exited.wait()
        guard ps.terminationStatus == 0 else {
            resetProcessTiming()
            return .empty
        }

        var next = [Int32: ProcessClock]()
        var rows = [ProcessSample]()
        var listed = 0
        // Parse only the fixed ASCII columns. The executable name can contain spaces or Unicode.
        for line in data.split(separator: 10) {
            let fields = line.split(maxSplits: 8, whereSeparator: { $0 == 32 || $0 == 9 })
            guard let first = fields.first, let pid = Int32(String(decoding: first, as: UTF8.self)),
                  pid != ps.processIdentifier else { continue }
            listed += 1
            guard fields.count == 9, let residentKiB = UInt64(String(decoding: fields[2], as: UTF8.self)),
                  let colon = fields[1].firstIndex(of: 58),
                  let minutes = Double(String(decoding: fields[1][..<colon], as: UTF8.self)),
                  let remainder = Double(String(decoding: fields[1][(colon + 1)...], as: UTF8.self)) else { continue }
            // Darwin ps reports cumulative CPU as minutes:seconds.hundredths.
            let start = String(decoding: line[fields[3].startIndex..<fields[7].endIndex], as: UTF8.self)
            let clock = ProcessClock(started: start, cpuSeconds: minutes * 60 + remainder)
            var percent: Double?
            if let seconds, seconds > 0, let old = previousProcesses[pid],
               clock.started == old.started, clock.cpuSeconds >= old.cpuSeconds {
                percent = 100 * (clock.cpuSeconds - old.cpuSeconds) / seconds
            }
            next[pid] = clock
            let name = String(decoding: fields[8].drop(while: { $0 == 32 || $0 == 9 }), as: UTF8.self)
            rows.append(ProcessSample(pid: pid, name: name,
                                      cpuPercent: percent, residentBytes: residentKiB * 1024, started: start))
        }
        previousProcesses = next
        let sortedByCPU = rows.sorted {
            let lhs = $0.cpuPercent ?? -1, rhs = $1.cpuPercent ?? -1
            return lhs == rhs ? $0.pid < $1.pid : lhs > rhs
        }
        if all { return ProcessSnapshot(rows: sortedByCPU, readable: rows.count, listed: listed) }
        let byCPU = sortedByCPU.prefix(12)
        let byMemory = rows.sorted {
            let lhs = $0.residentBytes ?? 0, rhs = $1.residentBytes ?? 0
            return lhs == rhs ? $0.pid < $1.pid : lhs > rhs
        }.prefix(12)
        let ids = Set(byCPU.map(\.pid))
        return ProcessSnapshot(rows: Array(byCPU) + byMemory.filter { !ids.contains($0.pid) },
                               readable: rows.count, listed: listed)
    }

    private func fixedString<T>(_ field: T) -> String {
        withUnsafeBytes(of: field) { bytes in
            String(decoding: bytes.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
    }
}
