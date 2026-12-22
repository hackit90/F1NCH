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
        case .cpu, .user, .wired, .read, .receive, .cpuTemp: return PanelInk.cyan
        case .gpu, .compressed, .gpuTemp: return PanelInk.blue
        case .memory, .system, .used, .write, .send, .watts: return PanelInk.amber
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
        // Engine snapshots are time ordered and usually already in range.
        let visible: [SystemSample]
        if let first = points.first, let last = points.last, first.timestamp >= since, last.timestamp <= end {
            visible = points
        } else {
            visible = points.filter { $0.timestamp >= since && $0.timestamp <= end }
        }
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
                if d > 0 && (d < 13 || (29...32).contains(d)) { delta = min(delta ?? d, d) }
            }
            gaps.append(max(2.5, min(45, 2.5 * (delta ?? interval))))
        }
        tolerance = gaps
        join = visible.indices.map { i in
            guard i > 0 else { return false }
            let s = visible[i]
            if !s.isMinuteAverage, s.cpuPercent == nil, s.diskReadBytesPerSecond == nil, s.networkInBytesPerSecond == nil { return false }
            return s.timestamp.timeIntervalSince(visible[i-1].timestamp) <= max(gaps[i-1], gaps[i])
        }
    }
    func point(at date: Date) -> SystemSample? {
        let ratio = date.timeIntervalSince(start) / max(1, end.timeIntervalSince(start))
        guard let i = nearest(ratio), points[i].timestamp == date else { return nil }
        return points[i]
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
    let peakIndex: Int?
    let path = NSBezierPath()
    let dots = NSBezierPath()
    let area = NSBezierPath()
}

final class ScopePanel: PanelView {
    let kind: ScopeKind
    private let title: NSTextField
    private var timeline: ScopeTimeline?
    private var traces: [ScopeTrace] = []
    private var ceiling: Double = 100
    private var pathSize: NSSize = .zero
    var hasData: Bool { traces.contains { $0.peak != nil } }
    private struct Inspection: Equatable {
        let x: CGFloat
        let timestamp: Date
        // A point in a sampling gap has a time but no measurement.
        let index: Int?
    }
    var onInspection: ((Date?, Bool) -> Void)?
    var peaks: [HistoryPeak] {
        guard let time = timeline else { return [] }
        return traces.compactMap { trace in
            guard let peak = trace.peak, let index = trace.peakIndex else { return nil }
            let sample = time.points[index]
            return HistoryPeak(metric: trace.metric, magnitude: peak, value: kind.format(peak), date: sample.timestamp,
                               fraction: time.fraction[index], minute: sample.isMinuteAverage)
        }
    }
    private var hoverX: CGFloat?
    private var pinnedDate: Date?
    private var focusedMetric: ScopeMetric?
    private var draggingCursor = false
    private var legendWidth: CGFloat {
        min(kind == .network || kind == .disk ? 187 : 160, (bounds.width - 28)/CGFloat(kind.traces.count))
    }
    private func legendFrame(_ index: Int) -> NSRect {
        .init(x:14+CGFloat(index)*legendWidth, y:33, width:legendWidth-5, height:21)
    }
    private var tracking: NSTrackingArea?

    init(_ kind: ScopeKind) {
        self.kind = kind
        title = PanelInk.text(kind.title, size: 15, weight: .semibold, tone: PanelInk.white)
        super.init(PanelInk.plot, corners: 14)
        addSubview(title)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(kind.title + " history")
        setAccessibilityHelp("Click a legend or press a number to isolate a line. Click or drag to pin a sample. Arrow keys step through history. Home and End jump to the first and last samples. Escape clears the selection.")
        if kind.traces.count > 1 {
            setAccessibilityCustomActions(kind.traces.map { metric in
                NSAccessibilityCustomAction(name: "Toggle focus on " + metric.name) { [weak self] in
                    self?.toggleFocus(metric) ?? false
                }
            })
        }
        focusRingType = .exterior
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        title.frame = NSRect(x: 14, y: 10, width: max(1, bounds.width - (bounds.width >= 520 ? 240 : 146)), height: 22)
        if pathSize != bounds.size { needsDisplay = true }
    }
    private var plot: NSRect {
        let left: CGFloat = kind.isPercent ? 48 : 82
        return NSRect(x: left, y: 63, width: max(1, bounds.width - left - 20), height: max(1, bounds.height - 91))
    }
    func discardHistory() {
        guard timeline != nil else { return }
        timeline = nil
        traces.removeAll()
        pinnedDate = nil
        hoverX = nil
        pathSize = .zero
        setAccessibilityValue(nil)
        needsDisplay = true
    }
    func update(_ full: ScopeTimeline) {
        let metrics = kind.traces
        // All charts share one time scale, including spans with missing data.
        let time = full
        timeline = time
        if let date = pinnedDate, date < time.start || date > time.end { pinnedDate = nil }
        let previousAvailability = hasData
        traces = metrics.map { metric in
            var high = -Double.infinity
            var index: Int?
            let values = time.points.enumerated().map { i, p -> Double? in
                guard let v = metric.value(p), v.isFinite else { return nil }
                if v >= high { high = v; index = i }
                return v
            }
            return ScopeTrace(metric: metric, values: values, peak: index.map { _ in high }, peakIndex: index)
        }
        if previousAvailability != hasData { window?.invalidateCursorRects(for: self) }
        if !hasData { pinnedDate = nil; hoverX = nil }
        if !traces.contains(where: { $0.metric == focusedMetric && $0.peak != nil }) { focusedMetric = nil }
        updateScale()
        updateAccessibility()
        pathSize = .zero
        needsDisplay = true
    }
    private func updateScale() {
        let high = traces.lazy.filter { self.focusedMetric == nil || self.focusedMetric == $0.metric }
            .compactMap(\.peak).max() ?? 0
        ceiling = kind.maximum(high, sample: timeline?.points.last)
        pathSize = .zero
    }
    @discardableResult
    private func toggleFocus(_ metric: ScopeMetric) -> Bool {
        guard traces.count > 1, traces.contains(where: { $0.metric == metric && $0.peak != nil }) else { return false }
        window?.makeFirstResponder(self)
        focusedMetric = focusedMetric == metric ? nil : metric
        updateScale()
        updateAccessibility()
        NSAccessibility.post(element:self, notification:.valueChanged)
        needsDisplay = true
        return true
    }
    func reveal(_ metric: ScopeMetric) {
        if let focus = focusedMetric, focus != metric { toggleFocus(focus) }
    }
    private var inspection: Inspection? {
        guard let time = timeline else { return nil }
        let p = plot
        let x = pinnedDate.map { p.minX + ratio(for: $0, in: time)*p.width } ?? hoverX
        guard let x, x >= p.minX, x <= p.maxX else { return nil }
        let fraction = (x-p.minX)/p.width
        guard let i = time.nearest(fraction) else { return nil }
        let sample = time.points[i]
        let when = pinnedDate ?? time.start.addingTimeInterval(fraction*time.end.timeIntervalSince(time.start))
        let tolerance = pinnedDate == nil ? time.tolerance[i]/2 : 0
        if abs(sample.timestamp.timeIntervalSince(when)) > tolerance {
            return Inspection(x: x, timestamp: when, index: nil)
        }
        return Inspection(x: p.minX + time.fraction[i]*p.width, timestamp: sample.timestamp, index: i)
    }

    private func updateAccessibility() {
        var parts = traces.map { "\($0.metric.name) current \(kind.format($0.values.last ?? nil)), peak \(kind.format($0.peak))" }
        if let focusedMetric { parts.append("Focused on " + focusedMetric.name) }
        if pinnedDate != nil, let selected = inspection {
            let values = selected.index.map { i in
                let kindOfSample = timeline?.points[i].isMinuteAverage == true ? "one-minute average, " : ""
                return kindOfSample + traces.map { "\($0.metric.name) \(kind.format($0.values[i]))" }.joined(separator:", ")
            } ?? "No sample"
            parts.append("Selected at " + PanelValue.clock.string(from: selected.timestamp) + ", " + values)
        }
        setAccessibilityValue(parts.joined(separator:". "))
    }
    private func ratio(for date: Date, in time: ScopeTimeline) -> CGFloat {
        date.timeIntervalSince(time.start) / max(1,time.end.timeIntervalSince(time.start))
    }
    func follow(_ date: Date?, pinned: Bool) {
        let previous = inspection, wasPinned = pinnedDate != nil
        pinnedDate = pinned ? date : nil
        hoverX = !pinned ? date.flatMap { date in
            timeline.map { plot.minX + ratio(for:date, in:$0)*plot.width }
        } : nil
        if wasPinned || pinned { updateAccessibility() }
        if previous != inspection || wasPinned != pinned { needsDisplay = true }
    }
    func pin(_ date: Date) {
        window?.makeFirstResponder(self)
        selectPoint(date)
    }
    private func selectPoint(_ date: Date?) {
        // Snap fresh input exactly once, before testing for a redundant move.
        // A pinned gap must stay a gap even if minute means later move closer.
        var next: Date?
        if let date, let time = timeline, date >= time.start, date <= time.end,
           let i = time.nearest(ratio(for:date,in:time)) {
            let sample = time.points[i].timestamp
            next = abs(sample.timeIntervalSince(date)) <= time.tolerance[i]/2 ? sample : date
        }
        guard pinnedDate != next || hoverX != nil else { return }
        hoverX = nil
        pinnedDate = next
        onInspection?(pinnedDate, pinnedDate != nil)
        updateAccessibility()
        NSAccessibility.post(element:self,notification:.valueChanged)
        needsDisplay = true
    }
    override var acceptsFirstResponder: Bool { true }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { NSBezierPath(roundedRect:bounds,xRadius:14,yRadius:14).fill() }
    override func resetCursorRects() {
        super.resetCursorRects()
        if hasData { addCursorRect(plot,cursor:.crosshair) }
        if traces.count > 1 {
            for i in traces.indices where traces[i].peak != nil { addCursorRect(legendFrame(i), cursor:.pointingHand) }
        }
    }
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from:nil)
        draggingCursor = false
        for i in traces.indices where legendFrame(i).contains(point) {
            toggleFocus(traces[i].metric)
            return
        }
        guard hasData, plot.contains(point), let time = timeline, !time.points.isEmpty else { return }
        window?.makeFirstResponder(self)
        draggingCursor = true
        let fraction = (point.x-plot.minX)/plot.width
        selectPoint(time.start.addingTimeInterval(fraction*time.end.timeIntervalSince(time.start)))
    }
    override func mouseDragged(with event: NSEvent) {
        guard draggingCursor, pinnedDate != nil, let time = timeline else { return }
        let x = convert(event.locationInWindow, from: nil).x
        let fraction = min(1, max(0, (x-plot.minX)/plot.width))
        selectPoint(time.start.addingTimeInterval(fraction*time.end.timeIntervalSince(time.start)))
    }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            if pinnedDate != nil { selectPoint(nil) }
            else if let focusedMetric { toggleFocus(focusedMetric) }
            return
        }
        if event.modifierFlags.intersection([.command,.control,.option]).isEmpty,
           let key = event.charactersIgnoringModifiers.flatMap(Int.init), (1...3).contains(key),
           traces.indices.contains(key-1), toggleFocus(traces[key-1].metric) { return }
        guard hasData, [115,119,123,124].contains(event.keyCode), let time = timeline, !time.points.isEmpty else {
            super.keyDown(with:event)
            return
        }
        if event.keyCode == 115 { selectPoint(time.points.first?.timestamp); return }
        if event.keyCode == 119 { selectPoint(time.points.last?.timestamp); return }
        let direction = event.keyCode == 123 ? -1 : 1
        var index = time.points.count-1
        if let date = pinnedDate, let nearest = time.nearest(ratio(for:date,in:time)) {
            // From a gap the nearest point may already be on the requested side.
            let offset = time.points[nearest].timestamp.timeIntervalSince(date)
            index = offset * Double(direction) > 0 ? nearest : nearest + direction
        }
        selectPoint(time.points[max(0,min(time.points.count-1,index))].timestamp)
    }
    private func rebuildPaths() {
        pathSize = bounds.size
        guard let time = timeline else { return }
        let p = plot
        for trace in traces where focusedMetric == nil || focusedMetric == trace.metric {
            trace.path.removeAllPoints()
            trace.dots.removeAllPoints()
            trace.area.removeAllPoints()
            trace.path.lineWidth = bounds.width >= 520 ? 2 : 1.7
            trace.path.lineJoinStyle = .round
            trace.path.lineCapStyle = .round
            var last: CGPoint?
            var length = 0
            // Close each contiguous run separately so both line and fill respect sleep gaps.
            func finish(latest: Bool = false) {
                guard let point = last else { return }
                trace.area.line(to: .init(x: point.x, y: p.maxY))
                trace.area.close()
                if length == 1 || latest {
                    let r: CGFloat = latest ? 2.6 : 1.8
                    trace.dots.appendOval(in: .init(x: point.x-r, y: point.y-r, width: r*2, height: r*2))
                }
                length = 0
                last = nil
            }
            for (i, v) in trace.values.enumerated() {
                guard let v else { finish(); continue }
                let xy = CGPoint(x: p.minX + time.fraction[i] * p.width, y: p.maxY - min(1, max(0, v / ceiling)) * p.height)
                if last == nil || !time.join[i] {
                    finish()
                    trace.path.move(to: xy)
                    trace.area.move(to: .init(x: xy.x, y: p.maxY))
                } else {
                    trace.path.line(to: xy)
                }
                trace.area.line(to: xy)
                length += 1
                last = xy
            }
            finish(latest: true)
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
        guard hasData, pinnedDate == nil else { return }
        let q = convert(event.locationInWindow, from: nil)
        let next = plot.contains(q) ? q.x : nil
        guard next != hoverX else { return }
        let previous = inspection
        hoverX = next
        if previous != inspection {
            needsDisplay = true
            onInspection?(inspection?.timestamp, false)
        }
    }
    override func mouseExited(with event: NSEvent) {
        guard hoverX != nil else { return }
        hoverX = nil
        onInspection?(nil, false)
        needsDisplay = true
    }
    private func drawHeader(_ selected: Inspection?, differentiated: Bool) {
        let narrow = bounds.width < 520
        let hint: String
        if let selected {
            var stamp = PanelValue.clock.string(from: selected.timestamp)
            if let i = selected.index {
                if timeline?.points[i].isMinuteAverage == true { stamp += narrow ? " · 1m" : " · 1m avg" }
            } else {
                stamp += narrow ? " · Gap" : " · No sample"
            }
            if pinnedDate != nil { stamp += narrow ? " · Esc" : " · Esc to clear" }
            hint = stamp
        } else if let focusedMetric {
            hint = narrow ? "Solo · " + focusedMetric.name : "Solo · " + focusedMetric.name + "   /   Esc to reset"
        } else if hasData {
            hint = narrow ? "" : (traces.count > 1 ? "Click a label to isolate its trend" : "Hover to inspect  ·  Click to pin")
        } else { hint = "" }
        let right: CGFloat = narrow ? 124 : 216
        PanelInk.field(hint, in: .init(x: bounds.width-right-16, y: 13, width: right, height: 16),
                       color: selected == nil ? PanelInk.axis : PanelInk.white, size: 11, mono: false, alignment: .right)

        // Keep the values outside of the plot. Moving the cursor never obscures a trace.
        let metrics = kind.traces
        let cell = legendWidth
        for (i, metric) in metrics.enumerated() {
            let frame = legendFrame(i)
            let x = frame.minX + 7
            let active = focusedMetric == nil || focusedMetric == metric
            let color = active ? metric.color : PanelInk.axis
            let chip = NSBezierPath(roundedRect:frame, xRadius:6, yRadius:6)
            color.withAlphaComponent(focusedMetric == metric ? 0.16 : (active ? 0.065 : 0.03)).setFill()
            chip.fill()
            if focusedMetric == metric { color.setStroke(); chip.stroke() }
            let swatch = NSBezierPath()
            swatch.move(to: .init(x: x, y: 43))
            swatch.line(to: .init(x: x+11, y: 43))
            swatch.lineWidth = 2.5
            swatch.lineCapStyle = .round
            setPattern(swatch, index: i, differentiated: differentiated)
            color.setStroke()
            swatch.stroke()

            var reading: Double?
            if traces.indices.contains(i) {
                if let selected { reading = selected.index.flatMap { traces[i].values[$0] } }
                else { reading = traces[i].values.last ?? nil }
            }
            let name: String
            switch metric {
            case .compressed where cell < 153: name = "Comp."
            case .receive where cell < 175: name = "Down"
            case .send where cell < 175: name = "Up"
            default: name = metric.name
            }
            let label = name + " " + kind.format(reading)
            let font = PanelInk.fittedFont(label, width: cell-35, size: narrow ? 11.5 : 12, minimum: 10, mono: false,
                                           weight: .semibold)
            PanelInk.field(label, in: .init(x: x+16, y: 35, width: cell-34, height: 17), color: color,
                           size: font.pointSize, mono: false, weight: .semibold)
        }
    }

    private func setPattern(_ path: NSBezierPath, index: Int, differentiated: Bool) {
        let pattern: [CGFloat] = !differentiated || index == 0 ? [] : (index == 1 ? [4, 4] : [0.5, 4])
        path.setLineDash(pattern, count: pattern.count, phase: 0)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if pathSize != bounds.size { rebuildPaths() }
        let p = plot, selected = inspection
        let differentiate = NSWorkspace.shared.accessibilityDisplayShouldDifferentiateWithoutColor
        drawHeader(selected, differentiated: differentiate)
        guard hasData else {
            PanelInk.field(timeline == nil ? "Waiting for readings…" : "No readings in this range",
                           in: .init(x: 16, y: p.midY-8, width: bounds.width-32, height: 19),
                           color: PanelInk.axis, size: 13, mono: false, alignment: .center)
            return
        }
        let grid = NSBezierPath()
        let levels: [CGFloat] = p.height >= 98 ? [0, 0.25, 0.5, 0.75, 1] : [0, 0.5, 1]
        for amount in levels {
            let y = p.maxY - amount * p.height
            grid.move(to: .init(x: p.minX, y: y)); grid.line(to: .init(x: p.maxX, y: y))
            if amount == 0 || amount == 1 || (amount == 0.5 && p.height >= 70) {
                let tick = kind.isPercent ? PanelValue.n(100*amount, 0)+"%" : kind.format(ceiling*amount)
                PanelInk.field(tick, in: .init(x: 2, y: y - 7, width: p.minX-10, height: 16), color: PanelInk.axis, size: 10.5, alignment: .right)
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
                PanelInk.field(s, in: .init(x: x, y: p.maxY+5, width: 69, height: 16), color: PanelInk.axis, size: 10.5,
                               alignment: i == 0 ? .left : (i == 4 ? .right : .center))
            }
        }
        for trace in traces where !trace.area.isEmpty && (focusedMetric == nil || focusedMetric == trace.metric) {
            let color = trace.metric.color
            let wash = NSGradient(starting: color.withAlphaComponent(focusedMetric == nil ? 0.22 : 0.43), ending: color.withAlphaComponent(0.015))
            NSGraphicsContext.saveGraphicsState()
            trace.area.addClip()
            wash?.draw(from: .init(x: p.midX, y: p.minY), to: .init(x: p.midX, y: p.maxY), options: [])
            NSGraphicsContext.restoreGraphicsState()
        }
        for (i, trace) in traces.enumerated() where focusedMetric == nil || focusedMetric == trace.metric {
            setPattern(trace.path, index: i, differentiated: differentiate)
            trace.metric.color.setStroke(); trace.path.stroke()
            trace.metric.color.setFill(); trace.dots.fill()
        }
        if let selected { drawCursor(selected, plot: p) }
    }

    private func drawCursor(_ selected: Inspection, plot p: NSRect) {
        let line = NSBezierPath()
        line.move(to: .init(x: selected.x, y: p.minY))
        line.line(to: .init(x: selected.x, y: p.maxY))
        if pinnedDate == nil { line.setLineDash([3,3], count: 2, phase: 0) }
        PanelInk.white.withAlphaComponent(0.8).setStroke()
        line.stroke()
        guard let index = selected.index else { return }
        for trace in traces where focusedMetric == nil || focusedMetric == trace.metric {
            guard let value = trace.values[index] else { continue }
            let y = p.maxY - min(1, max(0, value / ceiling)) * p.height
            let point = NSBezierPath(ovalIn: .init(x: selected.x-3.5, y: y-3.5, width: 7, height: 7))
            PanelInk.plot.setFill()
            point.fill()
            point.lineWidth = 2
            trace.metric.color.setStroke()
            point.stroke()
        }
    }
}
