import AppKit

private struct SensorRow: Equatable {
    let key: String
    let group: String
    let name: String
    let detail: String
    let value: String
    var unit = ""
    var minimum = "—"
    var maximum = "—"
}

private final class SensorNameCell: NSTableCellView {
    private let name = PanelInk.text(size:13,weight:.medium)
    let star = NSButton()
    private let source = PanelInk.text(size:10.5,tone:PanelInk.muted,mono:true)
    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame:frame)
        star.setButtonType(.toggle)
        star.isBordered = false
        star.imagePosition = .imageOnly
        star.image = NSImage(systemSymbolName:"star",accessibilityDescription:nil)
        star.alternateImage = NSImage(systemSymbolName:"star.fill",accessibilityDescription:nil)
        addSubview(name); addSubview(source); addSubview(star)
    }
    required init?(coder:NSCoder) { fatalError() }
    func update(_ row: SensorRow, favorite: Bool) {
        star.state = favorite ? .on : .off
        star.setAccessibilityLabel("Favorite " + row.name + " (" + row.key + ")")
        star.toolTip = (favorite ? "Remove from Favorites" : "Add to Favorites") + " (⌘D)"
        updateTint()
        name.stringValue = row.name
        source.stringValue = row.detail
        toolTip = row.name + (row.detail.isEmpty ? "" : " · "+row.detail)
        setAccessibilityLabel(row.name); setAccessibilityValue(row.detail)
        needsLayout = true
    }
    private func updateTint() {
        star.contentTintColor = backgroundStyle == .emphasized ? .alternateSelectedControlTextColor :
            (star.state == .on ? PanelInk.warm : PanelInk.muted)
    }
    override var backgroundStyle: NSView.BackgroundStyle {
        didSet {
            updateTint()
            name.textColor = backgroundStyle == .emphasized ? .alternateSelectedControlTextColor : PanelInk.ink
            source.textColor = backgroundStyle == .emphasized ? .alternateSelectedControlTextColor : PanelInk.muted
        }
    }
    override func layout() {
        super.layout()
        star.frame = .init(x:0,y:bounds.midY-12,width:24,height:24)
        let x: CGFloat = 28
        let width = max(1,bounds.width-x)
        name.frame = .init(x:x,y:source.stringValue.isEmpty ? bounds.midY-9 : 3,width:width,height:18)
        source.frame = .init(x:x,y:21,width:width,height:15)
    }
}

final class SensorInventory: PanelView, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    private let heading = PanelInk.text("Live sensors",size:16,weight:.semibold)
    private let count = PanelInk.text(size:11,tone:PanelInk.muted)
    private let search = NSSearchField()
    private let groups = NSPopUpButton()
    private let favoritesOnly = NSButton(checkboxWithTitle:"Favorites",target:nil,action:nil)
    private static let favoritesKey = "sensorFavorites"
    private var favorites = Set(UserDefaults.standard.stringArray(forKey:favoritesKey) ?? [])
    private let reset = NSButton(title: "Reset all ranges", target: nil, action: nil)
    private var ranges = [String: ClosedRange<Double>]()
    private var latest: SystemDetail?
    private var hardwareRows = [SensorRow]()
    private let scroller = NSScrollView()
    private let table = TelemetryTable(label: "Sensor inventory", height: 40)
    private let empty = PanelInk.text(size:12,tone:PanelInk.muted)
    private var items: [SensorRow] = []
    private var filtered: [SensorRow] = []
    private var received = false

    init() {
        super.init(PanelInk.paper,border:true,corners:14)
        empty.alignment = .center
        search.placeholderString = "Name, key or unit"
        search.toolTip = "Search by name, group, sensor key or unit. Use the exact case to select one key."
        search.setAccessibilityHelp(search.toolTip)
        reset.target = self; reset.action = #selector(resetRanges)
        reset.bezelStyle = .rounded
        reset.toolTip = "Restart minimum and maximum values for all sensors. Only readings shown while Sensors is open count."
        reset.setAccessibilityLabel("Reset all sensor ranges")
        reset.setAccessibilityHelp(reset.toolTip)
        search.setAccessibilityLabel("Filter sensors")
        search.delegate = self
        groups.setAccessibilityLabel("Sensor group")
        groups.addItem(withTitle:"All groups")
        groups.target = self; groups.action = #selector(changeFilter)
        favoritesOnly.target = self; favoritesOnly.action = #selector(changeFilter)
        favoritesOnly.setAccessibilityLabel("Show favorite sensors only")
        favoritesOnly.toolTip = "Show only starred readings in the current group and search"
        table.dataSource = self; table.delegate = self
        table.setAccessibilityHelp("Select a sensor and press Command-D to add or remove it from Favorites.")
        for (key,title,width) in [("name","Sensor",205),("group","Group",82),("value","Current",94),
                                  ("minimum","Min",64),("maximum","Max",64)] {
            let column = NSTableColumn(identifier:.init(key))
            column.title = title; column.width = CGFloat(width)
            column.minWidth = key == "name" ? 90 : CGFloat(width)
            column.resizingMask = key == "name" ? .autoresizingMask : []
            column.headerCell.alignment = key == "name" || key == "group" ? .left : .right
            if key == "minimum" || key == "maximum" {
                column.headerToolTip = "Observed \(key) while Sensors is open, in the same unit as Current"
            }
            table.addTableColumn(column)
        }
        table.attach(to: scroller)
        for v in [heading,count,favoritesOnly,search,groups,reset,scroller,empty] as [NSView] { addSubview(v) }
        applyFilter()
    }
    required init?(coder:NSCoder) { fatalError() }
    func focusSearch() {
        window?.makeFirstResponder(search)
        search.currentEditor()?.selectAll(nil)
    }

    @objc private func resetRanges() {
        let snapshot = latest
        ranges.removeAll()
        latest = nil
        update(snapshot)
    }

    private func measurement(_ key: String, _ group: String, _ name: String, _ detail: String,
                             _ value: Double, _ unit: String) -> SensorRow {
        let identity = key + "|" + unit
        let old = ranges[identity] ?? value...value
        let bounds = min(old.lowerBound, value)...max(old.upperBound, value)
        ranges[identity] = bounds
        let digits = unit == "RPM" ? 0 : (unit == "V" || unit == "A" ? 2 : 1)
        let suffix = unit == "%" ? unit : " " + unit
        let current = PanelValue.n(value, digits)
        return SensorRow(key: key, group: group, name: name, detail: detail, value: current + suffix, unit: unit,
                         minimum: bounds.lowerBound == value ? current : PanelValue.n(bounds.lowerBound, digits),
                         maximum: bounds.upperBound == value ? current : PanelValue.n(bounds.upperBound, digits))
    }

    func update(_ detail: SystemDetail?) {
        received = detail != nil
        // The inventory refreshes more slowly than system power. Reuse its
        // formatted rows between passes, including when the filter changes.
        if detail?.hardwareSensors != latest?.hardwareSensors {
            hardwareRows = (detail?.hardwareSensors ?? []).compactMap { sensor in
                guard sensor.value.isFinite else { return nil }
                let source = sensor.inferredUnit == true ? sensor.id + " · Inferred unit" : sensor.id
                return measurement(sensor.id, sensor.group, sensor.name, source, sensor.value, sensor.unit)
            }.sorted(by: Self.ordered)
        }
        latest = detail
        var rows = [SensorRow]()
        if let detail {
            for (key,group,name,value,unit) in [
                ("cpu","CPU","CPU temperature",detail.cpuTemperatureCelsius,"°C"),
                ("gpu","GPU","GPU temperature",detail.gpuTemperatureCelsius,"°C"),
                ("PSTR","Power","System power",detail.systemPowerWatts,"W")
            ] {
                let available = hardwareRows.contains { row in
                    key == "PSTR" ? row.key == key : row.group == group && row.unit == unit
                }
                if !available, let value, value.isFinite {
                    rows.append(measurement(key, group, name, key == "PSTR" ? key : "System reading", value, unit))
                }
            }
        }
        for fan in detail?.fans ?? [] where fan.rpm.isFinite {
            let key = "F\(fan.index)Ac"
            let limits: String
            if let low = fan.minimumRPM, let high = fan.maximumRPM {
                limits = PanelValue.units(low, "") + "–" + PanelValue.units(high, " RPM")
            } else {
                limits = fan.minimumRPM.map { "Min " + PanelValue.units($0, " RPM") }
                    ?? fan.maximumRPM.map { "Max " + PanelValue.units($0, " RPM") } ?? ""
            }
            rows.append(measurement(key,"Cooling","Fan \(fan.index+1)",limits.isEmpty ? key : key+" · "+limits,fan.rpm,"RPM"))
        }
        if let charge = detail?.displayedBatteryPercent {
            rows.append(measurement("capacity", "Battery", "Battery charge", "System reading", charge, "%"))
        }
        for (key,group,name,value) in [
            ("source","Power","Power source",detail?.displayedPowerSource),
            ("charge","Battery","Charge state",detail?.displayedChargeState)
        ] {
            if let value { rows.append(SensorRow(key:key,group:group,name:name,detail:"System reading",value:value)) }
        }
        reset.isEnabled = !ranges.isEmpty && (!hardwareRows.isEmpty || rows.contains { !$0.unit.isEmpty })
        items = hardwareRows
        for row in rows {
            let index = items.firstIndex { Self.ordered(row, $0) } ?? items.endIndex
            items.insert(row, at: index)
        }
        let choices = ["All groups"] + Set(items.map(\.group)).sorted()
        if choices != groups.itemTitles {
            let selection = groups.titleOfSelectedItem
            groups.removeAllItems(); groups.addItems(withTitles:choices)
            if let selection, choices.contains(selection) { groups.selectItem(withTitle:selection) }
        }
        applyFilter()
    }
    private static func ordered(_ a: SensorRow, _ b: SensorRow) -> Bool {
        if a.group != b.group {
            if a.group == "Other" || b.group == "Other" { return b.group == "Other" }
            return a.group < b.group
        }
        if a.name == b.name { return a.key < b.key }
        return a.name.localizedStandardCompare(b.name) == .orderedAscending
    }
    func controlTextDidChange(_ notification:Notification) { changeFilter() }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if !isHiddenOrHasHiddenAncestor, window?.firstResponder === table,
           event.modifierFlags.intersection([.command,.shift,.option,.control]) == .command,
           event.charactersIgnoringModifiers == "d", filtered.indices.contains(table.selectedRow) {
            if !event.isARepeat { toggleFavorite(at:table.selectedRow) }
            return true
        }
        return super.performKeyEquivalent(with:event)
    }
    @objc private func starClicked(_ sender: NSButton) {
        toggleFavorite(at:table.row(for:sender))
    }
    private func toggleFavorite(at row: Int) {
        guard filtered.indices.contains(row) else { return }
        let key = filtered[row].key
        if !favorites.insert(key).inserted { favorites.remove(key) }
        // Persist only sensor keys. Display names, values and ranges stay in memory.
        UserDefaults.standard.set(favorites.sorted(),forKey:Self.favoritesKey)
        if favoritesOnly.state == .on {
            applyFilter()
        } else if let cell = table.view(atColumn:0,row:row,makeIfNecessary:false) as? SensorNameCell {
            cell.update(filtered[row],favorite:favorites.contains(key))
        }
    }
    @objc private func changeFilter() {
        applyFilter()
        if !filtered.isEmpty { table.scrollRowToVisible(0) }
    }
    private func applyFilter() {
        let selection = filtered.indices.contains(table.selectedRow) ? filtered[table.selectedRow].key : nil
        let term = search.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
        let group = groups.indexOfSelectedItem > 0 ? groups.titleOfSelectedItem : nil
        let starred = favoritesOnly.state == .on
        let exactKey = term.utf8.count == 4 && items.contains { $0.key == term }
        let unit = ["°C","W","A","V","RPM","%"].first { $0 == term.uppercased() }
        let next = items.filter { row in
            guard !starred || favorites.contains(row.key) else { return false }
            guard group == nil || group == row.group else { return false }
            if exactKey { return row.key == term }
            if let unit { return row.unit == unit }
            return term.isEmpty || [row.name,row.group,row.detail,row.value].contains { $0.localizedCaseInsensitiveContains(term) }
        }
        let needsReload = next != filtered
        filtered = next
        let noun = items.count == 1 ? "reading" : "readings"
        count.stringValue = filtered.count == items.count ? "\(items.count) \(noun)" : "\(filtered.count) of \(items.count) \(noun)"
        if items.isEmpty {
            empty.stringValue = received ? "No sensor readings available" : "Waiting for sensor readings…"
        } else if starred && favorites.isEmpty {
            empty.stringValue = "Turn off Favorites and click a star to add a sensor."
        } else if starred && !items.contains(where: { favorites.contains($0.key) }) {
            empty.stringValue = "No favorite sensors are available right now."
        } else {
            empty.stringValue = "No matches. Try another group or search term."
        }
        empty.isHidden = !filtered.isEmpty
        guard needsReload else { return }
        table.reloadData()
        if let selection, let i = filtered.firstIndex(where:{ $0.key == selection }) { table.selectRowIndexes(IndexSet(integer:i),byExtendingSelection:false) }
        else { table.deselectAll(nil) }
    }
    override func layout() {
        super.layout()
        let width = bounds.width, stacked = width < 690
        heading.frame = .init(x:14,y:11,width:105,height:23)
        favoritesOnly.frame = .init(x:125,y:11,width:99,height:23)
        count.alignment = stacked ? .right : .left
        count.frame = stacked ? .init(x:width-145,y:15,width:130,height:18) : .init(x:14,y:36,width:202,height:18)
        let y: CGFloat = stacked ? 40 : 17
        let x: CGFloat = stacked ? 14 : width-457
        let resetWidth = max(125,ceil(reset.intrinsicContentSize.width))
        let groupX = width - resetWidth - 130
        search.frame = .init(x:x,y:y,width:max(78,groupX-x-11),height:28)
        groups.frame = .init(x:groupX,y:y,width:113,height:28)
        reset.frame = .init(x:width-resetWidth-11,y:y,width:resetWidth,height:28)
        let top: CGFloat = stacked ? 82 : 65
        scroller.frame = .init(x:10,y:top,width:width-20,height:max(52,bounds.height-top-10))
        let columns = table.tableColumns
        let compact = width < 600
        if columns[1].isHidden != compact { columns[1].isHidden = compact }
        let visible = columns.filter { !$0.isHidden }
        let fixed = visible.dropFirst().reduce(CGFloat(0)) { $0 + $1.width }
        let nameWidth = max(columns[0].minWidth, scroller.contentSize.width - fixed - CGFloat(visible.count)*table.intercellSpacing.width)
        if columns[0].width != nameWidth { columns[0].width = nameWidth }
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
            cell.identifier = id; cell.update(item,favorite:favorites.contains(item.key))
            cell.star.target = self; cell.star.action = #selector(starClicked(_:))
            return cell
        }
        let reading = id.rawValue != "group"
        let label = table.textCell(id, numeric:reading, weight:id.rawValue == "value" ? .semibold : .regular)
        switch id.rawValue {
        case "minimum": label.stringValue = item.minimum
        case "maximum": label.stringValue = item.maximum
        case "value": label.stringValue = item.value
        default: label.stringValue = item.group
        }
        let isRange = id.rawValue == "minimum" || id.rawValue == "maximum"
        let spoken = label.stringValue + (isRange && !item.unit.isEmpty ? " " + item.unit : "")
        label.setAccessibilityLabel(column.title)
        label.setAccessibilityValue(spoken)
        label.toolTip = spoken
        return label
    }
}
