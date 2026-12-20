import AppKit

enum MonitorAppearance: String, CaseIterable {
    case system = "System", light = "Light", dark = "Dark"

    static var current: Self {
        Self(rawValue: UserDefaults.standard.string(forKey: "dashboardAppearance") ?? "") ?? .system
    }

    func apply() {
        switch self {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

private final class RailButton: NSButton {
    let section: DashboardSection?
    private let symbol: String
    var compact = false { didSet { if oldValue != compact { needsDisplay = true } } }
    var chosen = false {
        didSet {
            needsDisplay = true
            setAccessibilityValue(chosen ? "Selected" : "")
        }
    }
    private var hovering = false { didSet { needsDisplay = true } }

    init(_ label: String, symbol: String, section: DashboardSection? = nil) {
        self.symbol = symbol
        self.section = section
        super.init(frame: .zero)
        title = label
        isBordered = false
        setButtonType(.momentaryPushIn)
        focusRingType = .exterior
        setAccessibilityLabel(label)
        toolTip = section.map { "\(label) (⌘\($0.rawValue+1))" } ?? label
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeInKeyWindow, .mouseEnteredAndExited],
                                       owner: self, userInfo: nil))
    }
    required init?(coder: NSCoder) { fatalError() }
    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func resetCursorRects() { super.resetCursorRects(); addCursorRect(bounds, cursor: .pointingHand) }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { NSBezierPath(roundedRect: bounds, xRadius: 10, yRadius: 10).fill() }
    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        if chosen || hovering || isHighlighted || section == nil {
            let fill = chosen ? PanelInk.railSelection : (hovering || isHighlighted ? PanelInk.railHover : PanelInk.railLine)
            fill.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10).fill()
        }
        let text = chosen ? PanelInk.railBackground : (hovering ? PanelInk.white : PanelInk.navText)
        let config = NSImage.SymbolConfiguration(pointSize: 15, weight: chosen ? .semibold : .medium)
            .applying(.init(paletteColors: [text]))
        if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(config) {
            let scale = min(20 / image.size.width, 18 / image.size.height)
            let w = image.size.width * scale, h = image.size.height * scale
            let x = (compact ? rect.midX : 22) - w/2
            image.draw(in: .init(x: x, y: rect.midY-h/2, width: w, height: h), from: .zero,
                       operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        guard !compact else { return }
        func drawLabel(_ label: String, _ font: NSFont, _ x: CGFloat) {
            let attributes: [NSAttributedString.Key:Any] = [.font:font, .foregroundColor:text]
            let size = (label as NSString).size(withAttributes: attributes)
            (label as NSString).draw(at: .init(x:x, y:round(rect.midY-size.height/2)), withAttributes: attributes)
        }
        drawLabel(title, .systemFont(ofSize: 13, weight: chosen ? .bold : .medium), 40)
        if let section {
            drawLabel("⌘\(section.rawValue+1)", .systemFont(ofSize: 11, weight: .medium), rect.maxX-32)
        }
    }
}

final class Rail: PanelView {
    let peakList = PeakList()
    private let nav = DashboardSection.allCases.map { RailButton($0.name, symbol: $0.symbol, section: $0) }
    private let appearanceButton = RailButton("Appearance", symbol: "circle.lefthalf.filled")
    private let options = RailButton("Options", symbol: "slider.horizontal.3")
    private let brand = PanelInk.text("F1NCH", size: 23, weight: .heavy, tone: PanelInk.white)
    private let live = PanelInk.text("Starting…", size: 12, weight: .semibold, tone: PanelInk.white)
    private let stamp = PanelInk.text(size: 11, tone: PanelInk.navText, mono: true)
    private let dot = PanelView(PanelInk.cyan, corners: 4)
    private var compact: Bool { bounds.width < 120 }
    var onSelect: ((DashboardSection) -> Void)?
    var optionsMenu: NSMenu? { didSet { needsLayout = true } }

    init() {
        super.init(PanelInk.railBackground)
        brand.attributedStringValue = PanelInk.wordmark(size: 23, text: PanelInk.white, digit: PanelInk.amber)
        for b in nav {
            b.target = self
            b.action = #selector(selectSection(_:))
            addSubview(b)
        }
        appearanceButton.target = self
        appearanceButton.action = #selector(chooseAppearance)
        options.target = self
        options.action = #selector(showOptions)
        options.toolTip = "Monitor options, menu bar readouts and export"
        for view in [brand, live, stamp, dot, appearanceButton, options, peakList] as [NSView] { addSubview(view) }
        updateAppearanceHint()
        dot.isHidden = true
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func selectSection(_ b: RailButton) {
        if let section = b.section { onSelect?(section) }
    }
    @objc private func showOptions() {
        optionsMenu?.popUp(positioning: nil, at: NSPoint(x: options.frame.minX, y: options.frame.maxY+4), in: self)
    }
    @objc private func chooseAppearance() {
        let menu = NSMenu(title: "Appearance")
        for mode in MonitorAppearance.allCases {
            let item = menu.addItem(withTitle: mode.rawValue, action: #selector(changeAppearance(_:)), keyEquivalent: "")
            item.target = self
            item.state = mode == .current ? .on : .off
        }
        menu.popUp(positioning: nil, at: NSPoint(x: appearanceButton.frame.minX, y: appearanceButton.frame.maxY+4), in: self)
    }
    @objc private func changeAppearance(_ item: NSMenuItem) {
        guard let mode = MonitorAppearance(rawValue: item.title) else { return }
        UserDefaults.standard.set(mode.rawValue, forKey: "dashboardAppearance")
        mode.apply()
        updateAppearanceHint()
    }
    private func updateAppearanceHint() {
        appearanceButton.toolTip = "Appearance · " + MonitorAppearance.current.rawValue
        appearanceButton.setAccessibilityValue(MonitorAppearance.current.rawValue)
    }
    func select(_ section: DashboardSection) {
        for b in nav { b.chosen = b.section == section }
    }
    func update(_ time: Date, interval: TimeInterval) {
        let cadence = PanelValue.n(interval, interval.rounded() == interval ? 0 : 1)
        live.stringValue = "Live  ·  Every " + cadence + " s"
        stamp.stringValue = PanelValue.clock.string(from:time) + "  " + PanelValue.shortDate.string(from:time)
        dot.isHidden = false
        dot.toolTip = "Last sample at " + stamp.stringValue + " · Every " + cadence + " s"
    }
    override func layout() {
        super.layout()
        let width = bounds.width, bottom = bounds.height
        let small = bottom < 530
        let padding: CGFloat = compact ? 16 : 14
        brand.isHidden = compact
        brand.frame = .init(x: 71, y: small ? 40 : 49, width: max(0,width-73), height: 31)
        let step: CGFloat = small ? 37 : 45
        let start: CGFloat = small ? 87 : 112
        for (i, b) in nav.enumerated() {
            b.compact = compact
            b.frame = .init(x: padding, y: start+CGFloat(i)*step, width: width-2*padding, height: step-5)
        }
        peakList.isHidden = compact || bottom < 668 || !peakList.hasPeaks
        peakList.frame = .init(x:14, y:396, width:width-28, height:146)
        let base = bottom - (small ? 45 : 55)
        let showStamp = !compact && !small
        live.isHidden = compact
        stamp.isHidden = !showStamp
        let status = base - (showStamp ? 51 : 31)
        dot.frame = .init(x: compact ? width/2-4 : 22, y: status+4, width: 8, height: 8)
        live.frame = .init(x: 38, y: status, width: max(0,width-44), height: 18)
        stamp.frame = .init(x: 22, y: status+21, width: width-26, height: 17)
        let hasOptions = optionsMenu != nil
        options.isHidden = !hasOptions
        options.compact = compact
        appearanceButton.compact = compact || hasOptions
        let h: CGFloat = small ? 32 : 37
        let gap: CGFloat = compact ? 5 : 8
        let inset: CGFloat = compact ? 6 : padding
        let buttonWidth: CGFloat = compact ? floor((width-2*inset-gap)/2) : 40
        let optionsWidth = width - 2*inset - buttonWidth - gap
        options.frame = .init(x: inset, y: base, width: optionsWidth, height: h)
        appearanceButton.frame = .init(x: hasOptions ? options.frame.maxX+gap : inset, y: base,
                                        width: hasOptions ? buttonWidth : width-2*inset, height: h)
    }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let small = bounds.height < 530
        let size: CGFloat = small ? 42 : 52
        let x: CGFloat = compact ? (bounds.width-size)/2 : 15
        PanelInk.drawBrand(in: NSRect(x:x, y:small ? 32 : 37, width:size, height:size))
        if !small {
            PanelInk.railLine.setFill()
            NSRect(x:16,y:bounds.height-122,width:bounds.width-32,height:1).fill()
        }
    }
}
