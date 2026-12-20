import AppKit

private struct SensorRow: Equatable {
    let key: String
    let group: String
    let name: String
    let detail: String
    let value: String
}

private final class SensorNameCell: NSTableCellView {
    private let name = PanelInk.text(size:13,weight:.medium)
    private let symbol = NSImageView()
    private var tint = PanelInk.accent
    private let source = PanelInk.text(size:10.5,tone:PanelInk.muted,mono:true)
    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame:frame)
        symbol.symbolConfiguration = .init(pointSize: 14, weight: .medium)
        symbol.setAccessibilityElement(false)
        addSubview(name); addSubview(source); addSubview(symbol)
    }
    required init?(coder:NSCoder) { fatalError() }
    func update(_ row: SensorRow) {
        let icon: String
        switch row.group {
        case "CPU": (icon, tint) = ("cpu", PanelInk.accent)
        case "GPU": (icon, tint) = ("square.3.layers.3d", PanelInk.violet)
        case "Memory": (icon, tint) = ("memorychip", PanelInk.warm)
        case "Cooling": (icon, tint) = ("fan", PanelInk.accent)
        case "Power": (icon, tint) = ("bolt.fill", PanelInk.warm)
        case "Battery": (icon, tint) = ("battery.75", PanelInk.warm)
        case "Storage": (icon, tint) = ("internaldrive", PanelInk.violet)
        default: (icon, tint) = ("waveform.path.ecg", PanelInk.muted)
        }
        symbol.image = NSImage(systemSymbolName:icon, accessibilityDescription:nil)
        symbol.contentTintColor = backgroundStyle == .emphasized ? .alternateSelectedControlTextColor : tint
        name.stringValue = row.name
        source.stringValue = row.detail
        toolTip = row.name + (row.detail.isEmpty ? "" : " · "+row.detail)
        setAccessibilityLabel(row.name); setAccessibilityValue(row.detail)
        needsLayout = true
    }
    override var backgroundStyle: NSView.BackgroundStyle {
        didSet {
            symbol.contentTintColor = backgroundStyle == .emphasized ? .alternateSelectedControlTextColor : tint
            name.textColor = backgroundStyle == .emphasized ? .alternateSelectedControlTextColor : PanelInk.ink
            source.textColor = backgroundStyle == .emphasized ? .alternateSelectedControlTextColor : PanelInk.muted
        }
    }
    override func layout() {
        super.layout()
        symbol.isHidden = bounds.width < 230
        symbol.frame = .init(x:2,y:bounds.midY-9,width:18,height:18)
        let x: CGFloat = symbol.isHidden ? 0 : 28
        let width = max(1,bounds.width-x)
        name.frame = .init(x:x,y:source.stringValue.isEmpty ? bounds.midY-9 : 3,width:width,height:18)
        source.frame = .init(x:x,y:21,width:width,height:15)
    }
}

final class SensorInventory: PanelView, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    private let heading = PanelInk.text("Sensor inventory",size:16,weight:.semibold)
    private let count = PanelInk.text(size:11,tone:PanelInk.muted)
    private let search = NSSearchField()
    private let groups = NSPopUpButton()
    private let scroller = NSScrollView()
    private let table = TelemetryTable(label: "Sensor inventory", height: 40)
    private let empty = PanelInk.text(size:12,tone:PanelInk.muted)
    private var items: [SensorRow] = []
    private var filtered: [SensorRow] = []
    private var received = false

    init() {
        super.init(PanelInk.paper,border:true,corners:14)
        empty.alignment = .center
        search.placeholderString = "Name, group or sensor ID"
        search.setAccessibilityLabel("Filter sensors")
        search.delegate = self
        groups.setAccessibilityLabel("Sensor group")
        groups.addItem(withTitle:"All groups")
        groups.target = self; groups.action = #selector(changeFilter)
        table.dataSource = self; table.delegate = self
        for (key,title,width) in [("name","Sensor",205),("group","Group",82),("value","Current value",112)] {
            let column = NSTableColumn(identifier:.init(key))
            column.title = title; column.width = CGFloat(width)
            column.minWidth = key == "name" ? 90 : CGFloat(width)
            column.resizingMask = key == "name" ? .autoresizingMask : []
            column.headerCell.alignment = key == "value" ? .right : .left
            table.addTableColumn(column)
        }
        table.attach(to: scroller)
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
            let limits: String
            if let low = fan.minimumRPM, let high = fan.maximumRPM {
                limits = PanelValue.units(low, "") + "–" + PanelValue.units(high, " RPM")
            } else {
                limits = fan.minimumRPM.map { "Min " + PanelValue.units($0, " RPM") }
                    ?? fan.maximumRPM.map { "Max " + PanelValue.units($0, " RPM") } ?? ""
            }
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
    func controlTextDidChange(_ notification:Notification) { changeFilter() }
    @objc private func changeFilter() {
        applyFilter()
        if !filtered.isEmpty { table.scrollRowToVisible(0) }
    }
    private func applyFilter() {
        let selection = filtered.indices.contains(table.selectedRow) ? filtered[table.selectedRow].key : nil
        let term = search.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
        let group = groups.indexOfSelectedItem > 0 ? groups.titleOfSelectedItem : nil
        let next = items.filter { row in
            (group == nil || group == row.group) &&
                (term.isEmpty || [row.name,row.group,row.detail,row.value].contains(where:{ $0.localizedCaseInsensitiveContains(term) }))
        }
        let needsReload = next != filtered
        filtered = next
        let noun = items.count == 1 ? "reading" : "readings"
        count.stringValue = filtered.count == items.count ? "\(items.count) \(noun)" : "\(filtered.count) of \(items.count) \(noun)"
        empty.stringValue = items.isEmpty ? (received ? "No sensor readings available" : "Waiting for sensor readings…") : "No matches. Try another group or search term."
        empty.isHidden = !filtered.isEmpty
        guard needsReload else { return }
        table.reloadData()
        if let selection, let i = filtered.firstIndex(where:{ $0.key == selection }) { table.selectRowIndexes(IndexSet(integer:i),byExtendingSelection:false) }
        else { table.deselectAll(nil) }
    }
    override func layout() {
        super.layout()
        let width = bounds.width, stacked = width < 615
        heading.frame = .init(x:14,y:11,width:stacked ? width-164 : 178,height:23)
        count.alignment = stacked ? .right : .left
        count.frame = stacked ? .init(x:width-145,y:15,width:130,height:18) : .init(x:14,y:36,width:202,height:18)
        let y: CGFloat = stacked ? 40 : 17
        let x: CGFloat = stacked ? 14 : width-368
        search.frame = .init(x:x,y:y,width:max(78,width-x-158),height:28)
        groups.frame = .init(x:width-146,y:y,width:132,height:28)
        let top: CGFloat = stacked ? 82 : 65
        scroller.frame = .init(x:10,y:top,width:width-20,height:max(52,bounds.height-top-10))
        empty.frame = .init(x:16,y:scroller.frame.midY,width:width-32,height:20)
    }
    func tableView(_ tableView: NSTableView, didAdd rowView: NSTableRowView, forRow row: Int) {
        table.decorate(rowView, row: row)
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
        let label = table.textCell(id, numeric:reading, weight:reading ? .semibold : .regular)
        label.stringValue = reading ? item.value : item.group
        label.toolTip = label.stringValue
        return label
    }
}
