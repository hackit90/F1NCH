import AppKit

/// A comparison is limited to the plotted metrics. Never copy the machine name,
/// process list, interface addresses or unrelated live details into a report.
struct HistoryComparison {
    struct Row {
        let name: String
        let pinned: String
        let live: String
        let change: String
    }

    let date: Date
    let resolution: String
    let latest: Date
    let rows: [Row]

    init(date: Date, selected: SystemSample?, live: SystemSample, charts: [ScopeKind]) {
        self.date = date
        latest = live.timestamp
        resolution = selected.map { $0.isMinuteAverage ? "1 min avg" : "Sample" } ?? "No sample"
        rows = charts.flatMap { chart in
            chart.traces.map { metric in
                let past = selected.flatMap(metric.value).flatMap { $0.isFinite ? $0 : nil }
                let now = metric.value(live).flatMap { $0.isFinite ? $0 : nil }
                let change: String
                if let past, let now {
                    let delta = now - past
                    let magnitude = chart.isPercent ? PanelValue.n(abs(delta)) + " pp" : chart.format(abs(delta))
                    let zero = chart.isPercent ? "0.0 pp" : chart.format(0)
                    let sign = magnitude == zero ? "" : (delta > 0 ? "+" : "−")
                    change = sign + magnitude
                } else { change = "—" }
                return Row(name: metric.comparisonName, pinned: chart.format(past), live: chart.format(now), change: change)
            }
        }
    }

    var report: String {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let header = ["Pinned\t" + iso.string(from:date) + "\t" + resolution,
                      "Live\t" + iso.string(from:latest),
                      "Metric\tPinned\tLive\tChange (live minus pinned, pp = percentage points)"]
        return (header + rows.map { [$0.name, $0.pinned, $0.live, $0.change].joined(separator:"\t") }).joined(separator:"\n")
    }
}

extension ScopeMetric {
    var comparisonName: String {
        switch self {
        case .read: return "Disk read"
        case .write: return "Disk write"
        case .cpuTemp: return "CPU temp."
        case .gpuTemp: return "GPU temp."
        case .watts: return "Power"
        case .user: return "User CPU"
        case .system: return "System CPU"
        case .used: return "RAM used"
        default: return name
        }
    }
}

/// Replace the live cards in place so pinning during a drag never moves the plot.
/// Narrow windows already wrap the cards. Use that space to transpose the table.
final class ComparisonPanel: PanelView {
    var comparison: HistoryComparison? {
        didSet {
            needsDisplay = true
            guard let data = comparison else { setAccessibilityValue(nil); return }
            let values = data.rows.map {
                "\($0.name), pinned \($0.pinned), live \($0.live), change " +
                    $0.change.replacingOccurrences(of:" pp", with:" percentage points")
            }
            setAccessibilityValue(([PanelValue.shortDate.string(from:data.date) + " " +
                PanelValue.clock.string(from:data.date), data.resolution] + values).joined(separator:". "))
        }
    }
    init() {
        super.init(PanelInk.paper, border:true, corners:14)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Pinned and live readings")
        toolTip = "Change is the live reading minus the pinned reading. pp means percentage points. A dash means no reading."
        setAccessibilityHelp(toolTip)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let rows = comparison?.rows, !rows.isEmpty else { return }
        let vertical = bounds.height > 150
        let fields = ["", "Pinned", "Live", "Change"]
        let columns = vertical ? 3 : rows.count
        let lines = vertical ? rows.count + 1 : 4
        let leading: CGFloat = vertical ? 105 : 78
        let width = (bounds.width - leading - 10) / CGFloat(columns)
        let pitch = (bounds.height - 10) / CGFloat(lines)
        let fontSize: CGFloat = min(14, floor(pitch * 0.64))
        let pinnedBand = vertical
            ? NSRect(x:leading,y:5,width:width,height:bounds.height-10)
            : NSRect(x:6,y:5+pitch,width:bounds.width-12,height:pitch)
        PanelInk.inset.setFill()
        NSBezierPath(roundedRect:pinnedBand,xRadius:6,yRadius:6).fill()
        for line in 0..<lines {
            for column in 0...columns {
                let metric = vertical ? line : column
                let field = vertical ? column : line
                let text: String
                if metric == 0 { text = fields[field] }
                else {
                    let row = rows[metric-1]
                    text = [row.name, row.pinned, row.live, row.change][field]
                }
                let first = column == 0
                let x = first ? 14 : leading + CGFloat(column-1)*width + 4
                let available = first ? leading-17 : width-8
                let label = first || line == 0
                let weight: NSFont.Weight = field == 1 || label ? .semibold : .medium
                let size = PanelInk.fittedFont(text,width:available-1,size:label ? 11.5 : fontSize,
                                               minimum:10,mono:false,weight:weight).pointSize
                let y = 5 + CGFloat(line)*pitch + (pitch - ceil(size*1.25))/2
                PanelInk.field(text,in:.init(x:x,y:round(y),width:available,height:ceil(size*1.4)),
                               color:field == 1 ? PanelInk.accent : (label ? PanelInk.muted : PanelInk.ink),
                               size:size,mono:false,weight:weight,alignment:first ? .left : .right)
            }
        }
    }
}
