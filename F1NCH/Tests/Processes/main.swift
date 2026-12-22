import AppKit

// Exercise the production AppKit controls with synthetic, deliberately unordered snapshots.
let app = NSApplication.shared
let panel = RankedPanel()
let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 456, height: 235),
                      styleMask: [.borderless], backing: .buffered, defer: false)
window.contentView = panel
let search = panel.subviews.compactMap { $0 as? NSSearchField }.first!
let rank = panel.subviews.compactMap { $0 as? NSSegmentedControl }.first!
let table = panel.subviews.compactMap { ($0 as? NSScrollView)?.documentView as? NSTableView }.first!
let summary = panel.subviews.first { $0.accessibilityLabel() == "Process summary" } as! NSTextField
let reveal = panel.subviews.first { $0.accessibilityLabel() == "Show selected process in list" } as! NSButton
func hasText(_ text: String) -> Bool {
    panel.subviews.contains { !$0.isHidden && ($0 as? NSTextField)?.stringValue.contains(text) == true }
}
func load(_ rows: [ProcessSample]) {
    let sample = SystemSample(timestamp: Date(), cpuPercent: nil, gpuPercent: nil, memoryUsedBytes: nil,
                              memoryTotalBytes: 0, swapUsedBytes: nil, diskReadBytesPerSecond: nil,
                              diskWriteBytesPerSecond: nil, networkInBytesPerSecond: nil,
                              networkOutBytesPerSecond: nil, loadAverage: [], processes: rows,
                              readableProcessCount: rows.count, listedProcessCount: rows.count)
    panel.put(sample)
    panel.layoutSubtreeIfNeeded()
}
func filter(_ text: String) {
    search.stringValue = text
    panel.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: search))
    panel.layoutSubtreeIfNeeded()
}
func pid(_ index: Int) -> String {
    (table.view(atColumn: 1, row: index, makeIfNecessary: true) as! NSTextField).stringValue
}
func selectRank(_ index: Int) {
    rank.selectedSegment = index
    precondition(rank.sendAction(rank.action!, to: rank.target))
    panel.layoutSubtreeIfNeeded()
}

let mib: UInt64 = 1 << 20
let samples = [
    ProcessSample(pid: 42, name: "Browser", cpuPercent: 120, residentBytes: 17 * mib),
    ProcessSample(pid: 421, name: "Browser Helper", cpuPercent: nil, residentBytes: 28 * mib),
    ProcessSample(pid: 7, name: "Browser Helper 42", cpuPercent: 12.5, residentBytes: nil),
    ProcessSample(pid: 17, name: "F1NCH", cpuPercent: 0, residentBytes: 0)
]
load(samples)
precondition(pid(0) == "42" && pid(1) == "7" && pid(3) == "421")
precondition(reveal.isHidden && hasText("4 readable"))
filter("  browser ")
precondition(hasText("3 matches") && hasText("CPU 132.5% (2/3)") && hasText("Memory 45.0 MiB (2/3)"))
filter("42")
precondition(table.numberOfRows == 2 && pid(1) == "7", "Exact PID and numeric names, no PID substrings")
filter("#42")
precondition(table.numberOfRows == 1 && pid(0) == "42" && hasText("1 match"))
filter("#421")
precondition(hasText("CPU —") && hasText("Memory 28.0 MiB"))
filter("F1")
precondition(hasText("CPU 0.0%") && hasText("Memory 0 B"))
filter("nothing")
precondition(table.numberOfRows == 0 && hasText("No matches") && !hasText("Memory"))
filter("")
selectRank(1)
precondition(pid(0) == "421" && pid(3) == "7", "Known zero ranks above unavailable memory")
selectRank(0)

let helpers = (1...50).map {
    ProcessSample(pid: Int32($0), name: "Helper \($0)", cpuPercent: Double($0), residentBytes: mib)
}
load(helpers)
filter("helper")
table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
panel.layoutSubtreeIfNeeded()
precondition(!reveal.isHidden && hasText("#50   Helper 50"))
let before = table.visibleRect.origin.y
let changed = ProcessSample(pid: 50, name: "Helper 50", cpuPercent: 0, residentBytes: 3 * mib)
load(Array(helpers.dropLast()) + [changed])
precondition(table.selectedRow == 49 && hasText("CPU 0.0%") && hasText("3.0 MiB"))
precondition(abs(table.visibleRect.origin.y - before) < 1, "Live updates must not scroll the table")
precondition(reveal.sendAction(reveal.action!, to: reveal.target))
precondition(table.visibleRect.contains(table.rect(ofRow: 49)) && search.stringValue == "helper")
for width: CGFloat in [440, 456, 699, 700, 920] {
    window.setContentSize(.init(width: width, height: 235))
    panel.layoutSubtreeIfNeeded()
    let views = panel.subviews.filter { !$0.isHidden }
    for (i, view) in views.enumerated() {
        precondition(panel.bounds.contains(view.frame))
        precondition(!views.dropFirst(i+1).contains { $0.frame.intersects(view.frame) })
    }
    precondition(summary.intrinsicContentSize.width <= summary.bounds.width)
    precondition(table.rect(ofColumn: 3).maxX <= table.visibleRect.maxX + 1,
                 "The full resident memory column must fit without horizontal scrolling")
}
load([ProcessSample(pid: 50, name: "Different Helper", cpuPercent: 1, residentBytes: 3 * mib)])
precondition(table.selectedRow == -1 && reveal.isHidden, "PID reuse must clear selection on a name change")
table.selectRowIndexes(IndexSet(integer:0), byExtendingSelection:false)
let restarted = ProcessSample(pid:50, name:"Different Helper", cpuPercent:nil, residentBytes:mib, started:"New lifetime")
load([restarted])
precondition(table.selectedRow == -1 && reveal.isHidden, "A reused PID with an identical name must not keep the selection")
precondition(!String(decoding:try! JSONEncoder().encode(restarted),as:UTF8.self).contains("New lifetime"))
print("PASS exact PID, numeric names, partial process totals, ranking, stable selection, reveal and compact layouts")
