import AppKit
import ImageIO

enum PanelInk {
    static func rgb(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
    // Only the navigation rail and chart surfaces have a fixed dark background.
    // Text on cards and in tables always resolves against the view's appearance.
    static func adaptive(_ light: UInt32, _ dark: UInt32,
                         contrast: (UInt32, UInt32)? = nil) -> NSColor {
        let day = rgb(light), night = rgb(dark)
        let stronger = contrast.map { (rgb($0.0), rgb($0.1)) }
        return NSColor(name: nil) { appearance in
            let mode = appearance.bestMatch(from: [.aqua, .darkAqua,
                                                    .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua])
            switch mode {
            case .accessibilityHighContrastAqua: return stronger?.0 ?? day
            case .accessibilityHighContrastDarkAqua: return stronger?.1 ?? night
            case .darkAqua: return night
            default: return day
            }
        }
    }
    static let page   = adaptive(0xF1F5F7, 0x0C131C)
    static let paper  = adaptive(0xFFFFFF, 0x182330)
    static let inset  = adaptive(0xEDF3F6, 0x223243)
    static let ink    = adaptive(0x102334, 0xF3F8FC, contrast: (0x000000, 0xFFFFFF))
    static let muted  = adaptive(0x4E6273, 0xB4C5D5, contrast: (0x243B50, 0xE1ECF7))
    static let rule   = adaptive(0xD3DFE6, 0x35495D, contrast: (0x667D8B, 0x899EAE))
    static let accent = adaptive(0x006D68, 0x58E1CD)
    static let warm   = adaptive(0x974808, 0xFFB966)
    static let violet = adaptive(0x5644B1, 0xB4AAFF)
    static let danger = adaptive(0xAF2D42, 0xFF92A3)
    static let control = rgb(0x006D68)
    static let railBackground = rgb(0x0C1A28)
    static let railSelection = rgb(0x47DBCB)
    static let railHover = rgb(0x30475B)
    static let railLine = rgb(0x25394A)
    static let navText = rgb(0xB6C9D9)
    static let white = rgb(0xF7FCFF)
    static let plot = rgb(0x112334)
    static let grid = adaptive(0x30475B, 0x30475B, contrast: (0x607C92, 0x607C92))
    static let axis = rgb(0xB0C6D8)
    static let amber = rgb(0xFFBA59)
    static let cyan = rgb(0x4BE5D1)
    static let blue = rgb(0xB2AAFF)

    static func displayFont(size: CGFloat, weight: NSFont.Weight = .semibold) -> NSFont {
        let system = NSFont.systemFont(ofSize:size,weight:weight)
        return system.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor:$0,size:size) } ?? system
    }
    static func wordmark(size: CGFloat, text: NSColor, digit: NSColor) -> NSAttributedString {
        let wordmark = NSMutableAttributedString(string: "F1NCH", attributes: [
            .font: displayFont(size: size, weight: .heavy), .kern: size * 0.055, .foregroundColor: text
        ])
        wordmark.addAttribute(.foregroundColor, value: digit, range: NSRange(location: 1, length: 1))
        return wordmark
    }
    // The largest on-screen mark is 52 pt. Keep a Retina-size thumbnail
    // instead of pinning the decoded 1254 px icon master for the session.
    static let brandMark: NSImage? = {
        guard let url = Bundle.main.url(forResource:"F1NCHMark",withExtension:"png"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString:Any] = [kCGImageSourceCreateThumbnailFromImageAlways:true,
                                       kCGImageSourceThumbnailMaxPixelSize:128,
                                       kCGImageSourceShouldCacheImmediately:true]
        guard let mark = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return NSImage(cgImage:mark, size:.init(width:64,height:64))
    }()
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
    static let shortDate: DateFormatter = formatter("d MMM")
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
    private let surface: NSColor
    init(_ color: NSColor = .clear, border: Bool = false, corners: CGFloat = 0) {
        surface = color
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = corners
        layer?.cornerCurve = .continuous
        layer?.borderWidth = border ? 1 : 0
        refreshColors()
    }

    // CALayer keeps a concrete CGColor, so resolve it again on every theme change.
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshColors()
        needsDisplay = true
    }
    private func refreshColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = surface.cgColor
            if layer?.borderWidth != 0 { layer?.borderColor = PanelInk.rule.cgColor }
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
        segmentStyle = .rounded
        selectedSegmentBezelColor = PanelInk.control
        font = .systemFont(ofSize: 12, weight: .semibold)
        for (i, name) in names.enumerated() { setLabel(name, forSegment: i) }
        selectedSegment = 0
        setAccessibilityLabel(label)
    }
    required init?(coder: NSCoder) { fatalError() }
}
