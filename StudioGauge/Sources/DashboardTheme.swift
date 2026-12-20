import AppKit

enum PanelInk {
    static func rgb(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
    static let page = rgb(0xEFF4F9)
    static let railBackground = rgb(0x111D30)
    static let railSelection = rgb(0x203951)
    static let railLine = rgb(0x26374A)
    static let navText = rgb(0xBDCDDE)
    static let white = rgb(0xF8FCFF)
    static let rail = rgb(0xE1EEF5)
    static let paper = rgb(0xFFFFFF)
    static let ink = rgb(0x15283C)
    static let muted = rgb(0x516376)
    static let rule = rgb(0xCAD5E1)
    static let plot = rgb(0x15283B)
    static let grid = rgb(0x334B60)
    static let axis = rgb(0xB7CBDA)
    static let amber = rgb(0xFFC06A)
    static let cyan = rgb(0x55E3ED)
    static let blue = rgb(0xACB7FF)
    static let orangeInk = rgb(0xAC5816)

    static func displayFont(size: CGFloat, weight: NSFont.Weight = .semibold) -> NSFont {
        let system = NSFont.systemFont(ofSize:size,weight:weight)
        return system.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor:$0,size:size) } ?? system
    }
    static let brandMark = Bundle.main.url(forResource:"FluxfinchMark",withExtension:"png").flatMap { NSImage(contentsOf:$0) }
    static func drawBrand(in box: NSRect) {
        if let brandMark {
            brandMark.draw(in:box,from:.zero,operation:.sourceOver,fraction:1,respectFlipped:true,hints:nil)
            return
        }
        let a = NSAffineTransform()
        a.translateX(by:box.minX,yBy:box.minY)
        a.scaleX(by:box.width/30,yBy:box.height/30)
        NSGraphicsContext.saveGraphicsState()
        a.concat()
        let bird = NSBezierPath()
        bird.move(to:.init(x:1,y:15)); bird.line(to:.init(x:11,y:16)); bird.line(to:.init(x:7,y:5))
        bird.line(to:.init(x:19,y:13)); bird.line(to:.init(x:23,y:9)); bird.line(to:.init(x:27,y:11))
        bird.line(to:.init(x:23,y:13)); bird.line(to:.init(x:20,y:19)); bird.line(to:.init(x:12,y:24))
        bird.close(); cyan.setFill(); bird.fill()
        amber.setFill()
        let beak = NSBezierPath(); beak.move(to:.init(x:25,y:10)); beak.line(to:.init(x:30,y:12)); beak.line(to:.init(x:25,y:13)); beak.close(); beak.fill()
        NSGraphicsContext.restoreGraphicsState()
    }
    static func fittedFont(_ text: String, width: CGFloat, size: CGFloat, minimum: CGFloat,
                           mono: Bool, weight: NSFont.Weight = .medium) -> NSFont {
        func font(_ size: CGFloat) -> NSFont {
            mono ? .monospacedSystemFont(ofSize:size,weight:weight) : .systemFont(ofSize:size,weight:weight)
        }
        let standard = font(size)
        let measured = (text as NSString).size(withAttributes:[.font:standard]).width
        guard measured > width, measured > 0 else { return standard }
        return font(max(minimum,floor(size*width/measured)))
    }
    static func disclosure(in bounds: NSRect) {
        let color = muted
        let config = NSImage.SymbolConfiguration(pointSize:10,weight:.semibold).applying(.init(paletteColors:[color]))
        if let arrow = NSImage(systemSymbolName:"chevron.right",accessibilityDescription:nil)?.withSymbolConfiguration(config) {
            arrow.draw(in:NSRect(x:bounds.maxX-21,y:12,width:8,height:11),from:.zero,operation:.sourceOver,
                       fraction:1,respectFlipped:true,hints:nil)
        }
    }
    static func text(_ s: String = "", size: CGFloat = 13, weight: NSFont.Weight = .regular,
                     tone: NSColor = ink, mono: Bool = false) -> NSTextField {
        let t = NSTextField(labelWithString: s)
        t.font = mono ? .monospacedSystemFont(ofSize: size, weight: weight) : .systemFont(ofSize: size, weight: weight)
        t.textColor = tone
        t.lineBreakMode = .byTruncatingTail
        t.maximumNumberOfLines = 1
        return t
    }
    static func field(_ text: String, in rect: NSRect, color: NSColor, size: CGFloat, mono: Bool = true,
                      weight: NSFont.Weight = .regular, alignment: NSTextAlignment = .left) {
        let font = mono ? NSFont.monospacedSystemFont(ofSize: size, weight: weight) : .systemFont(ofSize: size, weight: weight)
        let style = NSMutableParagraphStyle()
        style.alignment = alignment
        style.lineBreakMode = .byTruncatingTail
        (text as NSString).draw(in: rect, withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
    }
}

enum PanelValue {
    static let numberLocale = Locale(identifier: "en_US_POSIX")
    static let clock: DateFormatter = formatter("HH:mm:ss")
    static let shortClock: DateFormatter = formatter("HH:mm")
    static let date: DateFormatter = formatter("EEE, d MMM yyyy")
    static func formatter(_ pattern: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = numberLocale
        f.timeZone = .autoupdatingCurrent
        f.dateFormat = pattern
        return f
    }
    static func n(_ v: Double, _ places: Int = 1) -> String {
        String(format: "%.*f", locale: numberLocale, places, v)
    }
    static func percent(_ v: Double?) -> String { v.flatMap { $0.isFinite ? n($0) + "%" : nil } ?? "—" }
    static func used(_ s: SystemSample) -> Double? {
        s.memoryBreakdown.map { 100 * $0.fraction }
    }
    static func gib(_ bytes: UInt64) -> String { n(Double(bytes) / 1_073_741_824) }
    static func bytes(_ value: UInt64?) -> String { value.map { scaled(Double($0), suffix: "") } ?? "—" }
    static func rate(_ value: Double?) -> String { value.map { scaled($0, suffix: "/s") } ?? "—" }
    static func scaled(_ value: Double, suffix: String) -> String {
        guard value.isFinite, value >= 0 else { return "—" }
        let units = ["B", "KiB", "MiB", "GiB", "TiB", "PiB"]
        var value = value, i = 0
        while value >= 1024, i < units.count - 1 { value /= 1024; i += 1 }
        return n(value, i == 0 || value >= 100 ? 0 : 1) + " " + units[i] + suffix
    }
    static func uptime(_ seconds: Double?) -> String {
        guard let seconds, seconds.isFinite, seconds >= 0 else { return "—" }
        let min = Int(seconds / 60)
        return min >= 1440 ? "\(min / 1440)d \((min % 1440) / 60)h" : "\(min / 60)h \(min % 60)m"
    }
    static func units(_ v: Double?, _ unit: String, _ digits: Int = 0) -> String {
        v.flatMap { $0.isFinite ? n($0, digits) + unit : nil } ?? "—"
    }
}

// Display only battery properties actually reported for the internal battery.
// The charged flag can be true below 100% and capacity alone is not a charge state.
extension SystemDetail {
    var displayedBatteryPercent: Double? {
        guard let batteryPercent, batteryPercent.isFinite, (0...100).contains(batteryPercent) else { return nil }
        return batteryPercent
    }

    var displayedChargeState: String? {
        if isCharging == true { return "Charging" }
        if isCharged == true { return "Charged" }
        if isCharging == false && powerSource?.lowercased() == "ac power" { return "Not charging" }
        return nil
    }

    var displayedPowerSource: String? {
        guard let powerSource, !powerSource.isEmpty else { return nil }
        switch powerSource.lowercased() {
        case "ac power": return "AC power"
        case "battery power": return "Battery power"
        case "ups power": return "UPS power"
        default: return powerSource
        }
    }
}

class PanelView: NSView {
    override var isFlipped: Bool { true }
    init(_ color: NSColor = .clear, border: Bool = false, corners: CGFloat = 0) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = color.cgColor
        layer?.cornerRadius = corners
        if border {
            layer?.borderColor = PanelInk.rule.cgColor
            layer?.borderWidth = 1
        }
    }
    required init?(coder: NSCoder) { fatalError() }
}

func inColumns(_ items: [NSView], rect: NSRect, gap: CGFloat) {
    guard !items.isEmpty else { return }
    let cell = (rect.width - CGFloat(items.count - 1) * gap) / CGFloat(items.count)
    for (i, item) in items.enumerated() {
        let x = (rect.minX + CGFloat(i) * (cell + gap)).rounded()
        let right = (rect.minX + CGFloat(i) * (cell + gap) + cell).rounded()
        item.frame = NSRect(x: x, y: rect.minY, width: right - x, height: rect.height)
    }
}

final class PanelSelector: NSSegmentedControl {
    init(_ names: [String], label: String) {
        super.init(frame: .zero)
        segmentCount = names.count
        self.trackingMode = .selectOne
        segmentStyle = .smallSquare
        font = .monospacedSystemFont(ofSize: 11, weight: .semibold)
        for (i, name) in names.enumerated() { setLabel(name, forSegment: i) }
        selectedSegment = 0
        setAccessibilityLabel(label)
    }
    required init?(coder: NSCoder) { fatalError() }
}
