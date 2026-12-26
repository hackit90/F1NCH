import Darwin
import Foundation
import IOKit
import IOKit.ps

struct CoreUsage: Codable, Identifiable {
    var id: Int { index }
    let index: Int
    let percent: Double?
    var kind: String? = nil
}

struct InterfaceUsage: Codable, Identifiable {
    var id: String { name }
    let name: String
    let inBytesPerSecond: Double?
    let outBytesPerSecond: Double?
}

struct FanReading: Codable, Identifiable {
    var id: Int { index }
    let index: Int
    let rpm: Double
    var minimumRPM: Double? = nil
    var maximumRPM: Double? = nil
}

struct VolumeReading: Codable, Identifiable {
    let id: String
    let name: String
    let availableBytes: UInt64
    let totalBytes: UInt64
    let isRemovable: Bool?
}

struct SystemDetail: Codable {
    var uptimeSeconds: Double
    var cores: [CoreUsage] = []
    var cpuUserPercent: Double?
    var cpuSystemPercent: Double?
    var wiredBytes: UInt64?
    var compressedBytes: UInt64?
    var memoryPressure: String?
    var thermalState: String?
    var volumeTotalBytes: UInt64?
    var volumeFreeBytes: UInt64?
    var volumes: [VolumeReading]?
    var interfaces: [InterfaceUsage] = []
    var powerSource: String?
    var batteryPercent: Double?
    var isCharging: Bool?
    var isCharged: Bool?
    var cpuTemperatureCelsius: Double?
    var gpuTemperatureCelsius: Double?
    var systemPowerWatts: Double?
    var fans: [FanReading] = []
    var hardwareSensors: [HardwareSensorReading]? = nil
}

// Both processor_info flavors use the host's processor list. Resolve slots once;
// chip families do not always number their performance and efficiency cores alike.
final class ProcessorTelemetry {
    private var previous: [UInt32] = []
    private var slots: [Int] = []
    private lazy var coreKinds = Self.readCoreKinds()

    func update(host: host_t, hasBaseline: Bool, detail: inout SystemDetail) -> Double? {
        var coreCount: natural_t = 0
        var count: mach_msg_type_number_t = 0
        var raw: processor_info_array_t?
        guard host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &coreCount, &raw, &count) == KERN_SUCCESS,
              let raw else {
            previous.removeAll()
            return nil
        }
        defer { vm_deallocate(mach_task_self_, vm_address_t(bitPattern: raw), vm_size_t(Int(count) * MemoryLayout<integer_t>.stride)) }
        let states = Int(CPU_STATE_MAX)
        guard count == coreCount * UInt32(states) else {
            previous.removeAll()
            return nil
        }
        let current = UnsafeBufferPointer(start: raw, count: Int(count)).map(UInt32.init(bitPattern:))
        defer { previous = current }
        if slots.count != Int(coreCount) { slots = Self.readSlots(host) }
        let comparable = hasBaseline && previous.count == current.count
        var sumUser = 0.0
        var sumSystem = 0.0
        var sumTotal = 0.0
        detail.cores = (0..<Int(coreCount)).map { ordinal in
            let haveSlot = slots.count == Int(coreCount)
            let index = haveSlot ? slots[ordinal] : ordinal
            let kind = haveSlot ? coreKinds[index] : nil
            var percent: Double?
            if comparable {
                let base = ordinal * states
                func delta(_ state: Int32) -> Double {
                    let i = base + Int(state)
                    return Double(current[i] &- previous[i])
                }
                let user = delta(CPU_STATE_USER) + delta(CPU_STATE_NICE)
                let system = delta(CPU_STATE_SYSTEM)
                let total = user + system + delta(CPU_STATE_IDLE)
                if total > 0 { percent = (user + system) / total * 100 }
                sumUser += user
                sumSystem += system
                sumTotal += total
            }
            return CoreUsage(index: index, percent: percent, kind: kind)
        }
        guard sumTotal > 0 else { return nil }
        detail.cpuUserPercent = 100 * sumUser / sumTotal
        detail.cpuSystemPercent = 100 * sumSystem / sumTotal
        return 100 * (sumUser + sumSystem) / sumTotal
    }

    private static func readSlots(_ host: host_t) -> [Int] {
        var cores: natural_t = 0
        var count: mach_msg_type_number_t = 0
        var raw: processor_info_array_t?
        guard host_processor_info(host, PROCESSOR_BASIC_INFO, &cores, &raw, &count) == KERN_SUCCESS, let raw else { return [] }
        let bytes = Int(count) * MemoryLayout<integer_t>.stride
        defer { vm_deallocate(mach_task_self_, vm_address_t(bitPattern: raw), vm_size_t(bytes)) }
        guard bytes == Int(cores) * MemoryLayout<processor_basic_info_data_t>.stride else { return [] }
        return raw.withMemoryRebound(to: processor_basic_info_data_t.self, capacity: Int(cores)) { info in
            (0..<Int(cores)).map { Int(info[$0].slot_num) }
        }
    }

    private static func readCoreKinds() -> [Int: String] {
        // Other processors can assign these letters to differently named clusters.
        let levels = [sysctlString("hw.perflevel0.name"), sysctlString("hw.perflevel1.name")]
        guard Set(levels.compactMap { $0 }) == Set(["Efficiency", "Performance"]) else { return [:] }
        let root = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/cpus")
        guard root != 0 else { return [:] }
        defer { IOObjectRelease(root) }
        var iterator: io_iterator_t = 0
        guard IORegistryEntryGetChildIterator(root, "IODeviceTree", &iterator) == KERN_SUCCESS else { return [:] }
        defer { IOObjectRelease(iterator) }
        var result = [Int: String]()
        while true {
            let entry = IOIteratorNext(iterator)
            guard entry != 0 else { break }
            defer { IOObjectRelease(entry) }
            guard let id = IORegistryEntryCreateCFProperty(entry, "logical-cpu-id" as CFString, nil, 0)?.takeRetainedValue() as? NSNumber,
                  let data = IORegistryEntryCreateCFProperty(entry, "cluster-type" as CFString, nil, 0)?.takeRetainedValue() as? Data,
                  let letter = data.first, letter == 69 || letter == 80 else { continue }
            result[id.intValue] = letter == 69 ? "E" : "P"
        }
        return result
    }
}

private func sysctlString(_ name: String) -> String? {
    var size = 0
    guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 1 else { return nil }
    var bytes = [CChar](repeating: 0, count: size)
    guard sysctlbyname(name, &bytes, &size, nil, 0) == 0 else { return nil }
    return String(cString: bytes)
}

func systemMemoryPressure() -> String? {
    var value: Int32 = 0
    var size = MemoryLayout.size(ofValue: value)
    guard sysctlbyname("kern.memorystatus_vm_pressure_level", &value, &size, nil, 0) == 0, value >= 0 else { return nil }
    switch DispatchSource.MemoryPressureEvent(rawValue: UInt(value)) {
    case .normal: return "Normal"
    case .warning: return "Warning"
    case .critical: return "Critical"
    default: return nil
    }
}

// An explicit sensor-only CLI request must never include mounted volumes,
// process names or local network data from SystemDetail.
struct SensorSnapshot: Encodable {
    let sampledAt: Date
    let readings: [HardwareSensorReading]
    let fans: [FanReading]
    let systemPowerWatts: Double?
    let cpuTemperatureCelsius: Double?
    let gpuTemperatureCelsius: Double?
    let batteryPercent: Double?
    let thermalState: String?

    static func read() -> Self {
        let uptime = ProcessInfo.processInfo.systemUptime
        var detail = SystemDetail(uptimeSeconds:uptime)
        SlowTelemetry().update(uptime:uptime,detail:&detail,includeSensorInventory:true)
        return Self(sampledAt:Date(),readings:detail.hardwareSensors ?? [],fans:detail.fans,
                    systemPowerWatts:detail.systemPowerWatts,cpuTemperatureCelsius:detail.cpuTemperatureCelsius,
                    gpuTemperatureCelsius:detail.gpuTemperatureCelsius,batteryPercent:detail.batteryPercent,
                    thermalState:detail.thermalState)
    }
}

final class SlowTelemetry {
    private var lastRefresh: Double?
    private var cache = SystemDetail(uptimeSeconds: 0)
    private let sensors = ReadOnlySensors()
    private var thermalHID: ThermalHIDReader?

    func update(uptime: Double, detail: inout SystemDetail, includeSensorInventory: Bool = true) {
        let refreshThermals = lastRefresh.map { uptime < $0 || uptime - $0 >= 30 } ?? true
        if refreshThermals {
            lastRefresh = uptime
            cache = SystemDetail(uptimeSeconds: uptime)
            cache.volumes = Self.localVolumes()
            if let boot = cache.volumes?.first(where: { $0.id == "boot" }) {
                cache.volumeTotalBytes = boot.totalBytes
                cache.volumeFreeBytes = boot.availableBytes
            }
            switch ProcessInfo.processInfo.thermalState {
            case .nominal: cache.thermalState = "Nominal"
            case .fair: cache.thermalState = "Fair"
            case .serious: cache.thermalState = "Serious"
            case .critical: cache.thermalState = "Critical"
            @unknown default: break
            }
            Self.readPower(into: &cache)
        }
        sensors.read(into: &cache, includeThermals: refreshThermals)
        if includeSensorInventory { _ = sensorInventory() }
        else { releaseSensorInventory() }
        detail.volumeTotalBytes = cache.volumeTotalBytes
        detail.volumeFreeBytes = cache.volumeFreeBytes
        detail.volumes = cache.volumes
        detail.thermalState = cache.thermalState
        detail.powerSource = cache.powerSource
        detail.batteryPercent = cache.batteryPercent
        detail.isCharging = cache.isCharging
        detail.isCharged = cache.isCharged
        detail.cpuTemperatureCelsius = cache.cpuTemperatureCelsius
        detail.gpuTemperatureCelsius = cache.gpuTemperatureCelsius
        detail.systemPowerWatts = cache.systemPowerWatts
        detail.fans = cache.fans
        detail.hardwareSensors = cache.hardwareSensors
    }

    // Called on the sampler queue when Sensors opens. This does not shift the next
    // scheduled refresh or advance any CPU, disk or network counter baselines.
    func sensorInventory() -> [HardwareSensorReading] {
        if let readings = cache.hardwareSensors { return readings }
        if lastRefresh == nil { sensors.read(into: &cache, includeThermals: true) }
        if thermalHID == nil { thermalHID = ThermalHIDReader() }
        var inventory = sensors.inventory(fans: cache.fans)
        if let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() {
            inventory += Self.batteryMeasurements(Self.powerDescriptions(info))
        }
        let hid = thermalHID?.read() ?? []
        // The single NAND HID endpoint and TH0x describe the same onboard flash.
        let singleNAND = hid.lazy.filter { $0.group == "Storage" }.count == 1 && inventory.contains { $0.id == "TH0x" }
        for row in hid where !singleNAND || row.group != "Storage" { inventory.append(row) }
        cache.hardwareSensors = inventory
        return inventory
    }

    func releaseSensorInventory() {
        cache.hardwareSensors = nil
        thermalHID = nil
    }

    private static func localVolumes() -> [VolumeReading] {
        var readings: [VolumeReading] = []
        var boot = statfs()
        if statfs("/", &boot) == 0 {
            let metadata = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeNameKey, .volumeIsRemovableKey])
            if let root = volumeReading(boot, id: "boot", name: metadata?.volumeName ?? "Startup volume", removable: metadata?.volumeIsRemovable) {
                readings.append(root)
            }
        }
        // NOWAIT reads the kernel mount table without contacting remote servers.
        let count = getfsstat(nil, 0, MNT_NOWAIT)
        guard count > 0 else { return readings }
        var mounts = Array(repeating: statfs(), count: Int(count) + 8)
        let size = Int32(mounts.count * MemoryLayout<statfs>.stride)
        let listed = getfsstat(&mounts, size, MNT_NOWAIT)
        guard listed > 0 else { return readings }

        var other: [VolumeReading] = []
        for mount in mounts.prefix(Int(listed)) {
            guard mount.f_flags & UInt32(MNT_LOCAL) != 0,
                  mount.f_flags & UInt32(MNT_DONTBROWSE | MNT_AUTOMOUNTED) == 0 else { continue }
            let path = withUnsafeBytes(of: mount.f_mntonname) { String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self) }
            let device = withUnsafeBytes(of: mount.f_mntfromname) { String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self) }
            let url = URL(fileURLWithPath: path)
            // Finder mounts user-visible local media directly under /Volumes. This
            // excludes the boot Data volume, APFS auxiliaries, snapshots and autofs.
            guard device.hasPrefix("/dev/disk"), url.deletingLastPathComponent().path == "/Volumes",
                  !url.lastPathComponent.hasPrefix(".") else { continue }
            var stats = statfs()
            guard statfs(path, &stats) == 0, stats.f_fsid.val == mount.f_fsid.val else { continue }
            let metadata = try? url.resourceValues(forKeys: [.volumeNameKey, .volumeIsRemovableKey])
            let id = "fs-\(stats.f_fsid.val.0)-\(stats.f_fsid.val.1)"
            if let row = volumeReading(stats, id: id, name: metadata?.volumeName ?? url.lastPathComponent,
                                       removable: metadata?.volumeIsRemovable ?? (stats.f_flags & UInt32(MNT_REMOVABLE) != 0)) {
                other.append(row)
            }
        }
        return readings + other.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func volumeReading(_ stats: statfs, id: String, name: String, removable: Bool?) -> VolumeReading? {
        let block = UInt64(stats.f_bsize)
        let (total, badTotal) = stats.f_blocks.multipliedReportingOverflow(by: block)
        let (free, badFree) = stats.f_bavail.multipliedReportingOverflow(by: block)
        guard !badTotal, !badFree, total > 0, free <= total else { return nil }
        return VolumeReading(id: id, name: name, availableBytes: free, totalBytes: total, isRemovable: removable)
    }

    private static func readPower(into detail: inout SystemDetail) {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() else { return }
        detail.powerSource = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String?
        readInternalBattery(powerDescriptions(info), into: &detail)
    }

    private static func powerDescriptions(_ info: CFTypeRef) -> [[String: Any]] {
        guard let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [AnyObject] else { return [] }
        return sources.compactMap { IOPSGetPowerSourceDescription(info, $0)?.takeUnretainedValue() as? [String: Any] }
    }

    private static func internalBattery(_ sources: [[String: Any]]) -> [String: Any]? {
        sources.first { properties in
            properties[kIOPSTypeKey] as? String == kIOPSInternalBatteryType &&
                properties[kIOPSIsPresentKey] as? Bool != false
        }
    }

    // IOPSKeys.h specifies mV, signed mA and whole degrees Celsius. These
    // public properties remain available independently of SMC discovery.
    static func batteryMeasurements(_ sources: [[String: Any]]) -> [HardwareSensorReading] {
        guard let battery = internalBattery(sources) else { return [] }
        let fields = [(kIOPSVoltageKey, "Battery voltage", "V", 1_000.0),
                      (kIOPSCurrentKey, "Battery current", "A", 1_000.0),
                      (kIOPSTemperatureKey, "Battery temperature", "°C", 1.0)]
        return fields.compactMap { key, name, unit, divisor in
            guard let number = battery[key] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                  number.doubleValue.rounded() == number.doubleValue else { return nil }
            return SMCSensor("IOPS:" + key, name, "Battery", unit).reading(number.doubleValue / divisor)
        }
    }

    static func readInternalBattery(_ sources: [[String: Any]], into detail: inout SystemDetail) {
        let battery = internalBattery(sources)
        detail.batteryPercent = nil
        detail.isCharging = battery?[kIOPSIsChargingKey] as? Bool
        detail.isCharged = battery?[kIOPSIsChargedKey] as? Bool
        if let current = (battery?[kIOPSCurrentCapacityKey] as? NSNumber)?.doubleValue,
           let maximum = (battery?[kIOPSMaxCapacityKey] as? NSNumber)?.doubleValue,
           current.isFinite, maximum.isFinite, maximum > 0, (0...maximum).contains(current) {
            detail.batteryPercent = (current / maximum) * 100
        }
    }
}

// Sensor-key references (MIT): https://github.com/exelban/stats/blob/78482c84ba461677305cd3a57142a0c12b4e461d/Modules/Sensors/values.swift
// User-client layout (MIT): https://github.com/GoodOlClint/swift-soc-metrics/blob/7454da9c72d420e602e54fa07aa23885de574961/Sources/CIOReport/CIOReport.h
// Copyright (c) 2019 Serhiy Mytrovtsiy. Copyright (c) 2026 Clint Branham.
//
// Permission is hereby granted, free of charge, to any person obtaining a copy
// of this software and associated documentation files (the "Software"), to deal
// in the Software without restriction, including without limitation the rights
// to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
// copies of the Software, and to permit persons to whom the Software is
// furnished to do so, subject to the following conditions:
//
// The above copyright notice and this permission notice shall be included in all
// copies or substantial portions of the Software.
//
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
// FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
// AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
// LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
// OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
// SOFTWARE.
//
// AppleSMC's read-only key protocol is undocumented. Check the response, size and
// type before interpretation. Unsupported hardware simply contributes no values.
final class ReadOnlySensors {
    private struct KeyInfo {
        let size: UInt32
        let type: String
        let flags: UInt8
    }
    private var metadata: [String: KeyInfo] = [:]
    private var discovered: [SMCSensor]?
    private var absent = Set<String>()
    private static let brand = sysctlString("machdep.cpu.brand_string")
    private static let isIntel = brand?.hasPrefix("Intel") == true
    private static let processorSensors = SMCSensor.processorCatalog(brand: brand)

    private var processorValues: [String: Double] = [:]
    private var connection: io_connect_t = 0
    private var reconnect = false

    deinit {
        if connection != 0 { IOServiceClose(connection) }
    }

    // The sampler is confined to one serial queue. Keep one read-only session,
    // dropping its key metadata and reopening after transport failure.
    private func beginBatch() -> Bool {
        if reconnect {
            if connection != 0 { IOServiceClose(connection) }
            connection = 0
            metadata.removeAll()
            discovered = nil
            absent.removeAll()
            reconnect = false
        }
        if connection != 0 { return true }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return false }
        defer { IOObjectRelease(service) }
        var opened: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, 0, &opened) == KERN_SUCCESS, opened != 0 else { return false }
        connection = opened
        return true
    }

    func read(into detail: inout SystemDetail, includeThermals: Bool) {
        // A failed read leaves a gap, even when the driver had previously worked.
        detail.systemPowerWatts = nil
        if includeThermals {
            processorValues.removeAll(keepingCapacity: true)
            detail.cpuTemperatureCelsius = nil
            detail.gpuTemperatureCelsius = nil
            detail.fans.removeAll()
        }
        guard beginBatch() else { return }
        if let watts = number("PSTR"), watts > 0 && watts < 2000 {
            detail.systemPowerWatts = watts
        }
        guard includeThermals else { return }
        if let count = number("FNum"), count <= 10, count >= 0 {
            for i in 0..<Int(count) {
                if let rpm = number("F\(i)Ac"), (0...15000).contains(rpm) {
                    let minRPM = number("F\(i)Mn").flatMap { (0...15_000).contains($0) ? $0 : nil }
                    let maxRPM = number("F\(i)Mx").flatMap { $0 > (minRPM ?? 0) && $0 <= 15_000 ? $0 : nil }
                    detail.fans.append(FanReading(index: i, rpm: rpm, minimumRPM: minRPM, maximumRPM: maxRPM))
                }
            }
        }
        detail.cpuTemperatureCelsius = temperature(Self.processorSensors.cpu)
        detail.gpuTemperatureCelsius = temperature(Self.processorSensors.gpu)
    }

    // Aggregate only the zones needed for the continuous history. Retain the raw
    // values so an inventory opened between ticks agrees with those exact peaks.
    private func temperature(_ bank: [SMCSensor]) -> Double? {
        var peak: Double?
        var valid = Self.isIntel
        for sensor in bank {
            guard let value = number(sensor.key), (10..<150).contains(value) else { continue }
            processorValues[sensor.key] = value
            if value != 40 { valid = true }
            peak = max(peak ?? value, value)
        }
        // An entire Apple silicon bank parked at 40 °C has no live reading.
        guard valid else {
            for sensor in bank { processorValues.removeValue(forKey: sensor.key) }
            return nil
        }
        return peak
    }

    private static let additionalSensors = SMCSensor.catalog(brand: brand)

    func inventory(fans: [FanReading]) -> [HardwareSensorReading] {
        var readings: [HardwareSensorReading] = []
        readings.reserveCapacity(processorValues.count + Self.additionalSensors.count)
        for bank in [Self.processorSensors.cpu, Self.processorSensors.gpu] {
            for sensor in bank {
                if let row = processorValues[sensor.key].flatMap(sensor.reading) { readings.append(row) }
            }
        }
        guard beginBatch() else { return readings }
        for sensor in Self.additionalSensors {
            if let row = number(sensor.key).flatMap(sensor.reading) { readings.append(row) }
        }
        for fan in fans {
            let target = SMCSensor("F\(fan.index)Tg", "Fan \(fan.index + 1) target", "Cooling", "RPM")
            if let row = number(target.key).flatMap(target.reading) { readings.append(row) }
        }
        // The index is optional. Cache descriptors, never the measured values,
        // for this connection so reopening Sensors doesn't require a full scan.
        if discovered == nil { discovered = discover() }
        for sensor in discovered ?? [] {
            if let row = number(sensor.key).flatMap(sensor.reading) { readings.append(row) }
        }
        return readings
    }

    private func discover() -> [SMCSensor] {
        guard let count = number("#KEY"), (1...4096).contains(count) else { return [] }
        var result = [SMCSensor]()
        var seen = Set((Self.additionalSensors + Self.processorSensors.cpu + Self.processorSensors.gpu).map(\.key))
        seen.insert("PSTR") // Already sampled on each tick.
        for index in 0..<UInt32(count) {
            guard let key = keyAtIndex(index) else { break }
            guard let channel = SMCSensor.candidate(key), seen.insert(key).inserted,
                  let info = keyInfo(key),
                  channel.acceptsDiscovery(type: info.type, size: info.size, flags: info.flags) else { continue }
            result.append(channel)
        }
        return result
    }

    // SMCKeyData ABI: key 0, size 28, type 32, flags 36, result 40,
    // command 42, index 44, payload 48. No write commands are available.
    private enum Command: UInt8 { case read = 5, index = 8, metadata = 9 }
    private func request<T>(_ command: Command, key: String = "", index: UInt32 = 0, size: UInt32 = 0,
                            extract: (UnsafeRawBufferPointer) -> T?) -> T? {
        guard !reconnect else { return nil }
        return withUnsafeTemporaryAllocation(byteCount: 160, alignment: 8) { block in
            block.initializeMemory(as: UInt8.self, repeating: 0)
            let input = UnsafeMutableRawBufferPointer(rebasing: block[..<80])
            let output = UnsafeMutableRawBufferPointer(rebasing: block[80...])
            let code = key.utf8.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
            input.storeBytes(of: code, as: UInt32.self)
            input.storeBytes(of: size, toByteOffset: 28, as: UInt32.self)
            input[42] = command.rawValue
            input.storeBytes(of: index, toByteOffset: 44, as: UInt32.self)
            var length = output.count
            let status = IOConnectCallStructMethod(connection, 2, input.baseAddress, input.count, output.baseAddress, &length)
            guard status == KERN_SUCCESS, length == output.count else {
                reconnect = true
                return nil
            }
            if command == .metadata && output[40] == 0x84 { absent.insert(key) }
            guard output[40] == 0 else { return nil }
            return extract(UnsafeRawBufferPointer(output))
        }
    }

    private func keyAtIndex(_ index: UInt32) -> String? {
        request(.index, index: index) { String(decoding: $0[..<4].reversed(), as: UTF8.self) }
    }

    private func keyInfo(_ key: String) -> KeyInfo? {
        if let info = metadata[key] { return info }
        guard !absent.contains(key) else { return nil }
        return request(.metadata, key: key) { output in
            let size = output.loadUnaligned(fromByteOffset: 28, as: UInt32.self)
            guard (1...4).contains(size) else { absent.insert(key); return nil }
            let info = KeyInfo(size: size, type: String(decoding: output[32..<36].reversed(), as: UTF8.self),
                               flags: output[36])
            metadata[key] = info
            return info
        }
    }

    private func number(_ key: String) -> Double? {
        guard let info = keyInfo(key) else { return nil }
        return request(.read, key: key, size: info.size) { output in
            let bytes = UnsafeRawBufferPointer(rebasing: output[48..<(48 + Int(info.size))])
            if key == "#KEY" {
                guard info.type == "ui32", bytes.count == 4 else { return nil }
                return Double(UInt32(bigEndian: bytes.loadUnaligned(as: UInt32.self)))
            }
            return Self.decode(type: info.type, bytes: bytes)
        }
    }

    static func decode(type: String, bytes: UnsafeRawBufferPointer) -> Double? {
        switch (type, bytes.count) {
        case ("flt ", 4): return Double(bytes.loadUnaligned(as: Float.self))
        case ("ui8 ", 1): return Double(bytes[0])
        default:
            // SMC's big-endian fixed point encodes integer and fraction bit
            // counts as hex digits. Signed types reserve one sign bit.
            let signed = type.hasPrefix("sp")
            guard bytes.count == 2, type.count == 4, signed || type.hasPrefix("fp"),
                  let integer = type.suffix(2).first?.hexDigitValue,
                  let fraction = type.last?.hexDigitValue,
                  integer + fraction == (signed ? 15 : 16) else { return nil }
            let bits = UInt16(bytes[0]) << 8 | UInt16(bytes[1])
            let raw = signed ? Double(Int16(bitPattern: bits)) : Double(bits)
            return raw / Double(1 << fraction)
        }
    }
}
