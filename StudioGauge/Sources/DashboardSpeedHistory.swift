import AppKit

private final class SpeedHistoryCell: NSTableCellView {
    let when = PanelInk.text(size:12,weight:.medium)
    let origin = PanelInk.text(size:10.5,tone:PanelInk.muted)
    override var isFlipped: Bool { true }
    override init(frame:NSRect) { super.init(frame:frame); addSubview(when); addSubview(origin) }
    required init?(coder:NSCoder) { fatalError() }
    override var backgroundStyle: NSView.BackgroundStyle {
        didSet {
            when.textColor = backgroundStyle == .emphasized ? .alternateSelectedControlTextColor : PanelInk.ink
            origin.textColor = backgroundStyle == .emphasized ? .alternateSelectedControlTextColor : PanelInk.muted
        }
    }
    override func layout() {
        super.layout()
        when.frame = .init(x:0,y:origin.isHidden ? (bounds.height-17)/2 : 2,width:bounds.width,height:17)
        origin.frame = .init(x:0,y:19,width:bounds.width,height:15)
    }
}

final class SpeedHistoryPanel: PanelView, NSTableViewDelegate, NSTableViewDataSource {
    private let title = PanelInk.text("Test history",size:17,weight:.semibold)
    private let count = PanelInk.text(size:11,tone:PanelInk.muted)
    private let comparison = NSTextField(wrappingLabelWithString:"")
    private let scroll = NSScrollView()
    private let table = NSTableView()
    private let noRows = PanelInk.text("Completed tests are saved on this Mac.",size:12,tone:PanelInk.muted)
    private let inspect = NSButton(title:"View result",target:nil,action:nil)
    private var tests: [SpeedTestResult] = []
    private var updating = false
    private var running = false
    var onPick: ((SpeedTestResult)->Void)?
    var onInspect: (() -> Void)?

    init() {
        super.init(PanelInk.paper,border:true,corners:8)
        title.font = PanelInk.displayFont(size:18)
        comparison.font = .systemFont(ofSize:11.5,weight:.medium); comparison.textColor = PanelInk.muted
        comparison.setAccessibilityLabel("Previous test comparison")
        comparison.maximumNumberOfLines = 0
        comparison.lineBreakMode = .byWordWrapping
        count.alignment = .right
        inspect.bezelStyle = .rounded; inspect.target = self; inspect.action = #selector(openSelection)
        inspect.setAccessibilityLabel("View selected speed test")
        table.style = .plain; table.backgroundColor = PanelInk.paper; table.rowHeight = 35
        table.allowsMultipleSelection = false; table.allowsEmptySelection = true
        table.intercellSpacing = NSSize(width:8,height:0)
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.allowsColumnResizing = false; table.allowsColumnReordering = false
        table.setAccessibilityLabel("Test history")
        table.target = self; table.doubleAction = #selector(openSelection)
        for (id,name,width) in [("date","Date and provider",180),("download","Down (Mbps)",87),("upload","Up (Mbps)",80),("idle","Idle (ms)",66)] {
            let c = NSTableColumn(identifier:.init(id)); c.title = name; c.width = CGFloat(width)
            c.minWidth = id == "date" ? 74 : CGFloat(width)
            c.resizingMask = id == "date" ? .autoresizingMask : []
            c.headerCell.alignment = id == "date" ? .left : .right
            table.addTableColumn(c)
        }
        table.delegate = self; table.dataSource = self
        scroll.documentView = table; scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true; scroll.drawsBackground = false
        for v in [title,count,comparison,scroll,noRows,inspect] as [NSView] { addSubview(v) }
    }
    required init?(coder:NSCoder) { fatalError() }

    func display(_ rows: [SpeedTestResult], selected: Date?, running: Bool, problem: String?) {
        updating = true
        defer { updating = false }
        self.running = running
        tests = rows
        let selectedRow = selected.flatMap { date in rows.firstIndex { $0.finishedAt == date } }
        count.stringValue = "\(rows.count) saved "+(rows.count == 1 ? "test" : "tests")
        table.reloadData()
        if let i = selectedRow { table.selectRowIndexes(IndexSet(integer:i),byExtendingSelection:false) }
        else { table.deselectAll(nil) }
        noRows.isHidden = !rows.isEmpty
        noRows.stringValue = problem == nil ? "Completed tests are saved on this Mac." : "No saved results available."
        let selection = selectedRow.flatMap { rows[$0] }
        inspect.isHidden = selection == nil || running
        comparison.textColor = problem == nil ? PanelInk.muted : PanelInk.orangeInk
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
        let inner = max(1,width-28), hasNote = !comparison.stringValue.isEmpty
        var y: CGFloat = 42
        if hasNote {
            let h = max(17,ceil(comparison.cell?.cellSize(forBounds:.init(x:0,y:0,width:inner,height:1000)).height ?? 17))
            if place { comparison.frame = .init(x:14,y:y,width:inner,height:h) }
            y += h+6
        } else if place { comparison.frame = .zero }
        let visibleRows = min(4,max(1,tests.count))
        let height = y+CGFloat(visibleRows)*35+35
        if place {
            title.frame = .init(x:14,y:10,width:150,height:24)
            inspect.frame = .init(x:width-106,y:7,width:94,height:27)
            let right = inspect.isHidden ? width-15 : inspect.frame.minX-9
            count.frame = .init(x:157,y:15,width:max(0,right-157),height:16)
            scroll.frame = .init(x:7,y:y,width:width-14,height:height-y-7)
            noRows.frame = .init(x:15,y:y+30,width:inner,height:20)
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
        label.font = .monospacedSystemFont(ofSize:12,weight:.regular)
        label.alignment = .right
        switch c.identifier.rawValue {
        case "download": label.stringValue = PanelValue.n(result.downloadMbps,2)
        case "upload": label.stringValue = PanelValue.n(result.uploadMbps,2)
        default: label.stringValue = result.idleLatencyMS.map { PanelValue.n($0,1) } ?? "—"
        }
        return cell
    }
}
