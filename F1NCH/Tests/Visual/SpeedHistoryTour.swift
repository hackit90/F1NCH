import AppKit

extension Tour {
    private func historyTable() throws -> NSTableView {
        try element("Test history", in: page, as: NSTableView.self)
    }

    private func liveChart() throws -> NSView {
        try element("Speed test throughput chart", in: page, as: NSView.self)
    }

    private func assertSpeedReady() async throws {
        let deadline = clock.systemUptime + 4
        let start = try element("Start speed test", in: page, as: NSButton.self)
        while !start.isEnabled && clock.systemUptime < deadline {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        try check(start.isEnabled && !speedTester.isRunning, "A route is available for the manual test")
    }

    private func showInDashboard(_ target: NSView) throws {
        guard let scroll = descendants(page).compactMap({ $0 as? NSScrollView }).first(where: {
            $0.identifier?.rawValue == "Dashboard scroll area"
        }), let doc = scroll.documentView else { throw VisualFailure("No scrollable dashboard") }
        page.layoutSubtreeIfNeeded()
        let box = target.convert(target.bounds, to: doc)
        let y = min(max(0, box.minY-12), max(0, doc.bounds.height-scroll.contentView.bounds.height))
        scroll.contentView.scroll(to: .init(x: 0, y: y))
        scroll.reflectScrolledClipView(scroll.contentView)
        try check(doc.visibleRect.intersects(box), "The requested control is visible")
    }

    /// Deliver incoming sample events over successive recorded frames. The
    /// fixture values change in both directions and use distinct timestamps.
    private func livePhase(_ phase: SpeedTestPhase, title: String, values: [Double], baseline: Bool = false) async throws {
        let start: Double
        switch phase {
        case .latency: start = 0
        case .download: start = 4
        case .upload: start = 10
        }
        var delivered = 0
        let previous = try liveChart().accessibilityValue() as? String
        func advance(_ progress: Double) throws {
            let count = min(values.count, max(1, Int(progress * Double(values.count)) + 1))
            while delivered < count {
                let value = values[delivered]
                let fraction = Double(delivered+1) / Double(values.count)
                let bytesIn = phase == .upload ? 134_217_728 : (phase == .download ? Int64(134_217_728*fraction) : 0)
                let bytesOut = phase == .upload ? Int64(41_943_040*fraction) : 0
                let rate = baseline ? value*0.70 : value
                let point = SpeedTestProgress(phase:phase, elapsed:start + fraction * (phase == .latency ? 3.5 : 5.5),
                                              phaseFraction:fraction, mbps:phase == .latency ? nil : rate,
                                              latencyMS:phase == .latency ? value : nil, receivedBytes:bytesIn, sentBytes:bytesOut)
                try speedTester.send(point)
                if phase != .latency && delivered.isMultiple(of: 3) {
                    // Under load the provider reports HTTP latency separately from throughput.
                    let loaded = phase == .download ? 28 + Double(delivered % 5) : 42 + Double(delivered % 7)
                    try speedTester.send(SpeedTestProgress(phase:phase, elapsed:point.elapsed + 0.015, phaseFraction:fraction,
                                                          mbps:nil, latencyMS:loaded, receivedBytes:bytesIn, sentBytes:bytesOut))
                }
                delivered += 1
            }
        }
        let seconds = baseline ? 1.8 : (phase == .latency ? 3.0 : 4.7)
        try await capture(title, seconds, onFrame: { fraction in try advance(fraction) })
        try advance(1)
        let chart = try liveChart()
        try check(delivered == values.count, "All incoming measurements reached the app")
        try check(chart.bounds.width > 120 && chart.bounds.height > 50, "The live speed chart has a readable layout")
        let description = chart.accessibilityValue() as? String ?? ""
        let seriesName = phase == .latency ? "Idle" : (phase == .download ? "Download" : "Upload")
        try check(previous != description && description.contains("Live") && description.contains(seriesName),
                  "The chart exposes new phase measurements: " + description)
        try check(description.contains("\(seriesName): \(values.count) samples"),
                  "The chart includes every distinct phase measurement: " + description)
        if phase == .latency {
            let jitter = try element("Idle jitter", in:page, as:NSView.self).accessibilityValue() as? String ?? ""
            let expected = zip(values.dropFirst(), values).map { abs($0 - $1) }.reduce(0, +) / Double(values.count-1)
            try check(jitter.contains(PanelValue.n(expected,1)), "Idle jitter updates while probes arrive: " + jitter)
        } else {
            let title = phase == .download ? "Download load" : "Upload load"
            let loaded = try element(title, in:page, as:NSView.self).accessibilityValue() as? String ?? ""
            try check(loaded.contains("ms") && !loaded.contains("Unavailable"), "Loaded latency updates alongside throughput")
        }
    }

    private func playMeasurement(baseline: Bool) async throws {
        try await livePhase(.latency, title:"Measure idle latency", values:[20.1,17.3,16.1,17.4,15.8,16.4,14.2], baseline:baseline)
        try await livePhase(.download, title:"Watch download throughput as data arrives", values:[120,242,371,338,430,454,418,506,479,491,472,487.3], baseline:baseline)
        try await livePhase(.upload, title:"Watch upload throughput as data is sent", values:[14,38,51,67,62,83,80,97,88,96,91,92.5], baseline:baseline)
    }

    private func chooseHistory(_ row: Int) throws {
        let table = try historyTable()
        guard row < table.numberOfRows else { throw VisualFailure("The requested saved test is missing") }
        table.selectRowIndexes(IndexSet(integer:row), byExtendingSelection:false)
        try check(table.selectedRow == row, "A completed test can be selected")
    }

    private func verifyCopiedResult(download: Double, upload: Double) throws {
        testPasteboard.clearContents()
        try press("Copy result", in:page)
        guard let text = testPasteboard.string(forType:.string), let raw = text.data(using:.utf8),
              let object = try JSONSerialization.jsonObject(with:raw) as? [String:Any] else {
            throw VisualFailure("The copied speed result is not JSON")
        }
        try check(object["downloadMbps"] as? Double == download && object["uploadMbps"] as? Double == upload,
                  "Copied speeds belong to the selected completed test")
    }

    func targetedSpeedTour() async throws {
        try await watch("F1NCH · open the network workspace", 2.3) { try nav(.network) }
        try await watch("Speed Test · start with an empty history", 3.0) { try networkTab(4) }
        try await assertSpeedReady()
        let empty = try historyTable()
        try check(empty.numberOfRows == 0, "The isolated history starts empty")
        try await watch("Check the empty test history", 1.9) { try showInDashboard(empty) }
        try await watch("Start the first measurement", 1.7) {
            let start = try element("Start speed test", in:page, as:NSButton.self)
            try showInDashboard(start)
            try startSpeedTest()
        }
        try await playMeasurement(baseline:true)
        try await watch("Save the first completed test", 2.4) { try speedTester.succeed(baseline:true) }
        try await expectNetwork(["328","65","Test complete"])
        try await watch("Start a second test on the same connection", 1.8) { try startSpeedTest() }
        try await playMeasurement(baseline:false)
        try await watch("Inspect the final rates and the completed trace", 3.0) { try speedTester.succeed() }
        try await expectNetwork(["487","92","Test complete"])
        try await watch("Compare the latest result with the previous test", 2.8) {
            let comparison = try element("Previous test comparison", in: page, as: NSView.self)
            let delta = comparison.accessibilityValue() as? String ?? ""
            try check(delta.contains("+48.2%") && delta.contains("+41.9%"), "Comparison uses the two distinct saved results: " + delta)
            try showInDashboard(comparison)
        }
        try await watch("Browse both completed tests", 2.8) {
            try press("History", in:page)
            let table = try historyTable()
            try check(table.numberOfRows == 2, "Exactly two completed runs are saved")
            try showInDashboard(table)
        }
        try await watch("Select the older test from history", 3.0) {
            try chooseHistory(1)
        }
        try await expectNetwork(["Saved test","328","65"])
        try await watch("Open the saved result details", 2.2) {
            try press("View selected speed test", in:page)
        }
        let olderChart = try liveChart().accessibilityValue() as? String ?? ""
        try check(olderChart.contains("Completed tests") && olderChart.contains("Download: 2 samples") && olderChart.contains("Upload: 2 samples"),
                  "Saved results use actual completed-test history points rather than a simulated live trace")
        let chart = try liveChart()
        let table = try historyTable()
        try await watch("Use the right arrow to inspect the newer test") {
            try check(window.makeFirstResponder(chart), "History chart accepts keyboard focus")
            try key(124, character: "\u{F703}")
            try check(table.selectedRow == 0, "Right arrow updates the history row")
        }
        try await watch("Return to the older result with the left arrow") {
            try key(123, character: "\u{F702}")
            try check(table.selectedRow == 1, "Left arrow restores the history row")
        }
        try await watch("Copy the selected test to a private test clipboard", 1.9) {
            try verifyCopiedResult(download:328.8, upload:65.2)
        }
        let saved = try persistedSpeedHistory()
        try await watch("Start another measurement", 1.6) { try startSpeedTest() }
        try await livePhase(.download, title:"Cancel during the download phase", values:[64,117,163,145,196], baseline:true)
        let before = speedTester.cancellations
        try await watch("Stop the measurement", 2.1) {
            try press("Cancel speed test", in:page)
            speedTester.finishCancelledRequest()
            try check(!speedTester.isRunning && speedTester.cancellations == before+1, "User cancellation stops the transfer")
        }
        try check(!allVisibleText().contains("9999") && !allVisibleText().contains("Stale test callback"),
                  "Late measurements and completions cannot change the cancelled run")
        try await watch("Start another test after cancelling", 1.5) { try startSpeedTest() }
        try await watch("Inspect a connection failure", 2.5) { try speedTester.fail() }
        try await expectNetwork(["disconnected"])
        let afterFailure = try persistedSpeedHistory()
        try check(saved == afterFailure, "Cancelled and failed runs leave the persisted history intact")

        try await watch("Reopen the dashboard from the saved file", 2.7) {
            let frame = window.frame
            window.performClose(nil)
            dashboard = makeDashboard()
            dashboard.present()
            window.setFrame(frame, display:true)
            lastTick = -1
            tick()
            try nav(.network)
            try networkTab(4)
        }
        try await assertSpeedReady()
        try await watch("Open history after reopening F1NCH", 2.7) {
            try press("History", in:page)
            let table = try historyTable()
            try check(table.numberOfRows == 2, "A new controller loads both tests from disk")
            try showInDashboard(table)
        }
        try await watch("Review the saved history at minimum width", 2.8) {
            bounds(570,430)
            let table = try historyTable()
            try showInDashboard(table)
        }
        try await watch("Select and copy the newest saved measurement", 2.5) {
            try chooseHistory(0)
            try press("View selected speed test", in:page)
            try verifyCopiedResult(download:487.3, upload:92.5)
        }
        try await expectNetwork(["Saved test"])
        try await watch("Review historical throughput at minimum width", 2.8) {
            try showInDashboard(liveChart())
        }
        try await watch("Return to the full-size speed test", 2.8) {
            bounds(1060,692)
            try showInDashboard(liveChart())
        }
    }
}
