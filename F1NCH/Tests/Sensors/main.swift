import Foundation

func check(_ value: @autoclosure () -> Bool, _ message: String) {
    if !value() { fatalError(message) }
}
let old = Data(#"{"uptimeSeconds":120,"cores":[],"interfaces":[],"fans":[{"index":0,"rpm":0}]}"#.utf8)
let restored = try JSONDecoder().decode(SystemDetail.self, from: old)
check(restored.hardwareSensors == nil && restored.fans.first?.minimumRPM == nil && restored.fans.first?.rpm == 0,
      "Legacy samples preserve zero RPM and lack added fields")
let m4Max = SMCSensor.processorCatalog(brand: "Apple M4 Max")
check(m4Max.cpu.first?.name == "Efficiency zone 1" && m4Max.cpu.contains { $0.key == "Tp01" && $0.name == "Performance zone 1" },
      "M4 CPU zones retain their platform-specific labels")
check(m4Max.gpu.first?.key == "Tg1U" && SMCSensor.processorCatalog(brand: "Apple M4").gpu.first?.key == "Tg0G",
      "Base and Max GPUs do not share their first two thermal registers")
check(SMCSensor.processorCatalog(brand: "Unknown").cpu.isEmpty, "Never guess processor temperature registers")
let m4Extras = SMCSensor.catalog(brand: "Apple M4 Max")
check(m4Extras.contains { $0.key == "TH0x" && $0.group == "Storage" }, "NAND flash belongs to storage")
check(m4Extras.contains { $0.key == "Tm0p" } && !SMCSensor.catalog(brand: "Apple M40").contains { $0.key == "Tm0p" },
      "A new chip generation cannot inherit an ambiguous key")
let volts = SMCSensor("VD0R", "DC input voltage", "Power", "V")
check(volts.reading(.nan) == nil && volts.reading(.infinity) == nil && volts.reading(-2) == nil &&
      volts.reading(0)?.value == 0 && volts.reading(12.2)?.unit == "V", "Voltage respects units and distinguishes a real zero")
check(ThermalHIDReader.label("PMU tdie10")?.group == "Power" && ThermalHIDReader.label("NAND CH0 temp")?.group == "Storage" &&
      ThermalHIDReader.label("NAND CH0 custom") == nil && ThermalHIDReader.label("PMU tdie01234567") == nil &&
      ThermalHIDReader.label("Unrecognized peripheral") == nil, "Only known built-in thermal labels are admissible")
let decoded = [UInt8(0xc0), 0x00].withUnsafeBytes { ReadOnlySensors.decode(type: "sp5a", bytes: $0) }
let unsigned = [UInt8(0xc0), 0x00].withUnsafeBytes { ReadOnlySensors.decode(type: "fp88", bytes: $0) }
let bad = [UInt8(0xc0), 0x00].withUnsafeBytes { ReadOnlySensors.decode(type: "sp99", bytes: $0) }
check(decoded == -16 && unsigned == 192 && bad == nil, "Signed and unsigned sensor fixed point is decoded correctly")
let source = SlowTelemetry()
var live = SystemDetail(uptimeSeconds: 30)
source.update(uptime: 30, detail: &live)
let readings = live.hardwareSensors ?? []
check(Set(readings.map(\.id)).count == readings.count, "Stable sensor identifiers must be unique")
check(readings.allSatisfy { $0.value.isFinite && !$0.name.isEmpty && ["°C","V","W","A"].contains($0.unit) },
      "Every sensor carries a finite measurement and an explicit unit")
var cached = SystemDetail(uptimeSeconds: 35)
source.update(uptime: 35, detail: &cached)
check(cached.hardwareSensors == live.hardwareSensors, "Power-only ticks reuse the slower thermal inventory")
for fan in live.fans {
    check(fan.rpm >= 0 && fan.minimumRPM.map { $0 >= 0 } != false && fan.maximumRPM.map { $0 > (fan.minimumRPM ?? 0) } != false,
          "Hardware fan limits are optional and ordered")
}
let current = try JSONDecoder().decode(SystemDetail.self, from: JSONEncoder().encode(live))
check(current.hardwareSensors == live.hardwareSensors && current.fans.map(\.maximumRPM) == live.fans.map(\.maximumRPM),
      "Live sensor details and fan limits round-trip")
print("PASS legacy samples, platform sensor names, units, unsupported readings, HID allowlist, cached thermal refresh and live inventory (\(readings.count) sensors, \(live.fans.count) fans)")

// Closing Sensors must stop inventory work without removing summary fields or
// resetting baseline counters used by the dashboard, menu and CSV history.
let ambient = SlowTelemetry()
var background = SystemDetail(uptimeSeconds: 100)
ambient.update(uptime: 100, detail: &background, includeSensorInventory: false)
check(background.hardwareSensors == nil, "Menu-only sampling omits the hardware inventory")
let preview = ambient.sensorInventory()
for (group, peak) in [("CPU", background.cpuTemperatureCelsius), ("GPU", background.gpuTemperatureCelsius)] {
    if let peak {
        check(preview.contains { $0.group == group && $0.unit == "°C" && $0.value == peak },
              "Opening Sensors must reuse the sampled \(group) zones for that exact peak")
    }
}
var foreground = SystemDetail(uptimeSeconds: 105)
ambient.update(uptime: 105, detail: &foreground)
check(foreground.hardwareSensors == preview, "Opening Sensors fills the current thermal interval immediately")
check(foreground.cpuTemperatureCelsius == background.cpuTemperatureCelsius &&
      foreground.gpuTemperatureCelsius == background.gpuTemperatureCelsius &&
      foreground.thermalState == background.thermalState &&
      foreground.fans.map(\.rpm) == background.fans.map(\.rpm) &&
      foreground.volumes?.map(\.availableBytes) == background.volumes?.map(\.availableBytes) &&
      foreground.batteryPercent == background.batteryPercent,
      "An inventory preview must not replace cached thermal, fan, storage or battery data")
ambient.releaseSensorInventory()
ambient.update(uptime: 110, detail: &foreground, includeSensorInventory: false)
check(foreground.hardwareSensors == nil, "Closing Sensors drops the inventory on an ordinary tick")
ambient.update(uptime: 130, detail: &foreground, includeSensorInventory: false)
check(foreground.hardwareSensors == nil, "New thermal intervals do not reactivate a hidden inventory")
let reopened = ambient.sensorInventory()
ambient.update(uptime: 135, detail: &foreground)
check(foreground.hardwareSensors == reopened, "Reopening uses the new interval")
ambient.update(uptime: 140, detail: &foreground, includeSensorInventory: false)
check(foreground.hardwareSensors == nil, "A hidden inventory is dropped even without a separate release call")

let sampler = Sampler()
let baseline = sampler.sample(includeProcesses: false, includeSensorInventory: false)
check(baseline.detail?.hardwareSensors == nil && baseline.networkInBytesPerSecond == nil &&
      baseline.diskReadBytesPerSecond == nil && baseline.cpuPercent == nil,
      "Menu-only cold start cannot invent readings")
let immediate = sampler.sensorInventory()
let next = sampler.sample(includeProcesses: false)
check(next.detail?.hardwareSensors == immediate && next.processes.isEmpty,
      "The public sampler populates the inventory on demand without a process scan")
sampler.releaseSensorInventory()
print("PASS menu-only telemetry, current-interval inventory preview, release, re-entry and ambient baseline")
