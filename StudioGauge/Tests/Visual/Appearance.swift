import AppKit

extension Tour {
    // WCAG relative luminance for text and data strokes on opaque sRGB surfaces.
    func verifyPalette() throws {
        func luminance(_ color: NSColor) -> CGFloat {
            guard let c = color.usingColorSpace(.sRGB) else { return .nan }
            func linear(_ n: CGFloat) -> CGFloat {
                n <= 0.04045 ? n / 12.92 : pow((n + 0.055) / 1.055, 2.4)
            }
            return linear(c.redComponent)*0.2126 + linear(c.greenComponent)*0.7152 + linear(c.blueComponent)*0.0722
        }
        for name in [NSAppearance.Name.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua] {
            let appearance = NSAppearance(named: name)!
            var failures: [String] = []
            appearance.performAsCurrentDrawingAppearance {
                let adaptive = [PanelInk.ink, PanelInk.muted, PanelInk.accent, PanelInk.warm, PanelInk.violet, PanelInk.danger]
                let fixed = [PanelInk.white, PanelInk.axis, PanelInk.cyan, PanelInk.blue, PanelInk.amber]
                let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                let backdrop = VisualRecorder.menuBarBackground(dark: dark)
                let status = TrayMetric.allCases.flatMap { metric -> [NSColor] in
                    let colors = StatusInk(metric, dark: dark)
                    return [colors.line, colors.text]
                }
                let surfaces = [(PanelInk.page, adaptive), (PanelInk.paper, adaptive), (PanelInk.inset, adaptive),
                                (PanelInk.plot, fixed), (PanelInk.railBackground, [PanelInk.navText, PanelInk.white]),
                                (backdrop, status), (PanelInk.control, [PanelInk.white]),
                                (PanelInk.railHover, [PanelInk.navText, PanelInk.white]),
                                (PanelInk.railSelection, [PanelInk.railBackground]), (PanelInk.railLine, [PanelInk.navText])]
                for (surface, inks) in surfaces {
                    for ink in inks {
                        let a = luminance(ink), b = luminance(surface)
                        let contrast = (max(a,b)+0.05)/(min(a,b)+0.05)
                        if !contrast.isFinite || contrast < 4.5 { failures.append("\(ink) on \(surface): \(contrast)") }
                    }
                }
            }
            try check(failures.isEmpty, "Insufficient contrast in \(name): \(failures)")
        }
    }
}

extension Tour {
    /// Exercise both sides of the sidebar and card breakpoints. The scroll
    /// document may grow vertically, but every panel must remain reachable.
    func verifyDashboardLayouts() throws {
        let initial = window.frame
        defer {
            window.setFrame(initial, display: true)
            dashboard.showSection(.overview)
        }
        let sizes = [(570,430), (760,515), (910,600), (1039,680), (1040,680), (1060,692), (1280,800)]
        guard let scroll = descendants(page).compactMap({ $0 as? NSScrollView }).first(where: {
            $0.identifier?.rawValue == "Dashboard scroll area"
        }) else { throw VisualFailure("Missing dashboard scroll area") }
        guard let doc = scroll.documentView else { throw VisualFailure("Missing dashboard content") }
        for (width, height) in sizes {
            bounds(CGFloat(width), CGFloat(height))
            for section in DashboardSection.allCases {
                dashboard.showSection(section)
                page.layoutSubtreeIfNeeded()
                let description = "\(section.name) at \(width) × \(height)"
                try check(abs(doc.bounds.width - scroll.contentSize.width) < 1, "Horizontal overflow on " + description)
                let panels = doc.subviews.filter { !$0.isHidden }
                for (i, panel) in panels.enumerated() {
                    try check(!panel.frame.isEmpty && doc.bounds.contains(panel.frame), "Panel outside " + description)
                    for other in panels.dropFirst(i+1) {
                        try check(!panel.frame.intersects(other.frame), "Overlapping panels on " + description)
                    }
                }
                let header = page.subviews.filter { !$0.isHidden && !($0 is NSScrollView) }
                for (i, item) in header.enumerated() {
                    try check(page.bounds.contains(item.frame), "Control outside " + description)
                    for other in header.dropFirst(i+1) {
                        try check(!item.frame.intersects(other.frame), "Header overlap on " + description)
                    }
                }
            }
        }
        print("PASS: \(sizes.count * DashboardSection.allCases.count) dashboard layouts with no overlapping panels or header controls.")
    }
}
