import AppKit

let app = NSApplication.shared
let clipboard = NSPasteboard.withUniqueName()
defer { clipboard.releaseGlobally() }
let controller = DashboardController(machine:"Private machine",networkPasteboard:clipboard)
let window = controller.window!
let screen = window.contentView!
let origin = Date(timeIntervalSince1970: 1_798_156_799.125)
func sample(_ offset: Double, cpu: Double? = nil, send: Double? = nil, minute: Bool = false) -> SystemSample {
    SystemSample(timestamp:origin.addingTimeInterval(offset),cpuPercent:cpu,gpuPercent:nil,
                 memoryUsedBytes:200,memoryTotalBytes:400,swapUsedBytes:nil,
                 diskReadBytesPerSecond:0,diskWriteBytesPerSecond:2048,
                 networkInBytesPerSecond:0,networkOutBytesPerSecond:send,loadAverage:[],
                 processes:[ProcessSample(pid:123,name:"Private process",cpuPercent:99,residentBytes:1000)],
                 isMinuteAverage:minute)
}
func visible(_ view: NSView) -> [NSView] {
    view.isHidden ? [] : [view] + view.subviews.flatMap(visible)
}
func element(_ label: String) -> NSView? {
    screen.layoutSubtreeIfNeeded()
    return visible(screen).first { $0.accessibilityLabel() == label }
}
func press(_ name: String) {
    let button = element(name) as! NSButton
    precondition(button.isEnabled && button.sendAction(button.action!,to:button.target), name)
    screen.layoutSubtreeIfNeeded()
}
func setRange(_ index: Int) {
    let selector = element("Chart history range") as! NSSegmentedControl
    selector.selectedSegment = index
    precondition(selector.sendAction(selector.action!,to:selector.target))
}
func compare() -> HistoryComparison {
    (element("Pinned and live readings") as! ComparisonPanel).comparison!
}
func validate(_ views: [NSView]) {
    for (i, v) in views.enumerated() where !v.isHidden {
        precondition(!v.frame.isEmpty && v.superview!.bounds.contains(v.frame), "Unreachable panel")
        for other in views.dropFirst(i+1) where !other.isHidden {
            precondition(!v.frame.intersects(other.frame), "Overlapping controls")
        }
    }
}
func key(_ view: NSView, _ code: UInt16) {
    view.keyDown(with:NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,
                                       windowNumber:window.windowNumber,context:nil,characters:"",charactersIgnoringModifiers:"",
                                       isARepeat:false,keyCode:code)!)
}
let a = sample(0,cpu:91,send:2048), b = sample(5,cpu:8,send:0)
let c = sample(10,cpu:50,send:4096)
window.setContentSize(NSSize(width:1140,height:744))
setRange(1)
controller.refresh(sample:b,history:[a,b],interval:5)
precondition(element("Jump to peak Disk write") != nil && element("Jump to peak Upload") != nil)
press("Jump to peak CPU")
precondition(element("Jump to peak") != nil && element("CPU utilization") == nil)
let data = compare()
precondition(data.date == a.timestamp && data.rows.count == 7)
precondition(data.rows.first?.pinned == "91.0%" && data.rows.first?.live == "8.0%")
precondition(data.rows.first?.change == "−83.0 pp" && data.rows.last?.change == "−2.0 KiB/s")
precondition(data.rows[1].change == "—" && data.rows[2].change == "0.0 pp")
press("Copy comparison")
let copied = clipboard.string(forType:.string)!
precondition(copied == data.report && copied.contains(".125Z") && !copied.contains("Private"))
controller.refresh(sample:c,history:[a,b,c],interval:5)
precondition(compare().date == a.timestamp && compare().rows.last?.change == "+2.0 KiB/s")
precondition(clipboard.string(forType:.string) == copied, "Live changes must not overwrite the user's clipboard")
print("PASS directional peaks, units, known zero, missing data, live refresh and private copy")

for width: CGFloat in [570, 713, 760, 864, 910, 1039, 1040, 1140] {
    window.setContentSize(.init(width:width,height:width == 570 ? 430 : 720))
    for page in [DashboardSection.compute,.io,.sensors,.network,.overview] {
        controller.showSection(page)
        precondition(compare().date == a.timestamp)
        precondition(window.firstResponder is ScopePanel, "A surviving pin must keep keyboard focus on a chart")
        if page == .compute {
            precondition((window.firstResponder as? ScopePanel)?.kind == .ram,
                         "When CPU details are unavailable the keyboard must follow the populated memory chart")
        }
        for name in ["Copy comparison","Jump to peak","Return to live readings"] { precondition(element(name) != nil) }
        validate(screen.subviews)
        let panel = element("Pinned and live readings")!
        validate(panel.superview!.subviews)
        let charts = visible(screen).compactMap { $0 as? ScopePanel }
        precondition(charts.allSatisfy {
            ($0.accessibilityValue() as? String)?.contains("Selected at " + PanelValue.clock.string(from:a.timestamp)) == true
        })
    }
}
setRange(0)
precondition(compare().date == a.timestamp)
setRange(2)
precondition(compare().date == a.timestamp)
let chart = element("Resource utilization history") as! ScopePanel
key(chart,124)
precondition(compare().date == b.timestamp)
chart.pin(b.timestamp.addingTimeInterval(-0.5))
key(chart,124)
precondition(compare().date == c.timestamp, "Moving within one point must not consume the next arrow")
key(chart,53)
precondition(element("Pinned and live readings") == nil && element("CPU utilization") != nil)
print("PASS 40 pinned layouts, linked navigation, range changes, arrow keys and Escape")

let distant = sample(400,cpu:15)
controller.refresh(sample:distant,history:[a,b,distant],interval:5)
chart.pin(origin.addingTimeInterval(105))
precondition(compare().resolution == "No sample" && compare().rows.allSatisfy { $0.pinned == "—" && $0.change == "—" })
key(chart,123)
precondition(compare().date == b.timestamp, "Step left from a gap without skipping the nearest point")
chart.pin(origin.addingTimeInterval(355))
key(chart,124)
precondition(compare().date == distant.timestamp)
chart.pin(origin.addingTimeInterval(15))
precondition(compare().resolution == "No sample")
let older = sample(-20,cpu:51,minute:true)
controller.refresh(sample:distant,history:[older,distant],interval:5)
precondition(compare().resolution == "No sample" && (chart.accessibilityValue() as? String)?.contains("No sample") == true,
             "A wider minute tolerance must never retarget a pinned gap")
controller.refresh(sample:distant,history:[a,b,distant],interval:5)
chart.pin(a.timestamp)
let average = sample(3,cpu:49.5,minute:true)
let late = sample(670,cpu:0)
controller.refresh(sample:late,history:[average,distant,late],interval:5)
precondition(element("Pinned and live readings") == nil, "An expired sample cannot silently change to a minute mean")
chart.pin(average.timestamp)
precondition(compare().resolution == "1 min avg" && compare().rows[0].pinned == "49.5%")
setRange(0)
precondition(element("Pinned and live readings") == nil)
chart.pin(late.timestamp)
controller.showSection(.processes)
precondition(element("Copy comparison") == nil)
controller.showSection(.overview)
chart.pin(late.timestamp)
controller.showSpeedTest()
precondition(element("Pinned and live readings") == nil && element("Jump to peak") == nil)
controller.showSection(.overview)
chart.pin(late.timestamp)
controller.releaseChartData()
precondition(element("Pinned and live readings") == nil)
print("PASS gaps, minute averages, compaction, expiry, live-only pages and history release")

controller.showSection(.sensors)
var sensors = sample(40)
let firstZone = HardwareSensorReading(id:"TX1X",name:"Zone 1",group:"CPU",value:49,unit:"°C")
let secondZone = HardwareSensorReading(id:"TX1x",name:"Zone 2",group:"CPU",value:52,unit:"°C")
let powerRail = HardwareSensorReading(id:"PX1X",name:"Power",group:"Power",value:28,unit:"W")
sensors.detail = SystemDetail(uptimeSeconds:10,hardwareSensors:[firstZone,secondZone,powerRail])
controller.updateSensors(sensors)
let inventory = element("Sensor inventory") as! NSTableView
let onlyFavorites = element("Show favorite sensors only") as! NSButton
func favoriteButton(_ table: NSTableView, row: Int) -> NSButton {
    let cell = table.view(atColumn:0,row:row,makeIfNecessary:true)!
    cell.layoutSubtreeIfNeeded()
    return cell.subviews.compactMap { $0 as? NSButton }.first!
}
for width: CGFloat in [570, 780, 820, 1040, 1140] {
    window.setContentSize(.init(width:width,height:570))
    screen.layoutSubtreeIfNeeded()
    validate(onlyFavorites.superview!.subviews)
    let button = favoriteButton(inventory,row:0)
    validate(button.superview!.subviews)
    precondition(button.accessibilityLabel() == "Favorite Zone 1 (TX1X)" && button.state == .off)
}
inventory.selectRowIndexes(IndexSet(integer:1),byExtendingSelection:false)
favoriteButton(inventory,row:1).performClick(nil)
precondition(UserDefaults.standard.stringArray(forKey:"sensorFavorites") == ["TX1x"])
onlyFavorites.performClick(nil)
precondition(inventory.numberOfRows == 1 && inventory.selectedRow == 0 && favoriteButton(inventory,row:0).state == .on)
let favoriteSearch = element("Filter sensors") as! NSSearchField
func findFavorite(_ term: String) {
    favoriteSearch.stringValue = term
    favoriteSearch.delegate!.controlTextDidChange!(Notification(name:NSControl.textDidChangeNotification,object:favoriteSearch))
}
findFavorite("TX1X")
precondition(inventory.numberOfRows == 0, "Exact-key searches must respect Favorites")
findFavorite("")
let group = element("Sensor group") as! NSPopUpButton
group.selectItem(withTitle:"Power")
precondition(group.sendAction(group.action!,to:group.target) && inventory.numberOfRows == 0)
group.selectItem(withTitle:"All groups")
precondition(group.sendAction(group.action!,to:group.target) && inventory.numberOfRows == 1)
sensors.detail?.hardwareSensors = [firstZone]
controller.updateSensors(sensors)
precondition(inventory.numberOfRows == 0, "A missing favorite must not retain its last value")
sensors.detail?.hardwareSensors = [firstZone,secondZone]
controller.updateSensors(sensors)
precondition(inventory.numberOfRows == 1 && favoriteButton(inventory,row:0).state == .on)
let reopened = SensorInventory()
reopened.frame = NSRect(x:0,y:0,width:620,height:292)
reopened.update(sensors.detail)
reopened.layoutSubtreeIfNeeded()
let restoredTable = visible(reopened).compactMap { $0 as? NSTableView }.first!
precondition(restoredTable.numberOfRows == 2 && favoriteButton(restoredTable,row:1).state == .on,
             "A new inventory restores starred keys without hiding other readings")
inventory.selectRowIndexes(IndexSet(integer:0),byExtendingSelection:false)
precondition(window.makeFirstResponder(inventory))
let shortcut = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:.command,timestamp:0,
                                windowNumber:window.windowNumber,context:nil,characters:"d",charactersIgnoringModifiers:"d",
                                isARepeat:false,keyCode:2)!
precondition(window.performKeyEquivalent(with:shortcut))
precondition(inventory.numberOfRows == 0 && UserDefaults.standard.stringArray(forKey:"sensorFavorites") == [])
onlyFavorites.performClick(nil)
precondition(inventory.numberOfRows == 2 && favoriteButton(inventory,row:1).state == .off)
print("PASS sensor favorites, case-sensitive keys, layout, filtering, unavailable sensors, persistence and Command-D")
