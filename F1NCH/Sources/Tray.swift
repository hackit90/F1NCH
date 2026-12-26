import AppKit
import CoreText

enum TrayMetric: String, CaseIterable {
    case cpu, gpu, ram, disk, network, power, cpuTemp, gpuTemp

    // Match the processor summary's valid range, including restored history.
    static let processorTemperatures = 10.0..<150.0

    static func selection(from saved: [String]?) -> Set<Self> {
        guard let saved else { return [.cpu, .ram, .power] }
        return Set(saved.compactMap(Self.init(rawValue:)))
    }

    var title: String {
        switch self {
        case .cpu: return "CPU"
        case .gpu: return "GPU"
        case .ram: return "Memory"
        case .disk: return "Disk I/O"
        case .network: return "Network I/O"
        case .power: return "System Power"
        case .cpuTemp: return "CPU Temperature"
        case .gpuTemp: return "GPU Temperature"
        }
    }

    var symbol: String {
        switch self {
        case .cpu: return "cpu"
        case .gpu: return "display"
        case .ram: return "memorychip"
        case .disk: return "internaldrive"
        case .network: return "network"
        case .power: return "bolt"
        case .cpuTemp, .gpuTemp: return "thermometer.medium"
        }
    }

    var help: String {
        switch self {
        case .cpu: return "Total CPU use across all cores"
        case .gpu: return "GPU utilization when reported by the system"
        case .ram: return "Percentage of physical memory in use"
        case .disk: return "Combined disk reads and writes per second"
        case .network: return "Combined downloads and uploads per second"
        case .power: return "Measured total system power in watts"
        case .cpuTemp: return "Hottest reported CPU temperature in degrees Celsius"
        case .gpuTemp: return "Hottest reported GPU temperature in degrees Celsius"
        }
    }

    var shortName: String {
        switch self {
        case .cpu: return "CPU"
        case .gpu: return "GPU"
        case .ram: return "RAM"
        case .disk: return "DISK"
        case .network: return "NET"
        case .power: return "POWER"
        case .cpuTemp: return "CPU °C"
        case .gpuTemp: return "GPU °C"
        }
    }

    func graphMaximum(peak: Double?) -> Double {
        let peak = peak.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil } ?? 0
        switch self {
        case .power: return max(100, ceil(peak / 25) * 25)
        case .disk, .network: return max(1, peak)
        case .cpu, .gpu, .ram: return 100
        case .cpuTemp, .gpuTemp: return Self.processorTemperatures.upperBound
        }
    }

    var section: DashboardSection {
        switch self {
        case .cpu, .gpu, .ram: return .compute
        case .disk: return .io
        case .network: return .network
        case .power, .cpuTemp, .gpuTemp: return .sensors
        }
    }
}

enum TrayFormat {
    static let clock: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .autoupdatingCurrent
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    static func percent(_ value: Double?, precise: Bool = false) -> String {
        guard let value, value.isFinite else { return "—" }
        return String(format: precise ? "%.1f%%" : "%.0f%%", value)
    }

    static func rate(_ value: Double?, compact: Bool = false) -> String {
        guard var value, value.isFinite, value >= 0 else { return "—" }
        let units = compact ? ["B", "K", "M", "G", "T"] : [" B/s", " KiB/s", " MiB/s", " GiB/s", " TiB/s"]
        var i = 0
        while value >= 1024 && i < units.count - 1 { value /= 1024; i += 1 }
        let decimals = i > 0 && value < (compact ? 10 : 100) ? 1 : 0
        return String(format: "%.*f", decimals, value) + units[i]
    }

    static func duration(_ interval: TimeInterval) -> String {
        let s = max(0, Int(interval.rounded()))
        if s < 60 { return "\(s)s" }
        return s % 60 == 0 ? "\(s / 60)m" : "\(s / 60)m \(s % 60)s"
    }
}

struct TrayPoint {
    let date: Date
    let cpu: Double?
    let cpuUser: Double?
    let cpuSystem: Double?
    let isMinuteAverage: Bool
    let gpu: Double?
    let ram: Double?
    let diskRead: Double?
    let diskWrite: Double?
    let receive: Double?
    let send: Double?
    let systemPowerWatts: Double?
    private let cpuTemperature: Double?
    private let gpuTemperature: Double?
    private let cadence: TimeInterval?

    init(_ sample: SystemSample) {
        self.init(sample, cadence: nil)
    }

    init(_ sample: SystemSample, cadence: TimeInterval?) {
        self.cadence = cadence
        date = sample.timestamp
        cpu = sample.cpuPercent
        cpuUser = sample.detail?.cpuUserPercent
        cpuSystem = sample.detail?.cpuSystemPercent
        isMinuteAverage = sample.isMinuteAverage
        gpu = sample.gpuPercent
        ram = sample.memoryBreakdown.map { 100 * $0.fraction }
        diskRead = sample.diskReadBytesPerSecond
        diskWrite = sample.diskWriteBytesPerSecond
        receive = sample.networkInBytesPerSecond
        send = sample.networkOutBytesPerSecond
        systemPowerWatts = sample.detail?.systemPowerWatts.flatMap { $0.isFinite && $0 > 0 && $0 < 2000 ? $0 : nil }
        cpuTemperature = sample.detail?.cpuTemperatureCelsius.flatMap { TrayMetric.processorTemperatures.contains($0) ? $0 : nil }
        gpuTemperature = sample.detail?.gpuTemperatureCelsius.flatMap { TrayMetric.processorTemperatures.contains($0) ? $0 : nil }
    }

    func value(_ metric: TrayMetric) -> Double? {
        switch metric {
        case .cpu: return cpu
        case .gpu: return gpu
        case .ram: return ram
        case .disk:
            guard let diskRead, let diskWrite else { return nil }
            return diskRead + diskWrite
        case .network:
            guard let receive, let send else { return nil }
            return receive + send
        case .power: return systemPowerWatts
        case .cpuTemp: return cpuTemperature
        case .gpuTemp: return gpuTemperature
        }
    }

    func readout(_ metric: TrayMetric, compact: Bool) -> String {
        if metric == .disk || metric == .network { return TrayFormat.rate(value(metric), compact: compact) }
        if metric == .power {
            guard let watts = systemPowerWatts else { return "—" }
            return String(format: compact && watts >= 10 ? "%.0f W" : "%.1f W", watts)
        }
        if metric == .cpuTemp || metric == .gpuTemp {
            guard let degrees = value(metric) else { return "—" }
            // The fixed label carries °C even with the number hidden.
            return String(format: compact ? "%.1f" : "%.1f °C", degrees)
        }
        return TrayFormat.percent(value(metric), precise: !compact)
    }

    func isContiguous(with next: TrayPoint, interval: Double) -> Bool {
        let elapsed = next.date.timeIntervalSince(date)
        let hasBaseline = next.isMinuteAverage || next.cpu != nil || next.diskRead != nil || next.receive != nil
        // The arriving sample sets the expected gap. Changing from a slow to
        // a fast interval must not split the earlier low-power trace.
        let limit = isMinuteAverage || next.isMinuteAverage ? 95 : max(12, 2.5 * (next.cadence ?? interval))
        return hasBaseline && elapsed > 0 && elapsed <= limit
    }
}

enum TrayStyle: String, CaseIterable {
    case graphsAndValues, graphs, values
    var title: String {
        switch self {
        case .graphsAndValues: return "Graphs and Values"
        case .graphs: return "Graphs Only"
        case .values: return "Values Only"
        }
    }
}

struct StatusInk {
    let line: NSColor
    let wash: NSColor
    let text: NSColor

    init(_ metric: TrayMetric, dark: Bool) {
        let pastel: UInt32
        let strong: UInt32
        switch metric {
        case .cpu, .cpuTemp: (pastel, strong) = (0xC1BEFF, 0x513A8B)
        case .gpu, .gpuTemp: (pastel, strong) = (0xFFB7CF, 0x90224F)
        case .ram:     (pastel, strong) = (0x5BE4D4, 0x00574E)
        case .disk:    (pastel, strong) = (0xFFB69D, 0x873619)
        case .network: (pastel, strong) = (0x93D8FF, 0x124A7E)
        case .power:   (pastel, strong) = (0xFFCB72, 0x754600)
        }
        line = PanelInk.rgb(dark ? pastel : strong)
        wash = line.withAlphaComponent(dark ? 0.26 : 0.21)
        text = dark ? .white : PanelInk.railBackground
    }
}

// All coordinates are in the unflipped status image. The two text rows and the
// plot have disjoint bounds, including the full-width graph-only variant.
struct TrayReadoutLayout: Equatable {
    static let height: CGFloat = 22
    static let titleFont = NSFont.systemFont(ofSize: 9, weight: .bold)
    static let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
    // The label and normal maximum are constant. Measure them once per metric
    // rather than dispatching three font measurements per sample and column.
    private static let widths: [TrayMetric: (title: CGFloat, value: CGFloat, length: Int)] =
        Dictionary(uniqueKeysWithValues: TrayMetric.allCases.map { metric in
            let maximum: String
            switch metric {
            case .cpu, .gpu, .ram: maximum = "100%"
            case .disk, .network: maximum = "1023M"
            case .power: maximum = "1999 W"
            case .cpuTemp, .gpuTemp: maximum = "150.0"
            }
            return (metric, (advance(metric.shortName, font: titleFont),
                             advance(maximum, font: valueFont), maximum.utf8.count))
        })

    let title: NSRect
    let value: NSRect?
    let plot: NSRect?
    let width: CGFloat

    init(metric: TrayMetric, value text: String, style: TrayStyle) {
        let padding: CGFloat = 5
        let measured = Self.widths[metric]!
        if style == .graphs {
            width = max(32, measured.title) + 2 * padding
            title = NSRect(x: padding, y: 13, width: width - padding * 2, height: 9)
            value = nil
            plot = NSRect(x: padding, y: 2, width: width - padding * 2, height: 9)
            return
        }

        // Compact readings use tabular digits and fixed unit suffixes. Guard
        // exceptional values that exceed the normal digit budget.
        let extra = text.utf8.count > measured.length ? Self.advance(text, font: Self.valueFont) : 0
        let textWidth = max(measured.title, measured.value, extra)
        title = NSRect(x: padding, y: 13, width: textWidth, height: 9)
        value = NSRect(x: padding, y: 0, width: textWidth, height: 12)
        if style == .graphsAndValues {
            let graph = NSRect(x: padding + textWidth + 4, y: 4, width: 23, height: 14)
            plot = graph
            width = graph.maxX + padding
        } else {
            plot = nil
            width = textWidth + 2 * padding
        }
    }

    private static func advance(_ text: String, font: NSFont) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width) + 1
    }

    // Center the actual ink, including digits, dash and percent. NSString.draw(in:)
    // reserves line leading that would otherwise eat into the next row at this size.
    func drawText(_ text: String, font: NSFont, color: NSColor, in frame: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            .font: font, .foregroundColor: color
        ]))
        let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        let x = frame.midX - ink.width / 2
        context.saveGState()
        context.clip(to: frame)
        context.textMatrix = .identity
        context.textPosition = CGPoint(x: x - ink.minX, y: frame.midY - ink.midY)
        CTLineDraw(line, context)
        context.restoreGState()
    }
}

struct StatusColumn: Equatable {
    let metric: TrayMetric
    let value: String
    let layout: TrayReadoutLayout
    let segments: [[NSPoint]]
    let powerScale: Double?

    init(metric: TrayMetric, value: String, points: [TrayPoint], interval: Double, style: TrayStyle) {
        self.metric = metric
        self.value = value
        self.layout = TrayReadoutLayout(metric: metric, value: value, style: style)
        guard let plot = layout.plot, let first = points.first, let last = points.last else {
            powerScale = nil
            segments = []
            return
        }
        let span = last.date.timeIntervalSince(first.date)
        // Fixed-scale plots need no peak scan. Compute the power tooltip scale
        // here too, without allocating a temporary array of every observation.
        let peak: Double?
        switch metric {
        case .cpu, .gpu, .ram, .cpuTemp, .gpuTemp: peak = nil
        case .disk, .network, .power: peak = points.lazy.compactMap { $0.value(metric) }.max()
        }
        let top = metric.graphMaximum(peak: peak)
        powerScale = metric == .power && peak != nil ? top : nil

        // Only the tiny status sparkline uses this raster grid. Exact samples
        // remain in the ten-minute buffer for the panel and accessibility.
        // Separate contiguous paths preserve missing samples and sleep gaps.
        let columns = (plot.width - 4) * 2
        let rows = (plot.height - 4) * 4
        var runs: [[NSPoint]] = []
        var run: [NSPoint] = []
        run.reserveCapacity(min(Int(columns) + 1, points.count))
        var previous: TrayPoint?
        for point in points {
            defer { previous = point }
            let value = point.value(metric)
            if value == nil || previous.map({ !$0.isContiguous(with: point, interval: interval) }) == true {
                if !run.isEmpty { runs.append(run); run = [] }
            }
            guard let value, value.isFinite, value >= 0 else { continue }
            let progress = span > 0 ? point.date.timeIntervalSince(first.date) / span : 1
            let x = (progress * columns).rounded() / columns
            let y = (min(1, value / top) * rows).rounded() / rows
            // Keep the high-water mark in each pixel and the latest endpoint.
            if let prior = run.last, prior.x == x {
                if point.date == last.date && prior.y != y {
                    run.append(NSPoint(x: x, y: y))
                } else if prior.y < y {
                    run[run.count - 1].y = y
                }
            } else {
                run.append(NSPoint(x: x, y: y))
            }
        }
        if !run.isEmpty { runs.append(run) }
        segments = runs
    }

    func draw(left: CGFloat, style: TrayStyle, dark: Bool) {
        let ink = StatusInk(metric, dark: dark)
        let foreground: NSColor = style == .values ? .black : ink.text
        let context = NSGraphicsContext.current?.cgContext
        context?.saveGState()
        defer { context?.restoreGState() }
        context?.translateBy(x: left, y: 0)
        if left > 0 {
            foreground.withAlphaComponent(0.22).setFill()
            NSRect(x: 0, y: 5, width: 0.75, height: 12).fill()
        }
        layout.drawText(metric.shortName, font: TrayReadoutLayout.titleFont,
                        color: foreground.withAlphaComponent(0.95), in: layout.title)
        if let rect = layout.value {
            layout.drawText(value, font: TrayReadoutLayout.valueFont, color: foreground, in: rect)
        }
        if let rect = layout.plot {
            context?.clip(to: rect)
            drawPlot(in: rect, ink: ink)
        }
    }

    private func drawPlot(in rect: NSRect, ink: StatusInk) {
        let floorY = rect.minY + 0.5
        ink.line.withAlphaComponent(0.35).setFill()
        NSRect(x: rect.minX, y: rect.minY, width: rect.width, height: 0.65).fill()
        for segment in segments {
            guard let first = segment.first, let last = segment.last else { continue }
            func position(_ p: NSPoint) -> NSPoint {
                NSPoint(x: rect.minX + 2 + p.x * (rect.width - 4), y: rect.minY + 2 + p.y * (rect.height - 4))
            }
            let trace = NSBezierPath()
            trace.move(to: position(first))
            for p in segment.dropFirst() { trace.line(to: position(p)) }
            let end = position(last)
            if segment.count > 1 {
                let fill = NSBezierPath()
                fill.append(trace)
                fill.line(to: NSPoint(x: end.x, y: floorY))
                fill.line(to: NSPoint(x: position(first).x, y: floorY))
                fill.close()
                NSGraphicsContext.saveGraphicsState()
                fill.addClip()
                drawInterior(in: rect, ink: ink)
                NSGraphicsContext.restoreGraphicsState()
                if metric != .cpu || segment.allSatisfy({ $0.y == 0 }) {
                    ink.line.setStroke()
                    trace.lineWidth = metric == .power ? 1.65 : 1.35
                    trace.lineJoinStyle = .round
                    trace.lineCapStyle = .round
                    if metric == .network { trace.setLineDash([2.5, 2], count: 2, phase: 0) }
                    trace.stroke()
                }
            }
            ink.line.setFill()
            if metric == .power {
                let marker = NSBezierPath()
                marker.move(to: NSPoint(x: end.x, y: end.y + 1.7))
                marker.line(to: NSPoint(x: end.x + 1.5, y: end.y))
                marker.line(to: NSPoint(x: end.x, y: end.y - 1.7))
                marker.line(to: NSPoint(x: end.x - 1.5, y: end.y))
                marker.close()
                marker.fill()
            } else {
                NSBezierPath(ovalIn: NSRect(x: end.x-1.2, y: end.y-1.2, width: 2.4, height: 2.4)).fill()
            }
        }
    }

    // One family of time plots. Clipping the motif to each contiguous segment
    // keeps gaps blank and keeps constant high readings distinguishable by shape.
    private func drawInterior(in rect: NSRect, ink: StatusInk) {
        if metric != .cpu {
            ink.wash.setFill()
            rect.fill()
        }
        ink.line.setFill()
        switch metric {
        case .cpu:
            for x in stride(from: rect.minX + 0.5, through: rect.maxX, by: 3.1) {
                NSRect(x: x, y: rect.minY, width: 1.9, height: rect.height).fill()
            }
        case .gpu:
            for y in stride(from: rect.minY + 1.2, to: rect.maxY, by: 3.2) {
                for x in stride(from: rect.minX + 1.3, to: rect.maxX, by: 3.2) {
                    NSBezierPath(ovalIn: NSRect(x: x, y: y, width: 1.15, height: 1.15)).fill()
                }
            }
        case .ram:
            let hatch = NSBezierPath()
            for x in stride(from: rect.minX - rect.height, through: rect.maxX, by: 4.2) {
                hatch.move(to: NSPoint(x: x, y: rect.minY))
                hatch.line(to: NSPoint(x: x + rect.height, y: rect.maxY))
            }
            ink.line.withAlphaComponent(0.84).setStroke()
            hatch.lineWidth = 0.85
            hatch.stroke()
        case .disk:
            for y in stride(from: rect.minY + 2, to: rect.maxY, by: 3.2) {
                NSRect(x: rect.minX, y: y, width: rect.width, height: 0.8).fill()
            }
        case .network, .power, .cpuTemp, .gpuTemp: break
        }
    }

}

// AppKit renders several menu-bar replicas for the same status item, switching
// appearances while taking snapshots. Resolve colors in the drawing context.
// Replacing the button image from an appearance observer would trigger another
// snapshot. Each frame owns only the variants AppKit actually requests.
// NSCustomImageRep's default cgImage path paints into another temporary
// bitmap for each replica. Supply the already rendered bitmap directly.
private final class StatusRepresentation: NSImageRep {
    private let frame: TrayGraphic
    private let template: Bool

    init(frame: TrayGraphic, size: NSSize, template: Bool) {
        self.frame = frame
        self.template = template
        super.init()
        self.size = size
        hasAlpha = true
        bitsPerSample = 8
        colorSpaceName = .deviceRGB
    }
    required init?(coder: NSCoder) { return nil }
    override func cgImage(forProposedRect rect: UnsafeMutablePointer<NSRect>?,
                          context: NSGraphicsContext?, hints: [NSImageRep.HintKey: Any]?) -> CGImage? {
        let dark = !template && NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let transform = (context ?? NSGraphicsContext.current)?.cgContext.ctm ?? .identity
        return frame.raster(dark: dark, scale: hypot(transform.a, transform.b) > 1 ? 2 : 1)
    }
    override func draw() -> Bool {
        guard let context = NSGraphicsContext.current,
              let image = cgImage(forProposedRect:nil, context:context, hints:nil) else { return false }
        context.cgContext.draw(image, in:.init(origin:.zero, size:size))
        return true
    }
}

final class TrayGraphic {
    private let columns: [StatusColumn]
    private let style: TrayStyle
    private let size: CGSize
    private let lock = NSLock()
    private var cache: [Int: CGImage] = [:]

    init(columns: [StatusColumn], style: TrayStyle) {
        self.columns = columns
        self.style = style
        size = CGSize(width: columns.reduce(0) { $0 + $1.layout.width }, height: TrayReadoutLayout.height)
    }

    func makeImage() -> NSImage {
        let image = NSImage(size:size)
        image.addRepresentation(StatusRepresentation(frame:self, size:size, template:style == .values))
        // The pixel cache below is keyed by appearance as well as resolution.
        image.cacheMode = .never
        image.isTemplate = style == .values
        return image
    }

    func raster(dark: Bool, scale: Int) -> CGImage? {
        let key = dark ? -scale : scale
        if let cached = lock.withLock({ cache[key] }) { return cached }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let bitmap = CGContext(data: nil, width: Int(size.width) * scale, height: Int(size.height) * scale,
                                     bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                     bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        bitmap.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: bitmap, flipped: false)
        var left: CGFloat = 0
        for column in columns {
            column.draw(left: left, style: style, dark: dark)
            left += column.layout.width
        }
        NSGraphicsContext.restoreGraphicsState()
        guard let frame = bitmap.makeImage() else { return nil }
        lock.withLock { cache[key] = frame }
        return frame
    }
}

final class TrayController: NSObject, NSMenuDelegate, NSPopoverDelegate {
    private let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var popover: NSPopover?
    private var panelRange = TrayRange.tenMinutes
    private let settingsMenu: NSMenu
    private let openDashboard: () -> Void
    var onSection: ((DashboardSection) -> Void)?
    private var latestSample: SystemSample?
    private var style = UserDefaults.standard.string(forKey: "menuBarStyle").flatMap(TrayStyle.init(rawValue:)) ?? .graphsAndValues
    private var selected: Set<TrayMetric>
    private var points: [TrayPoint] = []
    private var interval = 10.0
    private var visible: [TrayMetric] = []
    private var lastColumns: [StatusColumn]?
    // A template lets the system tint the finch for the actual menu bar backdrop,
    // which can differ from the appearance of the application's windows.
    private static let finch: NSImage = {
        let mark = NSImage(size: NSSize(width: 20, height: 20), flipped: true) { rect in
            PanelInk.drawBrand(in: rect)
            return true
        }
        mark.isTemplate = true
        return mark
    }()
    private var columnRanges: [(metric: TrayMetric, range: Range<CGFloat>)] = []
    private static let preference = "menuBarMetrics"

    init(settingsMenu: NSMenu, openDashboard: @escaping () -> Void) {
        self.settingsMenu = settingsMenu
        self.openDashboard = openDashboard
        selected = TrayMetric.selection(from: UserDefaults.standard.stringArray(forKey: Self.preference))
        super.init()
        visible = TrayMetric.allCases.filter { selected.contains($0) }
        if let button = status.button {
            button.title = ""
            button.imagePosition = .imageOnly
            button.imageScaling = .scaleNone
            button.target = self
            button.action = #selector(clicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.setAccessibilityHelp("Open live resources. Shift-click a metric for its dashboard. Control-click for options.")
        }
        refreshStatus()
    }

    func updateInterval(_ interval: Double) {
        guard self.interval != interval else { return }
        self.interval = interval
        if popover?.isShown == true { refreshPanel() }
    }

    func display(_ sample: SystemSample, interval: Double) {
        let point = TrayPoint(sample, cadence: interval)
        if let last = points.last, last.date >= point.date {
            points.removeAll { $0.date >= point.date }
        }
        points.append(point)
        trim(to: point.date)
        // Keep only the detail needed to open the panel instantly. In
        // particular, a visit to Processes must not pin its entire PID list.
        latestSample = sample.traySnapshot
        self.interval = interval
        refreshStatus()
        if popover?.isShown == true { refreshPanel() }
    }

    func seedHistory(_ samples: [SystemSample], interval: Double) {
        guard !samples.isEmpty else { return }
        // The engine can deliver the latest live sample before the startup read returns.
        // Keep that observation when both sources contain the same timestamp.
        let end = latestSample?.timestamp ?? Date()
        let beginning = end.addingTimeInterval(-600)
        var byTime: [Date: TrayPoint] = [:]
        for s in samples where s.timestamp >= beginning && s.timestamp <= end {
            byTime[s.timestamp] = TrayPoint(s)
        }
        for p in points where p.date >= beginning && p.date <= end { byTime[p.date] = p }
        points = byTime.values.sorted { $0.date < $1.date }
        trim(to: end)
        if latestSample == nil { self.interval = interval }
        refreshStatus()
        if popover?.isShown == true { refreshPanel() }
    }

    private func trim(to end: Date) {
        let cutoff = end.addingTimeInterval(-600)
        if let first = points.firstIndex(where: { $0.date >= cutoff }), first > 0 { points.removeFirst(first) }
        if points.count > 124 { points.removeFirst(points.count - 124) }
    }

    // At login the menu item needs no controller, views or backing layers.
    // Build them on demand, keeping just the chosen range after dismissal.
    private func makePopover() -> NSPopover {
        let popover = NSPopover()
        let panel = TrayPanel()
        panel.range = panelRange
        panel.onRange = { [weak self] range in
            self?.panelRange = range
            self?.refreshPanel()
        }
        popover.contentViewController = panel
        popover.delegate = self
        popover.behavior = .transient
        popover.animates = false
        panel.onDashboard = { [weak self] in
            guard let self else { return }
            self.popover?.performClose(nil)
            self.openDashboard()
        }
        panel.onSection = { [weak self] section in
            guard let self else { return }
            self.popover?.performClose(nil)
            if let onSection = self.onSection { onSection(section) }
            else { self.openDashboard() }
        }
        panel.onOptions = { [weak self] button in
            guard let self else { return }
            self.settingsMenu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.maxY), in: button)
        }
        self.popover = popover
        return popover
    }

    func popoverDidClose(_ notification: Notification) {
        guard let closed = notification.object as? NSPopover, closed === popover else { return }
        popover = nil
    }

    private func refreshPanel() {
        guard let popover, let panel = popover.contentViewController as? TrayPanel else { return }
        panel.refresh(points, sample: latestSample, interval: interval)
        let size = panel.preferredContentSize
        if size.width > 0 && size.height > 0 && size != popover.contentSize { popover.contentSize = size }
    }

    func metricsMenuItem() -> NSMenuItem {
        let item = NSMenuItem(title: "Menu Bar Readouts", action: nil, keyEquivalent: "")
        let menu = NSMenu()
        menu.delegate = self
        for metric in TrayMetric.allCases {
            let entry = NSMenuItem(title: metric.title, action: #selector(toggleMetric(_:)), keyEquivalent: "")
            entry.representedObject = metric.rawValue
            entry.target = self
            entry.state = selected.contains(metric) ? .on : .off
            entry.image = NSImage(systemSymbolName: metric.symbol, accessibilityDescription: nil)
            entry.toolTip = metric.help
            menu.addItem(entry)
        }
        menu.addItem(.separator())
        let styleItem = NSMenuItem(title: "Display Style", action: nil, keyEquivalent: "")
        let styles = NSMenu()
        styles.delegate = self
        for mode in TrayStyle.allCases {
            let entry = NSMenuItem(title: mode.title, action: #selector(changeStyle(_:)), keyEquivalent: "")
            entry.representedObject = mode.rawValue
            entry.target = self
            entry.state = style == mode ? .on : .off
            styles.addItem(entry)
        }
        styleItem.submenu = styles
        menu.addItem(styleItem)
        item.submenu = menu
        return item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        for item in menu.items {
            guard let name = item.representedObject as? String else { continue }
            if let metric = TrayMetric(rawValue: name) { item.state = selected.contains(metric) ? .on : .off }
            if let mode = TrayStyle(rawValue: name) { item.state = style == mode ? .on : .off }
        }
    }

    @objc private func toggleMetric(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String, let metric = TrayMetric(rawValue: name) else { return }
        if selected.contains(metric) { selected.remove(metric) } else { selected.insert(metric) }
        sender.state = selected.contains(metric) ? .on : .off
        visible = TrayMetric.allCases.filter { selected.contains($0) }
        UserDefaults.standard.set(visible.map(\.rawValue), forKey: Self.preference)
        lastColumns = nil
        refreshStatus()
    }

    @objc private func changeStyle(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String, let mode = TrayStyle(rawValue: name) else { return }
        style = mode
        UserDefaults.standard.set(mode.rawValue, forKey: "menuBarStyle")
        if let menu = sender.menu { menuNeedsUpdate(menu) }
        lastColumns = nil
        refreshStatus()
    }

    @objc private func clicked(_ button: NSStatusBarButton) {
        let event = NSApp.currentEvent
        // macOS can proxy a menu-bar click with empty event flags while a
        // physical modifier is held. Command is reserved for rearranging items.
        let modifiers = (event?.modifierFlags ?? []).union(NSEvent.modifierFlags)
        let menuClick = event?.type == .rightMouseUp || modifiers.contains(.control) || modifiers.contains(.option)
        if menuClick {
            popover?.performClose(nil)
            status.menu = settingsMenu
            button.performClick(nil)
            status.menu = nil
        } else if let event, event.type == .leftMouseUp, modifiers.contains(.shift),
                  let image = button.image {
            // The menu-bar host also synthesizes events at the button's center.
            // Map the pointer through this status window on its actual display.
            let pointer = button.window.map { window in
                button.convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
            }
            guard let pointer, button.bounds.contains(pointer) else {
                showPanel()
                return
            }
            let imageX = pointer.x - (button.bounds.midX - image.size.width / 2)
            if let hit = columnRanges.first(where: { $0.range.contains(imageX) }), let onSection {
                popover?.performClose(nil)
                onSection(hit.metric.section)
            } else {
                showPanel()
            }
        } else if popover?.isShown == true {
            popover?.performClose(nil)
        } else {
            showPanel()
        }
    }

    func showPanel() {
        guard let button = status.button else { return }
        let popover = self.popover ?? makePopover()
        refreshPanel()
        if !popover.isShown {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
        popover.contentViewController?.view.window?.makeKey()
    }

    private func refreshStatus() {
        guard let button = status.button else { return }
        if visible.isEmpty {
            // A finch-only status item needs no per-sample rendering or strings.
            guard lastColumns == nil else { return }
            lastColumns = []
            columnRanges = []
            button.image = Self.finch
            status.length = NSStatusItem.squareLength
            button.setAccessibilityLabel("F1NCH")
            button.toolTip = "F1NCH\nClick for live resources · Control-click for options"
            return
        }
        // Restored history contributes to graphs, never to current values.
        let current = latestSample == nil ? nil : points.last
        let mode = style
        let columns = visible.map { metric in
            let value = mode == .graphs ? "" : (current?.readout(metric, compact: true) ?? "—")
            return StatusColumn(metric: metric, value: value, points: points, interval: interval, style: mode)
        }
        if lastColumns != columns {
            lastColumns = columns
            var width: CGFloat = 0
            columnRanges = columns.map { column in
                let left = width
                width += column.layout.width
                return (column.metric, left..<width)
            }
            if status.length != width + 8 { status.length = width + 8 }
            button.image = TrayGraphic(columns: columns, style: mode).makeImage()
        }
        let lines = visible.map { metric -> String in
            let reading = current?.readout(metric, compact: false) ?? "—"
            let label = metric.title + " " + (reading == "—" ? "unavailable" : reading)
            if metric == .ram, let memory = latestSample?.memoryBreakdown {
                func gib(_ bytes: UInt64) -> String { String(format: "%.1f GiB", Double(bytes) / 1_073_741_824) }
                return label + " (" + gib(memory.used) + " used of " + gib(memory.total) + ", " + gib(memory.remaining) + " remaining)"
            }
            return label
        }
        var information = ["F1NCH"] + lines
        let label = information.joined(separator: ", ")
        if button.accessibilityLabel() != label { button.setAccessibilityLabel(label) }
        if mode != .values, let first = points.first, let last = points.last, first.date < last.date {
            information.append("Trend · " + TrayFormat.duration(last.date.timeIntervalSince(first.date)))
            if visible.contains(.disk) || visible.contains(.network) {
                information.append("I/O plots scale to their recent peak")
            }
        }
        if let scale = columns.first(where: { $0.metric == .power })?.powerScale {
            information.append("Power scale 0–" + String(Int(scale)) + " W")
        }
        if mode != .values && (selected.contains(.cpuTemp) || selected.contains(.gpuTemp)) {
            information.append("Temperature scale 0–" + String(Int(TrayMetric.processorTemperatures.upperBound)) + " °C")
        }
        information.append("Click for live resources · Shift-click a metric for details · Control-click for options")
        let tip = information.joined(separator: "\n")
        if button.toolTip != tip { button.toolTip = tip }
    }
}

extension SystemSample {
    var traySnapshot: SystemSample {
        var snapshot = self
        snapshot.processes = []
        snapshot.detail?.cores = []
        snapshot.detail?.interfaces = []
        snapshot.detail?.hardwareSensors = nil
        return snapshot
    }
}
