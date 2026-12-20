import AppKit

enum ScopeMetric {
    case cpu, gpu, memory, user, system, used, wired, compressed, read, write, receive, send, cpuTemp, gpuTemp, watts
    var name: String {
        switch self {
        case .cpu, .cpuTemp: return "CPU"
        case .gpu, .gpuTemp: return "GPU"
        case .memory: return "RAM"
        case .user: return "User"
        case .system: return "System"
        case .used: return "Used"
        case .wired: return "Wired"
        case .compressed: return "Compressed"
        case .read: return "Read"
        case .write: return "Write"
        case .receive: return "Download"
        case .send: return "Upload"
        case .watts: return "System"
        }
    }
    var color: NSColor {
        switch self {
        case .cpu, .user, .used, .read, .receive, .cpuTemp, .watts: return PanelInk.amber
        case .gpu, .compressed, .gpuTemp: return PanelInk.blue
        case .memory, .system, .wired, .write, .send: return PanelInk.cyan
        }
    }
    func value(_ s: SystemSample) -> Double? {
        switch self {
        case .cpu: return s.cpuPercent
        case .gpu: return s.gpuPercent
        case .memory: return PanelValue.used(s)
        case .user: return s.detail?.cpuUserPercent
        case .system: return s.detail?.cpuSystemPercent
        case .used: return s.memoryUsedBytes.map { Double($0) }
        case .wired: return s.detail?.wiredBytes.map { Double($0) }
        case .compressed: return s.detail?.compressedBytes.map { Double($0) }
        case .read: return s.diskReadBytesPerSecond
        case .write: return s.diskWriteBytesPerSecond
        case .receive: return s.networkInBytesPerSecond
        case .send: return s.networkOutBytesPerSecond
        case .cpuTemp: return s.detail?.cpuTemperatureCelsius
        case .gpuTemp: return s.detail?.gpuTemperatureCelsius
        case .watts: return s.detail?.systemPowerWatts
        }
    }
}

enum ScopeKind {
    case utilization, disk, network, cpu, ram, temperature, power
    var title: String {
        switch self {
        case .utilization: return "Resource utilization"
        case .disk: return "Disk throughput"
        case .network: return "Network throughput"
        case .cpu: return "CPU time & GPU activity"
        case .ram: return "Memory allocation"
        case .temperature: return "Sensor temperatures"
        case .power: return "System power"
        }
    }
    var traces: [ScopeMetric] {
        switch self {
        case .utilization: return [.cpu, .gpu, .memory]
        case .disk: return [.read, .write]
        case .network: return [.receive, .send]
        case .cpu: return [.user, .system, .gpu]
        case .ram: return [.used, .wired, .compressed]
        case .temperature: return [.cpuTemp, .gpuTemp]
        case .power: return [.watts]
        }
    }
    func format(_ v: Double?) -> String {
        switch self {
        case .utilization, .cpu: return PanelValue.percent(v)
        case .disk, .network: return PanelValue.rate(v)
        case .ram: return v.map { PanelValue.scaled($0, suffix: "") } ?? "—"
        case .temperature: return PanelValue.units(v, " °C", 1)
        case .power: return PanelValue.units(v, " W", 1)
        }
    }
    func maximum(_ v: Double, sample: SystemSample?) -> Double {
        switch self {
        case .utilization, .cpu: return 100
        case .ram: return max(1, Double(sample?.memoryTotalBytes ?? 1))
        case .disk, .network: return pow(2, ceil(log2(max(2, v))))
        case .temperature: return max(40, ceil(v / 20) * 20)
        case .power: return max(20, ceil(v / 20) * 20)
        }
    }
    var isPercent: Bool { self == .utilization || self == .cpu }
}

struct ScopeTimeline {
    let points: [SystemSample]
    let start: Date
    let end: Date
    let fraction: [CGFloat]
    let join: [Bool]
    let tolerance: [TimeInterval]
    let interval: TimeInterval
    let range: TimeInterval

    init(points: [SystemSample], end: Date, range: TimeInterval, interval: TimeInterval) {
        self.interval = interval
        self.range = range
        let since = end.addingTimeInterval(-range)
        let visible = points.filter { $0.timestamp >= since && $0.timestamp <= end }
        self.points = visible
        self.end = end
        let start = max(since, min(visible.first?.timestamp ?? end, end.addingTimeInterval(-max(10, interval * 3))))
        self.start = start
        let duration = max(1, end.timeIntervalSince(start))
        fraction = visible.map { $0.timestamp.timeIntervalSince(start) / duration }
        var gaps = [TimeInterval]()
        for i in visible.indices {
            if visible[i].isMinuteAverage { gaps.append(95); continue }
            var delta: TimeInterval?
            for j in [i - 1, i + 1] where visible.indices.contains(j) && !visible[j].isMinuteAverage {
                let d = abs(visible[j].timestamp.timeIntervalSince(visible[i].timestamp))
                if d > 0, d < 13 { delta = min(delta ?? d, d) }
            }
            gaps.append(max(2.5, min(26, 2.5 * (delta ?? interval))))
        }
        tolerance = gaps
        join = visible.indices.map { i in
            guard i > 0 else { return false }
            let s = visible[i]
            if !s.isMinuteAverage, s.cpuPercent == nil, s.diskReadBytesPerSecond == nil, s.networkInBytesPerSecond == nil { return false }
            return s.timestamp.timeIntervalSince(visible[i-1].timestamp) <= max(gaps[i-1], gaps[i])
        }
    }
    func nearest(_ ratio: CGFloat) -> Int? {
        guard !fraction.isEmpty else { return nil }
        var lo = 0, hi = fraction.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if fraction[mid] < ratio { lo = mid + 1 } else { hi = mid }
        }
        if lo == 0 { return 0 }
        if lo == fraction.count || ratio - fraction[lo-1] < fraction[lo] - ratio { return lo - 1 }
        return lo
    }
}

private struct ScopeTrace {
    let metric: ScopeMetric
    let values: [Double?]
    let peak: Double?
    let path = NSBezierPath()
    let dots = NSBezierPath()
}

final class ScopePanel: PanelView {
    let kind: ScopeKind
    private let title: NSTextField
    private var timeline: ScopeTimeline?
    private var traces: [ScopeTrace] = []
    private var ceiling: Double = 100
    private var pathSize: NSSize = .zero
    private var hoverX: CGFloat?
    private var pinnedDate: Date?
    private var tracking: NSTrackingArea?

    init(_ kind: ScopeKind) {
        self.kind = kind
        title = PanelInk.text(kind.title, size: 15, weight: .semibold, tone: PanelInk.paper)
        super.init(PanelInk.plot, corners: 8)
        addSubview(title)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(kind.title + " history")
        setAccessibilityHelp("Click a sample or use the arrow keys to inspect chart history. Escape clears the selection.")
        focusRingType = .exterior
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        title.frame = NSRect(x: 14, y: 10, width: bounds.width - (bounds.width >= 380 ? 150 : 28), height: 22)
        if pathSize != bounds.size { needsDisplay = true }
    }
    private var plot: NSRect {
        let left: CGFloat = kind.isPercent ? 43 : 77
        return NSRect(x: left, y: 57, width: max(1, bounds.width - left - 16), height: max(1, bounds.height - 79))
    }
    func update(_ full: ScopeTimeline) {
        let metrics = kind.traces
        // Older installations have no persisted detail sensors. Show the available
        // history for this instrument instead of compressing it against the far edge.
        let first = full.points.firstIndex { s in metrics.contains(where: { $0.value(s) != nil }) } ?? 0
        let time = first > 0
            ? ScopeTimeline(points: Array(full.points[first...]), end: full.end, range: full.range, interval: full.interval)
            : full
        timeline = time
        if let date = pinnedDate, date < time.start || date > time.end { pinnedDate = nil }
        traces = kind.traces.map { metric in
            let values = time.points.map { p -> Double? in
                guard let v = metric.value(p), v.isFinite else { return nil }
                return v
            }
            return ScopeTrace(metric: metric, values: values, peak: values.compactMap { $0 }.max())
        }
        ceiling = kind.maximum(traces.compactMap(\.peak).max() ?? 0, sample: time.points.last)
        updateAccessibility()
        pathSize = .zero
        needsDisplay = true
    }
    private func updateAccessibility() {
        let info = traces.map { "\($0.metric.name) current \(kind.format($0.values.last ?? nil)), peak \(kind.format($0.peak))" }
        var parts = info
        if let pinnedDate, let time = timeline, let i = time.nearest(ratio(for:pinnedDate,in:time)) {
            let available = abs(time.points[i].timestamp.timeIntervalSince(pinnedDate)) <= time.tolerance[i]/2
            let values = available ? traces.map { "\($0.metric.name) \(kind.format($0.values[i]))" }.joined(separator:", ") : "No sample"
            parts.append("Selected at " + PanelValue.clock.string(from:available ? time.points[i].timestamp : pinnedDate) + ", " + values)
        }
        setAccessibilityValue(parts.joined(separator:". "))
    }
    private func ratio(for date: Date, in time: ScopeTimeline) -> CGFloat {
        date.timeIntervalSince(time.start) / max(1,time.end.timeIntervalSince(time.start))
    }
    private func selectPoint(_ date: Date?) {
        pinnedDate = date
        hoverX = nil
        updateAccessibility()
        NSAccessibility.post(element:self,notification:.valueChanged)
        needsDisplay = true
    }
    override var acceptsFirstResponder: Bool { true }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { NSBezierPath(roundedRect:bounds,xRadius:8,yRadius:8).fill() }
    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(plot,cursor:.crosshair)
    }
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from:nil)
        guard plot.contains(point), let time = timeline, !time.points.isEmpty else { return }
        window?.makeFirstResponder(self)
        let fraction = (point.x-plot.minX)/plot.width
        selectPoint(time.start.addingTimeInterval(fraction*time.end.timeIntervalSince(time.start)))
    }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { selectPoint(nil); return }
        guard [123,124].contains(event.keyCode), let time = timeline, !time.points.isEmpty else {
            super.keyDown(with:event)
            return
        }
        let nearest = pinnedDate.flatMap { time.nearest(ratio(for:$0,in:time)) }
        let direction = event.keyCode == 123 ? -1 : 1
        let index = nearest.map { max(0,min(time.points.count-1,$0+direction)) } ?? (time.points.count-1)
        selectPoint(time.points[index].timestamp)
    }
    private func rebuildPaths() {
        pathSize = bounds.size
        guard let time = timeline else { return }
        let p = plot
        for trace in traces {
            trace.path.removeAllPoints()
            trace.dots.removeAllPoints()
            trace.path.lineWidth = bounds.width >= 520 ? 1.8 : 1.5
            trace.path.lineJoinStyle = .round
            var last: CGPoint?
            var length = 0
            func isolated(_ size: CGFloat = 3) {
                guard let last else { return }
                trace.dots.appendOval(in: NSRect(x: last.x-size/2, y: last.y-size/2, width: size, height: size))
            }
            for (i, v) in trace.values.enumerated() {
                guard let v else {
                    if length == 1 { isolated() }
                    length = 0; last = nil
                    continue
                }
                let xy = CGPoint(x: p.minX + time.fraction[i] * p.width, y: p.maxY - min(1, max(0, v / ceiling)) * p.height)
                if last != nil && time.join[i] { trace.path.line(to: xy); length += 1 }
                else {
                    if length == 1 { isolated() }
                    trace.path.move(to: xy); length = 1
                }
                last = xy
            }
            if last != nil { isolated(4.5) }
        }
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let a = NSTrackingArea(rect: bounds, options: [.inVisibleRect, .mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow], owner: self)
        addTrackingArea(a)
        tracking = a
    }
    override func mouseMoved(with event: NSEvent) {
        guard pinnedDate == nil else { return }
        let q = convert(event.locationInWindow, from: nil)
        hoverX = plot.contains(q) ? q.x : nil
        needsDisplay = true
    }
    override func mouseExited(with event: NSEvent) { hoverX = nil; needsDisplay = true }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if pathSize != bounds.size { rebuildPaths() }
        let p = plot
        if bounds.width >= 380 {
            let hint = pinnedDate == nil ? "Click to inspect" : "← →   ·   Esc"
            PanelInk.field(hint,in:NSRect(x:bounds.width-135,y:13,width:120,height:16),
                           color:PanelInk.axis,size:10.5,mono:false,alignment:.right)
        }
        let narrow = bounds.width < 550
        // Header values double as a color key for each trace.
        let metrics = kind.traces
        let maxCell: CGFloat = kind == .network ? 170 : (narrow ? 126 : 164)
        let cell = min(maxCell, (bounds.width - 28) / CGFloat(metrics.count))
        for (i, metric) in metrics.enumerated() {
            let x = 14 + CGFloat(i) * cell
            metric.color.setFill()
            NSBezierPath(rect: NSRect(x: x, y: 39, width: 9, height: 3)).fill()
            let value = traces.indices.contains(i) ? kind.format(traces[i].values.last ?? nil) : "—"
            let shortName = narrow && metric == .compressed ? "Comp." : metric.name
            let label = shortName + " " + value
            PanelInk.field(label, in: .init(x: x+13, y: 33, width: cell-16, height: 16), color: PanelInk.axis, size: narrow ? 10 : 11)
        }
        let grid = NSBezierPath()
        let levels: [CGFloat] = p.height >= 98 ? [0, 0.25, 0.5, 0.75, 1] : [0, 0.5, 1]
        for amount in levels {
            let y = p.maxY - amount * p.height
            grid.move(to: .init(x: p.minX, y: y)); grid.line(to: .init(x: p.maxX, y: y))
            if amount == 0 || amount == 1 || (amount == 0.5 && p.height >= 70) {
                let tick = kind.isPercent ? PanelValue.n(100*amount, 0)+"%" : kind.format(ceiling*amount)
                PanelInk.field(tick, in: .init(x: 1, y: y - 6, width: p.minX-7, height: 14), color: PanelInk.axis, size: 9.5, alignment: .right)
            }
        }
        for i in 0...4 {
            let x = p.minX + CGFloat(i)/4*p.width
            grid.move(to: .init(x: x, y: p.minY)); grid.line(to: .init(x: x, y: p.maxY))
        }
        PanelInk.grid.setStroke(); grid.lineWidth = 0.8; grid.stroke()
        if let time = timeline {
            let duration = time.end.timeIntervalSince(time.start)
            let formatter = duration > 1200 ? PanelValue.shortClock : PanelValue.clock
            for i in [0, 2, 4] {
                let fraction = CGFloat(i)/4
                let s = formatter.string(from: time.start.addingTimeInterval(fraction*duration))
                let anchor = i == 0 ? 0.0 : i == 4 ? 1.0 : 0.5
                let x = p.minX + fraction*p.width - 69*anchor
                PanelInk.field(s, in: .init(x: x, y: p.maxY+4, width: 69, height: 15), color: PanelInk.axis, size: 9.5,
                               alignment: i == 0 ? .left : (i == 4 ? .right : .center))
            }
        }
        for trace in traces {
            trace.metric.color.setStroke(); trace.path.stroke()
            trace.metric.color.setFill(); trace.dots.fill()
        }
        if traces.allSatisfy({ $0.peak == nil }) {
            PanelInk.field(timeline == nil ? "Awaiting readings" : "No readings in this range", in: .init(x: p.minX, y: p.midY-6, width: p.width, height: 16),
                           color: PanelInk.axis, size: 11, alignment: .center)
        }
        if let time = timeline {
            let x = pinnedDate.map { p.minX+ratio(for:$0,in:time)*p.width } ?? hoverX
            if let x { drawCursor(x,time:time,plot:p) }
        }
    }
    private func drawCursor(_ cursor: CGFloat, time: ScopeTimeline, plot p: NSRect) {
        let ratio = (cursor - p.minX) / p.width
        guard let i = time.nearest(ratio) else { return }
        let when = time.start.addingTimeInterval(ratio * time.end.timeIntervalSince(time.start))
        let s = time.points[i]
        let available = abs(s.timestamp.timeIntervalSince(when)) <= time.tolerance[i]/2
        let x = available ? p.minX + time.fraction[i]*p.width : cursor
        let line = NSBezierPath()
        line.move(to: .init(x: x, y: p.minY)); line.line(to: .init(x: x, y: p.maxY))
        PanelInk.paper.setStroke(); line.lineWidth = 0.8; line.stroke()
        let w: CGFloat = min(172,p.width)
        let box = NSRect(x: x+w+8 < p.maxX ? x+6 : max(p.minX, x-w-6), y: p.minY,
                         width: w, height: CGFloat(22 + (available ? traces.count : 1)*14))
        PanelInk.paper.setFill(); NSBezierPath(roundedRect:box,xRadius:5,yRadius:5).fill()
        let label = PanelValue.clock.string(from: available ? s.timestamp : when) + (available && s.isMinuteAverage ? " · 1m mean" : "")
        PanelInk.field(label, in: .init(x: box.minX+7,y: box.minY+3,width: w-14,height: 15),color: PanelInk.muted,size: 10)
        let rows = available ? traces.map { ($0.metric.name, kind.format($0.values[i])) } : [("No sample", "")]
        for (j, row) in rows.enumerated() {
            let area = NSRect(x: box.minX+7, y: box.minY+19+CGFloat(j*14), width: w-14, height: 15)
            let labelWidth = min(73,area.width*0.47)
            PanelInk.field(row.0, in: NSRect(x:area.minX,y:area.minY,width:labelWidth,height:area.height), color: PanelInk.ink, size: 10)
            PanelInk.field(row.1, in: NSRect(x:area.minX+labelWidth+3,y:area.minY,width:area.width-labelWidth-3,height:area.height),
                           color: PanelInk.ink, size: 10, weight: .medium, alignment: .right)
        }
    }
}
