import AppKit

func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() { fatalError(message) }
}

func sample(_ seconds: Double, user: Double? = nil, system: Double? = nil,
            receive: Double? = nil, send: Double? = nil, watts: Double? = nil,
            battery: Double? = nil, charging: Bool? = nil, minute: Bool = false,
            ramUsed: UInt64? = 3_221_225_472, ramTotal: UInt64 = 4_294_967_296) -> SystemSample {
    var detail = SystemDetail(uptimeSeconds: 3_600)
    detail.cpuUserPercent = user
    detail.cpuSystemPercent = system
    detail.memoryPressure = "Normal"
    detail.powerSource = "AC Power"
    detail.systemPowerWatts = watts
    detail.batteryPercent = battery
    detail.isCharging = charging
    return SystemSample(
        timestamp: Date(timeIntervalSinceReferenceDate: seconds),
        cpuPercent: user.flatMap { u in system.map { u + $0 } }, gpuPercent: 0,
        memoryUsedBytes: ramUsed, memoryTotalBytes: ramTotal, swapUsedBytes: 0,
        diskReadBytesPerSecond: nil, diskWriteBytesPerSecond: nil,
        networkInBytesPerSecond: receive, networkOutBytesPerSecond: send, loadAverage: [],
        processes: [], isMinuteAverage: minute, detail: detail
    )
}

let origin = sample(0, user: 70, system: 20, receive: 1_024, send: 32_768)
let second = sample(5, user: 1, system: 1, receive: 65_536, send: 2_048)
let first = TrayPoint(origin)
let warmup = TrayPoint(sample(10))
check(first.ram == 75 && first.value(.gpu) == 0, "Known memory and zero GPU must be retained")
let gib: UInt64 = 1 << 30
let ramCases: [(used: UInt64, total: UInt64, remaining: UInt64, fraction: Double)] = [
    (0, 4 * gib, 4 * gib, 0), (gib, 8 * gib, 7 * gib, 0.125),
    (3 * gib, 4 * gib, gib, 0.75), (4 * gib, 4 * gib, 0, 1)
]
for item in ramCases {
    let s = sample(0, ramUsed: item.used, ramTotal: item.total)
    guard let ram = s.memoryBreakdown else { fatalError("A valid memory reading disappeared") }
    check(ram.used == item.used && ram.total == item.total && ram.remaining == item.remaining, "Physical byte totals")
    check(ram.fraction == item.fraction && TrayPoint(s).ram == item.fraction * 100
          && PanelSample([], s, interval: 5).memory == item.fraction * 100
          && ScopeMetric.memory.value(s) == item.fraction * 100, "Dashboard, popover and menu bar agree on RAM percentage")
}
let invalidMemory = [sample(0, ramUsed: nil), sample(0, ramUsed: 0, ramTotal: 0), sample(0, ramUsed: 2, ramTotal: 1)]
for s in invalidMemory {
    check(s.memoryBreakdown == nil && TrayPoint(s).ram == nil && PanelSample([], s, interval: 5).memory == nil
          && ScopeMetric.memory.value(s) == nil, "Invalid memory must stay unavailable across surfaces")
}
check(first.cpu == 90 && first.cpuUser == 70 && first.cpuSystem == 20, "CPU total and split")
check(first.receive == 1_024 && first.send == 32_768 && first.value(.network) == 33_792, "Directional and combined traffic")
check(TrayPoint(sample(0, receive: 1024)).value(.network) == nil, "Incomplete network totals stay unknown")
check(first.isContiguous(with: TrayPoint(second), interval: 5), "Adjacent raw points should join")
check(!first.isContiguous(with: warmup, interval: 10), "A fresh rate baseline breaks the trace")
check(!first.isContiguous(with: first, interval: 10), "Duplicate timestamps cannot form a segment")
check(!TrayPoint(second).isContiguous(with: first, interval: 10), "Backwards wall-clock time breaks the trace")
let minute = TrayPoint(sample(60, user: 5, system: 3, minute: true))
let rawAtMinute = TrayPoint(sample(60, user: 5, system: 3))
check(minute.isMinuteAverage && first.isContiguous(with: minute, interval: 5), "Allow minute-resolution history")
check(!first.isContiguous(with: rawAtMinute, interval: 5), "A full minute between raw samples is a gap")
check(!minute.isContiguous(with: TrayPoint(sample(180, minute: true)), interval: 10), "A missing minute breaks history")

let seeded = PanelSample([first], nil, interval: 5)
check(seeded.point == nil && seeded.memory == nil && seeded.pressure == nil, "Restored history must not appear as current telemetry")
check(seeded.bars.contains { $0.cpu?.cpu == 90 }, "Restored history should still be drawn")
let live = PanelSample([first, TrayPoint(second)], second, interval: 5)
check(live.point?.cpu == 2 && live.memory == 75 && live.pressureLevel == 0, "Absolute and live panel readings")
check(PanelSample([first, warmup], sample(10), interval: 5).point?.cpu == nil, "Warmup CPU must not reuse a previous CPU value")

// 121 five-second samples span 600 seconds. The first two share one visual bin.
let dense = [first, TrayPoint(second)] + (2...120).map {
    TrayPoint(sample(Double($0) * 5, user: 1, system: 1, receive: 0, send: 0))
}
let bar = PanelSample(dense, second, interval: 5).bars[0]
check(bar.cpu?.cpuUser == 70 && bar.cpu?.cpuSystem == 20, "Preserve a brief peak and its actual user/system pair")
check(bar.upload == 32_768 && bar.download == 65_536, "Preserve independent upload/download peaks within the same bin")
let gap = PanelSample([first, TrayPoint(sample(600, user: 10, system: 5))], nil, interval: 5).bars
check(gap.dropFirst().dropLast().allSatisfy { $0.cpu == nil && $0.upload == nil && $0.download == nil },
      "No synthetic bars across a gap")

let laptop = sample(5, user: 4, system: 2, watts: 140.5, battery: 82, charging: true)
let highPower = TrayPoint(laptop)
check(highPower.value(.power) == 140.5 && highPower.readout(.power, compact: false) == "140.5 W", "Wattage above 100 W")
check(TrayMetric.power.graphMaximum(peak: 140.5) >= 140.5 && TrayMetric.power.graphMaximum(peak: 305) >= 305,
      "Power sparkline must expand past the utilization chart's 100% limit")
check(TrayPoint(sample(0, watts: 7.5)).readout(.power, compact: true) == "7.5 W", "Low power keeps a decimal and unit")
for invalid in [0.0, -1.0, 2_000.0, .infinity, .nan] {
    check(TrayPoint(sample(0, watts: invalid)).value(.power) == nil, "An invalid sensor reading must stay unknown")
}
check(warmup.value(.power) == nil && warmup.readout(.power, compact: true) == "—", "Missing wattage is never zero")

// Temperature readouts reuse the summaries even if the inventory was never opened.
func temperatures(_ seconds: Double, cpu: Double?, gpu: Double?) -> TrayPoint {
    var s = sample(seconds, user: 1, system: 1)
    s.detail?.cpuTemperatureCelsius = cpu
    s.detail?.gpuTemperatureCelsius = gpu
    return TrayPoint(s.traySnapshot)
}
let thermal = temperatures(5, cpu: 47.3, gpu: 106.5)
check(thermal.readout(.cpuTemp, compact: true) == "47.3" && thermal.readout(.gpuTemp, compact: true) == "106.5",
      "Compact temperatures retain a decimal under their Celsius labels")
check(thermal.readout(.cpuTemp, compact: false) == "47.3 °C" && thermal.readout(.gpuTemp, compact: false) == "106.5 °C",
      "Tooltips and accessibility values always include the unit")
for missing in [nil, 0, -1, 9.5, 150, Double.nan, .infinity] as [Double?] {
    let partial = temperatures(0, cpu: missing, gpu: 55)
    check(partial.value(.cpuTemp) == nil && partial.readout(.cpuTemp, compact: false) == "—"
          && partial.value(.gpuTemp) == 55 && partial.value(.gpu) == 0, "Invalid CPU temperature must not mask a live GPU")
    check(temperatures(0, cpu: 50, gpu: missing).readout(.gpuTemp, compact: true) == "—",
          "Missing GPU temperature is distinct from zero utilization")
}
check(TrayMetric.selection(from: nil) == [.cpu, .ram, .power] && TrayMetric.selection(from: []).isEmpty,
      "First launch and the finch-only preference remain distinct")
let previousMetrics: [TrayMetric] = [.cpu, .gpu, .ram, .disk, .network, .power]
check(TrayMetric.selection(from: previousMetrics.map(\.rawValue)) == Set(previousMetrics),
      "An existing selection must not opt in to new readings")
check(TrayMetric.selection(from: ["gpuTemp", "cpuTemp", "unknown", "gpuTemp"]) == [.cpuTemp, .gpuTemp],
      "Saved temperature choices survive relaunch and ignore unknown keys")

let wattPoints = [TrayPoint(sample(0, watts: 8)), highPower, warmup,
                  TrayPoint(sample(15, user: 2, system: 3, watts: 12)),
                  TrayPoint(sample(75, user: 2, system: 3, watts: 19))]
let wattHistory = PanelSample(wattPoints, nil, interval: 5)
check(wattHistory.point == nil && wattHistory.powerTrend.peak == 140.5, "Seeded peak must not become current watts")
let traces = wattHistory.powerTrend.segments
check(traces.map { $0.map(\.y) } == [[8, 140.5], [12], [19]], "Unknown watts and sleep gaps split the measured trace")
check(abs(traces[0][1].x - 5.0 / 75) < 1e-9, "Power trace uses elapsed time")
check(PanelSample([warmup], nil, interval: 5).powerTrend.peak == nil, "An empty wattage window has no peak")
let portable = PanelSample([highPower], laptop, interval: 5)
check(portable.point?.systemPowerWatts == 140.5 && portable.powerSource == "AC power"
      && portable.batteryStatus == "Battery 82% · Charging", "AC, charging and system power coexist")

// Firmware can report a charged battery below 100% under charge optimization.
var charged = laptop
charged.detail?.isCharging = false
charged.detail?.isCharged = true
check(PanelSample([],charged,interval:5).batteryStatus == "Battery 82% · Charged", "Use the explicit charged flag below 100%")
charged.detail?.batteryPercent = 100
charged.detail?.isCharged = false
check(PanelSample([],charged,interval:5).batteryStatus == "Battery 100% · Not charging", "A percentage alone must not claim a full-charge state")
charged.detail?.isCharging = nil
charged.detail?.isCharged = nil
check(PanelSample([],charged,interval:5).batteryStatus == "Battery 100%", "An unknown charge state stays unknown")
charged.detail?.powerSource = "Battery Power"
charged.detail?.batteryPercent = 35
check(PanelSample([],charged,interval:5).powerSource == "Battery power" && PanelSample([],charged,interval:5).batteryStatus == "Battery 35%",
      "Independent internal battery level and disconnected power source")
charged.detail?.batteryPercent = nil
charged.detail?.powerSource = "UPS Power"
check(PanelSample([],charged,interval:5).powerSource == "UPS power" && PanelSample([],charged,interval:5).batteryStatus == nil,
      "An external UPS must not become an internal battery")

// Exercise target/action wiring in an offscreen view without sampling hardware or creating a status item.
_ = NSApplication.shared
// Status text, ornaments and adjacent charts must never share drawing space.
let edgeReadouts: [TrayMetric: [String]] = [
    .cpu: ["—", "0%", "100%"], .gpu: ["—", "100%"], .ram: ["—", "99%", "100%"],
    .disk: ["0B", "1023K", "99.9T"], .network: ["—", "1023M", "9.9G"],
    .power: ["—", "0.1 W", "1999 W"],
    .cpuTemp: ["—", "10.0", "88.8", "150.0"], .gpuTemp: ["—", "42.5", "125.5"]
]
for (metric, readings) in edgeReadouts {
    for mode in TrayStyle.allCases {
        let baseline = TrayReadoutLayout(metric: metric, value: "—", style: mode)
        for text in readings {
            let layout = TrayReadoutLayout(metric: metric, value: text, style: mode)
            let area = NSRect(x: 0, y: 0, width: layout.width, height: TrayReadoutLayout.height)
            let occupied = [layout.title, layout.value, layout.plot].compactMap { $0 }
            check(layout.width == baseline.width, "Updating the status value must not shift neighboring charts")
            for (i, rect) in occupied.enumerated() {
                check(area.contains(rect.insetBy(dx: 0.01, dy: 0.01)), "Status components must fit the allocated cell")
                check(occupied.dropFirst(i + 1).allSatisfy { !rect.intersects($0) }, "Status text and graphics overlap")
            }
            let titleWidth = (metric.shortName as NSString).size(withAttributes: [.font: TrayReadoutLayout.titleFont]).width
            check(layout.title.width >= titleWidth, "Menu bar label must fit at every style")
            if let value = layout.value {
                check(value.width >= (text as NSString).size(withAttributes: [.font: TrayReadoutLayout.valueFont]).width,
                      "The full reading and unit must fit")
            }
        }
    }
}
// Status images are keyed by visible geometry and readings, not wall time.
// Exact samples stay untouched so the panel can still expose the true peaks.
let quiet = (0...120).map {
    TrayPoint(sample(Double($0) * 5, user: 5, system: 10, receive: 1024, send: 2048, watts: 30))
}
let shifted = (1...121).map {
    TrayPoint(sample(Double($0) * 5, user: 5, system: 10, receive: 1024, send: 2048, watts: 30))
}
func column(_ history: [TrayPoint], _ metric: TrayMetric, style: TrayStyle = .graphsAndValues) -> StatusColumn {
    StatusColumn(metric: metric, value: history.last?.readout(metric, compact: true) ?? "—",
                 points: history, interval: 5, style: style)
}
for metric in TrayMetric.allCases {
    let current = column(quiet, metric)
    check(current == column(shifted, metric), "Identical graphs at new timestamps should reuse the same image")
    check(current.segments.flatMap { $0 }.count <= 40, "Keep sparkline geometry proportional to its pixel width")
    check(column(quiet, metric, style: .values).segments.isEmpty, "Values-only mode needs no graph history")
}
var bursts = quiet
bursts[22] = TrayPoint(sample(110, user: 80, system: 20, watts: 126.5))
let burstCPU = column(bursts, .cpu)
check(burstCPU != column(quiet, .cpu) && burstCPU.segments.first?.contains { $0.y == 1 } == true,
      "Retain one-sample peaks even when several points share a pixel")
check(column(bursts, .power).powerScale == 150, "Power tooltip and plot must share their scale")
check(column(wattPoints, .power).segments.count == 3, "Status graph preserves missing readings and sleep gaps")

let thermalHistory = [temperatures(0, cpu: 75, gpu: 75), thermal, temperatures(10, cpu: nil, gpu: 110),
                      temperatures(15, cpu: 120, gpu: 120)]
for metric in [TrayMetric.cpuTemp, .gpuTemp] {
    check(metric.shortName.contains("°C") && metric.title.contains("Temperature"),
          "Graph-only labels and the menu distinguish temperature from utilization")
    check(metric.graphMaximum(peak: nil) == 150 && metric.graphMaximum(peak: 122) == 150,
          "Use the same fixed Celsius scale for both sensors, even above 100 °C")
    let temperatureGraph = column(thermalHistory, metric)
    check(temperatureGraph.segments.count == (metric == .cpuTemp ? 2 : 1),
          "A missing temperature splits only the affected trace")
    check(temperatureGraph.segments.first?.first?.y == 0.5 && temperatureGraph.segments.last?.last?.y == 0.8,
          "A 120 °C point must remain below the top of the graph")
}
for mode in TrayStyle.allCases {
    let columns = [TrayMetric.cpu, .cpuTemp, .gpu, .gpuTemp].map { column(thermalHistory, $0, style: mode) }
    let graphic = TrayGraphic(columns: columns, style: mode)
    for dark in [false, true] {
        guard let image = graphic.raster(dark: dark, scale: 2) else { fatalError("Unable to draw thermal status") }
        check(image.width == Int(columns.reduce(0) { $0 + $1.layout.width }) * 2 && image.height == 44,
              "Adjacent utilization and temperature metrics fit every style and appearance")
    }
}

// One menu image may be requested by light and dark displays in succession.
// Both must read correctly without another sample or image replacement.
let statusGraphic = TrayGraphic(columns: [column(quiet, .cpu)], style: .graphsAndValues)
let statusImage = statusGraphic.makeImage()
for scale in [1, 2] {
    let light = statusGraphic.raster(dark: false, scale: scale)!
    let dark = statusGraphic.raster(dark: true, scale: scale)!
    check(light !== dark && light === statusGraphic.raster(dark: false, scale: scale) &&
          dark === statusGraphic.raster(dark: true, scale: scale), "Each display must reuse its rendered frame")
    check(light.width == Int(statusImage.size.width) * scale && dark.height == 22 * scale,
          "Render at the native menu-bar resolution")
    for name in [NSAppearance.Name.aqua, .darkAqua, .aqua, .darkAqua] {
        NSAppearance(named: name)!.performAsCurrentDrawingAppearance {
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: light.width, pixelsHigh: light.height,
                                       bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                       colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)!
            NSGraphicsContext.current!.cgContext.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
            statusImage.draw(in: NSRect(origin: .zero, size: statusImage.size), from: .zero, operation: .copy, fraction: 1)
            NSGraphicsContext.restoreGraphicsState()
            var legible = 0
            for x in 0..<(32 * scale) {
                for y in 0..<rep.pixelsHigh {
                    guard let pixel = rep.colorAt(x: x, y: y), pixel.alphaComponent > 0.8 else { continue }
                    if name == .darkAqua ? pixel.redComponent > 0.9 : pixel.redComponent < 0.2 { legible += 1 }
                }
            }
            check(legible > 20, "Status text must follow the current display on every redraw")
        }
    }
}

var fullSample = second
fullSample.processes = [ProcessSample(pid: 42, name: "Example", cpuPercent: nil, residentBytes: 8)]
fullSample.detail?.cores = [CoreUsage(index: 1, percent: 60)]
fullSample.detail?.interfaces = [InterfaceUsage(name: "en0", inBytesPerSecond: 12_345, outBytesPerSecond: 678)]
fullSample.detail?.hardwareSensors = [HardwareSensorReading(id: "test", name: "GPU", group: "GPU", value: 40, unit: "°C")]
let lightweight = fullSample.traySnapshot
check(lightweight.processes.isEmpty && lightweight.detail?.cores.isEmpty == true &&
      lightweight.detail?.interfaces.isEmpty == true && lightweight.detail?.hardwareSensors == nil &&
      fullSample.processes.count == 1 && lightweight.networkInBytesPerSecond == second.networkInBytesPerSecond,
      "The tray must not retain dashboard-only details or mutate the source sample")

check(TrayMetric.allCases.map(\.section) == [.compute, .compute, .compute, .io, .network, .sensors, .sensors, .sensors],
      "Each status readout must link to a dashboard page containing that metric")
let panel = TrayPanel()
panel.refresh([first], sample: origin, interval: 5)
func descendants(of view: NSView) -> [NSView] {
    [view] + view.subviews.flatMap { descendants(of: $0) }
}
let controls = descendants(of: panel.view).compactMap { $0 as? NSButton }
var selected: DashboardSection?
panel.onSection = { selected = $0 }
let destinations: [(String, DashboardSection)] = [
    ("CPU history", .compute), ("Memory", .compute), ("Mounted storage", .io),
    ("Network history", .network), ("Thermal sensors", .sensors), ("Power", .sensors)
]
for (name, expected) in destinations {
    guard let button = controls.first(where: { $0.accessibilityLabel() == name }),
          let action = button.action else { fatalError("Missing module control: \(name)") }
    selected = nil
    check(button.sendAction(action, to: button.target) && selected == expected, "\(name) should open \(expected.name)")
}

guard let powerButton = controls.first(where: { $0.accessibilityLabel() == "Power" }) else { fatalError("Missing power control") }
panel.refresh([highPower], sample: laptop, interval: 5)
let powerDescription = powerButton.accessibilityValue() as? String ?? ""
check(powerDescription.contains("140.5 W") && powerDescription.contains("AC power")
      && powerDescription.contains("Battery 82% · Charging"), "The Power control must expose watts alongside battery state")
panel.refresh(wattPoints, sample: nil, interval: 5)
check((powerButton.accessibilityValue() as? String)?.hasPrefix("System power unavailable.") == true,
      "VoiceOver must not describe restored history as a live measurement")

guard let memoryButton = controls.first(where: { $0.accessibilityLabel() == "Memory" }) else { fatalError("Missing memory control") }
let dashboardPie = MemoryCard()
let lightRAM = sample(5, ramUsed: gib, ramTotal: 8 * gib)
panel.refresh([], sample: lightRAM, interval: 5)
dashboardPie.update(lightRAM.memoryBreakdown)
let panelMemory = memoryButton.accessibilityValue() as? String ?? ""
let dashboardMemory = dashboardPie.accessibilityValue() as? String ?? ""
check(panelMemory.contains("12.5%") && panelMemory.contains("1.0 GiB") && panelMemory.contains("8.0 GiB")
      && panelMemory.contains("7.0 GiB"), "Popover memory pie exposes percentage, used, total and remaining bytes")
check(dashboardMemory.contains("12.5%") && dashboardMemory.contains("1.0 of 8.0 GiB used")
      && dashboardMemory.contains("7.0 GiB remaining"), "Dashboard memory pie has an equivalent text reading")
panel.refresh([], sample: invalidMemory[2], interval: 5)
dashboardPie.update(invalidMemory[2].memoryBreakdown)
check((memoryButton.accessibilityValue() as? String)?.localizedCaseInsensitiveContains("used unavailable") == true
      && (dashboardPie.accessibilityValue() as? String)?.localizedCaseInsensitiveContains("unavailable") == true,
      "VoiceOver must distinguish a missing RAM reading from a measured zero")

// Switching the panel's window reads the same buffered observations. Exercise
// one complete 30-second cadence and an older peak outside the short range.
let slowReadings = (0...20).map { i -> SystemSample in
    let cpu: Double = i == 8 ? 83 : 9
    let rate: Double = i == 13 ? 40_000 : 1024
    let watts: Double = i == 8 ? 180 : (i == 13 ? 99 : 24)
    return sample(Double(i) * 30, user: cpu, system: 2, receive: rate, send: 512, watts: watts)
}
let slowPoints = slowReadings.map(TrayPoint.init)
let recordedSlow = slowReadings.map { TrayPoint($0, cadence: 30) }
let fastAgain = TrayPoint(sample(605, user: 12, system: 3, watts: 34), cadence: 5)
let mixedCadence = PanelSample(recordedSlow + [fastAgain], nil, interval: 5)
check(mixedCadence.powerTrend.segments.count == 1, "Changing cadence preserves the previous low-power trace")
let minuteWindow = PanelSample(slowPoints, slowReadings.last, interval: 30, range: .minute)
check(minuteWindow.span == "1m" && minuteWindow.powerTrend.peak == 24 &&
      minuteWindow.powerTrend.segments.map(\.count) == [3] &&
      minuteWindow.peaks.cpu?.cpu == 11 && minuteWindow.peaks.download == 1024 &&
      minuteWindow.bars.compactMap(\.download).max() == 1024,
      "One minute uses all three available readings including the exact cutoff")
guard let rangeControl = descendants(of: panel.view).compactMap({ $0 as? NSSegmentedControl }).first(where: {
    $0.accessibilityLabel() == "Panel history range"
}), let rangeAction = rangeControl.action else { fatalError("Missing menu bar range control") }
check(rangeControl.selectedSegment == TrayRange.tenMinutes.rawValue, "Start with ten minutes of history")
var selectedRange: TrayRange?
panel.onRange = { [weak panel] range in
    selectedRange = range
    panel?.refresh(slowPoints, sample: slowReadings.last, interval: 30)
}
for (range, peak) in [(TrayRange.minute, "24.0 W"), (.fiveMinutes, "99.0 W"), (.tenMinutes, "180.0 W")] {
    rangeControl.selectedSegment = range.rawValue
    check(rangeControl.sendAction(rangeAction, to: rangeControl.target) && selectedRange == range, "Apply panel range")
    let accessible = powerButton.accessibilityValue() as? String ?? ""
    check(accessible.contains("Highest recorded reading " + peak) && accessible.contains(range.title) &&
          accessible.hasPrefix("System power 24.0 W"), "Update peaks and duration while preserving the live reading")
}
panel.onRange = nil
let cpuDescription = controls.first { $0.accessibilityLabel() == "CPU history" }?.accessibilityValue() as? String
let networkDescription = controls.first { $0.accessibilityLabel() == "Network history" }?.accessibilityValue() as? String
check(cpuDescription?.contains("Peak CPU 85.0%") == true &&
      networkDescription?.contains("Peak download " + TrayFormat.rate(40_000)) == true &&
      networkDescription?.contains("Peak upload " + TrayFormat.rate(512)) == true,
      "The full window restores CPU and independent directional peaks")

// The short-screen popover scrolls all modules independently of its fixed actions.
var manyVolumes = laptop
manyVolumes.detail?.volumes = (0..<8).map {
    VolumeReading(id: String($0), name: "External volume \($0) with a long name",
                  availableBytes: gib, totalBytes: 4 * gib, isRemovable: true)
}
manyVolumes.detail?.thermalState = "Fair"
panel.refresh([highPower], sample: manyVolumes, interval: 5)
check(panel.view.appearance == nil, "Popover must inherit appearance changes")
check(descendants(of: panel.view).contains { ($0 as? NSTextField)?.stringValue == "F1NCH" }, "Panel wordmark")
guard let moduleScroll = panel.view.subviews.compactMap({ $0 as? NSScrollView }).first,
      let document = moduleScroll.documentView,
      let dashboardAction = controls.first(where: { $0.accessibilityLabel() == "Open Dashboard" }),
      let optionsAction = controls.first(where: { $0.accessibilityLabel() == "Open Options" }),
      let sensorsAction = controls.first(where: { $0.accessibilityLabel() == "Thermal sensors" })
else { fatalError("Missing popover controls") }
check((sensorsAction.accessibilityValue() as? String)?.contains("Thermal state Fair") == true,
      "VoiceOver must include the thermal state shown in the panel")
for height: CGFloat in [365, 575, 765] {
    panel.view.setFrameSize(.init(width: panel.preferredContentSize.width, height: height))
    panel.view.layoutSubtreeIfNeeded()
    check(panel.view.bounds.contains(rangeControl.frame) && !rangeControl.frame.intersects(moduleScroll.frame),
          "Time range remains visible while scrolling")
    let actions = [dashboardAction.frame, optionsAction.frame]
    check(!actions[0].intersects(actions[1]) && actions.allSatisfy {
        panel.view.bounds.contains($0) && !$0.intersects(moduleScroll.frame)
    }, "Pinned actions stay separated from each other and the scrolling list")
    let frames = document.subviews.compactMap { ($0 as? NSButton)?.frame }
    check(frames.count == 6 && frames.allSatisfy { document.bounds.contains($0) }
          && zip(frames, frames.dropFirst()).allSatisfy { $0.maxY < $1.minY },
          "Every resource stays inside the scrollable content without overlap")
    powerButton.scrollToVisible(powerButton.bounds)
    check(document.visibleRect.contains(powerButton.frame), "Power and battery remain reachable below mounted volumes")
}
check(PanelSample([], nil, interval: 5).span.isEmpty && seeded.span == "Saved",
      "The popover must not label unavailable or restored readings as current")

// Exercise the production navigation, legend and live interface table at the minimum window size.
let dashboard = DashboardController(machine: "Test Mac")
let window = dashboard.window!
let page = window.contentView!
let coldLabels = descendants(of:page).filter { !$0.isHiddenOrHasHiddenAncestor }.compactMap { $0.accessibilityLabel() }
check(coldLabels.contains("CPU utilization") && coldLabels.contains("GPU utilization"), "The cold-start cards must already identify their metrics")
window.setContentSize(window.contentMinSize)
func visible(_ label: String) -> NSView? {
    descendants(of: page).first { !$0.isHiddenOrHasHiddenAncestor && $0.accessibilityLabel() == label }
}
guard let openNetwork = visible("Open Network") as? NSButton, let openAction = openNetwork.action else {
    fatalError("Missing Overview network action")
}
dashboard.refresh(sample: sample(0), history: [], interval: 5)
check((openNetwork.accessibilityValue() as? String)?.contains("Download —") == true,
      "Overview must not advertise zero network traffic before the second sample")
var traffic = second
traffic.detail?.interfaces = [
    InterfaceUsage(name: "en0", inBytesPerSecond: 49_152, outBytesPerSecond: 1_536),
    InterfaceUsage(name: "en1", inBytesPerSecond: 16_384, outBytesPerSecond: 512)
]
dashboard.refresh(sample: traffic, history: [origin, traffic], interval: 5)
page.layoutSubtreeIfNeeded()
let down = PanelValue.rate(traffic.networkInBytesPerSecond), up = PanelValue.rate(traffic.networkOutBytesPerSecond)
let overviewRates = openNetwork.accessibilityValue() as? String ?? ""
check(overviewRates.contains("Download " + down) && overviewRates.contains("Upload " + up), "Overview rates and directions")
check(openNetwork.sendAction(openAction, to: openNetwork.target) && dashboard.currentSection == .network,
      "Open Network must select the dedicated page")
page.layoutSubtreeIfNeeded()
guard let chart = visible("Network throughput history") as? ScopePanel,
      let table = visible("Network interfaces") as? NSTableView else { fatalError("Missing network chart or table") }
check((visible("Download")?.accessibilityValue() as? String)?.hasPrefix(down) == true
      && (visible("Upload")?.accessibilityValue() as? String)?.hasPrefix(up) == true
      && (visible("Busiest interface")?.accessibilityValue() as? String)?.hasPrefix("en0") == true,
      "Current rates and busiest interface agree with the interface table")
let legend = chart.accessibilityValue() as? String ?? ""
check(legend.contains("Download current " + down + ", peak " + down)
      && legend.contains("Upload current " + up + ", peak " + PanelValue.rate(origin.networkOutBytesPerSecond)),
      "History labels, latest rates, and peaks must stay paired with the sampled direction")
check(table.tableColumns.map(\.title) == ["Interface", "Download", "Upload"] && table.numberOfRows == 2,
      "Network table exposes every sampled interface")
let firstRow = (0..<3).compactMap { (table.view(atColumn: $0, row: 0, makeIfNecessary: true) as? NSTextField)?.stringValue }
check(firstRow == ["en0", PanelValue.rate(49_152), PanelValue.rate(1_536)], "Interface table uses local link rates")
let canvas = chart.superview!
let chartRect = chart.convert(chart.bounds, to: canvas)
let tableFrame = table.enclosingScrollView!
let tableRect = tableFrame.convert(tableFrame.bounds, to: canvas)
check(canvas.bounds.contains(chartRect) && canvas.bounds.contains(tableRect) && !chartRect.intersects(tableRect),
      "Network chart and table must stay disjoint and reachable at the minimum window size")
check(DashboardSection.network.rawValue == 5, "Network is Command-6; existing shortcuts retain their mapping")
let idle = sample(10, receive: 0, send: 0)
dashboard.refresh(sample: idle, history: [traffic, idle], interval: 5)
check((chart.accessibilityValue() as? String)?.contains("Download current 0 B/s, peak " + down) == true,
      "An idle link remains a measured zero even with prior traffic")
let newBaseline = sample(15)
dashboard.refresh(sample: newBaseline, history: [traffic, idle, newBaseline], interval: 5)
check((chart.accessibilityValue() as? String)?.contains("Download current —, peak " + down) == true,
      "A new baseline must not reuse a previous current rate")

// Effective laptop work area includes the Dock and menu bar. The native window
// fits it, with a scrollable document retaining its legible chart dimensions.
let laptopArea = NSRect(x:100,y:80,width:810,height:530)
// A minimum-size window can already have a reachable title bar on this
// simulated screen. Restore the desktop size to exercise the resize path.
window.setFrame(NSRect(origin: laptopArea.origin, size: NSSize(width: 1140, height: 744)), display: false)
check(window.frame.width > laptopArea.width, "The desktop fixture must require resizing")
dashboard.fit(to:laptopArea)
page.layoutSubtreeIfNeeded()
check(laptopArea.contains(window.frame), "A restored desktop-sized frame must fit the effective laptop work area")
let viewport = descendants(of: page).compactMap { $0 as? NSScrollView }.first {
    $0.identifier?.rawValue == "Dashboard scroll area"
}!
check(abs(viewport.documentView!.bounds.width - viewport.contentSize.width) < 1 &&
      viewport.documentView!.bounds.height > viewport.contentSize.height,
      "Narrow dashboards must reflow horizontally and scroll vertically")

print("PASS tray points, gaps, startup, peaks, directional traffic, power history, battery, RAM accounting, memory pies, six module actions and Network dashboard")

// Changing Network subpages must restore every summary card on other sections.
dashboard.showSection(.network)
let networkTabs = visible("Network views") as! NSSegmentedControl
networkTabs.selectedSegment = NetworkPage.speedTest.rawValue
check(networkTabs.sendAction(networkTabs.action!, to: networkTabs.target), "Open Speed Test")
dashboard.showSection(.sensors)
check(visible("CPU temperature") != nil && visible("GPU temperature") != nil && visible("System power") != nil,
      "Leaving Speed Test restores all three Sensors cards")
check(window.title == "F1NCH", "Dashboard uses the current product name")

// Legacy samples can have measured summaries but no individual sensor bank.
// Preserve the measured CPU summary when no GPU reading is available.
var sensorSample = sample(35, user: 3, system: 4)
sensorSample.detail?.hardwareSensors = nil
sensorSample.detail?.cpuTemperatureCelsius = 61.5
sensorSample.detail?.gpuTemperatureCelsius = nil
sensorSample.detail?.systemPowerWatts = nil
dashboard.refresh(sample: sensorSample, history: [], interval: 5)
page.layoutSubtreeIfNeeded()
let sensorGroup = visible("Sensor group") as! NSPopUpButton
check(sensorGroup.itemTitles.contains("CPU") && !sensorGroup.itemTitles.contains("GPU"), "Only measured legacy groups are offered")
sensorGroup.selectItem(withTitle: "CPU")
check(sensorGroup.sendAction(sensorGroup.action!, to: sensorGroup.target), "Choose the legacy CPU group")
let inventory = visible("Sensor inventory") as! NSTableView
check(inventory.numberOfRows == 1, "A legacy CPU summary remains accessible")
let cpuValue = (inventory.view(atColumn: 2, row: 0, makeIfNecessary: true) as? NSTextField)?.stringValue
check(cpuValue == "61.5 °C", "Legacy temperatures preserve their units and precision")
sensorSample.detail?.hardwareSensors = [.init(id:"VX0X",name:"Voltage",group:"Other",value:3.3,unit:"V")]
dashboard.updateSensors(sensorSample)
check(inventory.numberOfRows == 1 && sensorGroup.titleOfSelectedItem == "CPU",
      "An unrelated rail must not hide a known CPU temperature")
print("PASS F1NCH branding, Speed Test navigation, Sensors card visibility and legacy sensor readings.")

// Exercise the same Find action as Command-F and the production table, using
// two synthetic keys that differ only in case and a rail with an inferred unit.
let sensorSearch = visible("Filter sensors") as! NSSearchField
let resetRanges = visible("Reset all sensor ranges") as! NSButton
sensorGroup.selectItem(withTitle: "All groups")
check(sensorGroup.sendAction(sensorGroup.action!, to: sensorGroup.target), "Clear the legacy group")
func updateSensors(_ temperature: Double) {
    var fixture = sample(40)
    fixture.detail?.hardwareSensors = [
        .init(id: "TX1X", name: "Performance zone 1", group: "CPU", value: temperature, unit: "°C"),
        .init(id: "TX1x", name: "Performance zone 2", group: "CPU", value: 52, unit: "°C"),
        .init(id: "PX1X", name: "Power", group: "Other", value: 33.9, unit: "W", inferredUnit: true)
    ]
    fixture.detail?.fans = [.init(index: 0, rpm: 1200)]
    dashboard.updateSensors(fixture)
    page.layoutSubtreeIfNeeded()
}
func filterSensors(_ term: String) {
    dashboard.findInView()
    guard let editor = sensorSearch.currentEditor() as? NSTextView, window.firstResponder === editor,
          dashboard.currentSection == .sensors else { fatalError("Find must focus the sensor search field") }
    editor.insertText(term, replacementRange: editor.selectedRange())
    page.layoutSubtreeIfNeeded()
}
func sensorReading(_ column: Int) -> String? {
    (inventory.view(atColumn: column, row: 0, makeIfNecessary: true) as? NSTextField)?.stringValue
}
updateSensors(54)
filterSensors("TX1X")
check(inventory.numberOfRows == 1 && sensorReading(2) == "54.0 °C", "Exact case selects a single channel")
updateSensors(45)
check(sensorReading(2) == "45.0 °C" && sensorReading(3) == "45.0" && sensorReading(4) == "54.0",
      "Filtering preserves current and observed extremes for each key")
check(resetRanges.sendAction(resetRanges.action!, to: resetRanges.target) &&
      sensorReading(3) == "45.0" && sensorReading(4) == "45.0", "Reset both extremes to the current value")
filterSensors("W")
check(inventory.numberOfRows == 1 && sensorReading(2) == "33.9 W", "Filter a measurement by unit")
filterSensors("F0Ac")
check(inventory.numberOfRows == 1 && sensorReading(2) == "1200 RPM", "Find a fan by its tachometer key")
window.setContentSize(window.contentMinSize)
page.layoutSubtreeIfNeeded()
check(inventory.rect(ofColumn: 4).maxX <= inventory.enclosingScrollView!.contentSize.width + 1,
      "The maximum column fits at minimum window width")
filterSensors("no-such-sensor")
check(inventory.numberOfRows == 0, "A search with no matches hides previous values")
print("PASS sensor Find action, exact keys, units, fan search, min/max, range reset and compact layout.")
