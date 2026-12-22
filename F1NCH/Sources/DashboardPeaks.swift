import AppKit

/// A timestamp from a real observation, with its location in the visible range.
struct HistoryPeak: Equatable {
    let metric: ScopeMetric
    let magnitude: Double
    let value: String
    let date: Date
    let fraction: CGFloat
    let minute: Bool

    var name: String {
        switch metric {
        case .read: return "Disk read"
        case .write: return "Disk write"
        case .cpuTemp: return "CPU temperature"
        case .gpuTemp: return "GPU temperature"
        case .watts: return "Power"
        case .user: return "User CPU"
        case .system: return "System CPU"
        case .used: return "Memory"
        default: return metric.name
        }
    }
    /// Give each plot a slot before adding a second metric. For paired I/O
    /// directions, prefer the busier one. The menu still lists measured zeros.
    static func highlights(_ groups: [[HistoryPeak]]) -> [HistoryPeak] {
        var leaders: [HistoryPeak] = [], others: [HistoryPeak] = []
        for group in groups {
            var candidates = group.filter { $0.magnitude > 0 }
            if let first = candidates.first, first.metric == .read || first.metric == .receive {
                candidates.sort { $0.magnitude > $1.magnitude }
            }
            guard let leader = candidates.first else { continue }
            leaders.append(leader)
            others.append(contentsOf:candidates.dropFirst())
        }
        return leaders + others
    }
    var time: String { PanelValue.clock.string(from: date) }
    var label: String { "\(name)   \(value)   ·   \(time)" + (minute ? "   ·   1 min avg" : "") }
}

/// Every row uses the same time axis. Dots lining up reveal coincident peaks.
private final class PeakButton: NSButton {
    private var hovering = false { didSet { needsDisplay = true } }
    var peak: HistoryPeak? {
        didSet {
            guard let peak else { isHidden = true; return }
            if peak == oldValue { return }
            needsDisplay = true
            if let oldValue, oldValue.metric == peak.metric, oldValue.value == peak.value,
               oldValue.date == peak.date, oldValue.minute == peak.minute { return }
            isHidden = false
            setAccessibilityLabel("Jump to peak " + peak.name)
            setAccessibilityValue(peak.label)
            toolTip = peak.label + "\nInspect this moment across the visible charts."
        }
    }
    var inspected: Date? { didSet { if inspected != oldValue { needsDisplay = true } } }
    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        title = ""
        isBordered = false
        focusRingType = .exterior
        setButtonType(.momentaryPushIn)
        addTrackingArea(NSTrackingArea(rect:.zero, options:[.inVisibleRect,.activeInKeyWindow,.mouseEnteredAndExited], owner:self, userInfo:nil))
    }
    required init?(coder: NSCoder) { fatalError() }
    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func resetCursorRects() { super.resetCursorRects(); addCursorRect(bounds, cursor:.pointingHand) }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill() }
    override func draw(_ dirtyRect: NSRect) {
        guard let peak else { return }
        let selected = inspected == peak.date
        if hovering || isHighlighted || selected {
            (selected ? PanelInk.railHover : PanelInk.railLine).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
        }
        let color = peak.metric.color
        let width = bounds.width - 16
        let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        let valueSize = (peak.value as NSString).size(withAttributes: [.font:valueFont])
        let nameWidth = max(8, width-valueSize.width-5)
        let font = PanelInk.fittedFont(peak.name, width:nameWidth, size:12, minimum:10, mono:false)
        PanelInk.field(peak.name, in:.init(x:8,y:5,width:nameWidth,height:17),
                       color:PanelInk.white, size:font.pointSize, mono:false, weight:.medium)
        (peak.value as NSString).draw(at:.init(x:bounds.width-8-valueSize.width,y:5),
                                      withAttributes:[.font:valueFont,.foregroundColor:color])
        let x = 10 + max(0,width-4) * peak.fraction
        PanelInk.navText.withAlphaComponent(0.34).setFill()
        NSBezierPath(roundedRect:.init(x:8,y:27,width:width,height:2),xRadius:1,yRadius:1).fill()
        color.setFill()
        NSBezierPath(ovalIn:.init(x:x-3.3,y:24.7,width:6.6,height:6.6)).fill()
    }
}

final class PeakList: PanelView {
    private let label = PanelInk.text("PEAK MOMENTS", size:10, weight:.bold, tone:PanelInk.navText)
    private let rows = (0..<3).map { _ in PeakButton(frame:.zero) }
    var onJump: ((HistoryPeak) -> Void)?
    private(set) var hasPeaks = false

    init() {
        super.init()
        addSubview(label)
        for row in rows {
            row.target = self
            row.action = #selector(jump(_:))
            addSubview(row)
        }
        toolTip = "Each dot marks the time of a peak within the selected range."
    }
    required init?(coder: NSCoder) { fatalError() }
    func update(_ peaks: [HistoryPeak], range: String) {
        if hasPeaks != !peaks.isEmpty { superview?.needsLayout = true }
        hasPeaks = !peaks.isEmpty
        label.stringValue = "PEAK MOMENTS   ·   " + range.uppercased()
        for (index, row) in rows.enumerated() {
            row.peak = peaks.indices.contains(index) ? peaks[index] : nil
        }
    }
    func highlight(_ date: Date?) {
        for row in rows { row.inspected = date }
    }
    @objc private func jump(_ sender: PeakButton) {
        if let peak = sender.peak { onJump?(peak) }
    }
    override func layout() {
        super.layout()
        label.frame = .init(x:7, y:0, width:bounds.width-14,height:16)
        for (i,row) in rows.enumerated() {
            row.frame = .init(x:0, y:21+CGFloat(i)*42, width:bounds.width,height:38)
        }
    }
}
