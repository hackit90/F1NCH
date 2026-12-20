import AppKit

private final class SpeedHistoryCell: NSTableCellView {
    let when = PanelInk.text(size:12,weight:.medium)
    let origin = PanelInk.text(size:10.5,tone:PanelInk.muted)
    var tone = PanelInk.ink { didSet { updateTextColors() } }
    override var isFlipped: Bool { true }
    override init(frame:NSRect) { super.init(frame:frame); addSubview(when); addSubview(origin) }
    required init?(coder:NSCoder) { fatalError() }
    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { updateTextColors() }
    }
    private func updateTextColors() {
        when.textColor = backgroundStyle == .emphasized ? .alternateSelectedControlTextColor : tone
        origin.textColor = backgroundStyle == .emphasized ? .alternateSelectedControlTextColor : PanelInk.muted
    }
    override func layout() {
        super.layout()
        when.frame = .init(x:0,y:origin.isHidden ? (bounds.height-17)/2 : 4,width:bounds.width,height:17)
        origin.frame = .init(x:0,y:21,width:bounds.width,height:15)
    }
}

final class SpeedHistoryPanel: PanelView, NSTableViewDelegate, NSTableViewDataSource {
    private let title = PanelInk.text("Test history",size:17,weight:.semibold)
    private let count = PanelInk.text(size:12,weight:.medium,tone:PanelInk.muted)
    private let comparison = NSTextField(wrappingLabelWithString:"")
    private let scroll = NSScrollView()
    private let table = NSTableView()
    private let noRows = PanelInk.text("Completed tests are saved on this Mac.",size:12,tone:PanelInk.muted)
    private let inspect = NSButton(title:"View result",target:nil,action:nil)
    private var tests: [SpeedTestResult] = []
    private var updating = false
    private var showsDetails = false
    private var running = false
    var onPick: ((SpeedTestResult)->Void)?
    var onInspect: (() -> Void)?

    init() {
        super.init(PanelInk.paper,border:true,corners:14)
        comparison.font = .systemFont(ofSize:12,weight:.medium); comparison.textColor = PanelInk.muted
        comparison.setAccessibilityLabel("Previous test comparison")
        comparison.maximumNumberOfLines = 0
        comparison.lineBreakMode = .byWordWrapping
        noRows.alignment = .center
        inspect.bezelStyle = .rounded; inspect.target = self; inspect.action = #selector(openSelection)
        inspect.image = NSImage(systemSymbolName: "arrow.up", accessibilityDescription: nil)
        inspect.imagePosition = .imageLeading
        inspect.setAccessibilityLabel("View selected speed test")
        table.style = .plain; table.backgroundColor = PanelInk.paper; table.rowHeight = 40
        table.allowsMultipleSelection = false; table.allowsEmptySelection = true
        table.intercellSpacing = NSSize(width:8,height:0)
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.allowsColumnResizing = false; table.allowsColumnReordering = false
        table.setAccessibilityLabel("Test history")
        table.target = self; table.doubleAction = #selector(openSelection)
        let columns = [("date","Date and provider",180),("download","Down (Mbps)",90),("upload","Up (Mbps)",78),
                       ("idle","Idle (ms)",64),("downloadLatency","Down (ms)",78),("uploadLatency","Up (ms)",72),("jitter","Jitter (ms)",74)]
        for (index, definition) in columns.enumerated() {
            let (id, name, width) = definition
            let c = NSTableColumn(identifier:.init(id)); c.title = name; c.width = CGFloat(width)
            c.minWidth = id == "date" ? 74 : CGFloat(width)
            c.resizingMask = id == "date" ? .autoresizingMask : []
            c.headerCell.alignment = id == "date" ? .left : .right
            c.isHidden = index >= 4
            if id == "downloadLatency" { c.headerToolTip = "Latency during download" }
            if id == "uploadLatency" { c.headerToolTip = "Latency during upload" }
            if id == "jitter" { c.headerToolTip = "Idle jitter" }
            table.addTableColumn(c)
        }
        table.delegate = self; table.dataSource = self
        scroll.documentView = table; scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true; scroll.drawsBackground = false
        for v in [title,count,comparison,scroll,noRows,inspect] as [NSView] { addSubview(v) }
    }
    required init?(coder:NSCoder) { fatalError() }

    func replace(_ rows: [SpeedTestResult]) {
        updating = true
        defer { updating = false }
        tests = rows
        table.reloadData()
    }

    func display(selected: Date?, running: Bool, problem: String?) {
        updating = true
        defer { updating = false }
        self.running = running
        let rows = tests
        let selectedRow = selected.flatMap { date in rows.firstIndex { $0.finishedAt == date } }
        count.stringValue = "\(rows.count) saved "+(rows.count == 1 ? "test" : "tests")
        if let i = selectedRow {
            if i != table.selectedRow {
                table.selectRowIndexes(IndexSet(integer:i),byExtendingSelection:false)
                table.scrollRowToVisible(i)
            }
        } else { table.deselectAll(nil) }
        noRows.isHidden = !rows.isEmpty
        noRows.stringValue = problem == nil ? "Completed tests are saved on this Mac." : "No saved results available."
        let selection = selectedRow.flatMap { rows[$0] }
        inspect.isHidden = selection == nil || running
        comparison.toolTip = nil
        comparison.textColor = problem == nil ? PanelInk.muted : PanelInk.danger
        if let problem { comparison.stringValue = problem }
        else if let row = selectedRow, let current = selection {
            // Compare runs from the same provider. Older results used Apple's HTTP service.
            let older = rows.dropFirst(row+1).first { Self.provider($0) == Self.provider(current) }
            if let older {
                func delta(_ a: Double,_ b: Double) -> String {
                    guard b > 0 else { return "—" }
                    let d = (a-b)*100/b
                    return (d > 0 ? "+" : "")+PanelValue.n(d,1)+"%"
                }
                comparison.stringValue = "Vs. previous \(Self.provider(current)) test · Download \(delta(current.downloadMbps,older.downloadMbps)) · Upload \(delta(current.uploadMbps,older.uploadMbps))"
                comparison.toolTip = Self.stamp(older.finishedAt)
            } else { comparison.stringValue = "No earlier \(Self.provider(current)) result in history."; comparison.toolTip = nil }
        } else {
            comparison.stringValue = rows.isEmpty ? "" : (running ? "A measurement is in progress." : "Select a test to inspect its results.")
            comparison.toolTip = nil
        }
        comparison.setAccessibilityValue(comparison.stringValue)
        needsLayout = true
    }
    static func provider(_ r: SpeedTestResult) -> String { r.provider ?? "Apple" }
    static func stamp(_ date: Date) -> String { PanelValue.date.string(from:date)+" · "+PanelValue.clock.string(from:date) }
    static let shortDate = PanelValue.formatter("MMM d, HH:mm:ss")

    func height(at width:CGFloat,place:Bool = false) -> CGFloat {
        let inner = max(1,width-32), hasNote = !comparison.stringValue.isEmpty
        var y: CGFloat = 42
        if hasNote {
            let h = max(17,ceil(comparison.cell?.cellSize(forBounds:.init(x:0,y:0,width:inner,height:1000)).height ?? 17))
            if place { comparison.frame = .init(x:16,y:y,width:inner,height:h) }
            y += h+6
        } else if place { comparison.frame = .zero }
        let visibleRows = min(4,max(1,tests.count))
        // Allow for the native column header without a one-point scroll range.
        let header = max(30,ceil(table.headerView?.frame.height ?? 0))
        let height = y+CGFloat(visibleRows)*table.rowHeight+header+10
        if place {
            title.frame = .init(x:16,y:11,width:106,height:24)
            inspect.frame = .init(x:width-130,y:8,width:116,height:29)
            count.frame = .init(x:126,y:15,width:max(1,width-266),height:17)
            scroll.frame = .init(x:12,y:y,width:width-24,height:height-y-10)
            noRows.frame = .init(x:16,y:y+35,width:inner,height:20)
            if showsDetails != (width >= 724) {
                showsDetails = width >= 724
                for column in table.tableColumns.dropFirst(4) { column.isHidden = !showsDetails }
                table.sizeToFit()
            }
        }
        return height
    }
    override func layout() { super.layout(); _ = height(at:bounds.width,place:true) }
    func focusTable() {
        window?.makeFirstResponder(table)
        if !tests.isEmpty && table.selectedRow == -1 && !running { table.selectRowIndexes(IndexSet(integer:0),byExtendingSelection:false) }
    }
    @objc private func openSelection() { if !running, tests.indices.contains(table.selectedRow) { onInspect?() } }
    func numberOfRows(in tableView:NSTableView) -> Int { tests.count }
    func tableView(_ tableView:NSTableView,shouldSelectRow row:Int) -> Bool { !running }
    func tableViewSelectionDidChange(_ notification:Notification) {
        guard !updating, !running, tests.indices.contains(table.selectedRow) else { return }
        onPick?(tests[table.selectedRow])
    }
    func tableView(_ tableView:NSTableView,viewFor tableColumn:NSTableColumn?,row:Int) -> NSView? {
        guard let c=tableColumn, tests.indices.contains(row) else { return nil }
        let result = tests[row]
        if c.identifier.rawValue == "date" {
            let cell = tableView.makeView(withIdentifier:c.identifier,owner:self) as? SpeedHistoryCell ?? SpeedHistoryCell(frame:.zero)
            cell.identifier = c.identifier; cell.when.stringValue = Self.shortDate.string(from:result.finishedAt)
            cell.origin.stringValue = [Self.provider(result),result.interfaceName].compactMap{$0}.joined(separator:" · ")
            cell.toolTip = Self.stamp(result.finishedAt)+" · "+cell.origin.stringValue
            return cell
        }
        let cell = tableView.makeView(withIdentifier:c.identifier,owner:self) as? SpeedHistoryCell ?? SpeedHistoryCell(frame:.zero)
        cell.identifier = c.identifier; cell.origin.isHidden = true
        let label = cell.when
        label.font = .monospacedDigitSystemFont(ofSize:13,weight:.medium)
        label.setAccessibilityLabel(c.headerToolTip ?? c.title)
        label.alignment = .right
        switch c.identifier.rawValue {
        case "download": cell.tone = PanelInk.accent; label.stringValue = PanelValue.n(result.downloadMbps,2)
        case "upload": cell.tone = PanelInk.warm; label.stringValue = PanelValue.n(result.uploadMbps,2)
        case "downloadLatency": label.stringValue = PanelValue.units(result.downloadLatencyMS,"",1)
        case "uploadLatency": label.stringValue = PanelValue.units(result.uploadLatencyMS,"",1)
        case "jitter": label.stringValue = PanelValue.units(result.idleJitterMS,"",1)
        default: label.stringValue = PanelValue.units(result.idleLatencyMS,"",1)
        }
        return cell
    }
}
