import AppKit

extension Tour {
    func networkTab(_ index: Int) throws {
        try select(index, "Network views")
        window.contentView?.layoutSubtreeIfNeeded()
        let picker = try element("Network views", in: page, as: NSSegmentedControl.self)
        try check(picker.selectedSegment == index && picker.segmentCount == 6 && picker.label(forSegment: 5) == "Incoming",
                  "Selected network view \(index) with all six views available")
    }

    func pick(_ label: String, represented: String) throws {
        let picker = try element(label, in: page, as: NSPopUpButton.self)
        guard let index = picker.itemArray.firstIndex(where: { $0.representedObject as? String == represented }),
              let action = picker.action else { throw VisualFailure("Missing choice for \(label)") }
        picker.selectItem(at: index)
        try check(picker.sendAction(action, to: picker.target), "Changed selection in \(label)")
    }

    private func networkScroll(_ toBottom: Bool) throws {
        guard let scroll = descendants(page).compactMap({ $0 as? NSScrollView }).first(where: {
            $0.identifier?.rawValue == "Dashboard scroll area"
        }), let document = scroll.documentView else { throw VisualFailure("Missing network scroll area") }
        page.layoutSubtreeIfNeeded()
        let bottom = max(0, document.bounds.height - scroll.contentView.bounds.height)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: toBottom ? bottom : 0))
        scroll.reflectScrolledClipView(scroll.contentView)
        try check(scroll.contentView.bounds.origin.x == 0 && abs(scroll.contentView.bounds.origin.y - (toBottom ? bottom : 0)) < 2,
                  "Network dashboard can reach the intended reading")
    }

    func networkControlsFit() throws {
        let selector = try element("Network views", in: page, as: NSSegmentedControl.self)
        let size = selector.bounds.size
        try check(size.width > 0 && size.height > 0, "Network tab selector has a layout")
        for tab in 0..<selector.segmentCount {
            let title = selector.label(forSegment: tab) ?? ""
            let font = selector.font ?? NSFont.systemFont(ofSize: NSFont.systemFontSize)
            let textWidth = (title as NSString).size(withAttributes: [.font: font]).width
            let explicitWidth = selector.width(forSegment: tab)
            if explicitWidth > 0 {
                try check(explicitWidth >= textWidth + 4, "Network selector truncates \(title)")
            }
        }
    }

    func allVisibleText() -> String {
        descendants(page).filter { !$0.isHiddenOrHasHiddenAncestor }.flatMap { view -> [String] in
            var values = [view.accessibilityLabel(), view.accessibilityValue() as? String].compactMap { $0 }
            if let field = view as? NSTextField { values.append(field.stringValue) }
            if let button = view as? NSButton { values.append(button.title) }
            return values
        }.joined(separator: "\n")
    }

    func expectNetwork(_ fragments: [String]) async throws {
        let deadline = clock.systemUptime + 4
        var content = allVisibleText()
        while fragments.contains(where: { !content.localizedCaseInsensitiveContains($0) }) && clock.systemUptime < deadline {
            try await Task.sleep(nanoseconds: 80_000_000)
            page.layoutSubtreeIfNeeded()
            content = allVisibleText()
        }
        for needle in fragments {
            try check(content.localizedCaseInsensitiveContains(needle), "Network screen missing “\(needle)”: \(content)")
        }
    }

    private func changeLink(_ next: RecordingNetwork.Connection) throws {
        network.set(next)
        lastTick = -1
        tick()
        try press("Refresh connection", in: page)
    }

    func networkTour() async throws {
        try await watch("Connection · addresses, gateway and DNS", 3.0) {
            try networkTab(1)
            try networkControlsFit()
        }
        try await expectNetwork(["192.0.2.45/24", "192.0.2.1", "192.0.2.53", "DHCP", "Router advertisement", "None enabled"])
        try await watch("Copy the connection details as JSON", 2.0) {
            try press("Copy connection JSON", in: page)
            let raw = testPasteboard.string(forType: .string)?.data(using: .utf8)
            guard let raw, let snapshot = try JSONSerialization.jsonObject(with: raw) as? [String: Any] else {
                throw VisualFailure("Copy connection JSON did not produce a JSON object")
            }
            let links = snapshot["links"] as? [[String: Any]]
            let interface = links?.first { $0["name"] as? String == "en0" }
            let counters = interface?["traffic"] as? [String: Any]
            try check(snapshot["connectionType"] as? String == "wifi" && snapshot["ipv4Gateway"] as? String == "192.0.2.1" &&
                      snapshot["ipv4Configuration"] as? String == "DHCP" && counters?["rxQueueDrops"] as? Int == 3,
                      "Copied JSON matches the displayed fixture")
        }
        try await watch("Inspect per-interface packet counters") {
            try networkScroll(true)
            try pick("Inspect network interface", represented: "lo0")
        }
        try await expectNetwork(["127.0.0.1/8", "::1/128", "Loopback"])
        let extraCounters = try element("Show additional interface counters", in: page, as: NSButton.self)
        try check(!extraCounters.isEnabled && extraCounters.state == .off, "Additional counters unavailable on the fixture loopback")
        try await watch("Inspect Wi-Fi receive errors") {
            try pick("Inspect network interface", represented: "en0")
        }
        let errorCount = try element("Receive errors", in: page, as: NSTextField.self)
        try check(errorCount.stringValue == "7", "Receive-error total belongs to the selected interface")
        try await watch("Expand byte, multicast and queue counters") {
            try check(extraCounters.isEnabled && extraCounters.state == .off, "Wi-Fi exposes additional counters on request")
            extraCounters.performClick(nil)
            try networkScroll(true)
        }
        try await expectNetwork(["Data received", "Data sent", "Multicast received", "Receive queue drops", "Send queue drops"])
        let drops = try element("Receive queue drops", in: page, as: NSTextField.self)
        try check(drops.stringValue == "3" && extraCounters.state == .on, "Expanded Wi-Fi queue counters")
        try await watch("Measure traffic on the selected interface", 1.6) {
            try press("Start meter", in: page)
            try networkScroll(true)
        }
        try await expectNetwork(["Reset meter", "Meter received", "Meter sent"])
        try await watch("Check the bytes sent and received since starting the meter", 2.0) {
            try press("Refresh connection", in: page)
        }
        for label in ["Meter received", "Meter sent"] {
            let reading = try element(label, in: page, as: NSTextField.self)
            try check(reading.stringValue != "0 B" && reading.stringValue != "—", "Fresh traffic in \(label)")
        }
        try press("Reset meter", in: page)
        try await expectNetwork(["Reset meter"])
        for label in ["Meter received", "Meter sent"] {
            let reading = try element(label, in: page, as: NSTextField.self)
            try check(reading.stringValue == "0 B", "Reset clears \(label)")
        }
        try press("Clear meter", in: page)
        try await expectNetwork(["Start meter"])
        try await watch("Wi-Fi signal, channel and link rate", 3.1) {
            try networkTab(2)
            try networkScroll(false)
        }
        try await expectNetwork(["F1NCH Lab", "58", "91", "33", "44", "802.11ax", "80 MHz", "32 mW"])
        try await watch("Read radio measurements when the Wi-Fi name is unavailable") { try changeLink(.hiddenSSID) }
        try await expectNetwork(["Network name unavailable", "802.11ax", "33"])
        try await watch("Refresh the Wi-Fi network name", 1.7) { try changeLink(.wifi) }
        try await expectNetwork(["F1NCH Lab"])
        try await watch("Open network diagnostics", 2.2) { try networkTab(3) }
        try await exerciseNetworkProbes()
        try await speedTour()
        try await watch("Switch to an Ethernet connection", 3.0) {
            try networkTab(1)
            try changeLink(.ethernet)
        }
        try await expectNetwork(["198.51.100.45/24", "198.51.100.1", "Manual", "Ethernet collisions"])
        let ethernetDrops = try element("Receive queue drops", in: page, as: NSTextField.self)
        try check(ethernetDrops.stringValue == "0", "Ethernet replaces Wi-Fi queue counters")
        try await watch("Open Wi-Fi on an Ethernet-only connection") { try networkTab(2) }
        try check(!allVisibleText().contains("F1NCH Lab"), "Wireless identity removed after switching to Ethernet")
        try await watch("Offline · no default route", 3.0) {
            try networkTab(1)
            try changeLink(.offline)
        }
        try await expectNetwork(["No route"])
        try check(!allVisibleText().contains("198.51.100.45"), "Offline state removes old address")
        try await watch("Inspect unavailable offline diagnostics") {
            try networkTab(3)
            let gateway = try element("Test gateway", in: page, as: NSButton.self)
            try check(!gateway.isEnabled, "Offline gateway check must be disabled")
        }
        try await watch("Inspect Speed Test without a default route", 2.0) {
            try networkTab(4)
            let start = try element("Start speed test", in: page, as: NSButton.self)
            try check(!start.isEnabled && !speedTester.isRunning, "Offline speed test cannot start")
        }
        try await watch("Reconnect Wi-Fi at the minimum window size", 3.0) {
            bounds(570, 430)
            try networkTab(2)
            try changeLink(.wifi)
            try networkControlsFit()
        }
        try await expectNetwork(["F1NCH Lab"])
        try await watch("Scroll through Wi-Fi readings at minimum width") { try networkScroll(true) }
        try await watch("Inspect the connection at minimum width") { try networkTab(1); try networkScroll(false) }
        try await watch("Open diagnostics at minimum width") { try networkTab(3); try networkScroll(false) }
        try await watch("Open Speed Test at minimum width", 2.4) { try networkTab(4); try networkScroll(false) }
        try await watch("Start a speed test at minimum width", 1.7) { try startSpeedTest() }
        try await watch("Inspect the compact speed test result", 2.3) { try speedTester.succeed() }
        try await expectNetwork(["487", "92"])
        try await watch("Scroll to the compact latency readings", 2.1) { try networkScroll(true) }
        try await watch("Return to the full-size traffic chart", 1.8) {
            bounds(1060, 692)
            try networkTab(0)
            try networkScroll(false)
        }
    }
}
