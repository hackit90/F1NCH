import AppKit

final class NetworkCard: NSButton {
    private var download = "—"
    private var upload = "—"
    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        title = ""
        isBordered = false
        setButtonType(.momentaryPushIn)
        focusRingType = .exterior
        setAccessibilityLabel("Open Network")
        setAccessibilityHelp("Show traffic history and rates for each physical interface.")
        update(download: nil, upload: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    func update(download: Double?, upload: Double?) {
        self.download = PanelValue.rate(download)
        self.upload = PanelValue.rate(upload)
        let summary = "Download " + self.download + ", Upload " + self.upload
        setAccessibilityValue(summary)
        toolTip = summary + ". Open Network for interface details."
        needsDisplay = true
    }

    override func resetCursorRects() { super.resetCursorRects(); addCursorRect(bounds,cursor:.pointingHand) }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill() }

    override func draw(_ dirtyRect: NSRect) {
        let box = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        (isHighlighted ? PanelInk.rail : PanelInk.paper).setFill()
        box.fill()
        PanelInk.rule.setStroke()
        box.lineWidth = 1
        box.stroke()
        let pad: CGFloat = bounds.width < 190 ? 10 : 13
        PanelInk.field("Network", in: .init(x: pad, y: 9, width: bounds.width-2*pad-14, height: 18),
                       color: PanelInk.muted, size: 11, mono: false, weight: .semibold)
        PanelInk.disclosure(in:bounds)

        let labelWidth: CGFloat = bounds.width < 190 ? 56 : 63
        let available = bounds.width-2*pad-labelWidth
        for (i, row) in [("Download",download),("Upload",upload)].enumerated() {
            let y = CGFloat(32+i*26)
            PanelInk.field(row.0, in: .init(x: pad, y: y+2, width: labelWidth, height: 18),
                           color: PanelInk.muted, size: 11.5, mono: false)
            let size: CGFloat = available < 90 ? 12.5 : 14
            PanelInk.field(row.1, in: .init(x: pad+labelWidth, y: y, width: available, height: 21),
                           color: PanelInk.ink, size: size, weight: .medium, alignment: .right)
        }
    }
}
