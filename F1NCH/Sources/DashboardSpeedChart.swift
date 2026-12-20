import AppKit

/// Only actual observations enter this view. Saved runs have throughput summaries,
/// so their x-axis is a sequence of completed tests rather than elapsed seconds.
final class SpeedChart: NSView {
    private struct Point { let x: Double; let y: Double }
    private struct Series { let name: String; let color: NSColor; let points: [Point] }
    private var series: [Series] = []
    private var caption = "Transfer throughput"
    private var suffix = "Mbps"
    private var end = 1.0
    private var live = true
    private var historicalDates: [Date] = []
    private var selectedIndex: Int?
    private var empty = "The curve begins with the first measurement."
    private var selectable: Bool { !live && historicalDates.count > 1 }
    private var plotArea: NSRect { .init(x: 41, y: 27, width: bounds.width-50, height: bounds.height-50) }
    var onSelect: ((Date) -> Void)?
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { selectable }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5).fill() }

    override func resetCursorRects() {
        super.resetCursorRects()
        if selectable { addCursorRect(plotArea.insetBy(dx: -5, dy: -5), cursor: .pointingHand) }
    }

    private func pick(_ index: Int) {
        guard selectable, index != selectedIndex, historicalDates.indices.contains(index) else { return }
        onSelect?(historicalDates[index])
    }
    override func mouseDown(with event: NSEvent) {
        let location = convert(event.locationInWindow, from: nil)
        let area = plotArea
        guard selectable, area.width > 0, area.insetBy(dx: -5, dy: -5).contains(location) else { return }
        window?.makeFirstResponder(self)
        let fraction = max(0, min(1, (location.x-area.minX)/area.width))
        pick(Int((fraction*end).rounded()))
    }
    override func keyDown(with event: NSEvent) {
        guard selectable else { super.keyDown(with:event); return }
        let index = selectedIndex ?? historicalDates.count-1
        switch event.keyCode {
        case 123: pick(index-1)
        case 124: pick(index+1)
        default: super.keyDown(with:event)
        }
    }

    init() {
        super.init(frame:.zero)
        setAccessibilityElement(true); setAccessibilityRole(.image)
        setAccessibilityLabel("Speed test throughput chart")
    }
    required init?(coder:NSCoder) { fatalError() }

    func measured(_ events: [SpeedTestProgress], phase: SpeedTestPhase?, elapsed: Double, partial: Bool) {
        if !live {
            live = true
            toolTip = nil
            setAccessibilityHelp(nil)
            window?.invalidateCursorRects(for:self)
        }
        selectedIndex = nil
        let latencyOnly = phase == .latency || (phase == nil && !events.isEmpty && events.allSatisfy { $0.phase == .latency })
        suffix = latencyOnly ? "ms" : "Mbps"
        caption = latencyOnly ? "Idle latency" : (partial ? "Measured throughput" : "Transfer throughput")
        empty = latencyOnly ? "Waiting for the first latency probe…" : "Waiting for transfer samples…"
        func points(_ phase: SpeedTestPhase) -> [Point] {
            events.compactMap { event in
                guard event.phase == phase, let y = latencyOnly ? event.latencyMS : event.mbps, y.isFinite, y >= 0 else { return nil }
                return Point(x:event.elapsed,y:y)
            }
        }
        series = latencyOnly ? [Series(name:"Idle",color:PanelInk.blue,points:points(.latency))] :
            [Series(name:"Download",color:PanelInk.cyan,points:points(.download)),Series(name:"Upload",color:PanelInk.amber,points:points(.upload))]
        end = max(1,elapsed,events.last?.elapsed ?? 0)
        if partial { empty = "No transfer samples recorded." }
        announce(partial ? "Measured samples" : "Live measurements")
    }
    func completed(_ results: [SpeedTestResult], selected: Date?, online: Bool) {
        live = false; suffix = "Mbps"; caption = results.isEmpty ? "Throughput" : "Test history"
        empty = online ? "Run a test to measure this connection." : "No completed measurements yet."
        let chronological = Array(results.reversed())
        historicalDates = chronological.map(\.finishedAt)
        selectedIndex = selected.flatMap { historicalDates.firstIndex(of:$0) }
        series = [Series(name:"Download",color:PanelInk.cyan,points:chronological.enumerated().map { Point(x:Double($0.offset),y:$0.element.downloadMbps) }),
                  Series(name:"Upload",color:PanelInk.amber,points:chronological.enumerated().map { Point(x:Double($0.offset),y:$0.element.uploadMbps) })]
        end = Double(max(1,results.count-1))
        toolTip = selectable ? "Select a test on the chart or use the left and right arrow keys." : nil
        setAccessibilityHelp(toolTip)
        window?.invalidateCursorRects(for:self)
        announce("Completed tests")
    }
    private func announce(_ kind: String) {
        let parts = series.map { line -> String in
            let latest = line.points.last.map { PanelValue.n($0.y,2)+" "+suffix } ?? "unavailable"
            return "\(line.name): \(line.points.count) samples, latest \(latest)"
        }
        var summary = [kind]+parts
        if let i = selectedIndex {
            let metrics = series.map { $0.name+" "+PanelValue.n($0.points[i].y,2)+" "+suffix }
            summary += ["Selected "+SpeedHistoryPanel.stamp(historicalDates[i])] + metrics
        }
        setAccessibilityValue(summary.joined(separator:". "))
        needsDisplay = true
    }
    private func tick(_ number:Double) -> String {
        if number >= 10_000 { return PanelValue.n(number/1000,number >= 100_000 ? 0 : 1)+"k" }
        if number >= 1 { return PanelValue.n(number,number < 10 && number.rounded() != number ? 1 : 0) }
        return PanelValue.n(number,number == 0 ? 0 : 1)
    }
    override func draw(_ dirtyRect:NSRect) {
        super.draw(dirtyRect)
        guard bounds.width > 100, bounds.height >= 65 else { return }
        let area = plotArea
        let peak = series.compactMap { $0.points.map(\.y).max() }.max() ?? 1
        let magnitude = pow(10,floor(log10(max(1,peak))))
        let maximum = ([1.0,2,5,10].first { $0*magnitude >= peak } ?? 10)*magnitude
        PanelInk.field(caption+" · "+suffix,in:.init(x:0,y:0,width:154,height:16),color:PanelInk.axis,size:11,mono:false,weight:.medium)
        if series.allSatisfy({ $0.points.isEmpty }) {
            let config = NSImage.SymbolConfiguration(pointSize: 18, weight: .medium).applying(.init(paletteColors: [PanelInk.axis]))
            if let icon = NSImage(systemSymbolName:"speedometer",accessibilityDescription:nil)?.withSymbolConfiguration(config) {
                let size = icon.size
                icon.draw(in:.init(x:bounds.midX-size.width/2,y:area.midY-size.height,width:size.width,height:size.height),
                          from:.zero,operation:.sourceOver,fraction:1,respectFlipped:true,hints:nil)
            }
            PanelInk.field(empty,in:.init(x:0,y:area.midY+6,width:bounds.width,height:18),
                           color:PanelInk.axis,size:12,mono:false,alignment:.center)
            return
        }
        for fraction in [0.0,0.5,1.0] {
            let y = area.maxY-fraction*area.height
            let line = NSBezierPath(); line.move(to:.init(x:area.minX,y:y)); line.line(to:.init(x:area.maxX,y:y))
            PanelInk.grid.setStroke(); line.lineWidth = 0.75; line.stroke()
            PanelInk.field(tick(maximum*fraction),in:.init(x:0,y:y-6,width:35,height:14),color:PanelInk.axis,size:10,alignment:.right)
        }
        func position(_ sample: Double) -> CGFloat {
            if !live && historicalDates.count == 1 { return area.midX }
            return area.minX+sample/end*area.width
        }
        if let selectedIndex, !live {
            let x = position(Double(selectedIndex))
            let rule = NSBezierPath()
            rule.move(to:.init(x:x,y:area.minY)); rule.line(to:.init(x:x,y:area.maxY)); rule.lineWidth = 1
            rule.setLineDash([2,3],count:2,phase:0)
            PanelInk.axis.withAlphaComponent(0.55).setStroke(); rule.stroke()
        }
        for line in series {
            let path = NSBezierPath()
            var coords: [NSPoint] = []
            for point in line.points {
                let xy = NSPoint(x:position(point.x),y:area.maxY-point.y/maximum*area.height)
                if coords.isEmpty { path.move(to:xy) } else { path.line(to:xy) }
                coords.append(xy)
            }
            guard let first = coords.first, let last = coords.last else { continue }
            if coords.count > 1, let fill = path.copy() as? NSBezierPath {
                fill.line(to:.init(x:last.x,y:area.maxY)); fill.line(to:.init(x:first.x,y:area.maxY)); fill.close()
                NSGradient(starting:line.color.withAlphaComponent(0.23),ending:line.color.withAlphaComponent(0.015))?
                    .draw(in:fill, angle:90)
            }
            path.lineWidth = 2; path.lineJoinStyle = .round
            if !live && line.name == "Upload" { path.setLineDash([5,3],count:2,phase:0) }
            line.color.setStroke(); path.stroke()
            if !live && coords.count <= Int(area.width/14) {
                line.color.setFill()
                for p in coords { NSBezierPath(ovalIn:.init(x:p.x-2,y:p.y-2,width:4,height:4)).fill() }
            }
            let marker = selectedIndex.flatMap { coords.indices.contains($0) ? coords[$0] : nil } ?? last
            let dot = NSBezierPath(ovalIn:.init(x:marker.x-4.5,y:marker.y-4.5,width:9,height:9))
            PanelInk.plot.setFill(); dot.fill()
            line.color.setStroke(); dot.lineWidth = 2.5; dot.stroke()
        }
        let labelY = area.maxY+7
        if !live, historicalDates.count == 1, let date = historicalDates.first {
            PanelInk.field(SpeedHistoryPanel.stamp(date), in:.init(x:area.minX,y:labelY,width:area.width,height:15),
                           color:PanelInk.axis,size:10,alignment:.center)
            return
        }
        let first = live ? "0 s" : historicalDates.first.map { SpeedHistoryPanel.shortDate.string(from:$0) } ?? ""
        let last = live ? PanelValue.n(end,1)+" s" : historicalDates.last.map { SpeedHistoryPanel.shortDate.string(from:$0) } ?? ""
        PanelInk.field(first,in:.init(x:area.minX,y:labelY,width:115,height:15),color:PanelInk.axis,size:10)
        PanelInk.field(last,in:.init(x:area.maxX-115,y:labelY,width:115,height:15),color:PanelInk.axis,size:10,alignment:.right)
        if selectable && area.width >= 365 {
            PanelInk.field("Click to inspect a test", in:.init(x:area.minX+115,y:labelY,width:area.width-230,height:15),
                           color:PanelInk.axis,size:10,mono:false,alignment:.center)
        }
    }
}
