import Foundation
import IOKit.ps

precondition(MonitorEngine.validatedInterval(5) == 5 && MonitorEngine.validatedInterval(10) == 10)
precondition(MonitorEngine.validatedInterval(30) == 30 && MonitorEngine.validatedInterval(0) == 10)
var battery = SystemDetail(uptimeSeconds: 0)
let absent: [String: Any] = [kIOPSTypeKey: kIOPSInternalBatteryType, kIOPSIsPresentKey: false, kIOPSCurrentCapacityKey: 0, kIOPSMaxCapacityKey: 100]
let ups: [String: Any] = [kIOPSTypeKey: kIOPSUPSType, kIOPSCurrentCapacityKey: 100, kIOPSMaxCapacityKey: 100]
var internalPack: [String: Any] = [kIOPSTypeKey: kIOPSInternalBatteryType, kIOPSCurrentCapacityKey: 4_800,
                                   kIOPSMaxCapacityKey: 5_000, kIOPSIsChargingKey: false, kIOPSIsChargedKey: true]
SlowTelemetry.readInternalBattery([ups, absent, internalPack], into: &battery)
precondition(battery.batteryPercent == 96 && battery.isCharged == true && battery.isCharging == false)
internalPack[kIOPSCurrentCapacityKey] = 0
internalPack[kIOPSIsChargedKey] = false
internalPack[kIOPSIsChargingKey] = true
SlowTelemetry.readInternalBattery([internalPack], into: &battery)
precondition(battery.batteryPercent == 0 && battery.isCharging == true && battery.isCharged == false)
internalPack[kIOPSMaxCapacityKey] = 0
SlowTelemetry.readInternalBattery([internalPack], into: &battery)
precondition(battery.batteryPercent == nil && battery.isCharging == true)
SlowTelemetry.readInternalBattery([ups, absent], into: &battery)
precondition(battery.batteryPercent == nil && battery.isCharging == nil && battery.isCharged == nil)
print("PASS internal battery source selection, charge below 100%, genuine zero, partial and absent readings")

let fixedReadings: [(String, [UInt8], Double?)] = [
    ("sp78", [0x28, 0x80], 40.5), ("sp87", [0x32, 0x40], 100.5),
    ("sp96", [0x38, 0x20], 224.5), ("spa5", [0x2c, 0x10], 352.5),
    ("sp78", [0xff, 0], -1), ("fpe2", [0x12, 0xc0], 1200), ("sp78", [0], nil),
    ("????", [0, 0], nil)
]
for (type, bytes, expected) in fixedReadings {
    precondition(bytes.withUnsafeBytes { ReadOnlySensors.decode(type: type, bytes: $0) } == expected)
}
print("PASS Intel temperature, power and fan encodings; unknown or short sensor data stays unavailable")
precondition(Sampler.gpuPercent(["GPU Activity(%)": 22]) == 22)
precondition(Sampler.gpuPercent(["Device Utilization %": 0, "GPU Activity(%)": 22]) == 0)
precondition(Sampler.gpuPercent(["Device Utilization %": 150]) == nil)

precondition(!MonitorEngine.needsBaseline(elapsed: 31, previous: 30, next: 5))
precondition(!MonitorEngine.needsBaseline(elapsed: 33, previous: 5, next: 30))
precondition(MonitorEngine.needsBaseline(elapsed: 91, previous: 30, next: 5))
precondition(MonitorEngine.needsBaseline(elapsed: 16, previous: 5, next: 5))
precondition(MonitorEngine.needsBaseline(elapsed: -1, previous: 10, next: 10))
print("PASS cadence switches preserve valid rate baselines and reject stalls")

let priorClock = (active: UInt64(100), continuous: UInt64(120))
precondition(Sampler.rateInterval(active: 100, continuous: 120, previous: nil, secondsPerTick: 1) == nil)
precondition(Sampler.rateInterval(active: 105, continuous: 125, previous: priorClock, secondsPerTick: 1) == 5)
precondition(Sampler.rateInterval(active: 105, continuous: 500, previous: priorClock, secondsPerTick: 1) == nil)
precondition(Sampler.rateInterval(active: 99, continuous: 119, previous: priorClock, secondsPerTick: 1) == nil)
precondition(Sampler.rateInterval(active: 110, continuous: 505, previous: (105,500), secondsPerTick: 1) == 5)
print("PASS cold start, active intervals, sleep gap, invalid clocks and first full interval after wake")

let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
let engine = MonitorEngine(file: root.appendingPathComponent("cadence.sqlite3"))
var times: [Date] = []
var processPreviewDelivered = false
var sensorPreviewDelivered = false
engine.onSensorPreview = { inventory in
    precondition(times.count == 1)
    precondition(inventory.allSatisfy { $0.value.isFinite })
    sensorPreviewDelivered = true
}
engine.onProcessPreview = { snapshot in
    precondition(times.count == 2 && snapshot.readable > 0 && !snapshot.rows.isEmpty)
    precondition(snapshot.rows.allSatisfy { $0.cpuPercent == nil })
    processPreviewDelivered = true
    print("PASS opening Processes immediately supplies its memory baseline between scheduled samples")
}
engine.onSample = { s, points, issue in
    precondition(issue == nil)
    times.append(s.timestamp)
    print("tick", times.count, s.timestamp, "processes",s.processes.count,"points",points.count)
    if times.count == 1 {
        precondition(s.processes.isEmpty && points.isEmpty && s.detail?.hardwareSensors == nil)
        engine.setDemand(history: false, processes: false, sensors: true)
        for _ in 0..<4 { engine.readHistory { _ in } }
    }
    if times.count == 2 {
        precondition(times[1].timeIntervalSince(times[0]) >= 9.9 && s.processes.isEmpty)
        precondition(sensorPreviewDelivered && s.detail?.hardwareSensors != nil)
        print("PASS sensor preview on entry, on-demand inventory and low-power interval")
        engine.start(interval: 5)
        engine.setDemand(history: false, processes: true)
    }
    if times.count == 3 {
        precondition(s.detail?.hardwareSensors == nil)
        precondition(processPreviewDelivered && s.processes.contains { $0.cpuPercent != nil })
        precondition(!s.processes.isEmpty && times[2].timeIntervalSince(times[1]) >= 4.9)
        engine.setDemand(history: true, processes: false)
    }
    if times.count == 4 {
        precondition(s.processes.isEmpty && !points.isEmpty && times[3].timeIntervalSince(times[2]) >= 4.9)
        engine.stop()
        try? FileManager.default.removeItem(at: root)
        print("PASS legacy interval reset, sample spacing and demand-driven process/history collection")
        exit(0)
    }
}
engine.start(interval: 2)
DispatchQueue.main.asyncAfter(deadline:.now()+40) { fatalError("Sampling deadline missed") }
dispatchMain()
