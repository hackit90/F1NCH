import AppKit

private enum TrayPalette {
    static func text(_ string: String, _ r: NSRect, size: CGFloat, color: NSColor = PanelInk.ink,
                     weight: NSFont.Weight = .regular, align: NSTextAlignment = .left, numeric: Bool = false) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = align
        paragraph.lineBreakMode = .byTruncatingTail
        let font = numeric ? NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight) : NSFont.systemFont(ofSize: size, weight: weight)
        (string as NSString).draw(in: r, withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: paragraph])
    }
    static func symbol(_ name: String, at center: NSPoint, color: NSColor, size: CGFloat = 13) {
        let config = NSImage.SymbolConfiguration(pointSize: size, weight: .semibold)
            .applying(.init(paletteColors: [color]))
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config) else { return }
        let scale = min(1, (size + 4) / max(image.size.width, image.size.height))
        let width = image.size.width * scale, height = image.size.height * scale
        image.draw(in: .init(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height),
                   from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
    static func meter(_ frame: NSRect, percent: Double?, color: NSColor) {
        guard let percent else { return }
        let track = NSBezierPath(roundedRect: frame, xRadius: frame.height / 2, yRadius: frame.height / 2)
        PanelInk.rule.setFill()
        track.fill()
        NSGraphicsContext.saveGraphicsState()
        track.addClip()
        color.setFill()
        NSRect(x: frame.minX, y: frame.minY, width: frame.width * min(100, max(0, percent)) / 100, height: frame.height).fill()
        NSGraphicsContext.restoreGraphicsState()
    }
    static func circle(_ center: NSPoint, diameter: CGFloat, color: NSColor) {
        color.setFill()
        NSBezierPath(ovalIn: NSRect(x: center.x-diameter/2, y: center.y-diameter/2, width: diameter, height: diameter)).fill()
    }
    static func ring(_ center: NSPoint, radius: CGFloat, to: CGFloat = 1, width: CGFloat, color: NSColor) {
        guard to > 0 else { return }
        let path = NSBezierPath()
        path.appendArc(withCenter:center, radius:radius, startAngle:-90, endAngle:-90+min(1,to)*360, clockwise:false)
        path.lineWidth = width; path.lineCapStyle = .butt
        color.setStroke(); path.stroke()
    }
}

struct DiskLine: Equatable {
    let name: String
    let free: UInt64
    let total: UInt64
    var used: Double? {
        total == 0 ? nil : 100*(1-min(1, Double(free)/Double(total)))
    }
}

struct PanelBar {
    // Retain only the three CPU fields the stack draws, keeping the pair from
    // a single observation when several samples share the same bar.
    struct Processor {
        let cpu: Double
        let cpuUser: Double?
        let cpuSystem: Double?
    }
    var cpu: Processor?
    var upload: Double?
    var download: Double?

    mutating func include(_ point: TrayPoint) {
        let total: Double?
        if let user = point.cpuUser, let system = point.cpuSystem { total = user + system }
        else { total = point.cpu }
        if let total, total.isFinite, total >= 0, total >= (cpu?.cpu ?? 0) {
            cpu = Processor(cpu: total, cpuUser: point.cpuUser, cpuSystem: point.cpuSystem)
        }
        if let v = point.send, v.isFinite, v >= 0 { upload = max(upload ?? 0, v) }
        if let v = point.receive, v.isFinite, v >= 0 { download = max(download ?? 0, v) }
    }
}

enum TrayRange: Int, CaseIterable {
    case minute, fiveMinutes, tenMinutes
    var minutes: Int {
        switch self {
        case .minute: return 1
        case .fiveMinutes: return 5
        case .tenMinutes: return 10
        }
    }
    var title: String { "\(minutes)m" }

    // Slice existing history by timestamp. Switching ranges must never start a
    // sample, read the database, or assume that the cadence stayed constant.
    func window(in points: [TrayPoint]) -> ArraySlice<TrayPoint> {
        guard let end = points.last?.date else { return points[...] }
        let cutoff = end.addingTimeInterval(-TimeInterval(minutes * 60))
        return points.drop(while: { $0.date < cutoff })
    }
}

struct PanelPowerTrend {
    // Each x is a time fraction across the retained window. Y remains in watts.
    // Starting a new segment keeps absent readings and sleep gaps off the graph.
    let segments: [[NSPoint]]
    let peak: Double?

    init(_ points: ArraySlice<TrayPoint>, interval: TimeInterval) {
        var segments: [[NSPoint]] = []
        var run: [NSPoint] = []
        var peak: Double?
        var previous: TrayPoint?
        let start = points.first?.date
        let duration = start.flatMap { first in points.last?.date.timeIntervalSince(first) } ?? 0
        for point in points {
            let watts = point.systemPowerWatts
            if watts == nil || previous.map({ !$0.isContiguous(with: point, interval: interval) }) == true {
                if !run.isEmpty { segments.append(run); run = [] }
            }
            if let watts, let start {
                let fraction = duration > 0 ? point.date.timeIntervalSince(start) / duration : 1
                run.append(NSPoint(x: fraction, y: watts))
                peak = max(peak ?? watts, watts)
            }
            previous = point
        }
        if !run.isEmpty { segments.append(run) }
        self.segments = segments
        self.peak = peak
    }
}

// All six buttons share one immutable snapshot while the panel is open.
final class PanelSample {
    static let empty = PanelSample([], nil, interval: 10)
    let sample: SystemSample?
    let point: TrayPoint?
    let bars: [PanelBar]
    let peaks: PanelBar
    let span: String
    let disks: [DiskLine]
    let powerTrend: PanelPowerTrend
    let interval: TimeInterval

    init(_ history: [TrayPoint], _ sample: SystemSample?, interval: TimeInterval, range: TrayRange = .tenMinutes) {
        let points = range.window(in: history)
        self.sample = sample
        self.interval = interval
        self.powerTrend = PanelPowerTrend(points, interval: interval)
        self.point = sample.map(TrayPoint.init)
        if let start = points.first, let end = points.last, end.date > start.date {
            span = TrayFormat.duration(end.date.timeIntervalSince(start.date))
        } else {
            span = sample != nil ? "Now" : (points.isEmpty ? "" : "Saved")
        }
        bars = Self.columns(points, interval: interval)
        peaks = points.reduce(into: PanelBar()) { $0.include($1) }
        if let volumes = sample?.detail?.volumes, !volumes.isEmpty {
            disks = volumes.map { DiskLine(name:$0.name, free:$0.availableBytes, total:$0.totalBytes) }
        } else if let free = sample?.detail?.volumeFreeBytes, let total = sample?.detail?.volumeTotalBytes {
            disks = [DiskLine(name:"Startup volume", free:free, total:total)]
        } else { disks = [] }
    }

    // One CPU observation supplies both stacked components. Independent network
    // directions retain their maxima, so short bursts survive narrow display bins.
    private static func columns(_ points: ArraySlice<TrayPoint>, interval: TimeInterval) -> [PanelBar] {
        guard let first = points.first, let last = points.last else { return [] }
        let n = 68
        var output = [PanelBar](repeating:PanelBar(),count:n)
        let span = last.date.timeIntervalSince(first.date)
        guard span > 0 else { output[n-1].include(last); return output }
        var next = points.startIndex
        for i in 0..<n {
            let left = first.date.addingTimeInterval(span*Double(i)/Double(n))
            let right = first.date.addingTimeInterval(span*Double(i+1)/Double(n))
            let from = next
            while next < points.endIndex && points[next].date <= right {
                output[i].include(points[next])
                next += 1
            }
            if next == from, next > points.startIndex, next < points.endIndex {
                let previous = points[next-1]
                guard previous.isContiguous(with:points[next],interval:interval) else { continue }
                let mid = left.addingTimeInterval(right.timeIntervalSince(left)/2)
                output[i].include(mid.timeIntervalSince(previous.date) <= points[next].date.timeIntervalSince(mid) ? previous : points[next])
            }
        }
        return output
    }

    var memory: Double? { sample?.memoryBreakdown.map { 100 * $0.fraction } }
    var pressure: String? { sample?.detail?.memoryPressure }
    var pressureLevel: Int? {
        switch pressure?.lowercased() {
        case "normal": return 0
        case "warning", "warn", "elevated": return 1
        case "critical": return 2
        default: return nil
        }
    }
    var powerSource: String { sample?.detail?.displayedPowerSource ?? "Power source unavailable" }
    var batteryPercent: Double? { sample?.detail?.displayedBatteryPercent }
    var batteryStatus: String? {
        let state = sample?.detail?.displayedChargeState
        guard let value = batteryPercent else { return state.map { "Battery · " + $0 } }
        let reading = "Battery " + TrayFormat.percent(value)
        return state.map { reading + " · " + $0 } ?? reading
    }

}

private enum ModuleKind: CaseIterable {
    case cpu, memory, storage, network, sensors, power
    var section: DashboardSection {
        switch self {
        case .cpu, .memory: return .compute
        case .storage: return .io
        case .network: return .network
        case .sensors, .power: return .sensors
        }
    }
}

private final class ModuleButton: NSButton {
    let module: ModuleKind
    private var reading = PanelSample.empty
    private var pointerArea: NSTrackingArea?
    private var pointerInside = false { didSet { needsDisplay = true } }

    override var isFlipped: Bool { true }

    init(_ kind: ModuleKind) {
        module = kind
        super.init(frame:.zero)
        isBordered = false
        setButtonType(.momentaryPushIn)
        title = ""
        focusRingType = .exterior
        setAccessibilityRole(.button)
    }
    required init?(coder:NSCoder) { fatalError() }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let pointerArea { removeTrackingArea(pointerArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .inVisibleRect, .activeAlways],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        pointerArea = area
    }
    override func mouseEntered(with event: NSEvent) { pointerInside = true }
    override func mouseExited(with event: NSEvent) { pointerInside = false }
    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(visibleRect, cursor: .pointingHand)
    }
    override var focusRingMaskBounds: NSRect { bounds.insetBy(dx:2,dy:2) }
    override func drawFocusRingMask() { NSBezierPath(roundedRect:focusRingMaskBounds,xRadius:13,yRadius:13).fill() }
    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { scrollToVisible(bounds) }
        return accepted
    }
    func put(_ value: PanelSample) {
        let previous = reading
        reading = value
        let d = value.sample?.detail
        // Static cards often receive exactly the same data for several ticks.
        // Avoid rebuilding their accessibility text, tracking and backing layers.
        if previous !== PanelSample.empty {
            let old = previous.sample?.detail
            switch module {
            case .storage where previous.disks == value.disks: return
            case .memory where previous.pressure == value.pressure
                && previous.sample?.memoryUsedBytes == value.sample?.memoryUsedBytes
                && previous.sample?.memoryTotalBytes == value.sample?.memoryTotalBytes: return
            case .sensors where old?.thermalState == d?.thermalState
                && old?.cpuTemperatureCelsius == d?.cpuTemperatureCelsius
                && old?.gpuTemperatureCelsius == d?.gpuTemperatureCelsius
                && (old?.fans ?? []).elementsEqual(d?.fans ?? [], by: { $0.index == $1.index && $0.rpm == $1.rpm }): return
            default: break
            }
        }
        var label = "", detail = ""
        switch module {
        case .cpu:
            label = "CPU history"
            detail = "User \(TrayFormat.percent(d?.cpuUserPercent)), system \(TrayFormat.percent(d?.cpuSystemPercent)). Total \(TrayFormat.percent(value.point?.cpu))."
            if let peak = value.peaks.cpu { detail += " Peak CPU " + TrayFormat.percent(peak.cpu, precise: true) + "." }
            detail += " Gray bars show total-only history."
        case .memory:
            label = "Memory"
            detail = "Pressure " + (value.pressure ?? "unavailable") + ". "
            if let ram = value.sample?.memoryBreakdown {
                detail += "Used " + PanelValue.bytes(ram.used) + " of " + PanelValue.bytes(ram.total)
                    + " total (" + TrayFormat.percent(value.memory, precise:true) + "). Remaining " + PanelValue.bytes(ram.remaining) + "."
            } else {
                detail += "Used unavailable. Remaining unavailable."
            }
        case .storage:
            label = "Mounted storage"
            detail = value.disks.isEmpty ? "Volumes unavailable." : value.disks.map { "\($0.name), \(PanelValue.bytes($0.free)) available, \(TrayFormat.percent($0.used)) used." }.joined(separator:" ")
        case .network:
            label = "Network history"
            detail = "Download \(TrayFormat.rate(value.point?.receive)), upload \(TrayFormat.rate(value.point?.send))."
            if let peak = value.peaks.download { detail += " Peak download " + TrayFormat.rate(peak) + "." }
            if let peak = value.peaks.upload { detail += " Peak upload " + TrayFormat.rate(peak) + "." }
            detail += " Both directions share a scale."
        case .sensors:
            label = "Thermal sensors"
            detail = "Thermal state " + (d?.thermalState ?? "unavailable") + ". CPU \(PanelValue.units(d?.cpuTemperatureCelsius," °C",1)), GPU \(PanelValue.units(d?.gpuTemperatureCelsius," °C",1)). " +
                (d?.fans ?? []).map { "Fan \($0.index+1) \(PanelValue.units($0.rpm," RPM"))." }.joined(separator:" ")
        case .power:
            label = "Power"
            let current = value.point?.systemPowerWatts.map { PanelValue.units($0, " W", 1) } ?? "unavailable"
            var parts = ["System power " + current, value.powerSource]
            if let battery = value.batteryStatus { parts.append(battery) }
            if let peak = value.powerTrend.peak {
                parts.append("Highest recorded reading " + PanelValue.units(peak, " W", 1) + " in the displayed window")
            }
            parts.append("Internal system estimate sampled every " + TrayFormat.duration(value.interval))
            detail = parts.joined(separator: ". ") + "."
        }
        if [.cpu, .network, .power].contains(module), !value.span.isEmpty {
            detail += " History · " + value.span + "."
        }
        if previous === PanelSample.empty {
            setAccessibilityLabel(label)
            setAccessibilityHelp("Open " + module.section.title.lowercased())
        }
        needsDisplay = true
        guard (accessibilityValue() as? String) != detail || module == .memory else { return }
        setAccessibilityValue(detail)
        if module == .memory, let ram = value.sample?.memoryBreakdown {
            let f = IntegerFormatStyle<UInt64>.number.locale(Locale(identifier:"en_US"))
            let exact = ram.used.formatted(f) + " bytes used of " + ram.total.formatted(f)
                + " bytes total. " + ram.remaining.formatted(f) + " bytes remaining."
            toolTip = detail + "\n" + exact + "\nOpen " + module.section.title.lowercased() + "."
        } else {
            toolTip = detail + " Open " + module.section.title.lowercased() + "."
        }
    }
    private var plot: Bool { module == .cpu || module == .network }
    private var ink: NSColor { plot ? PanelInk.white : PanelInk.ink }
    private var secondary: NSColor { plot ? PanelInk.axis : PanelInk.muted }
    private var accent: NSColor { plot ? PanelInk.cyan : PanelInk.accent }
    private var contentWidth: CGFloat { bounds.width - 28 }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.75, dy: 0.75), xRadius: 14, yRadius: 14)
        (plot ? PanelInk.plot : PanelInk.paper).setFill()
        path.fill()
        if isHighlighted || pointerInside {
            accent.withAlphaComponent(isHighlighted ? 0.15 : 0.06).setFill()
            path.fill()
        }
        (pointerInside || isHighlighted ? accent : (plot ? PanelInk.grid : PanelInk.rule)).setStroke()
        path.lineWidth = 1
        path.stroke()
        switch module {
        case .cpu: drawCPU()
        case .memory: drawMemory()
        case .storage: drawStorage()
        case .network: drawNetwork()
        case .sensors: drawSensors()
        case .power: drawPower()
        }
    }

    private func header(_ title: String, symbol: String, trailing: String = "", tone: NSColor? = nil) {
        TrayPalette.symbol(symbol, at: .init(x: 21, y: 18), color: accent)
        let split: CGFloat = plot ? 114 : 155
        TrayPalette.text(title, .init(x: 35, y: 9, width: split - 38, height: 19), size: 13.5, color: ink, weight: .semibold)
        TrayPalette.text(trailing, .init(x: split, y: 10, width: bounds.width - split - 30, height: 18),
                         size: 12, color: tone ?? secondary, weight: .medium, align: .right, numeric: true)
        TrayPalette.symbol("chevron.right", at: .init(x: bounds.maxX - 17, y: 18),
                           color: pointerInside ? accent : secondary, size: 10)
    }

    private func bars(in area: NSRect, body: (PanelBar, CGFloat, CGFloat) -> Void) {
        guard !reading.bars.isEmpty else { return }
        let width = area.width / CGFloat(reading.bars.count)
        for (i, point) in reading.bars.enumerated() {
            body(point, area.minX + CGFloat(i) * width, max(1, width - 1.1))
        }
    }

    private func drawCPU() {
        let detail = reading.sample?.detail
        let peak = reading.peaks.cpu.map { "Peak " + TrayFormat.percent($0.cpu, precise: true) + "  ·  " } ?? ""
        header("CPU", symbol: TrayMetric.cpu.symbol, trailing: peak + reading.span)
        let y = bounds.maxY - 24
        let area = NSRect(x: 104, y: 33, width: bounds.width - 118, height: y - 40)
        TrayPalette.text(TrayFormat.percent(reading.point?.cpu, precise: true),
                         .init(x: 14, y: area.midY - 15, width: 87, height: 30),
                         size: 22, color: ink, weight: .semibold, numeric: true)
        PanelInk.grid.setFill()
        NSRect(x: area.minX, y: area.maxY, width: area.width, height: 1).fill()
        let user = NSBezierPath(), system = NSBezierPath(), total = NSBezierPath()
        var any = false
        bars(in: area) { bar, x, width in
            guard let point = bar.cpu else { return }
            any = true
            if let u = point.cpuUser, let s = point.cpuSystem {
                let uH = min(100, max(0, u)) * area.height / 100
                let sH = min(area.height - uH, max(0, s) * area.height / 100)
                user.appendRect(.init(x: x, y: area.maxY - uH, width: width, height: uH))
                system.appendRect(.init(x: x, y: area.maxY - uH - sH, width: width, height: sH))
            } else {
                let h = min(100, point.cpu) * area.height / 100
                total.appendRect(.init(x: x, y: area.maxY - h, width: width, height: h))
            }
        }
        secondary.setFill(); total.fill()
        PanelInk.cyan.setFill(); user.fill()
        PanelInk.amber.setFill(); system.fill()
        if !any { TrayPalette.text("Waiting for CPU data", area, size: 11.5, color: secondary, align: .center) }
        let half = (contentWidth - 24) / 2
        for (index, item) in [("User", detail?.cpuUserPercent, PanelInk.cyan),
                              ("System", detail?.cpuSystemPercent, PanelInk.amber)].enumerated() {
            let x = 14 + CGFloat(index) * (half + 24)
            TrayPalette.circle(.init(x: x + 4, y: y + 7), diameter: 7, color: item.2)
            TrayPalette.text(item.0, .init(x: x + 13, y: y - 1, width: half - 73, height: 17),
                             size: 12, color: secondary)
            TrayPalette.text(TrayFormat.percent(item.1, precise: true), .init(x: x + half - 60, y: y - 1, width: 60, height: 17),
                             size: 12, color: ink, weight: .semibold, align: .right, numeric: true)
        }
    }

    private func drawMemory() {
        let tone = reading.pressureLevel.map { [PanelInk.accent, PanelInk.warm, PanelInk.danger][$0] }
        header("Memory", symbol: TrayMetric.ram.symbol, trailing: "Pressure · " + (reading.pressure ?? "—"), tone: tone)
        let center = NSPoint(x: 48, y: 32 + (bounds.height - 42) / 2)
        let radius = min(30, (bounds.height - 48) / 2)
        let ram = reading.sample?.memoryBreakdown
        // A thin outline distinguishes an unknown reading from an empty meter.
        TrayPalette.ring(center, radius: radius, width: ram == nil ? 1.5 : 6, color: PanelInk.rule)
        if let ram {
            TrayPalette.ring(center, radius: radius, to: ram.fraction, width: 6, color: PanelInk.warm)
        }
        TrayPalette.text(TrayFormat.percent(reading.memory), .init(x: 22, y: center.y - 11, width: 52, height: 22),
                         size: 16, weight: .semibold, align: .center, numeric: true)
        let total = (reading.sample?.memoryTotalBytes).flatMap { $0 > 0 ? $0 : nil }
        let rows = [("Used", ram?.used), ("Remaining", ram?.remaining), ("Physical RAM", total)]
        for (index, row) in rows.enumerated() {
            let y = center.y - 8 + CGFloat(index - 1) * 19
            TrayPalette.text(row.0, .init(x: 99, y: y, width: 95, height: 18), size: 12, color: secondary)
            TrayPalette.text(PanelValue.bytes(row.1), .init(x: 195, y: y, width: bounds.width - 209, height: 18),
                             size: 12.5, weight: .semibold, align: .right, numeric: true)
        }
    }

    private func drawStorage() {
        let count = reading.disks.count
        header("Storage", symbol: TrayMetric.disk.symbol, trailing: count == 0 ? "" : (count == 1 ? "1 volume" : "\(count) volumes"))
        if count == 0 {
            TrayPalette.text("No volume readings", .init(x: 14, y: 34, width: contentWidth, height: 20), size: 12, color: secondary)
            return
        }
        let rowHeight = (bounds.height - 35) / CGFloat(count)
        for (i, disk) in reading.disks.enumerated() {
            let y = CGFloat(i) * rowHeight + 32
            TrayPalette.text(disk.name, .init(x: 14, y: y, width: contentWidth - 150, height: 18), size: 12.5, weight: .medium)
            TrayPalette.text(PanelValue.bytes(disk.free) + " available",
                             .init(x: bounds.maxX - 159, y: y, width: 145, height: 18),
                             size: 12, color: secondary, align: .right, numeric: true)
            TrayPalette.text(TrayFormat.percent(disk.used) + " used",
                             .init(x: bounds.maxX - 94, y: y + 18, width: 80, height: 17),
                             size: 11.5, color: secondary, align: .right, numeric: true)
            TrayPalette.meter(.init(x: 14, y: y + 23, width: contentWidth - 85, height: 5),
                              percent: disk.used, color: PanelInk.violet)
        }
    }

    private func drawNetwork() {
        let downPeak = reading.peaks.download, upPeak = reading.peaks.upload
        let downloadLeads = (downPeak ?? -1) >= (upPeak ?? -1)
        let leader = downloadLeads ? downPeak : upPeak
        let peakText = leader.map { "Peak " + (downloadLeads ? "↓ " : "↑ ") + TrayFormat.rate($0) + "  ·  " } ?? ""
        header("Network", symbol: TrayMetric.network.symbol, trailing: peakText + reading.span)
        let entries = [("↓ Download", reading.point?.receive, PanelInk.cyan),
                       ("↑ Upload", reading.point?.send, PanelInk.amber)]
        for (i, entry) in entries.enumerated() {
            let x = 14 + CGFloat(i) * (contentWidth / 2 + 8)
            TrayPalette.text(entry.0, .init(x: x, y: 31, width: contentWidth / 2 - 8, height: 17),
                             size: 11.5, color: entry.2, weight: .semibold)
            TrayPalette.text(TrayFormat.rate(entry.1), .init(x: x, y: 46, width: contentWidth / 2 - 8, height: 24),
                             size: 17, color: ink, weight: .semibold, numeric: true)
        }
        let area = NSRect(x: 14, y: 72, width: contentWidth, height: bounds.height - 82)
        let peak = max(1, leader ?? 0)
        let up = NSBezierPath(), down = NSBezierPath()
        bars(in: area) { point, x, width in
            if let v = point.upload, v > 0 {
                let h = max(1, v / peak * (area.height / 2))
                up.appendRect(.init(x: x, y: area.midY - h, width: width, height: h))
            }
            if let v = point.download, v > 0 {
                let h = max(1, v / peak * (area.height / 2))
                down.appendRect(.init(x: x, y: area.midY, width: width, height: h))
            }
        }
        PanelInk.grid.setFill(); NSRect(x: area.minX, y: area.midY, width: area.width, height: 1).fill()
        PanelInk.amber.setFill(); up.fill()
        PanelInk.cyan.setFill(); down.fill()
    }

    private func drawSensors() {
        let detail = reading.sample?.detail
        let state = detail?.thermalState
        let tone: NSColor?
        switch state {
        case "Nominal": tone = PanelInk.accent
        case "Fair": tone = PanelInk.warm
        case "Serious", "Critical": tone = PanelInk.danger
        default: tone = nil
        }
        header("Sensors", symbol: "thermometer.medium", trailing: state.map { "Thermal · " + $0 } ?? "", tone: tone)
        let data = [
            ("CPU", PanelValue.units(detail?.cpuTemperatureCelsius, " °C", 1)),
            ("GPU", PanelValue.units(detail?.gpuTemperatureCelsius, " °C", 1)),
            ("Fastest fan", PanelValue.units(detail?.fans.map(\.rpm).max(), " RPM"))
        ]
        let width = contentWidth / 3
        for (i, item) in data.enumerated() {
            let x = 14 + CGFloat(i) * width
            if i > 0 {
                PanelInk.rule.setFill()
                NSRect(x: x, y: 37, width: 1, height: 31).fill()
            }
            TrayPalette.text(item.0, .init(x: x, y: 32, width: width, height: 16),
                             size: 11.5, color: secondary, align: .center)
            TrayPalette.text(item.1, .init(x: x, y: 48, width: width, height: 22),
                             size: 15, weight: .semibold, align: .center, numeric: true)
        }
    }

    private func drawPower() {
        let trend = reading.powerTrend
        header("System power", symbol: TrayMetric.power.symbol, trailing: trend.peak != nil ? reading.span : "")
        let current = PanelValue.units(reading.point?.systemPowerWatts, " W", 1)
        TrayPalette.text(current, .init(x: 14, y: 31, width: 114, height: 27),
                         size: 20, color: PanelInk.warm, weight: .semibold, numeric: true)
        let area = NSRect(x: 138, y: 34, width: bounds.width - 156, height: 19)
        if let peak = trend.peak {
            drawPowerTrend(trend, peak: peak, in: area)
        } else {
            TrayPalette.text("No watt readings", area, size: 11.5, color: secondary, align: .right)
        }
        let y: CGFloat = 61
        TrayPalette.text(reading.powerSource, .init(x: 14, y: y, width: contentWidth - 130, height: 17),
                         size: 12, color: secondary)
        if let peak = trend.peak {
            TrayPalette.text("Peak " + PanelValue.units(peak, " W", 1),
                             .init(x: bounds.width - 140, y: y, width: 126, height: 17),
                             size: 12, color: secondary, align: .right, numeric: true)
        }
        if let status = reading.batteryStatus {
            TrayPalette.text(status, .init(x: 14, y: y + 20, width: contentWidth - 92, height: 17),
                             size: 12, color: ink, numeric: true)
            if let percent = reading.batteryPercent {
                TrayPalette.meter(.init(x: bounds.width - 96, y: y + 25, width: 82, height: 5),
                                  percent: percent, color: PanelInk.accent)
            }
        }
    }

    private func drawPowerTrend(_ trend: PanelPowerTrend, peak: Double, in area: NSRect) {
        // Anchor the area at zero watts and round the displayed ceiling to 5 W.
        let scale = max(5, ceil(peak/5)*5)
        PanelInk.rule.setFill()
        NSRect(x:area.minX, y:area.maxY, width:area.width, height:0.7).fill()
        for run in trend.segments {
            guard let first = run.first else { continue }
            func position(_ point: NSPoint) -> NSPoint {
                NSPoint(x:area.minX+point.x*area.width, y:area.maxY-point.y/scale*area.height)
            }
            let begin = position(first)
            let line = NSBezierPath()
            line.move(to:begin)
            var end = begin
            for point in run.dropFirst() {
                end = position(point)
                line.line(to:end)
            }
            if run.count > 1 {
                if let fill = line.copy() as? NSBezierPath {
                    fill.line(to:NSPoint(x:end.x, y:area.maxY))
                    fill.line(to:NSPoint(x:begin.x, y:area.maxY))
                    fill.close()
                    PanelInk.warm.withAlphaComponent(0.17).setFill()
                    fill.fill()
                }
                line.lineWidth = 1.5
                line.lineJoinStyle = .round
                PanelInk.warm.setStroke()
                line.stroke()
            }
            // Isolated historical readings remain visible. A diamond identifies the
            // newest point only when that live sample actually carries a measurement.
            if run.count == 1 { TrayPalette.circle(end, diameter:3, color:PanelInk.warm) }
            if run.last?.x == 1, reading.point?.systemPowerWatts != nil {
                let marker = NSBezierPath()
                marker.move(to:NSPoint(x:end.x, y:end.y-2.6))
                marker.line(to:NSPoint(x:end.x+2.6, y:end.y))
                marker.line(to:NSPoint(x:end.x, y:end.y+2.6))
                marker.line(to:NSPoint(x:end.x-2.6, y:end.y))
                marker.close()
                PanelInk.warm.setFill()
                marker.fill()
            }
        }
    }

}

private final class ModuleColumn: NSView {
    override var isFlipped: Bool { true }
    let modules = ModuleKind.allCases.map(ModuleButton.init)
    override init(frame:NSRect) {
        super.init(frame:frame)
        for v in modules { addSubview(v) }
    }
    required init?(coder:NSCoder) { fatalError() }
    func place(_ reading: PanelSample, width: CGFloat? = nil, compact: Bool) -> CGFloat {
        var y: CGFloat = 2
        let gap: CGFloat = compact ? 6 : 8
        for button in modules {
            let h: CGFloat
            switch button.module {
            case .cpu: h = compact ? 94 : 106
            case .memory: h = compact ? 103 : 109
            case .storage: h = reading.disks.isEmpty ? 61 : 35 + CGFloat(reading.disks.count) * (compact ? 38 : 42)
            case .network: h = compact ? 104 : 119
            case .sensors: h = 79
            case .power: h = reading.batteryStatus == nil ? 85 : 105
            }
            if let width { button.frame = .init(x:10,y:y,width:width-20,height:h) }
            y += h+gap
        }
        return y+2
    }
}

private final class TrayShell: NSView {
    override var isFlipped: Bool { true }
    let scroller = NSScrollView()
    let column = ModuleColumn()
    let dashboard = NSButton(title: "Open Dashboard", target: nil, action: nil)
    let options = NSButton(title: "Options", target: nil, action: nil)
    private let heading = NSTextField(labelWithString: "F1NCH")
    let stamp = NSTextField(labelWithString: "Awaiting sample")
    let range = PanelSelector(TrayRange.allCases.map(\.title), label: "Panel history range")
    var data = PanelSample.empty
    static let headerHeight: CGFloat = 56
    static let footerHeight: CGFloat = 48

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        scroller.drawsBackground = false
        scroller.borderType = .noBorder
        scroller.hasVerticalScroller = true
        scroller.autohidesScrollers = true
        scroller.scrollerStyle = .overlay
        scroller.hasHorizontalScroller = false
        scroller.documentView = column
        scroller.contentView.drawsBackground = false
        addSubview(scroller)
        heading.attributedStringValue = PanelInk.wordmark(size: 18, text: PanelInk.ink, digit: PanelInk.warm)
        addSubview(heading)
        stamp.textColor = PanelInk.muted
        stamp.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        stamp.setAccessibilityLabel("Latest sample")
        addSubview(stamp)
        range.toolTip = "Show recent CPU, network and power readings. The sampling interval stays the same."
        for choice in TrayRange.allCases {
            let duration = choice.minutes == 1 ? "minute" : "\(choice.minutes) minutes"
            range.setToolTip("Show the last " + duration, forSegment: choice.rawValue)
        }
        addSubview(range)
        for (button, symbol) in [(dashboard, "rectangle.3.group"), (options, "slider.horizontal.3")] {
            button.bezelStyle = .rounded
            button.font = .systemFont(ofSize: 12, weight: .medium)
            button.imagePosition = .imageLeading
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            addSubview(button)
        }
        dashboard.setAccessibilityLabel("Open Dashboard")
        dashboard.toolTip = "Open the full F1NCH dashboard"
        options.toolTip = "Choose readouts, sampling, login and export options"
        options.setAccessibilityLabel("Open Options")
    }
    required init?(coder:NSCoder) { fatalError() }
    func naturalHeight(compact: Bool) -> CGFloat {
        column.place(data,compact:compact) + Self.headerHeight + Self.footerHeight
    }
    override func layout() {
        super.layout()
        let header = Self.headerHeight
        let footerY = bounds.height - Self.footerHeight
        heading.frame = NSRect(x: 54, y: 8, width: 122, height: 24)
        stamp.frame = NSRect(x: 54, y: 31, width: 136, height: 17)
        range.frame = NSRect(x: 193, y: 14, width: bounds.width - 205, height: 28)
        scroller.frame = NSRect(x: 0, y: header, width: bounds.width, height: max(1, footerY - header))
        let width = scroller.contentSize.width
        let height = column.place(data, width: width, compact: bounds.height < 680)
        column.setFrameSize(.init(width: width, height: height))
        dashboard.frame = NSRect(x: 9, y: footerY + 8, width: bounds.width - 136, height: 32)
        options.frame = NSRect(x: bounds.width - 122, y: footerY + 8, width: 113, height: 32)
    }
    override func draw(_ dirtyRect:NSRect) {
        super.draw(dirtyRect)
        PanelInk.page.setFill()
        dirtyRect.fill()
        let plate = NSRect(x: 12, y: 11, width: 35, height: 35)
        PanelInk.railBackground.setFill()
        NSBezierPath(roundedRect: plate, xRadius: 8, yRadius: 8).fill()
        PanelInk.drawBrand(in: plate)
        PanelInk.rule.setFill()
        NSRect(x: 11, y: bounds.height - Self.footerHeight, width: bounds.width - 22, height: 1).fill()
    }
}

final class TrayPanel: NSViewController {
    // A short display scrolls the instrument column while preserving both actions.
    static var panelSize: NSSize {
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation,$0.frame,false) } ?? NSScreen.main
        return size(on: screen)
    }
    private static func size(on screen: NSScreen?) -> NSSize {
        let available = max(155, (screen?.visibleFrame.height ?? 800)-42)
        return NSSize(width: 372, height: min(765, available))
    }
    var onDashboard: (() -> Void)?
    var onOptions: ((NSButton)->Void)?
    var onSection: ((DashboardSection)->Void)?
    var range = TrayRange.tenMinutes
    var onRange: ((TrayRange) -> Void)?
    private let shell = TrayShell()
    private var lastLimit: NSSize?
    override func loadView() {
        view = shell
        let size = Self.panelSize
        shell.frame = .init(origin:.zero,size:size)
        preferredContentSize = size
        shell.dashboard.target = self; shell.dashboard.action = #selector(dashboardAction)
        shell.options.target = self; shell.options.action = #selector(optionsAction(_:))
        for b in shell.column.modules { b.target = self; b.action = #selector(openModule(_:)) }
        shell.range.selectedSegment = range.rawValue
        shell.range.target = self
        shell.range.action = #selector(rangeChanged(_:))
        let order = [shell.range] + (shell.column.modules as [NSView]) + [shell.dashboard, shell.options]
        for (i,element) in order.enumerated() { element.nextKeyView = order[(i+1)%order.count] }
    }
    override func viewDidAppear() {
        super.viewDidAppear()
        // On short screens the module list can extend below the fixed actions.
        if shell.column.bounds.height > shell.scroller.contentSize.height {
            shell.scroller.flashScrollers()
        }
    }
    @objc private func rangeChanged(_ sender: NSSegmentedControl) {
        guard let next = TrayRange(rawValue: sender.selectedSegment), next != range else { return }
        range = next
        onRange?(next)
    }
    @objc private func dashboardAction() { onDashboard?() }
    @objc private func optionsAction(_ b:NSButton) { onOptions?(b) }
    @objc private func openModule(_ b:ModuleButton) {
        if let onSection { onSection(b.module.section) } else { onDashboard?() }
    }
    func refresh(_ points: [TrayPoint], sample: SystemSample?, interval: Double) {
        _ = view
        let state = PanelSample(points, sample, interval: interval, range: range)
        let previous = shell.data
        shell.data = state
        for b in shell.column.modules { b.put(state) }
        if previous === PanelSample.empty || previous.interval != interval || previous.sample?.timestamp != sample?.timestamp {
            shell.stamp.stringValue = sample.map { TrayFormat.clock.string(from:$0.timestamp) + "  ·  Every " + TrayFormat.duration(interval) } ?? "Awaiting sample"
            shell.stamp.toolTip = "Sampling every " + TrayFormat.duration(interval) + "."
        }
        let limit = shell.window?.isVisible == true ? Self.size(on:shell.window?.screen) : Self.panelSize
        guard lastLimit != limit || previous.disks.count != state.disks.count ||
              (previous.batteryStatus == nil) != (state.batteryStatus == nil) else { return }
        lastLimit = limit
        let natural = shell.naturalHeight(compact: limit.height < 680)
        let size = NSSize(width:limit.width,height:min(limit.height,natural))
        if preferredContentSize != size { preferredContentSize = size }
        shell.needsLayout = true
    }
}
