import AppKit

class DashboardCard: PanelView {
    var openDetail: (() -> Void)? {
        didSet {
            setAccessibilityRole(openDetail == nil ? .group : .button)
            setAccessibilityHelp(openDetail == nil ? nil : "Open Compute & memory")
            needsDisplay = true
            window?.invalidateCursorRects(for:self)
        }
    }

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
    override func drawFocusRingMask() { NSBezierPath(roundedRect:bounds,xRadius:8,yRadius:8).fill() }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if openDetail != nil { PanelInk.disclosure(in:bounds) }
    }
}

final class MemoryCard: DashboardCard {
    private var memory: MemoryBreakdown?
    private let usedColor = PanelInk.rgb(0x188AA7)
    private let remainingColor = PanelInk.rgb(0xC9DBE7)

    init() {
        super.init(PanelInk.paper, border: true, corners: 8)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        focusRingType = .exterior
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
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let radius: CGFloat = bounds.width < 230 ? 23 : 27
        let center = NSPoint(x: 13 + radius + 4, y: bounds.midY)
        let ringRect = NSRect(x: center.x-radius, y: center.y-radius, width: 2*radius, height: 2*radius)
        let ring = NSBezierPath(ovalIn: ringRect)
        ring.lineWidth = 7
        remainingColor.setStroke()
        ring.stroke()
        if let memory, memory.used > 0 {
            let path = NSBezierPath()
            path.appendArc(withCenter: center, radius: radius, startAngle: -90, endAngle: -90 + 360*memory.fraction)
            path.lineWidth = ring.lineWidth
            usedColor.setStroke()
            path.stroke()
        }
        let percent = memory.map { PanelValue.n(100 * $0.fraction, 0) + "%" } ?? "—"
        PanelInk.field(percent, in: NSRect(x: ringRect.minX-2, y: center.y-9, width: ringRect.width+4, height: 19),
                       color: PanelInk.ink, size: 13, weight: .semibold, alignment: .center)
        let x = ringRect.maxX + 14, width = bounds.width - x - 8
        PanelInk.field("Memory used", in: NSRect(x: x, y: 14, width: width, height: 18),
                       color: PanelInk.muted, size: 11, mono: false, weight: .semibold)
        guard let memory else {
            PanelInk.field("Unavailable", in: NSRect(x: x, y: 36, width: width, height: 24),
                           color: PanelInk.ink, size: 15, mono: false)
            return
        }
        let summary = "\(PanelValue.gib(memory.used)) of \(PanelValue.gib(memory.total)) GiB"
        let fontSize = PanelInk.fittedFont(summary,width:width,size:18,minimum:11,mono:false,weight:.semibold).pointSize
        PanelInk.field(summary, in: NSRect(x: x, y: 34, width: width, height: 26),
                       color: PanelInk.ink, size: fontSize, mono: false, weight: .semibold)
        remainingColor.setFill()
        NSBezierPath(ovalIn: NSRect(x: x+1, y: 66, width: 7, height: 7)).fill()
        PanelInk.field("\(PanelValue.gib(memory.remaining)) GiB remaining",
                       in: NSRect(x: x+11, y: 61, width: width-11, height: 19),
                       color: PanelInk.muted, size: 11, mono: false)
    }
}

final class GaugeCard: DashboardCard {
    private let label = PanelInk.text(size: 11, weight: .semibold, tone: PanelInk.muted)
    private let value = PanelInk.text("—", size: 27, weight: .medium, mono: true)
    private let note = PanelInk.text(size: 11, tone: PanelInk.muted)
    private var fraction: CGFloat?
    init() {
        super.init(PanelInk.paper, border: true, corners: 8)
        for v in [label, value, note] { addSubview(v) }
        setAccessibilityElement(true); setAccessibilityRole(.group)
        focusRingType = .exterior
    }
    required init?(coder: NSCoder) { fatalError() }
    func put(_ name: String, _ reading: String, _ explanation: String, _ amount: Double? = nil) {
        label.stringValue = name
        value.stringValue = reading
        note.stringValue = explanation
        fraction = amount.map { min(1, max(0, $0/100)) }
        toolTip = "\(name): \(reading). \(explanation)"
        setAccessibilityLabel(name)
        setAccessibilityValue("\(reading). \(explanation)")
        needsLayout = true
        needsDisplay = true
    }
    override func layout() {
        super.layout()
        let w = max(1,bounds.width - 26)
        label.frame = .init(x: 13, y: 9, width: w-(openDetail == nil ? 0 : 17), height: 17)
        value.font = PanelInk.fittedFont(value.stringValue, width:w-3, size:28, minimum:15, mono:true)
        value.frame = .init(x: 12, y: 26, width: w+2, height: 36)
        note.frame = .init(x: 13, y: 62, width: w, height: 17)
    }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let fraction else { return }
        let count = 24, gap: CGFloat = 2
        let width = (bounds.width - 26 - CGFloat(count-1)*gap)/CGFloat(count)
        PanelInk.rule.withAlphaComponent(0.6).setFill()
        let track = NSBezierPath(), active = NSBezierPath()
        for i in 0..<count {
            let segment = NSRect(x: 13+CGFloat(i)*(width+gap),y: bounds.height-11,width: width,height: 4)
            if CGFloat(i) < (fraction*CGFloat(count)).rounded() { active.appendRect(segment) } else { track.appendRect(segment) }
        }
        track.fill(); PanelInk.muted.setFill(); active.fill()
    }
}

final class ReadingsStrip: PanelView {
    private var items: [(String,String)] = []
    init() {
        super.init(PanelInk.paper, border: true, corners: 8)
        setAccessibilityElement(true); setAccessibilityRole(.group)
        setAccessibilityLabel("Current readings")
    }
    required init?(coder: NSCoder) { fatalError() }
    func put(_ items: [(String,String)]) {
        self.items = items
        setAccessibilityValue(items.map { $0.0 + ": " + $0.1 }.joined(separator: ", "))
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard !items.isEmpty else { return }
        let columns = bounds.width < 600 ? 2 : items.count
        let width = bounds.width / CGFloat(columns)
        let rowHeight = bounds.height / CGFloat((items.count+columns-1)/columns)
        for (i, item) in items.enumerated() {
            let x = CGFloat(i % columns)*width, y = CGFloat(i / columns)*rowHeight
            PanelInk.rule.setFill()
            if i % columns > 0 { NSBezierPath(rect:.init(x:x,y:y+8,width:1,height:rowHeight-16)).fill() }
            if i == columns { NSBezierPath(rect:.init(x:12,y:y,width:bounds.width-24,height:1)).fill() }
            PanelInk.field(item.0, in: .init(x:x+12,y:y+5,width:width-22,height:16),color:PanelInk.muted,size:11,mono:false)
            PanelInk.field(item.1, in: .init(x:x+12,y:y+22,width:width-22,height:20),color:PanelInk.ink,size:13,weight:.medium)
        }
    }
}

private final class CoreGrid: NSView {
    override var isFlipped: Bool { true }
    var cores: [CoreUsage] = [] { didSet { needsDisplay = true } }

    private func columns(_ width: CGFloat) -> Int { max(2, min(6, Int(width/151))) }

    func minimumHeight(at width: CGFloat) -> CGFloat {
        let count = columns(width)
        return max(1, CGFloat((cores.count+count-1)/count) * 20)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard !cores.isEmpty else {
            PanelInk.field("Per-core readings unavailable",in:bounds,color:PanelInk.muted,size:12)
            return
        }
        let count = columns(bounds.width)
        let rows = (cores.count+count-1)/count
        let cellW = bounds.width/CGFloat(count)
        let cellH = min(35,bounds.height/CGFloat(rows))
        for (i,core) in cores.enumerated() {
            let x = CGFloat(i % count)*cellW, y = CGFloat(i / count)*cellH
            let label = (core.kind.map { $0 + " " } ?? "") + String(format: "%02d",core.index)
            let end = x + cellW - 12
            PanelInk.field(label,in:.init(x:x,y:y,width:40,height:16),color:PanelInk.muted,size:10.5)
            PanelInk.field(core.percent.map { PanelValue.n($0,0) + "%" } ?? "—",in:.init(x:end-37,y:y,width:37,height:16),
                           color:PanelInk.ink,size:10.5,weight:.semibold,alignment:.right)
            let meter = NSRect(x:x+42,y:y+4,width:max(8,end-x-84),height:5)
            PanelInk.rule.withAlphaComponent(0.55).setFill(); NSBezierPath(rect:meter).fill()
            if let v = core.percent, v > 0 {
                (core.kind == "E" ? PanelInk.orangeInk : PanelInk.ink).setFill()
                NSBezierPath(rect:.init(x:meter.minX,y:meter.minY,width:max(1,meter.width*min(v/100,1)),height:meter.height)).fill()
            }
        }
    }
}

final class CorePanel: PanelView {
    private let grid = CoreGrid()
    private let scroller = NSScrollView()
    private let legend = PanelInk.text(size:10,tone:PanelInk.muted,mono:true)

    init() {
        super.init(PanelInk.paper,border:true,corners:8)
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
        legend.frame = .init(x:170,y:10,width:max(1,bounds.width-184),height:18)
        scroller.frame = .init(x:14,y:37,width:max(1,bounds.width-28),height:max(1,bounds.height-43))
        let width = scroller.contentSize.width
        let newSize = NSSize(width:width,height:max(scroller.contentSize.height,grid.minimumHeight(at:width)))
        if grid.frame.size != newSize { grid.setFrameSize(newSize) }
    }
    override func draw(_ dirtyRect:NSRect) {
        super.draw(dirtyRect)
        PanelInk.field("Logical cores",in:.init(x:14,y:10,width:170,height:22),color:PanelInk.ink,size:15,mono:false,weight:.semibold)
    }
}

final class ReadingList: PanelView, NSTableViewDataSource, NSTableViewDelegate {
    private let title = PanelInk.text(size: 15, weight: .semibold)
    private let table = NSTableView()
    private let scroll = NSScrollView()
    private let empty = PanelInk.text("No readings available", size: 12, tone: PanelInk.muted)
    private var items: [[String]] = []
    init(_ label: String, columns: [String]) {
        super.init(PanelInk.paper, border:true, corners:8)
        title.stringValue = label
        table.style = .plain; table.backgroundColor = PanelInk.paper; table.rowHeight = 25
        table.intercellSpacing = NSSize(width:12,height:0)
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.delegate = self; table.dataSource = self
        table.allowsColumnReordering = false; table.allowsColumnResizing = false
        table.setAccessibilityLabel(label)
        for (i, name) in columns.enumerated() {
            let c = NSTableColumn(identifier: .init(String(i)))
            c.title = name; c.width = i == 0 ? 165 : 122; c.minWidth = i == 0 ? 70 : 83
            c.resizingMask = i == 0 ? .autoresizingMask : []
            c.headerCell.alignment = i == 0 ? .left : .right
            table.addTableColumn(c)
        }
        scroll.documentView = table
        scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true; scroll.drawsBackground = false
        for v in [title,scroll,empty] as [NSView] { addSubview(v) }
    }
    required init?(coder: NSCoder) { fatalError() }
    func put(_ items: [[String]]) {
        if self.items == items { return }
        self.items = items
        empty.isHidden = !items.isEmpty; table.reloadData()
    }
    override func layout() {
        super.layout()
        title.frame = .init(x:14,y:10,width:bounds.width-28,height:23)
        scroll.frame = .init(x:8,y:36,width:bounds.width-16,height:bounds.height-44)
        empty.frame = .init(x:15,y:70,width:bounds.width-30,height:20)
    }
    func numberOfRows(in tableView: NSTableView) -> Int { items.count }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let c = tableColumn, let n = Int(c.identifier.rawValue), items.indices.contains(row), items[row].indices.contains(n) else { return nil }
        let f = tableView.makeView(withIdentifier:c.identifier,owner:self) as? NSTextField ?? PanelInk.text(size:12,mono:n != 0)
        f.identifier = c.identifier; f.stringValue = items[row][n]; f.alignment = n == 0 ? .left : .right
        f.toolTip = f.stringValue
        return f
    }
}

final class RankedPanel: PanelView, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    private let title = PanelInk.text("Process table", size: 16, weight: .semibold)
    private let count = PanelInk.text("Collecting processes…", size: 11, tone: PanelInk.muted)
    private let table = NSTableView(), scroll = NSScrollView(), search = NSSearchField()
    private let rank = PanelSelector(["CPU", "Memory"], label: "Sort processes by")
    private let empty = PanelInk.text("Collecting processes…", size: 12, tone: PanelInk.muted)
    private var candidates: [ProcessSample] = [], rows: [ProcessSample] = []
    private var listed = 0
    init() {
        super.init(PanelInk.paper, border:true, corners:8)
        rank.target = self; rank.action = #selector(reloadRows)
        search.placeholderString = "Find a process"; search.delegate = self
        search.setAccessibilityLabel("Find process by name or PID")
        table.delegate = self; table.dataSource = self; table.style = .plain
        table.backgroundColor = PanelInk.paper; table.rowHeight = 26
        table.intercellSpacing = NSSize(width:12,height:0); table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.allowsColumnReordering = false; table.allowsColumnResizing = false; table.setAccessibilityLabel("Processes sorted by CPU or memory")
        for (id, title, width) in [("name", "Process", 200), ("pid", "PID", 70), ("cpu", "CPU", 80), ("rss", "Resident memory", 121)] {
            let c = NSTableColumn(identifier: .init(id))
            c.title = title; c.width = CGFloat(width); c.minWidth = id == "name" ? 78 : CGFloat(width)
            c.resizingMask = id == "name" ? .autoresizingMask : []
            c.headerCell.alignment = id == "name" ? .left : .right
            table.addTableColumn(c)
        }
        scroll.documentView = table; scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true; scroll.drawsBackground = false
        for v in [title,count,rank,search,scroll,empty] as [NSView] { addSubview(v) }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        let stacked = bounds.width < 555
        let controlsY: CGFloat = stacked ? 39 : 9
        let tableY: CGFloat = stacked ? 98 : 59
        title.frame = .init(x:14,y:11,width:stacked ? bounds.width-28 : bounds.width-319,height:23)
        count.frame = .init(x:14,y:tableY-23,width:bounds.width-28,height:18)
        let searchX: CGFloat = stacked ? 14 : bounds.width-300
        search.frame = .init(x:searchX,y:controlsY,width:bounds.width-searchX-137,height:26)
        rank.frame = .init(x:bounds.width-125,y:controlsY,width:112,height:26)
        scroll.frame = .init(x:8,y:tableY,width:bounds.width-16,height:bounds.height-tableY-9)
        empty.frame = .init(x:14,y:tableY+43,width:bounds.width-28,height:22)
    }
    func put(_ sample: SystemSample) {
        candidates = sample.processes; listed = sample.listedProcessCount
        reloadRows()
    }
    func focusSearch() {
        window?.makeFirstResponder(search)
        search.currentEditor()?.selectAll(nil)
    }
    func controlTextDidChange(_ obj: Notification) { reloadRows() }
    @objc private func reloadRows() {
        let selected = rows.indices.contains(table.selectedRow) ? rows[table.selectedRow].pid : nil
        let term = search.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
        let byMemory = rank.selectedSegment == 1
        rows = candidates.filter { term.isEmpty || $0.name.localizedCaseInsensitiveContains(term) || String($0.pid).contains(term) }.sorted { a,b in
            if byMemory {
                let x = a.residentBytes ?? 0, y = b.residentBytes ?? 0
                if x != y { return x > y }
            } else {
                let x = a.cpuPercent ?? -1, y = b.cpuPercent ?? -1
                if x != y { return x > y }
            }
            return a.pid < b.pid
        }
        count.stringValue = listed > 0 ? "Showing \(rows.count) of \(candidates.count) readable  ·  100% CPU = one core" : "100% CPU = one core"
        table.reloadData()
        if let selected, let i = rows.firstIndex(where:{$0.pid == selected}) {
            table.selectRowIndexes(IndexSet(integer:i), byExtendingSelection:false)
        } else { table.deselectAll(nil) }
        empty.stringValue = candidates.isEmpty ? (listed > 0 ? "No readable processes" : "Collecting processes…") : "No matching process"
        empty.isHidden = !rows.isEmpty
    }
    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let c = tableColumn, rows.indices.contains(row) else { return nil }
        let id = c.identifier.rawValue, proc = rows[row]
        let field = tableView.makeView(withIdentifier:c.identifier,owner:self) as? NSTextField ?? PanelInk.text(size:12,mono:id != "name")
        field.identifier = c.identifier
        field.alignment = id == "name" ? .left : .right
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
