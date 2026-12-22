import AppKit

// The icon, live value, and history use the same semantic color in both appearances.
enum GaugeMetric {
    case cpu, gpu, user, system, volume, read, receive, send, interface
    case cpuTemp, gpuTemp, watts, processes, topCPU, topMemory

    var symbol: String {
        switch self {
        case .cpu, .topCPU: return "cpu"
        case .gpu: return "square.3.layers.3d"
        case .user: return "person.crop.circle"
        case .system: return "gearshape"
        case .volume, .read: return "internaldrive"
        case .receive: return "arrow.down.circle"
        case .send: return "arrow.up.circle"
        case .interface: return "network"
        case .cpuTemp, .gpuTemp: return "thermometer.medium"
        case .watts: return "bolt.fill"
        case .processes: return "list.bullet.rectangle"
        case .topMemory: return "memorychip"
        }
    }

    var color: NSColor {
        switch self {
        case .gpu, .gpuTemp, .interface, .processes: return PanelInk.violet
        case .system, .send, .watts, .topMemory: return PanelInk.warm
        default: return PanelInk.accent
        }
    }

    var history: ScopeMetric? {
        switch self {
        case .cpu: return .cpu
        case .gpu: return .gpu
        case .user: return .user
        case .system: return .system
        case .read: return .read
        case .receive: return .receive
        case .send: return .send
        case .cpuTemp: return .cpuTemp
        case .gpuTemp: return .gpuTemp
        case .watts: return .watts
        default: return nil
        }
    }
}

class DashboardCard: PanelView {
    private let label = PanelInk.text(size: 12, weight: .semibold, tone: PanelInk.muted)
    private let value = PanelInk.text("—")
    private let note = PanelInk.text(size: 11.5, tone: PanelInk.muted)
    private var tracking: NSTrackingArea?
    private var hovering = false { didSet { if oldValue != hovering { needsDisplay = true } } }
    fileprivate var symbol: String?
    fileprivate var tint = PanelInk.accent
    fileprivate var pad: CGFloat { bounds.width < 180 ? 12 : 15 }
    fileprivate var graphicWidth: CGFloat { 0 }
    fileprivate var graphicFrame = NSRect.zero
    fileprivate var readingSize: CGFloat { 29 }

    init() {
        super.init(PanelInk.paper, border: true, corners: 14)
        for field in [label, value, note] { addSubview(field) }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        focusRingType = .exterior
    }
    required init?(coder: NSCoder) { fatalError() }

    fileprivate func display(_ name: String, _ reading: String, _ explanation: String) {
        label.stringValue = name
        value.stringValue = reading
        note.stringValue = explanation
        needsLayout = true
        needsDisplay = true
    }

    var openDetail: (() -> Void)? {
        didSet {
            setAccessibilityRole(openDetail == nil ? .group : .button)
            setAccessibilityHelp(openDetail == nil ? nil : "Open Compute & memory")
            hovering = false
            needsLayout = true
            needsDisplay = true
            window?.invalidateCursorRects(for:self)
        }
    }

    override func layout() {
        super.layout()
        let width = max(1, bounds.width - 2 * pad)
        let compact = bounds.height < 90
        let icon: CGFloat = symbol == nil ? 0 : 20
        let titleWidth = max(1, width - icon - (openDetail == nil ? 0 : 11))
        label.font = PanelInk.fittedFont(label.stringValue, width: titleWidth-3, size: 12, minimum: 10,
                                         mono: false, weight: .semibold)
        label.frame = .init(x: pad + icon - 2, y: compact ? 8 : 11, width: titleWidth, height: 18)
        let reserve = graphicWidth
        graphicFrame = .init(x: bounds.width-pad-reserve, y: bounds.midY-14, width: reserve, height: 28)
        let available = max(1, width - (reserve > 0 ? reserve+9 : 0))
        let size = compact ? min(24, readingSize) : readingSize
        let preferred = NSFont.monospacedDigitSystemFont(ofSize: size, weight: .semibold)
        let measured = (value.stringValue as NSString).size(withAttributes: [.font: preferred]).width
        let fitted = measured > available ? max(14, floor(size * available / measured)) : size
        value.font = .monospacedDigitSystemFont(ofSize: fitted, weight: .semibold)
        let height = value.intrinsicContentSize.height
        value.frame = .init(x: pad-2, y: floor(bounds.midY-height/2), width: available+4, height: height)
        note.frame = .init(x: pad-2, y: bounds.height-(compact ? 24 : 28), width: width+4, height: 18)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .mouseEnteredAndExited, .activeInKeyWindow], owner: self)
        addTrackingArea(area)
        tracking = area
    }
    override func mouseEntered(with event: NSEvent) { hovering = openDetail != nil }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override var acceptsFirstResponder: Bool { openDetail != nil }
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return openDetail != nil && hit != nil ? self : hit
    }
    override func mouseUp(with event: NSEvent) {
        if let openDetail, bounds.contains(convert(event.locationInWindow,from:nil)) { openDetail() }
        else { super.mouseUp(with:event) }
    }
    override func mouseDown(with event: NSEvent) {
        if openDetail != nil { window?.makeFirstResponder(self) }
        else { super.mouseDown(with:event) }
    }
    override func keyDown(with event: NSEvent) {
        if let openDetail, [36,49,76].contains(event.keyCode) { openDetail() }
        else { super.keyDown(with:event) }
    }
    override func accessibilityPerformPress() -> Bool {
        guard let openDetail else { return false }
        openDetail()
        return true
    }
    override func resetCursorRects() {
        super.resetCursorRects()
        if openDetail != nil { addCursorRect(bounds,cursor:.pointingHand) }
    }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { NSBezierPath(roundedRect:bounds,xRadius:14,yRadius:14).fill() }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if hovering {
            let shape = NSBezierPath(roundedRect:bounds.insetBy(dx:0.5,dy:0.5), xRadius:14, yRadius:14)
            PanelInk.accent.withAlphaComponent(0.04).setFill()
            shape.fill()
            PanelInk.accent.withAlphaComponent(0.55).setStroke()
            shape.stroke()
        }
        if openDetail != nil { PanelInk.disclosure(in:bounds) }
        if let symbol {
            let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
                .applying(.init(paletteColors: [tint]))
            if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(config) {
                let scale = 15 / max(img.size.width, img.size.height)
                let w = img.size.width * scale, h = img.size.height * scale
                let frame = NSRect(x: pad+(15-w)/2, y: label.frame.minY+8-h/2, width: w, height: h)
                img.draw(in: frame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
        }
    }
}

final class MemoryCard: DashboardCard {
    private var memory: MemoryBreakdown?
    override fileprivate var readingSize: CGFloat { 24 }
    override fileprivate var graphicWidth: CGFloat { bounds.width < 213 ? 44 : 51 }

    override init() {
        super.init()
        symbol = "memorychip"
        tint = PanelInk.warm
        setAccessibilityRole(.image)
        setAccessibilityLabel("Memory used and remaining")
        update(nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    func update(_ memory: MemoryBreakdown?) {
        self.memory = memory
        let summary = memory.map { m in
            "\(PanelValue.percent(100 * m.fraction)) used. \(PanelValue.gib(m.used)) of \(PanelValue.gib(m.total)) GiB used. \(PanelValue.gib(m.remaining)) GiB remaining."
        } ?? "Memory reading unavailable"
        setAccessibilityValue(summary)
        toolTip = summary
        if let memory {
            let capacity = memory.total % 1_073_741_824 == 0 ? String(memory.total / 1_073_741_824) : PanelValue.gib(memory.total)
            display("Memory used", "\(PanelValue.gib(memory.used)) / \(capacity) GiB",
                    "\(PanelValue.gib(memory.remaining)) GiB remaining")
        } else {
            display("Memory used", "—", "Unavailable")
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let center = NSPoint(x: graphicFrame.midX, y: graphicFrame.midY+3)
        let radius = (graphicWidth-6)/2
        let ringRect = NSRect(x: center.x-radius, y: center.y-radius, width: 2*radius, height: 2*radius)
        let ring = NSBezierPath(ovalIn: ringRect)
        ring.lineWidth = 5.5
        PanelInk.rule.setStroke()
        ring.stroke()
        if let memory, memory.used > 0 {
            let path = NSBezierPath()
            path.appendArc(withCenter: center, radius: radius, startAngle: -90, endAngle: -90 + 360*memory.fraction)
            path.lineWidth = ring.lineWidth
            tint.setStroke()
            path.stroke()
        }
        let percent = memory.map { PanelValue.n(100 * $0.fraction, 0) + "%" } ?? "—"
        PanelInk.field(percent, in: NSRect(x: ringRect.minX, y: center.y-8, width: ringRect.width, height: 17),
                       color: PanelInk.ink, size: 12, mono: false, weight: .semibold, alignment: .center)
    }
}

final class GaugeCard: DashboardCard {
    private var metric: GaugeMetric?
    private var fraction: CGFloat?
    private var points: [CGPoint?] = []
    override fileprivate var graphicWidth: CGFloat {
        guard !points.isEmpty, bounds.width >= 166 else { return 0 }
        let numeric = metric?.history
        let room: CGFloat = numeric == .read || numeric == .receive || numeric == .send ? 134 : 90
        let available = bounds.width-2*pad-room-9
        return available < 38 ? 0 : min(available, min(110, bounds.width * 0.29))
    }

    func put(_ name: String, _ reading: String, _ explanation: String, _ amount: Double? = nil, metric: GaugeMetric? = nil) {
        if self.metric != metric { points.removeAll(keepingCapacity: true) }
        self.metric = metric
        symbol = metric?.symbol
        tint = metric?.color ?? PanelInk.accent
        fraction = amount.flatMap { $0.isFinite ? min(1, max(0, $0/100)) : nil }
        display(name, reading, explanation)
        toolTip = "\(name): \(reading). \(explanation)"
        setAccessibilityLabel(name)
        setAccessibilityValue("\(reading). \(explanation)")
    }

    // Retain real timing and gaps while keeping miniatures independent of long chart ranges.
    func trend(_ time: ScopeTimeline) {
        points.removeAll(keepingCapacity: true)
        defer { needsDisplay = true; needsLayout = true }
        guard let source = metric?.history, let end = time.points.last?.timestamp else { return }
        let start = end.addingTimeInterval(-180)
        let indices = time.points.indices.suffix(37).filter { time.points[$0].timestamp >= start }
        let values = indices.map { source.value(time.points[$0]) }
        guard let latest = values.last ?? nil, latest.isFinite,
              let peak = values.compactMap({ $0 }).filter(\.isFinite).max() else { return }
        let scale = max(1, peak * 1.08)
        var segments = 0
        for (i, value) in zip(indices, values) {
            if !time.join[i] { points.append(nil) }
            guard let value, value.isFinite else { points.append(nil); continue }
            if let previous = points.last, previous != nil { segments += 1 }
            points.append(CGPoint(x: time.points[i].timestamp.timeIntervalSince(start)/180,
                                  y: 1-max(0, value/scale)))
        }
        if segments == 0 { points.removeAll(keepingCapacity: true) }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if graphicFrame.width > 0, let endpoint = points.last ?? nil {
            let line = NSBezierPath()
            let frame = graphicFrame.insetBy(dx: 2.5, dy: 1)
            func location(_ point: CGPoint) -> CGPoint {
                CGPoint(x: frame.minX + point.x * frame.width, y: frame.minY + point.y * frame.height)
            }
            var joined = false
            for point in points {
                guard let point else { joined = false; continue }
                if joined { line.line(to: location(point)) } else { line.move(to: location(point)) }
                joined = true
            }
            line.lineWidth = 1.8
            line.lineCapStyle = .round
            line.lineJoinStyle = .round
            tint.setStroke()
            line.stroke()
            let last = location(endpoint)
            tint.setFill()
            NSBezierPath(ovalIn: .init(x: last.x-2.5, y: last.y-2.5, width: 5, height: 5)).fill()
        } else if let fraction, bounds.height >= 95 {
            let bar = NSRect(x: pad, y: bounds.height-9, width: max(1, bounds.width-2*pad), height: 3)
            PanelInk.rule.setFill()
            NSBezierPath(roundedRect: bar, xRadius: 1.5, yRadius: 1.5).fill()
            if fraction > 0 {
                tint.setFill()
                let used = NSRect(x: bar.minX, y: bar.minY, width: bar.width*fraction, height: bar.height)
                NSBezierPath(roundedRect: used, xRadius: 1.5, yRadius: 1.5).fill()
            }
        }
    }
}

final class ReadingsStrip: PanelView {
    private var items: [(String,String)] = []
    var markLive = false { didSet { if oldValue != markLive { needsDisplay = true } } }
    init() {
        super.init(PanelInk.paper, border: true, corners: 14)
        setAccessibilityElement(true); setAccessibilityRole(.group)
        setAccessibilityLabel("Current readings")
    }
    required init?(coder: NSCoder) { fatalError() }
    func put(_ items: [(String,String)]) {
        guard !items.elementsEqual(self.items, by: ==) else { return }
        self.items = items
        setAccessibilityValue(items.map { $0.0 + ": " + $0.1 }.joined(separator: ", "))
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard !items.isEmpty else { return }
        let columns = bounds.width < 600 ? 2 : items.count
        let inset: CGFloat = markLive ? 49 : 0
        if markLive {
            PanelInk.field("Live", in:.init(x:14,y:bounds.midY-8,width:34,height:17),
                           color:PanelInk.accent,size:12,mono:false,weight:.semibold)
            PanelInk.rule.setFill()
            NSRect(x:inset,y:8,width:1,height:bounds.height-16).fill()
        }
        let width = (bounds.width-inset) / CGFloat(columns)
        let rowHeight = bounds.height / CGFloat((items.count+columns-1)/columns)
        for (i, item) in items.enumerated() {
            let x = inset + CGFloat(i % columns)*width, y = CGFloat(i / columns)*rowHeight
            PanelInk.rule.setFill()
            if i % columns > 0 { NSBezierPath(rect:.init(x:x,y:y+8,width:1,height:rowHeight-16)).fill() }
            if i == columns { NSBezierPath(rect:.init(x:inset+12,y:y,width:bounds.width-inset-24,height:1)).fill() }
            PanelInk.field(item.0, in: .init(x:x+16,y:y+5,width:width-25,height:16),
                           color:PanelInk.muted,size:11.5,mono:false,weight:.medium)
            let tone: NSColor
            switch item.1 {
            case "Normal", "Nominal": tone = PanelInk.accent
            case "Fair", "Warning": tone = PanelInk.warm
            case "Serious", "Critical": tone = PanelInk.danger
            default: tone = PanelInk.ink
            }
            PanelInk.field(item.1, in: .init(x:x+16,y:y+21,width:width-25,height:20),
                           color:tone,size:14,mono:false,weight:.semibold)
        }
    }
}

private final class CoreGrid: NSView {
    override var isFlipped: Bool { true }
    var cores: [CoreUsage] = [] { didSet { needsDisplay = true } }

    private func columns(_ width: CGFloat) -> Int {
        // Prefer complete rows when the same number of rows would otherwise leave an orphan.
        let slots = max(2, min(6, Int(width/154)))
        let rows = max(1, (cores.count+slots-1)/slots)
        return max(1, (cores.count+rows-1)/rows)
    }

    func minimumHeight(at width: CGFloat) -> CGFloat {
        let count = columns(width)
        return max(1, CGFloat((cores.count+count-1)/count) * 24)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard !cores.isEmpty else {
            PanelInk.field("Per-core readings unavailable",in:bounds,color:PanelInk.muted,size:13,mono:false,alignment:.center)
            return
        }
        let count = columns(bounds.width)
        let rows = (cores.count+count-1)/count
        let cellW = bounds.width/CGFloat(count)
        let cellH = min(35,bounds.height/CGFloat(rows))
        for (i,core) in cores.enumerated() {
            let x = CGFloat(i % count)*cellW, y = round(CGFloat(i / count)*cellH + (cellH-16)/2)
            let label = (core.kind.map { $0 + " " } ?? "") + String(format: "%02d",core.index)
            let end = x + cellW - 13
            PanelInk.field(label,in:.init(x:x,y:y,width:40,height:17),color:PanelInk.muted,size:11.5,weight:.medium)
            PanelInk.field(core.percent.map { PanelValue.n($0,0) + "%" } ?? "—",in:.init(x:end-37,y:y,width:37,height:17),
                           color:PanelInk.ink,size:11.5,weight:.semibold,alignment:.right)
            let meter = NSRect(x:x+40,y:y+4,width:max(8,end-x-80),height:7)
            PanelInk.rule.setFill()
            NSBezierPath(roundedRect:meter,xRadius:3.5,yRadius:3.5).fill()
            if let v = core.percent, v.isFinite, v > 0 {
                (core.kind == "E" ? PanelInk.violet : PanelInk.accent).setFill()
                let bar = NSRect(x:meter.minX,y:meter.minY,width:max(1,meter.width*min(v/100,1)),height:meter.height)
                NSBezierPath(roundedRect:bar,xRadius:3.5,yRadius:3.5).fill()
            }
        }
    }
}

final class CorePanel: PanelView {
    private let grid = CoreGrid()
    private let scroller = NSScrollView()
    private let legend = PanelInk.text(size:12,weight:.medium,tone:PanelInk.muted)

    init() {
        super.init(PanelInk.paper,border:true,corners:14)
        scroller.drawsBackground = false
        scroller.borderType = .noBorder
        scroller.hasVerticalScroller = true
        scroller.autohidesScrollers = true
        scroller.scrollerStyle = .overlay
        scroller.documentView = grid
        legend.alignment = .right
        addSubview(legend)
        addSubview(scroller)
        setAccessibilityElement(true); setAccessibilityRole(.group); setAccessibilityLabel("Logical CPU activity")
    }
    required init?(coder: NSCoder) { fatalError() }

    func put(_ cores: [CoreUsage]) {
        grid.cores = cores.sorted { $0.index < $1.index }
        let kinds = Set(cores.compactMap(\.kind))
        legend.stringValue = [("E","E  Efficiency"),("P","P  Performance")]
            .filter { kinds.contains($0.0) }.map { $0.1 }.joined(separator:"    ")
        setAccessibilityValue(cores.map { "Core \($0.index), \($0.kind ?? "CPU"), \(PanelValue.percent($0.percent))" }.joined(separator:". "))
        needsLayout = true
    }
    override func layout() {
        super.layout()
        legend.frame = .init(x:168,y:13,width:max(1,bounds.width-186),height:18)
        scroller.frame = .init(x:16,y:40,width:max(1,bounds.width-21),height:max(1,bounds.height-52))
        let width = scroller.contentSize.width
        let newSize = NSSize(width:width,height:max(scroller.contentSize.height,grid.minimumHeight(at:width)))
        if grid.frame.size != newSize { grid.setFrameSize(newSize) }
    }
    override func draw(_ dirtyRect:NSRect) {
        super.draw(dirtyRect)
        PanelInk.field("Live CPU cores",in:.init(x:16,y:11,width:150,height:22),color:PanelInk.ink,size:16,mono:false,weight:.semibold)
    }
}

// NSTableView gives single-line labels the full row height. Align them with the
// centers of the two-line names and sensor identifiers.
private final class ReadingField: NSTextField {
    override func draw(_ dirtyRect: NSRect) {
        let height = min(bounds.height, intrinsicContentSize.height)
        let rect = NSRect(x: 0, y: floor((bounds.height-height)/2), width: bounds.width, height: height)
        cell?.draw(withFrame: rect, in: self)
    }
}

// Share table metrics and adaptive row backgrounds across the three live inventories.
final class TelemetryTable: NSTableView {
    init(label: String, height: CGFloat) {
        super.init(frame: .zero)
        style = .plain
        backgroundColor = PanelInk.paper
        rowHeight = height
        intercellSpacing = NSSize(width: 12, height: 0)
        columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        allowsColumnReordering = false
        allowsColumnResizing = false
        setAccessibilityLabel(label)
    }
    required init?(coder: NSCoder) { fatalError() }

    func attach(to scroll: NSScrollView) {
        scroll.documentView = self
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
    }

    func decorate(_ rowView: NSTableRowView, row: Int) {
        rowView.backgroundColor = row.isMultiple(of: 2) ? PanelInk.paper : PanelInk.inset
    }

    func textCell(_ id: NSUserInterfaceItemIdentifier, numeric: Bool, weight: NSFont.Weight = .regular) -> NSTextField {
        let field = makeView(withIdentifier: id, owner: nil) as? ReadingField ?? ReadingField(labelWithString: "")
        field.lineBreakMode = .byTruncatingTail
        field.maximumNumberOfLines = 1
        field.identifier = id
        field.font = numeric ? .monospacedDigitSystemFont(ofSize: 13, weight: weight) : .systemFont(ofSize: 13, weight: weight)
        field.alignment = numeric ? .right : .left
        // System label colors automatically follow the native selected-row style.
        field.textColor = .labelColor
        return field
    }
}

final class ReadingList: PanelView, NSTableViewDataSource, NSTableViewDelegate {
    private let title = PanelInk.text(size: 16, weight: .semibold)
    private let table: TelemetryTable
    private let scroll = NSScrollView()
    private let empty = PanelInk.text("No readings available", size: 12, tone: PanelInk.muted)
    private var items: [[String]] = []
    init(_ label: String, columns: [String]) {
        table = TelemetryTable(label: label, height: 30)
        super.init(PanelInk.paper, border:true, corners:14)
        title.stringValue = "Live " + label.prefix(1).lowercased() + label.dropFirst()
        empty.alignment = .center
        table.delegate = self; table.dataSource = self
        for (i, name) in columns.enumerated() {
            let c = NSTableColumn(identifier: .init(String(i)))
            c.title = name; c.width = i == 0 ? 165 : 122; c.minWidth = i == 0 ? 70 : 83
            c.resizingMask = i == 0 ? .autoresizingMask : []
            c.headerCell.alignment = i == 0 ? .left : .right
            table.addTableColumn(c)
        }
        table.attach(to: scroll)
        for v in [title,scroll,empty] as [NSView] { addSubview(v) }
    }
    required init?(coder: NSCoder) { fatalError() }
    func put(_ items: [[String]]) {
        if self.items == items { return }
        let selected = self.items.indices.contains(table.selectedRow) ? self.items[table.selectedRow].first : nil
        self.items = items
        empty.isHidden = !items.isEmpty
        table.reloadData()
        if let selected, let row = items.firstIndex(where: { $0.first == selected }) {
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        } else { table.deselectAll(nil) }
    }
    override func layout() {
        super.layout()
        title.frame = .init(x:14,y:11,width:bounds.width-28,height:23)
        scroll.frame = .init(x:10,y:41,width:bounds.width-20,height:bounds.height-51)
        empty.frame = .init(x:15,y:scroll.frame.midY,width:bounds.width-30,height:20)
    }
    func tableView(_ tableView: NSTableView, didAdd rowView: NSTableRowView, forRow row: Int) {
        table.decorate(rowView, row: row)
    }
    func numberOfRows(in tableView: NSTableView) -> Int { items.count }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let c = tableColumn, let n = Int(c.identifier.rawValue), items.indices.contains(row), items[row].indices.contains(n) else { return nil }
        let f = table.textCell(c.identifier, numeric:n != 0, weight:n == 0 ? .medium : .regular)
        f.stringValue = items[row][n]
        f.toolTip = f.stringValue
        return f
    }
}

final class RankedPanel: PanelView, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    private let title = PanelInk.text("Running processes", size: 16, weight: .semibold)
    private let count = PanelInk.text("Collecting processes…", size: 11, tone: PanelInk.muted)
    private let table = TelemetryTable(label: "Processes sorted by CPU or memory", height: 32)
    private let scroll = NSScrollView(), search = NSSearchField()
    private let rank = PanelSelector(["CPU", "Memory"], label: "Sort processes by")
    private let empty = PanelInk.text("Collecting processes…", size: 12, tone: PanelInk.muted)
    private let selection = PanelInk.text(size: 12, weight: .medium)
    private let readings = PanelInk.text(size: 12, weight: .medium, tone: PanelInk.muted)
    private let reveal = NSButton(title: "Show row", target: nil, action: nil)
    private var candidates: [ProcessSample] = [], rows: [ProcessSample] = []
    private var listed = 0
    private var reloading = false
    init() {
        super.init(PanelInk.paper, border:true, corners:14)
        rank.target = self; rank.action = #selector(changeRanking)
        rank.toolTip = "Rank processes by CPU use or resident memory, highest first."
        empty.alignment = .center
        search.placeholderString = "Name or #PID"; search.delegate = self
        search.toolTip = "Search for a name or PID. Use #423 to match only PID 423."
        search.setAccessibilityLabel("Find process by name or PID")
        search.setAccessibilityHelp(search.toolTip)
        count.setAccessibilityLabel("Process summary")
        readings.alignment = .right
        reveal.target = self
        reveal.action = #selector(showSelectedRow)
        reveal.bezelStyle = .rounded
        reveal.setAccessibilityLabel("Show selected process in list")
        reveal.toolTip = "Find the selected process at its current rank."
        table.delegate = self; table.dataSource = self
        for (id, title, width) in [("name", "Process", 200), ("pid", "PID", 56), ("cpu", "CPU", 78), ("rss", "Resident memory", 128)] {
            let c = NSTableColumn(identifier: .init(id))
            c.title = title; c.width = CGFloat(width); c.minWidth = id == "name" ? 78 : CGFloat(width)
            c.resizingMask = id == "name" ? .autoresizingMask : []
            c.headerCell.alignment = id == "name" ? .left : .right
            table.addTableColumn(c)
        }
        table.attach(to: scroll)
        for v in [title,count,rank,search,scroll,empty,selection,readings,reveal] as [NSView] { addSubview(v) }
        updateSelection()
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        let width = bounds.width, stacked = width < 700
        let controlsY: CGFloat = stacked ? 40 : 17
        let tableY: CGFloat = stacked ? 82 : 65
        let titleWidth = min(156, title.intrinsicContentSize.width.rounded(.up))
        title.frame = .init(x:14,y:11,width:stacked ? titleWidth : width-390,height:23)
        count.alignment = stacked ? .right : .left
        count.frame = stacked ? .init(x:titleWidth+22,y:15,width:width-titleWidth-37,height:18) : .init(x:14,y:36,width:width-386,height:18)
        let searchX: CGFloat = stacked ? 14 : width-368
        search.frame = .init(x:searchX,y:controlsY,width:width-searchX-158,height:28)
        rank.frame = .init(x:width-146,y:controlsY,width:132,height:28)
        let footer: CGFloat = reveal.isHidden ? 0 : 34
        scroll.frame = .init(x:10,y:tableY,width:width-20,height:bounds.height-tableY-10-footer)
        // AppKit may leave the first column at its initial width in a newly
        // attached compact panel, clipping resident memory off the right edge.
        let columns = table.tableColumns
        let fixedWidth = columns.dropFirst().reduce(CGFloat(0)) { $0 + $1.width }
        let spacing = table.intercellSpacing.width * CGFloat(columns.count)
        let nameWidth = max(columns[0].minWidth, scroll.contentSize.width - fixedWidth - spacing)
        if columns[0].width != nameWidth { columns[0].width = nameWidth }
        empty.frame = .init(x:14,y:scroll.frame.midY,width:width-28,height:22)
        if !reveal.isHidden {
            reveal.frame = .init(x:width-101,y:bounds.height-37,width:88,height:28)
            readings.frame = .init(x:reveal.frame.minX-190,y:bounds.height-32,width:182,height:18)
            selection.frame = .init(x:14,y:readings.frame.minY,width:readings.frame.minX-22,height:18)
        }
    }
    func put(_ sample: SystemSample) {
        candidates = sample.processes; listed = sample.listedProcessCount
        reloadRows()
    }
    func focusSearch() {
        window?.makeFirstResponder(search)
        search.currentEditor()?.selectAll(nil)
    }
    func controlTextDidChange(_ obj: Notification) { changeRanking() }
    @objc private func changeRanking() {
        reloadRows()
        if !rows.isEmpty { table.scrollRowToVisible(0) }
    }
    func tableView(_ tableView: NSTableView, didClick column: NSTableColumn) {
        switch column.identifier.rawValue {
        case "cpu": rank.selectedSegment = 0
        case "rss": rank.selectedSegment = 1
        default: return
        }
        changeRanking()
    }
    private var selectedProcess: ProcessSample? {
        rows.indices.contains(table.selectedRow) ? rows[table.selectedRow] : nil
    }
    func tableViewSelectionDidChange(_ notification: Notification) {
        if !reloading { updateSelection() }
    }
    private func updateSelection() {
        let process = selectedProcess
        let hidden = process == nil
        if reveal.isHidden != hidden {
            for view in [selection, readings, reveal] as [NSView] { view.isHidden = hidden }
            needsLayout = true
        }
        guard let process else { return }
        selection.stringValue = "#\(process.pid)   \(process.name)"
        selection.toolTip = selection.stringValue
        readings.stringValue = "CPU \(PanelValue.percent(process.cpuPercent))   ·   \(PanelValue.bytes(process.residentBytes))"
        readings.toolTip = "Selected process CPU and resident memory"
    }
    @objc private func showSelectedRow() {
        guard selectedProcess != nil else { return }
        window?.makeFirstResponder(table)
        table.scrollRowToVisible(table.selectedRow)
    }
    private func updateSummary(filtered: Bool) {
        let heading = filtered ? (rows.count == 1 ? "1 match" : "\(rows.count) matches") : "Running processes"
        if title.stringValue != heading {
            title.stringValue = heading
            needsLayout = true
        }
        guard filtered, !rows.isEmpty else {
            count.stringValue = (listed > 0 && !filtered ? "\(rows.count) readable  ·  " : "") + "100% CPU = one core"
            count.toolTip = nil
            count.setAccessibilityHelp(nil)
            return
        }
        // A newly started process has no CPU baseline yet. Report coverage
        // separately for each subtotal instead of counting missing data as zero.
        func total(_ read: (ProcessSample) -> Double?, format: (Double) -> String) -> String {
            var sum = 0.0, measured = 0
            for row in rows {
                guard let value = read(row), value.isFinite, value >= 0 else { continue }
                sum += value
                measured += 1
            }
            guard measured > 0 else { return "—" }
            let coverage = measured == rows.count ? "" : " (\(measured)/\(rows.count))"
            return format(sum) + coverage
        }
        let cpu = total(\.cpuPercent) { PanelValue.percent($0) }
        let memory = total({ $0.residentBytes.map { Double($0) } }) { PanelValue.scaled($0, suffix: "") }
        count.stringValue = "Total CPU \(cpu)  ·  Memory \(memory)"
        count.toolTip = "Totals for matching processes. Counts show how many reported each value. 100% CPU is one core. Resident memory can count shared pages more than once."
        count.setAccessibilityHelp(count.toolTip)
    }
    private func reloadRows() {
        let selected = selectedProcess
        let term = search.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
        let byMemory = rank.selectedSegment == 1
        let pidOnly = term.hasPrefix("#") && term.count > 1 && term.dropFirst().allSatisfy(\.isNumber)
        let pid = Int32(pidOnly ? String(term.dropFirst()) : term)
        rows = term.isEmpty ? candidates : candidates.filter {
            $0.pid == pid || (!pidOnly && $0.name.localizedCaseInsensitiveContains(term))
        }
        func precedes(_ a: ProcessSample, _ b: ProcessSample) -> Bool {
            if byMemory {
                if (a.residentBytes == nil) != (b.residentBytes == nil) { return b.residentBytes == nil }
                let x = a.residentBytes ?? 0, y = b.residentBytes ?? 0
                if x != y { return x > y }
            } else {
                let x = a.cpuPercent ?? -1, y = b.cpuPercent ?? -1
                if x != y { return x > y }
            }
            return a.pid < b.pid
        }
        // The sampler already orders live snapshots by CPU. Filtering keeps that order.
        if zip(rows, rows.dropFirst()).contains(where: { precedes($1, $0) }) {
            rows.sort(by: precedes)
        }
        updateSummary(filtered: !term.isEmpty)
        let key = byMemory ? "rss" : "cpu"
        for column in table.tableColumns where ["cpu", "rss"].contains(column.identifier.rawValue) {
            let indicator = column.identifier.rawValue == key ? NSImage(systemSymbolName: "chevron.down", accessibilityDescription: "Highest first") : nil
            table.setIndicatorImage(indicator, in: column)
        }
        reloading = true
        table.reloadData()
        if let selected, let i = rows.firstIndex(where: {
            $0.pid == selected.pid && $0.name == selected.name && $0.started == selected.started
        }) {
            table.selectRowIndexes(IndexSet(integer:i), byExtendingSelection:false)
        } else { table.deselectAll(nil) }
        reloading = false
        updateSelection()
        empty.stringValue = candidates.isEmpty ? (listed > 0 ? "No readable processes" : "Collecting processes…") : "No matches. Try another name or PID."
        empty.isHidden = !rows.isEmpty
    }
    func tableView(_ tableView: NSTableView, didAdd rowView: NSTableRowView, forRow row: Int) {
        table.decorate(rowView, row: row)
    }
    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let c = tableColumn, rows.indices.contains(row) else { return nil }
        let id = c.identifier.rawValue, proc = rows[row]
        let active = id == (rank.selectedSegment == 1 ? "rss" : "cpu")
        let field = table.textCell(c.identifier, numeric:id != "name", weight:active ? .semibold : .regular)
        switch id {
        case "name": field.stringValue = proc.name
        case "pid": field.stringValue = String(proc.pid)
        case "cpu": field.stringValue = PanelValue.percent(proc.cpuPercent)
        default: field.stringValue = PanelValue.bytes(proc.residentBytes)
        }
        field.toolTip = field.stringValue
        return field
    }
}
