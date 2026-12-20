import Foundation

/// Repeatable readings exercise every chart range, nonzero I/O, fans, power,
/// process ranking and filtering without including process names from a user's Mac.
struct VisualFixture {
    let start = Date()
    let interval = 5.0
    let gib: UInt64 = 1 << 30

    func reading(seconds: Int, minute: Bool = false, includeDetails: Bool = true,
                 connection: RecordingNetwork.Connection = .wifi, includeSensors: Bool = true) -> SystemSample {
        let t = Double(seconds)
        let a = abs(sin(t / 83)), b = abs(sin(t / 23)), c = abs(sin(t / 37 + 0.5))
        let cpu = 13 + 39 * a * b, gpu = 7 + 31 * c * a
        let receive = connection == .offline ? 0 : (2.5 + 190 * b * c) * 1024
        let send = connection == .offline ? 0 : (1.2 + 19 * a * b) * 1024
        let watts = 14 + cpu * 0.36 + gpu * 0.21
        var detail = SystemDetail(uptimeSeconds: 128_000 + t)
        detail.cpuUserPercent = cpu * 0.72
        detail.cpuSystemPercent = cpu * 0.28
        detail.cpuTemperatureCelsius = 40 + 0.27 * cpu
        detail.gpuTemperatureCelsius = 39 + 0.21 * gpu
        detail.systemPowerWatts = watts
        detail.wiredBytes = 4 * gib
        detail.compressedBytes = gib
        var processes = [ProcessSample]()
        if includeDetails {
            detail.cores = (0..<16).map { i in
                CoreUsage(index: i, percent: (cpu + Double(i) * 11).truncatingRemainder(dividingBy: 75), kind: i < 4 ? "E" : "P")
            }
            detail.memoryPressure = "Normal"
            detail.thermalState = "Nominal"
            detail.volumeTotalBytes = 1000 * gib
            detail.volumeFreeBytes = 523 * gib
            detail.volumes = [VolumeReading(id: "boot", name: "Macintosh HD", availableBytes: 523 * gib, totalBytes: 1000 * gib, isRemovable: false)]
            let measuringInterface = connection == .ethernet ? "en1" : "en0"
            detail.interfaces = ["en0", "en1"].map { name in
                InterfaceUsage(name: name, inBytesPerSecond: name == measuringInterface ? receive : 0,
                               outBytesPerSecond: name == measuringInterface ? send : 0)
            }
            detail.powerSource = "AC Power"
            if includeSensors {
                detail.fans = [FanReading(index: 0, rpm: 1210, minimumRPM: 1000, maximumRPM: 3400),
                               FanReading(index: 1, rpm: 1200, minimumRPM: 1000, maximumRPM: 3400)]
                detail.hardwareSensors = [
                    HardwareSensorReading(id: "Te05", name: "Efficiency zone 1", group: "CPU", value: 40 + cpu * 0.27, unit: "°C"),
                    HardwareSensorReading(id: "Tp01", name: "Performance zone 1", group: "CPU", value: 41 + cpu * 0.23, unit: "°C"),
                    HardwareSensorReading(id: "Tg0K", name: "GPU zone 1", group: "GPU", value: 39 + gpu * 0.21, unit: "°C"),
                    HardwareSensorReading(id: "TMp0", name: "Memory zone 1", group: "Memory", value: 37, unit: "°C"),
                    HardwareSensorReading(id: "TH0x", name: "NAND flash", group: "Storage", value: 33.5, unit: "°C"),
                    HardwareSensorReading(id: "PSTR", name: "System power", group: "Power", value: watts, unit: "W")
                ]
            } else {
                detail.cpuTemperatureCelsius = nil
                detail.gpuTemperatureCelsius = nil
                detail.systemPowerWatts = nil
                detail.hardwareSensors = nil
            }
            for (i, name) in ["WindowServer", "Safari", "Finder", "Preview", "Fluxfinch", "Mail", "Dock", "Notes", "Terminal"].enumerated() {
                let memory = UInt64(((i + 3) * 27) % 160 + 45) * 1_048_576
                processes.append(ProcessSample(pid: Int32(420 + i), name: name, cpuPercent: (cpu * 0.8) / Double(i + 1), residentBytes: memory))
            }
        }
        return SystemSample(timestamp: start.addingTimeInterval(t), cpuPercent: cpu, gpuPercent: gpu,
                            memoryUsedBytes: UInt64((17.9 + 4.5 * a) * Double(gib)), memoryTotalBytes: 64 * gib,
                            swapUsedBytes: 172 << 20, diskReadBytesPerSecond: 1_200_000 + c * 4_000_000,
                            diskWriteBytesPerSecond: 400_000 + a * b * 1_500_000, networkInBytesPerSecond: receive,
                            networkOutBytesPerSecond: send, loadAverage: [2.1, 1.65, 1.4], processes: processes,
                            isMinuteAverage: minute, readableProcessCount: processes.count, listedProcessCount: processes.count, detail: detail)
    }

    func history() -> [SystemSample] {
        stride(from: -86400, to: -600, by: 60).map { reading(seconds: $0, minute: true, includeDetails: false) }
        + stride(from: -600, to: 0, by: 5).map { reading(seconds: $0, includeDetails: false) }
    }
}
