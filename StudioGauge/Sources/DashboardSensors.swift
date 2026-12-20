import AppKit

private struct SensorRow {
    let key: String
    let group: String
    let name: String
    let detail: String
    let value: String
}

private final class SensorNameCell: NSTableCellView {
    private let name = PanelInk.text(size:12,weight:.medium)
    private let source = PanelInk.text(size:10,tone:PanelInk.muted,mono:true)
    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame:frame)
        addSubview(name); addSubview(source)
    }
    required init?(coder:NSCoder) { fatalError() }
    func update(_ row: SensorRow) {
        name.stringValue = row.name
        source.stringValue = row.detail
        toolTip = row.name + (row.detail.isEmpty ? "" : " · "+row.detail)
        setAccessibilityLabel(row.name); setAccessibilityValue(row.detail)
    }
    override var backgroundStyle: NSView.BackgroundStyle {
        didSet {
            name.textColor = backgroundStyle == .emphasized ? .alternateSelectedControlTextColor : PanelInk.ink
            source.textColor = backgroundStyle == .emphasized ? .alternateSelectedControlTextColor : PanelInk.muted
        }
    }
    override func layout() {
        super.layout()
        let width = max(1,bounds.width)
        name.frame = .init(x:0,y:source.stringValue.isEmpty ? 9 : 3,width:width,height:18)
        source.frame = .init(x:0,y:20,width:width,height:15)
    }
}

final class SensorInventory: PanelView, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    private let heading = PanelInk.text("Sensor inventory",size:17,weight:.semibold)
    private let count = PanelInk.text(size:11,tone:PanelInk.muted)
    private let search = NSSearchField()
    private let groups = NSPopUpButton()
    private let scroller = NSScrollView()
    private let table = NSTableView()
    private let empty = PanelInk.text(size:12,tone:PanelInk.muted)
    private var items: [SensorRow] = []
    private var filtered: [SensorRow] = []
    private var received = false

    init() {
        super.init(PanelInk.paper,border:true,corners:8)
        heading.font = PanelInk.displayFont(size:18)
        search.placeholderString = "Find a name or sensor key"
        search.setAccessibilityLabel("Filter sensors")
        search.delegate = self
        groups.setAccessibilityLabel("Sensor group")
        groups.addItem(withTitle:"All groups")
        groups.target = self; groups.action = #selector(applyFilter)
        table.style = .plain
        table.backgroundColor = PanelInk.paper
        table.rowHeight = 37
        table.intercellSpacing = NSSize(width:9,height:0)
        table.allowsColumnResizing = false
        table.allowsColumnReordering = false
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.setAccessibilityLabel("Sensor inventory")
        table.dataSource = self; table.delegate = self
        for (key,title,width) in [("name","Sensor",205),("group","Group",82),("value","Current value",112)] {
            let column = NSTableColumn(identifier:.init(key))
            column.title = title; column.width = CGFloat(width)
            column.minWidth = key == "name" ? 90 : CGFloat(width)
            column.resizingMask = key == "name" ? .autoresizingMask : []
            column.headerCell.alignment = key == "value" ? .right : .left
            table.addTableColumn(column)
        }
        scroller.documentView = table
        scroller.hasVerticalScroller = true; scroller.autohidesScrollers = true
        scroller.drawsBackground = false
        for v in [heading,count,search,groups,scroller,empty] as [NSView] { addSubview(v) }
        applyFilter()
    }
    required init?(coder:NSCoder) { fatalError() }
    func update(_ detail: SystemDetail?) {
        received = detail != nil
        var rows = (detail?.hardwareSensors ?? []).filter { $0.value.isFinite }.map { sensor in
            SensorRow(key:"hardware."+sensor.id,group:sensor.group,name:sensor.name,detail:sensor.id,
                      value:PanelValue.units(sensor.value," "+sensor.unit,sensor.unit == "V" || sensor.unit == "A" ? 2 : 1))
        }
        if rows.isEmpty, let detail {
            for (key,group,name,value,unit) in [
                ("cpu","CPU","CPU temperature",detail.cpuTemperatureCelsius,"°C"),
                ("gpu","GPU","GPU temperature",detail.gpuTemperatureCelsius,"°C"),
                ("watts","Power","System power",detail.systemPowerWatts,"W")
            ] {
                if let value, value.isFinite {
                    rows.append(SensorRow(key:key,group:group,name:name,detail:"System reading",value:PanelValue.units(value," "+unit,1)))
                }
            }
        }
        for fan in detail?.fans ?? [] where fan.rpm.isFinite {
            let limits = [fan.minimumRPM.map { "Min " + PanelValue.units($0," RPM") },
                          fan.maximumRPM.map { "Max " + PanelValue.units($0," RPM") }].compactMap{$0}.joined(separator:" · ")
            rows.append(SensorRow(key:"fan.\(fan.index)",group:"Cooling",name:"Fan \(fan.index+1)",detail:limits,value:PanelValue.units(fan.rpm," RPM")))
        }
        for (key,group,name,value) in [
            ("source","Power","Power source",detail?.displayedPowerSource),
            ("capacity","Battery","Battery charge",detail?.displayedBatteryPercent.map { PanelValue.percent($0) }),
            ("charge","Battery","Charge state",detail?.displayedChargeState)
        ] {
            if let value { rows.append(SensorRow(key:key,group:group,name:name,detail:"System reading",value:value)) }
        }
        items = rows.sorted { a,b in
            if a.group != b.group { return a.group < b.group }
            let compare = a.name.localizedStandardCompare(b.name)
            return compare == .orderedSame ? a.key < b.key : compare == .orderedAscending
        }
        let choices = ["All groups"] + Set(rows.map(\.group)).sorted()
        if choices != groups.itemTitles {
            let selection = groups.titleOfSelectedItem
            groups.removeAllItems(); groups.addItems(withTitles:choices)
            if let selection, choices.contains(selection) { groups.selectItem(withTitle:selection) }
        }
        applyFilter()
    }
    func controlTextDidChange(_ notification:Notification) { applyFilter() }
    @objc private func applyFilter() {
        let selection = filtered.indices.contains(table.selectedRow) ? filtered[table.selectedRow].key : nil
        let term = search.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
        let group = groups.indexOfSelectedItem > 0 ? groups.titleOfSelectedItem : nil
        filtered = items.filter { row in
            (group == nil || group == row.group) &&
                (term.isEmpty || [row.name,row.group,row.detail,row.value].contains(where:{ $0.localizedCaseInsensitiveContains(term) }))
        }
        let noun = items.count == 1 ? "reading" : "readings"
        count.stringValue = filtered.count == items.count ? "\(items.count) \(noun)" : "\(filtered.count) of \(items.count) \(noun)"
        empty.stringValue = items.isEmpty ? (received ? "No sensor readings available" : "Waiting for sensor readings…") : "No sensors match this filter"
        empty.isHidden = !filtered.isEmpty
        table.reloadData()
        if let selection, let i = filtered.firstIndex(where:{ $0.key == selection }) { table.selectRowIndexes(IndexSet(integer:i),byExtendingSelection:false) }
        else { table.deselectAll(nil) }
    }
    override func layout() {
        super.layout()
        let width = bounds.width, stacked = width < 615
        heading.frame = .init(x:14,y:10,width:stacked ? width-130 : 174,height:25)
        count.alignment = stacked ? .right : .left
        count.frame = stacked ? .init(x:width-108,y:14,width:93,height:17) : .init(x:14,y:38,width:202,height:17)
        let y: CGFloat = stacked ? 40 : 10
        let x: CGFloat = stacked ? 12 : max(200,width-370)
        search.frame = .init(x:x,y:y,width:max(78,width-x-143),height:26)
        groups.frame = .init(x:width-132,y:y-1,width:119,height:28)
        let top: CGFloat = stacked ? 77 : 63
        scroller.frame = .init(x:8,y:top,width:width-16,height:max(52,bounds.height-top-8))
        empty.frame = .init(x:16,y:top+37,width:width-32,height:20)
    }
    func numberOfRows(in tableView:NSTableView) -> Int { filtered.count }
    func tableView(_ tableView:NSTableView,viewFor tableColumn:NSTableColumn?,row:Int) -> NSView? {
        guard let column = tableColumn, filtered.indices.contains(row) else { return nil }
        let item = filtered[row], id = column.identifier
        if id.rawValue == "name" {
            let cell = tableView.makeView(withIdentifier:id,owner:self) as? SensorNameCell ?? SensorNameCell(frame:.zero)
            cell.identifier = id; cell.update(item)
            return cell
        }
        let reading = id.rawValue == "value"
        let label = tableView.makeView(withIdentifier:id,owner:self) as? NSTextField ?? PanelInk.text(size:12,weight:reading ? .semibold : .regular,mono:reading)
        label.identifier = id
        label.stringValue = reading ? item.value : item.group
        label.alignment = reading ? .right : .left
        label.toolTip = label.stringValue
        return label
    }
}
