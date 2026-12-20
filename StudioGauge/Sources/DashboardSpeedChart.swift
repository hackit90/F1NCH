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
    override var isFlipped: Bool { true }

    init() {
        super.init(frame:.zero)
        setAccessibilityElement(true); setAccessibilityRole(.image)
        setAccessibilityLabel("Speed test throughput chart")
    }
    required init?(coder:NSCoder) { fatalError() }

    func measured(_ events: [SpeedTestProgress], phase: SpeedTestPhase?, elapsed: Double, partial: Bool) {
        live = true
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
        announce("Live measurements")
    }
    func completed(_ results: [SpeedTestResult], selected: Date?) {
        live = false; suffix = "Mbps"; caption = results.isEmpty ? "Transfer throughput" : "Completed test speeds"
        empty = "Run a test to measure this connection."
        let chronological = Array(results.reversed())
        historicalDates = chronological.map(\.finishedAt)
        selectedIndex = selected.flatMap { historicalDates.firstIndex(of:$0) }
        series = [Series(name:"Download",color:PanelInk.cyan,points:chronological.enumerated().map { Point(x:Double($0.offset),y:$0.element.downloadMbps) }),
                  Series(name:"Upload",color:PanelInk.amber,points:chronological.enumerated().map { Point(x:Double($0.offset),y:$0.element.uploadMbps) })]
        end = Double(max(1,results.count-1))
        announce("Completed tests")
    }
    private func announce(_ kind: String) {
        let parts = series.map { line -> String in
            let latest = line.points.last.map { PanelValue.n($0.y,2)+" "+suffix } ?? "unavailable"
            return "\(line.name): \(line.points.count) samples, latest \(latest)"
        }
        setAccessibilityValue(([kind]+parts).joined(separator:". "))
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
        let area = NSRect(x:42,y:23,width:bounds.width-49,height:bounds.height-43)
        let peak = series.compactMap { $0.points.map(\.y).max() }.max() ?? 1
        let magnitude = pow(10,floor(log10(max(1,peak))))
        let maximum = ([1.0,2,5,10].first { $0*magnitude >= peak } ?? 10)*magnitude
        PanelInk.field(caption+" · "+suffix,in:.init(x:0,y:0,width:bounds.width,height:16),color:PanelInk.axis,size:10.5,mono:false,weight:.medium)
        for fraction in [0.0,0.5,1.0] {
            let y = area.maxY-fraction*area.height
            let line = NSBezierPath(); line.move(to:.init(x:area.minX,y:y)); line.line(to:.init(x:area.maxX,y:y))
            PanelInk.grid.setStroke(); line.lineWidth = 0.75; line.stroke()
            PanelInk.field(tick(maximum*fraction),in:.init(x:0,y:y-6,width:35,height:14),color:PanelInk.axis,size:9,alignment:.right)
        }
        if let selectedIndex, !live {
            let x = area.minX+Double(selectedIndex)/end*area.width
            let rule = NSBezierPath()
            rule.move(to:.init(x:x,y:area.minY)); rule.line(to:.init(x:x,y:area.maxY)); rule.lineWidth = 1
            rule.setLineDash([2,3],count:2,phase:0)
            PanelInk.axis.withAlphaComponent(0.55).setStroke(); rule.stroke()
        }
        for line in series {
            let path = NSBezierPath()
            var coords: [NSPoint] = []
            for point in line.points {
                let xy = NSPoint(x:area.minX+point.x/end*area.width,y:area.maxY-point.y/maximum*area.height)
                if coords.isEmpty { path.move(to:xy) } else { path.line(to:xy) }
                coords.append(xy)
            }
            guard let first = coords.first, let last = coords.last else { continue }
            if coords.count > 1, let fill = path.copy() as? NSBezierPath {
                fill.line(to:.init(x:last.x,y:area.maxY)); fill.line(to:.init(x:first.x,y:area.maxY)); fill.close()
                line.color.withAlphaComponent(0.075).setFill(); fill.fill()
            }
            path.lineWidth = 2; path.lineJoinStyle = .round
            line.color.setStroke(); path.stroke()
            let marker = selectedIndex.flatMap { coords.indices.contains($0) ? coords[$0] : nil } ?? last
            line.color.setFill(); NSBezierPath(ovalIn:.init(x:marker.x-3,y:marker.y-3,width:6,height:6)).fill()
        }
        if series.allSatisfy({ $0.points.isEmpty }) {
            PanelInk.field(empty,in:.init(x:area.minX+2,y:area.midY-8,width:area.width-4,height:17),
                           color:PanelInk.axis,size:11,mono:false,alignment:.center)
        }
        let first = live ? "0 s" : (historicalDates.count > 1 ? "Oldest" : historicalDates.first.map { PanelValue.clock.string(from:$0) } ?? "")
        let last = live ? PanelValue.n(end,1)+" s" : (historicalDates.count > 1 ? "Newest" : "")
        PanelInk.field(first,in:.init(x:area.minX,y:area.maxY+4,width:70,height:14),color:PanelInk.axis,size:9)
        PanelInk.field(last,in:.init(x:area.maxX-80,y:area.maxY+4,width:80,height:14),color:PanelInk.axis,size:9,alignment:.right)
    }
}
