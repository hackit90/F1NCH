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

final class SlowTelemetry {
    private var lastRefresh: Double?
    private var cache = SystemDetail(uptimeSeconds: 0)
    private let sensors = ReadOnlySensors()
    private lazy var thermalHID = ThermalHIDReader()

    func update(uptime: Double, detail: inout SystemDetail) {
        let refreshThermals = lastRefresh.map { uptime - $0 >= 30 } ?? true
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
        if refreshThermals {
            var inventory = cache.hardwareSensors ?? []
            let hid = thermalHID.read()
            // The single NAND HID endpoint and TH0x describe the same onboard flash.
            let hasSingleNAND = hid.filter { $0.group == "Storage" }.count == 1 && inventory.contains { $0.id == "TH0x" }
            inventory += hid.filter { !(hasSingleNAND && $0.group == "Storage") }
            cache.hardwareSensors = inventory
        }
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
        guard let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [AnyObject] else { return }
        let descriptions = sources.compactMap { IOPSGetPowerSourceDescription(info, $0)?.takeUnretainedValue() as? [String: Any] }
        readInternalBattery(descriptions, into: &detail)
    }

    static func readInternalBattery(_ sources: [[String: Any]], into detail: inout SystemDetail) {
        let battery = sources.first { properties in
            properties[kIOPSTypeKey] as? String == kIOPSInternalBatteryType &&
                properties[kIOPSIsPresentKey] as? Bool != false
        }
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
    private var metadata: [String: (size: UInt32, type: String)] = [:]
    private var absent = Set<String>()
    private static let brand = sysctlString("machdep.cpu.brand_string")
    private static let isIntel = brand?.hasPrefix("Intel") == true
    private static let processorSensors = SMCSensor.processorCatalog(brand: brand)

    func read(into detail: inout SystemDetail, includeThermals: Bool) {
        // Power follows the normal sampling tick. A failed read leaves a gap in the trace.
        detail.systemPowerWatts = nil
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return }
        defer { IOObjectRelease(service) }
        var connection: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == KERN_SUCCESS else { return }
        defer { IOServiceClose(connection) }

        if let watts = number("PSTR", connection: connection), watts > 0 && watts < 2000 {
            detail.systemPowerWatts = watts
        }
        guard includeThermals else { return }
        if let count = number("FNum", connection: connection), count <= 10, count >= 0 {
            for i in 0..<Int(count) {
                if let rpm = number("F\(i)Ac", connection: connection), (0...15000).contains(rpm) {
                    let minRPM = number("F\(i)Mn", connection: connection).flatMap { (0...15_000).contains($0) ? $0 : nil }
                    let maxRPM = number("F\(i)Mx", connection: connection).flatMap { $0 > (minRPM ?? 0) && $0 <= 15_000 ? $0 : nil }
                    detail.fans.append(FanReading(index: i, rpm: rpm, minimumRPM: minRPM, maximumRPM: maxRPM))
                }
            }
        }
        var readings = [HardwareSensorReading]()
        for bank in [Self.processorSensors.cpu, Self.processorSensors.gpu] {
            let rows: [HardwareSensorReading] = bank.compactMap { sensor in
                guard let value = number(sensor.key, connection: connection), (10..<150).contains(value) else { return nil }
                return sensor.reading(value)
            }
            // If the entire Apple Silicon bank is parked at exactly 40 °C,
            // there is no current die measurement to display.
            guard Self.isIntel || rows.contains(where: { $0.value != 40 }) else { continue }
            readings += rows
            if bank.first?.group == "CPU" { detail.cpuTemperatureCelsius = rows.map(\.value).max() }
            else { detail.gpuTemperatureCelsius = rows.map(\.value).max() }
        }
        readings += Self.additionalSensors.compactMap { sensor in
            number(sensor.key, connection: connection).flatMap(sensor.reading)
        }
        detail.hardwareSensors = readings
    }

    private static let additionalSensors = SMCSensor.catalog(brand: brand)

    private func number(_ key: String, connection: io_connect_t) -> Double? {
        // SMCKeyData ABI: key 0, size 28, type 32, result 40, command 42,
        // payload 48. Only the key-info (9) and value-read (5) requests exist here.
        let code = key.utf8.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        func request(command: UInt8, size: UInt32) -> [UInt8]? {
            var input = [UInt8](repeating: 0, count: 80)
            input.withUnsafeMutableBytes {
                $0.storeBytes(of: code, as: UInt32.self)
                $0.storeBytes(of: size, toByteOffset: 28, as: UInt32.self)
            }
            input[42] = command
            var output = [UInt8](repeating: 0, count: 80)
            var length = output.count
            guard IOConnectCallStructMethod(connection, 2, &input, input.count, &output, &length) == KERN_SUCCESS,
                  length == 80 else { return nil }
            return output
        }
        if absent.contains(key) { return nil }
        if metadata[key] == nil {
            guard let info = request(command: 9, size: 0) else { return nil }
            // kSMCKeyNotFound is stable for this built-in controller. Transport
            // failures and other transient results can be retried on a later pass.
            if info[40] == 0x84 { absent.insert(key); return nil }
            guard info[40] == 0 else { return nil }
            let size = info.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 28, as: UInt32.self) }
            guard (1...4).contains(size) else { absent.insert(key); return nil }
            metadata[key] = (size, String(decoding: info[32..<36].reversed(), as: UTF8.self))
        }
        guard let info = metadata[key], let result = request(command: 5, size: info.size), result[40] == 0 else { return nil }
        return result.withUnsafeBytes { raw in
            Self.decode(type: info.type, bytes: UnsafeRawBufferPointer(rebasing: raw[48..<(48 + Int(info.size))]))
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
