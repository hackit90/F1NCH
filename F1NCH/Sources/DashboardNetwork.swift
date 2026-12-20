import AppKit

final class NetworkCard: NSButton {
    private var download = "—"
    private var upload = "—"
    private var hovering = false { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        title = ""
        isBordered = false
        setButtonType(.momentaryPushIn)
        focusRingType = .exterior
        setAccessibilityLabel("Open Network")
        setAccessibilityHelp("Show traffic history and rates for each physical interface.")
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeInKeyWindow, .mouseEnteredAndExited],
                                       owner: self, userInfo: nil))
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

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func resetCursorRects() { super.resetCursorRects(); addCursorRect(bounds,cursor:.pointingHand) }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { NSBezierPath(roundedRect: bounds, xRadius: 14, yRadius: 14).fill() }

    override func draw(_ dirtyRect: NSRect) {
        let box = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 14, yRadius: 14)
        PanelInk.paper.setFill()
        box.fill()
        if hovering || isHighlighted {
            PanelInk.accent.withAlphaComponent(isHighlighted ? 0.11 : 0.04).setFill()
            box.fill()
            PanelInk.accent.withAlphaComponent(0.55).setStroke()
        } else { PanelInk.rule.setStroke() }
        box.lineWidth = 1
        box.stroke()
        let pad: CGFloat = bounds.width < 180 ? 12 : 15
        let symbol = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
            .applying(.init(paletteColors: [PanelInk.accent]))
        NSImage(systemSymbolName: "network", accessibilityDescription: nil)?.withSymbolConfiguration(symbol)?
            .draw(in: .init(x: pad, y: 12, width: 14, height: 14), from: .zero, operation: .sourceOver,
                  fraction: 1, respectFlipped: true, hints: nil)
        PanelInk.field("Network", in: .init(x: pad+20, y: 11, width: bounds.width-2*pad-34, height: 18),
                       color: PanelInk.muted, size: 12, mono: false, weight: .semibold)
        PanelInk.disclosure(in:bounds)

        let inner = bounds.width - 2*pad
        let compact = inner < 176
        let labelWidth: CGFloat = compact ? 50 : 80
        let available = max(1, inner-labelWidth)
        let rows = [(compact ? "↓ Down" : "↓ Download",download,PanelInk.accent),
                    (compact ? "↑ Up" : "↑ Upload",upload,PanelInk.warm)]
        for (i, row) in rows.enumerated() {
            let y = 31 + (bounds.height-37) * (CGFloat(i)+0.5) / 2
            PanelInk.field(row.0, in: .init(x: pad, y: y-8, width: labelWidth, height: 18),
                           color: row.2, size: 12, mono: false, weight: .semibold)
            let font = PanelInk.fittedFont(row.1, width: available, size: 15, minimum: 11, mono: true)
            PanelInk.field(row.1, in: .init(x: pad+labelWidth, y: y-ceil(font.pointSize*0.65), width: available, height: 22),
                           color: PanelInk.ink, size: font.pointSize, weight: .medium, alignment: .right)
        }
    }
}
