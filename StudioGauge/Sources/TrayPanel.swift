import AppKit

private enum TrayPalette {
    static let background = PanelInk.railBackground
    static let panel = PanelInk.plot
    static let highlighted = PanelInk.railSelection
    static let border = PanelInk.grid
    static let track = PanelInk.rgb(0x415B72)
    static let text = PanelInk.paper
    static let soft = PanelInk.axis
    static let user = PanelInk.amber
    static let system = PanelInk.blue
    static let normal = PanelInk.cyan
    static let amber = PanelInk.amber
    static let critical = PanelInk.rgb(0xFF9D88)
    static let usedRAM = PanelInk.cyan
    static let remainingRAM = PanelInk.rgb(0x486279)

    static func text(_ string: String, _ r: NSRect, size: CGFloat, color: NSColor = text,
                     weight: NSFont.Weight = .regular, align: NSTextAlignment = .left, numeric: Bool = false) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = align
        paragraph.lineBreakMode = .byTruncatingTail
        let font = numeric ? NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight) : NSFont.systemFont(ofSize: size, weight: weight)
        (string as NSString).draw(in: r, withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: paragraph])
    }
    static func circle(_ center: NSPoint, diameter: CGFloat, color: NSColor) {
        color.setFill()
        NSBezierPath(ovalIn: NSRect(x: center.x-diameter/2, y: center.y-diameter/2, width: diameter, height: diameter)).fill()
    }
    static func ring(_ center: NSPoint, radius: CGFloat, from: CGFloat = 0, to: CGFloat = 1,
                     width: CGFloat, color: NSColor) {
        let a = max(0, min(1, from)), b = max(0, min(1, to))
        guard b > a else { return }
        let path = NSBezierPath()
        path.appendArc(withCenter:center, radius:radius, startAngle:-90+a*360, endAngle:-90+b*360, clockwise:false)
        path.lineWidth = width; path.lineCapStyle = .butt
        color.setStroke(); path.stroke()
    }
}

struct DiskLine {
    let name: String
    let free: UInt64
    let total: UInt64
    var used: Double? {
        total == 0 ? nil : 100*(1-min(1, Double(free)/Double(total)))
    }
}

struct PanelBar {
    var cpu: TrayPoint?
    var upload: Double?
    var download: Double?

    mutating func include(_ point: TrayPoint) {
        func busy(_ p: TrayPoint) -> Double? {
            if let u = p.cpuUser, let s = p.cpuSystem { return u + s }
            return p.cpu
        }
        if let v = busy(point), v.isFinite, v >= (cpu.flatMap(busy) ?? -1) { cpu = point }
        if let v = point.send, v.isFinite, v >= 0 { upload = max(upload ?? 0, v) }
        if let v = point.receive, v.isFinite, v >= 0 { download = max(download ?? 0, v) }
    }
}

struct PanelPowerTrend {
    // Each x is a time fraction across the retained window. Y remains in watts.
    // Starting a new segment keeps absent readings and sleep gaps off the graph.
    let segments: [[NSPoint]]
    let peak: Double?

    init(_ points: [TrayPoint], interval: TimeInterval) {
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

struct PanelSample {
    let sample: SystemSample?
    let point: TrayPoint?
    let bars: [PanelBar]
    let span: String
    let disks: [DiskLine]
    let powerTrend: PanelPowerTrend
    let interval: TimeInterval

    init(_ points: [TrayPoint], _ sample: SystemSample?, interval: TimeInterval) {
        self.sample = sample
        self.interval = interval
        self.powerTrend = PanelPowerTrend(points, interval: interval)
        self.point = sample.map(TrayPoint.init)
        let duration = max(0, (points.last?.date ?? Date()).timeIntervalSince(points.first?.date ?? Date()))
        span = duration >= 1 ? TrayFormat.duration(duration) : "Now"
        bars = Self.columns(points, interval:interval)
        if let volumes = sample?.detail?.volumes, !volumes.isEmpty {
            disks = volumes.map { DiskLine(name:$0.name, free:$0.availableBytes, total:$0.totalBytes) }
        } else if let free = sample?.detail?.volumeFreeBytes, let total = sample?.detail?.volumeTotalBytes {
            disks = [DiskLine(name:"Startup volume", free:free, total:total)]
        } else { disks = [] }
    }

    // One CPU observation supplies both stacked components. Independent network
    // directions retain their maxima, so short bursts survive narrow display bins.
    private static func columns(_ points: [TrayPoint], interval: TimeInterval) -> [PanelBar] {
        let n = 68
        var output = [PanelBar](repeating:PanelBar(),count:n)
        guard let first = points.first, let last = points.last else { return output }
        let span = last.date.timeIntervalSince(first.date)
        guard span > 0 else { output[n-1].include(last); return output }
        var next = 0
        for i in 0..<n {
            let left = first.date.addingTimeInterval(span*Double(i)/Double(n))
            let right = first.date.addingTimeInterval(span*Double(i+1)/Double(n))
            let from = next
            while next < points.count && points[next].date <= right {
                output[i].include(points[next])
                next += 1
            }
            if next == from, next > 0, next < points.count {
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
    private var reading = PanelSample([],nil,interval:10)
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
    override func drawFocusRingMask() { NSBezierPath(roundedRect:focusRingMaskBounds,xRadius:5,yRadius:5).fill() }
    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { scrollToVisible(bounds) }
        return accepted
    }
    func put(_ value: PanelSample) {
        reading = value
        let d = value.sample?.detail
        var label = "", detail = ""
        switch module {
        case .cpu:
            label = "CPU history"
            detail = "User \(TrayFormat.percent(d?.cpuUserPercent)), system \(TrayFormat.percent(d?.cpuSystemPercent)). Total \(TrayFormat.percent(value.point?.cpu)). Each column shows its peak CPU observation. Gray bars show total-only history."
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
            detail = "Upload \(TrayFormat.rate(value.point?.send)), download \(TrayFormat.rate(value.point?.receive)). Both directions share a scale and show their own peak per column."
        case .sensors:
            label = "Thermal sensors"
            detail = "CPU \(PanelValue.units(d?.cpuTemperatureCelsius," °C",1)), GPU \(PanelValue.units(d?.gpuTemperatureCelsius," °C",1)). " +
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
        setAccessibilityLabel(label)
        setAccessibilityValue(detail)
        setAccessibilityHelp("Open " + module.section.title.lowercased())
        if module == .memory, let ram = value.sample?.memoryBreakdown {
            let f = IntegerFormatStyle<UInt64>.number.locale(Locale(identifier:"en_US"))
            let exact = ram.used.formatted(f) + " bytes used of " + ram.total.formatted(f)
                + " bytes total. " + ram.remaining.formatted(f) + " bytes remaining."
            toolTip = detail + "\n" + exact + "\nOpen " + module.section.title.lowercased() + "."
        } else {
            toolTip = detail + " Open " + module.section.title.lowercased() + "."
        }
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.75, dy: 0.75), xRadius: 8, yRadius: 8)
        (isHighlighted || pointerInside ? TrayPalette.highlighted : TrayPalette.panel).setFill()
        path.fill()
        (pointerInside ? TrayPalette.normal.withAlphaComponent(0.65) : TrayPalette.border).setStroke()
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
    private func header(_ title: String, trailing: String = "") {
        let margin: CGFloat = 12
        let gap: CGFloat = trailing.isEmpty ? 0 : 8
        let available = max(0, bounds.width - margin * 2 - gap)
        let trailingFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        let measured = ceil((trailing as NSString).size(withAttributes: [.font: trailingFont]).width) + 1
        let tail = trailing.isEmpty ? 0 : min(available * 0.55, measured)
        TrayPalette.text(title, .init(x: margin, y: 8, width: available - tail, height: 18),
                         size: 12, color: TrayPalette.text, weight: .semibold)
        if tail > 0 {
            TrayPalette.text(trailing, .init(x: bounds.width - margin - tail, y: 8, width: tail, height: 18),
                             size: 12, color: TrayPalette.soft, weight: .semibold, align: .right, numeric: true)
        }
    }
    private func bars(in area: NSRect, body: (PanelBar,CGFloat,CGFloat)->Void) {
        let width = area.width/CGFloat(reading.bars.count)
        for (i,p) in reading.bars.enumerated() {
            body(p, area.minX+CGFloat(i)*width, max(1,width-1))
        }
    }
    private func drawCPU() {
        let d = reading.sample?.detail
        var summary = TrayFormat.percent(reading.point?.cpu,precise:true)
        if let t = d?.cpuTemperatureCelsius { summary += "  ·  " + PanelValue.units(t," °C") }
        header(reading.span == "Now" ? "CPU" : "CPU · "+reading.span,trailing:summary)
        let a = NSRect(x:11,y:29,width:bounds.width-22,height:bounds.height-55)
        TrayPalette.track.withAlphaComponent(0.5).setFill()
        NSRect(x:a.minX,y:a.maxY,width:a.width,height:0.7).fill()
        let user = NSBezierPath(), system = NSBezierPath(), total = NSBezierPath()
        var any = false
        bars(in:a) { bar,x,width in
            guard let point = bar.cpu else { return }
            if let u = point.cpuUser, let s = point.cpuSystem {
                any = true
                let uH = min(100,max(0,u))*a.height/100
                let sH = min(100-max(0,min(100,u)),max(0,s))*a.height/100
                user.appendRect(.init(x:x,y:a.maxY-uH,width:width,height:uH))
                system.appendRect(.init(x:x,y:a.maxY-uH-sH,width:width,height:sH))
            } else if let v = point.cpu {
                any = true
                let h = min(100,max(0,v))*a.height/100
                total.appendRect(.init(x:x,y:a.maxY-h,width:width,height:h))
            }
        }
        TrayPalette.soft.withAlphaComponent(0.60).setFill(); total.fill()
        TrayPalette.user.setFill(); user.fill()
        TrayPalette.system.setFill(); system.fill()
        if !any { TrayPalette.text("Awaiting sample",a,size:11,color:TrayPalette.soft,align:.center) }
        let y = bounds.height-19, half = (bounds.width-22)/2
        for (i,item) in [("User",d?.cpuUserPercent,TrayPalette.user),("System",d?.cpuSystemPercent,TrayPalette.system)].enumerated() {
            let x = 11+CGFloat(i)*half
            TrayPalette.circle(.init(x:x+4,y:y+6),diameter:6,color:item.2)
            TrayPalette.text(item.0,.init(x:x+11,y:y-1,width:half-55,height:17),size:11,color:TrayPalette.soft)
            TrayPalette.text(TrayFormat.percent(item.1,precise:true),.init(x:x+half-59,y:y-1,width:53,height:17),size:11.5,weight:.semibold,align:.right,numeric:true)
        }
    }
    private func drawMemory() {
        let legendHeight: CGFloat = 34
        let cy = (bounds.height-legendHeight-4)/2
        let r = min(38, cy-9)
        let left = NSPoint(x:bounds.width*0.265, y:cy)
        let right = NSPoint(x:bounds.width*0.735, y:cy)
        // The pressure scale is a categorical dial. Three separate arcs indicate the
        // three macOS states, with only the current state illuminated.
        let level = reading.pressureLevel
        let colors = [TrayPalette.normal,TrayPalette.amber,TrayPalette.critical]
        for i in 0..<3 {
            TrayPalette.ring(left,radius:r,from:CGFloat(i)/3+0.011,to:CGFloat(i+1)/3-0.011,width:4.6,color:level == i ? colors[i] : TrayPalette.track)
        }
        let pressure = reading.pressure ?? "—"
        TrayPalette.text(pressure,.init(x:left.x-r-8,y:cy-15,width:r*2+16,height:25),size:pressure.count>6 || r<33 ? 14.5 : 17,weight:.semibold,align:.center)
        TrayPalette.text("Pressure",.init(x:left.x-r,y:cy+6,width:r*2,height:14),size:10.5,color:TrayPalette.soft,align:.center)
        let ram = reading.sample?.memoryBreakdown
        let sliceWidth: CGFloat = r < 34 ? 6.5 : 8
        if let ram {
            TrayPalette.ring(right, radius:r, width:sliceWidth, color:TrayPalette.remainingRAM)
            TrayPalette.ring(right, radius:r, to:ram.fraction, width:sliceWidth, color:TrayPalette.usedRAM)
        } else {
            // A thin outline distinguishes unknown memory from a known empty/full pie.
            TrayPalette.ring(right, radius:r, width:1.5, color:TrayPalette.track)
        }
        TrayPalette.text(TrayFormat.percent(reading.memory, precise:true),.init(x:right.x-r-4,y:cy-17,width:r*2+8,height:27),size:r < 34 ? 17 : 20,weight:.semibold,align:.center,numeric:true)
        TrayPalette.text("RAM used",.init(x:right.x-r,y:cy+6,width:r*2,height:14),size:10,color:TrayPalette.soft,align:.center)
        let capacity = reading.sample?.memoryTotalBytes
        let knownCapacity = capacity.flatMap { $0 > 0 ? $0 : nil }
        let usedText = PanelValue.bytes(ram?.used) + " of " + PanelValue.bytes(knownCapacity)
        let legend = [("Used", usedText, TrayPalette.usedRAM), ("Remaining", PanelValue.bytes(ram?.remaining), TrayPalette.remainingRAM)]
        for (i, item) in legend.enumerated() {
            let y = bounds.height - legendHeight - 3 + CGFloat(i)*16
            TrayPalette.circle(.init(x:15,y:y+7),diameter:7,color:item.2)
            TrayPalette.text(item.0,.init(x:25,y:y,width:80,height:16),size:11,color:TrayPalette.soft)
            TrayPalette.text(item.1,.init(x:104,y:y,width:bounds.width-115,height:17),size:11.5,weight:.medium,align:.right,numeric:true)
        }
    }
    private func drawStorage() {
        header("Storage",trailing:reading.disks.isEmpty ? "" : (reading.disks.count == 1 ? "1 volume" : "\(reading.disks.count) volumes"))
        if reading.disks.isEmpty {
            TrayPalette.text("No volume readings",.init(x:12,y:31,width:bounds.width-24,height:20),size:12,color:TrayPalette.soft)
            return
        }
        let row = (bounds.height-29)/CGFloat(reading.disks.count)
        for (i,disk) in reading.disks.enumerated() {
            let y = CGFloat(i)*row+25, center = NSPoint(x:25,y:y+row/2)
            TrayPalette.ring(center,radius:12.5,width:2,color:TrayPalette.track)
            if let used = disk.used { TrayPalette.ring(center,radius:12.5,to:used/100,width:2.3,color:TrayPalette.user) }
            TrayPalette.text(disk.used.map { PanelValue.n($0,0)+"%" } ?? "—",.init(x:11,y:center.y-6.5,width:28,height:15),size:9,weight:.semibold,align:.center,numeric:true)
            TrayPalette.text(disk.name,.init(x:48,y:center.y-15,width:bounds.width-61,height:18),size:12.5,weight:.semibold)
            TrayPalette.text(PanelValue.bytes(disk.free)+" available",.init(x:48,y:center.y+1,width:bounds.width-61,height:16),size:11.5,color:TrayPalette.soft,numeric:true)
        }
    }
    private func drawNetwork() {
        let w = bounds.width, half = w/2
        for (i,entry) in [("Upload",reading.point?.send,TrayPalette.normal),("Download",reading.point?.receive,TrayPalette.user)].enumerated() {
            let cx = half*(CGFloat(i)+0.5)
            TrayPalette.text(TrayFormat.rate(entry.1),.init(x:half*CGFloat(i)+4,y:7,width:half-8,height:25),size:18,weight:.medium,align:.center,numeric:true)
            let advance: CGFloat = i == 0 ? 30 : 38
            TrayPalette.circle(.init(x:cx-advance+4,y:39),diameter:6,color:entry.2)
            TrayPalette.text(entry.0,.init(x:cx-advance+11,y:32,width:80,height:16),size:11,color:TrayPalette.soft)
        }
        let a = NSRect(x:11,y:51,width:w-22,height:bounds.height-61)
        let peak = max(1,reading.bars.reduce(0.0) { max($0,$1.download ?? 0,$1.upload ?? 0) })
        let up = NSBezierPath(), down = NSBezierPath()
        bars(in:a) { point,x,width in
            if let v = point.upload, v > 0 {
                let h = max(1, v/peak*(a.height/2))
                up.appendRect(.init(x:x,y:a.midY-h,width:width,height:h))
            }
            if let v = point.download, v > 0 {
                let h = max(1,v/peak*(a.height/2))
                down.appendRect(.init(x:x,y:a.midY,width:width,height:h))
            }
        }
        TrayPalette.track.setFill(); NSRect(x:a.minX,y:a.midY,width:a.width,height:0.7).fill()
        TrayPalette.normal.setFill(); up.fill()
        TrayPalette.user.setFill(); down.fill()
    }
    private func drawSensors() {
        let d = reading.sample?.detail
        header("Sensors",trailing:d?.thermalState ?? "")
        let r = min(28,(bounds.height-31)/2-3), cy = bounds.height-r-6
        let data: [(String,String,String,Double?)] = [
            ("CPU",PanelValue.units(d?.cpuTemperatureCelsius,"°"),"°C",d?.cpuTemperatureCelsius),
            ("GPU",PanelValue.units(d?.gpuTemperatureCelsius,"°"),"°C",d?.gpuTemperatureCelsius),
            ("Fan max",PanelValue.units(d?.fans.map(\.rpm).max(),""),"RPM",nil)
        ]
        for (i,item) in data.enumerated() {
            let cx = bounds.width*CGFloat(2*i+1)/6, center = NSPoint(x:cx,y:cy)
            TrayPalette.ring(center,radius:r,width:1.8,color:TrayPalette.track)
            if let v = item.3 { TrayPalette.ring(center,radius:r,to:min(100,max(0,v))/100,width:2.5,color:i == 0 ? TrayPalette.user : TrayPalette.system) }
            TrayPalette.text(item.0,.init(x:cx-r-7,y:cy-18,width:r*2+14,height:13),size:9.5,color:TrayPalette.soft,align:.center)
            let digits = i == 2 ? 14.5 : 18.0
            TrayPalette.text(item.1,.init(x:cx-r-5,y:cy-6,width:r*2+10,height:23),size:digits,weight:.semibold,align:.center,numeric:true)
            if i == 2 { TrayPalette.text(item.2,.init(x:cx-r,y:cy+10,width:r*2,height:11),size:8,color:TrayPalette.soft,align:.center) }
        }
    }
    private func drawPower() {
        let trend = reading.powerTrend
        header("System power", trailing: trend.peak != nil && reading.span != "Now" ? reading.span : "")
        let current = reading.point?.systemPowerWatts.map { PanelValue.units($0, " W", 1) } ?? "— W"
        TrayPalette.text(current, .init(x:11, y:25, width:102, height:28), size:20, color:TrayPalette.amber, weight:.medium, numeric:true)
        let area = NSRect(x:119, y:28, width:bounds.width-133, height:21)
        if let peak = trend.peak {
            drawPowerTrend(trend, peak:peak, in:area)
        } else {
            TrayPalette.text("No watt readings", area, size:10.5, color:TrayPalette.soft, align:.right)
        }
        let y: CGFloat = 54
        TrayPalette.text(reading.powerSource, .init(x:11, y:y, width:bounds.width-129, height:17), size:11, color:TrayPalette.soft)
        if let peak = trend.peak {
            TrayPalette.text("Peak " + PanelValue.units(peak, " W", 1),
                      .init(x:bounds.width-123, y:y, width:112, height:17),
                      size:11, color:TrayPalette.soft, align:.right, numeric:true)
        }
        if let status = reading.batteryStatus {
            TrayPalette.text(status, .init(x:11, y:y+17, width:bounds.width-113, height:16), size:11, color:TrayPalette.soft, numeric:true)
            if let percent = reading.batteryPercent {
                let track = NSRect(x:bounds.width-88, y:y+23, width:77, height:4)
                TrayPalette.track.setFill()
                NSBezierPath(roundedRect:track, xRadius:2, yRadius:2).fill()
                if percent > 0 {
                    let charge = NSRect(x:track.minX, y:track.minY, width:track.width*percent/100, height:track.height)
                    TrayPalette.system.setFill()
                    NSBezierPath(roundedRect:charge, xRadius:2, yRadius:2).fill()
                }
            }
        }
    }

    private func drawPowerTrend(_ trend: PanelPowerTrend, peak: Double, in area: NSRect) {
        // Anchor the area at zero watts and round the displayed ceiling to 5 W.
        let scale = max(5, ceil(peak/5)*5)
        TrayPalette.track.withAlphaComponent(0.65).setFill()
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
                    TrayPalette.amber.withAlphaComponent(0.17).setFill()
                    fill.fill()
                }
                line.lineWidth = 1.5
                line.lineJoinStyle = .round
                TrayPalette.amber.setStroke()
                line.stroke()
            }
            // Isolated historical readings remain visible. A diamond identifies the
            // newest point only when that live sample actually carries a measurement.
            if run.count == 1 { TrayPalette.circle(end, diameter:3, color:TrayPalette.amber) }
            if run.last?.x == 1, reading.point?.systemPowerWatts != nil {
                let marker = NSBezierPath()
                marker.move(to:NSPoint(x:end.x, y:end.y-2.6))
                marker.line(to:NSPoint(x:end.x+2.6, y:end.y))
                marker.line(to:NSPoint(x:end.x, y:end.y+2.6))
                marker.line(to:NSPoint(x:end.x-2.6, y:end.y))
                marker.close()
                TrayPalette.amber.setFill()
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
    func place(_ reading: PanelSample, width: CGFloat, compact: Bool) -> CGFloat {
        var y: CGFloat = 3
        let gap: CGFloat = compact ? 5 : 7
        for button in modules {
            let h: CGFloat
            switch button.module {
            case .cpu: h = compact ? 91 : 111
            case .memory: h = compact ? 116 : 131
            case .storage: h = 29 + CGFloat(max(1,reading.disks.count))*(compact ? 34 : 39)
            case .network: h = compact ? 84 : 101
            case .sensors: h = compact ? 79 : 93
            case .power: h = reading.batteryStatus == nil ? 73 : 90
            }
            button.isHidden = h == 0
            if h == 0 { continue }
            button.frame = .init(x:8,y:y,width:width-16,height:h)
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
    private let heading = NSTextField(labelWithString: "Fluxfinch")
    let stamp = NSTextField(labelWithString: "Awaiting sample")
    var data = PanelSample([],nil,interval:10)
    static let headerHeight: CGFloat = 39
    static let footerHeight: CGFloat = 43

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = TrayPalette.background.cgColor
        scroller.drawsBackground = false
        scroller.borderType = .noBorder
        scroller.hasVerticalScroller = true
        scroller.autohidesScrollers = true
        scroller.scrollerStyle = .overlay
        scroller.hasHorizontalScroller = false
        scroller.documentView = column
        scroller.contentView.drawsBackground = false
        addSubview(scroller)
        heading.font = PanelInk.displayFont(size:17,weight:.bold)
        heading.textColor = TrayPalette.text
        addSubview(heading)
        stamp.textColor = TrayPalette.soft
        stamp.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        stamp.alignment = .right
        addSubview(stamp)
        for (button, symbol) in [(dashboard, "rectangle.3.group"), (options, "slider.horizontal.3")] {
            button.bezelStyle = .rounded
            button.font = .systemFont(ofSize: 12, weight: .medium)
            button.imagePosition = .imageLeading
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            addSubview(button)
        }
        dashboard.setAccessibilityLabel("Open Dashboard")
        options.setAccessibilityLabel("Open Options")
    }
    required init?(coder:NSCoder) { fatalError() }
    func naturalHeight(width: CGFloat, compact: Bool) -> CGFloat {
        column.place(data,width:width,compact:compact) + Self.headerHeight + Self.footerHeight
    }
    override func layout() {
        super.layout()
        let header = Self.headerHeight
        let footerY = bounds.height - Self.footerHeight
        heading.frame = NSRect(x: 43, y: 6, width: bounds.width * 0.5 - 43, height: 26)
        stamp.frame = NSRect(x: bounds.midX, y: 12, width: bounds.midX - 14, height: 17)
        scroller.frame = NSRect(x: 0, y: header, width: bounds.width, height: max(1, footerY - header))
        let width = scroller.contentSize.width
        let height = column.place(data, width: width, compact: bounds.height < 520)
        column.setFrameSize(.init(width: width, height: height))
        dashboard.frame = NSRect(x: 8, y: footerY + 5, width: 155, height: 32)
        options.frame = NSRect(x: bounds.width - 102, y: footerY + 5, width: 94, height: 32)
    }
    override func draw(_ dirtyRect:NSRect) {
        super.draw(dirtyRect)
        PanelInk.drawBrand(in:NSRect(x:11,y:5,width:28,height:28))
        TrayPalette.border.setFill(); NSRect(x:9,y:bounds.height-Self.footerHeight,width:bounds.width-18,height:0.7).fill()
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
        return NSSize(width: 352, height: min(745, available))
    }
    var onDashboard: (() -> Void)?
    var onOptions: ((NSButton)->Void)?
    var onSection: ((DashboardSection)->Void)?
    private let shell = TrayShell()
    override func loadView() {
        view = shell; view.appearance = NSAppearance(named:.darkAqua)
        let size = Self.panelSize
        shell.frame = .init(origin:.zero,size:size)
        preferredContentSize = size
        shell.dashboard.target = self; shell.dashboard.action = #selector(dashboardAction)
        shell.options.target = self; shell.options.action = #selector(optionsAction(_:))
        for b in shell.column.modules { b.target = self; b.action = #selector(openModule(_:)) }
        let order = shell.column.modules as [NSView] + [shell.dashboard,shell.options]
        for (i,element) in order.enumerated() { element.nextKeyView = order[(i+1)%order.count] }
    }
    @objc private func dashboardAction() { onDashboard?() }
    @objc private func optionsAction(_ b:NSButton) { onOptions?(b) }
    @objc private func openModule(_ b:ModuleButton) {
        if let onSection { onSection(b.module.section) } else { onDashboard?() }
    }
    func refresh(_ points: [TrayPoint], sample: SystemSample?, interval: Double) {
        _ = view
        let state = PanelSample(points,sample,interval:interval)
        shell.data = state
        for b in shell.column.modules { b.put(state) }
        shell.stamp.stringValue = sample.map { "Updated " + TrayFormat.clock.string(from:$0.timestamp) } ?? "Awaiting sample"
        shell.stamp.toolTip = "Latest sample time. Sampling every "+TrayFormat.duration(interval)+". History covers "+state.span+"."
        let limit = shell.window?.isVisible == true ? Self.size(on:shell.window?.screen) : Self.panelSize
        let natural = shell.naturalHeight(width:limit.width,compact:limit.height<520)
        let size = NSSize(width:limit.width,height:min(limit.height,natural))
        if preferredContentSize != size { preferredContentSize = size }
        shell.needsLayout = true
    }
}
