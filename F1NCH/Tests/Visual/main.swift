import AppKit
import AVFoundation

enum Surface {
    case dashboard, status, popover, about
}

@main struct VisualRun {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let preferences = UserDefaults.standard
        guard let domain = Bundle.main.bundleIdentifier, domain.hasPrefix("local.f1nch.visualtest."),
              CommandLine.arguments.count == 2 else {
            fputs("Start this test via Tests/Visual/run.sh\n", stderr)
            exit(2)
        }
        preferences.set(TrayMetric.allCases.map(\.rawValue), forKey: "menuBarMetrics")
        preferences.set("graphsAndValues", forKey: "menuBarStyle")
        Task { @MainActor in
            do {
                try await Tour().run(url: URL(fileURLWithPath: CommandLine.arguments[1]))
                preferences.removePersistentDomain(forName: domain)
                app.terminate(nil)
            } catch {
                fputs("Visual test failed: \(error.localizedDescription)\n", stderr)
                preferences.removePersistentDomain(forName: domain)
                exit(1)
            }
        }
        app.run()
    }
}

@MainActor final class Tour {
    let data = VisualFixture()
    let network = RecordingNetwork()
    let probe = RecordingProbe()
    let speedTester = RecordingSpeedTest()
    let testPasteboard = NSPasteboard.withUniqueName()
    private let speedHistoryFile = FileManager.default.temporaryDirectory
        .appendingPathComponent("f1nch-visual-speed-" + UUID().uuidString, isDirectory: true)
        .appendingPathComponent("history.json")
    lazy var dashboard = makeDashboard()

    func makeDashboard() -> DashboardController {
        let controller = DashboardController(machine: "Mac Studio  ·  Apple M4 Max  ·  16 CPU cores", readNetwork: network.read,
                            networkProbe: probe, networkPasteboard: testPasteboard, speedTester: speedTester,
                            speedHistory: SpeedTestHistory(file: speedHistoryFile))
        controller.optionsMenu = options
        return controller
    }

    func persistedSpeedHistory() throws -> Data {
        try Data(contentsOf: speedHistoryFile)
    }

    let options = NSMenu(title: "F1NCH")
    lazy var tray: TrayController = {
        let tray = TrayController(settingsMenu: options) { [weak self] in self?.dashboard.present() }
        tray.onSection = { [weak self] section in
            self?.dashboard.present()
            self?.dashboard.showSection(section)
        }
        return tray
    }()
    let clock = ProcessInfo.processInfo
    let focusedSpeed = ProcessInfo.processInfo.environment["SG_QA_TOUR"] == "speed"
    var surface: Surface = .dashboard
    var aboutPanel: NSWindow?
    var showFixtureSensors = true
    var history: [SystemSample] = []
    var lastTick = -1
    var beginning = 0.0
    var recorder: VisualRecorder!
    var speed: Double = 1
    var scene = 0
    let snapshots = ProcessInfo.processInfo.environment["F1NCH_QA_IMAGES"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    var window: NSWindow { dashboard.window! }
    var page: NSView { window.contentView! }

    func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }

    func element<T: NSView>(_ label: String, in root: NSView, as type: T.Type) throws -> T {
        guard let match = descendants(root).compactMap({ $0 as? T }).first(where: {
            !$0.isHiddenOrHasHiddenAncestor && $0.accessibilityLabel() == label
        }) else { throw VisualFailure("Missing visible control: \(label)") }
        return match
    }

    func press(_ label: String, in root: NSView) throws {
        let control = try element(label, in: root, as: NSView.self)
        if let button = control as? NSButton {
            guard button.isEnabled, let action = button.action, button.sendAction(action, to: button.target) else {
                throw VisualFailure("Unresponsive button: \(label)")
            }
        } else if !control.accessibilityPerformPress() {
            throw VisualFailure("Unresponsive control: \(label)")
        }
    }

    func nav(_ section: DashboardSection, using label: String? = nil) throws {
        try press(label ?? section.name, in: page)
        try check(dashboard.currentSection == section, "Navigation to \(section.name)")
    }

    func select(_ segment: Int, _ label: String) throws {
        let control = try element(label, in: page, as: NSSegmentedControl.self)
        control.selectedSegment = segment
        guard let action = control.action else { throw VisualFailure("Missing action on \(label)") }
        try check(control.sendAction(action, to: control.target), "Segment \(label) / \(segment)")
    }

    func search(_ term: String) throws {
        dashboard.findProcess()
        let field = try element("Find process by name or PID", in: page, as: NSSearchField.self)
        guard let editor = field.currentEditor() as? NSTextView else { throw VisualFailure("Search field did not receive keyboard focus") }
        editor.selectAll(nil)
        if term.isEmpty { editor.deleteBackward(nil) }
        else { editor.insertText(term, replacementRange: editor.selectedRange()) }
        try check(field.stringValue == term, "Search term \(term)")
    }

    func rows(_ count: Int) throws {
        let table = try element("Processes sorted by CPU or memory", in: page, as: NSTableView.self)
        try check(table.numberOfRows == count, "Process filter returns \(count) row(s), got \(table.numberOfRows)")
    }

    func key(_ code: UInt16, character: String) throws {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: clock.systemUptime,
                                           windowNumber: window.windowNumber, context: nil, characters: character,
                                           charactersIgnoringModifiers: character, isARepeat: false, keyCode: code) else {
            throw VisualFailure("Cannot generate keyboard event")
        }
        window.sendEvent(event)
    }

    func bounds(_ width: CGFloat, _ height: CGFloat) {
        let frame = window.frame
        let size = window.frameRect(forContentRect: CGRect(x: 0, y: 0, width: width, height: height)).size
        let final = CGRect(x: frame.minX, y: frame.maxY - size.height, width: size.width, height: size.height)
        if window.contentMinSize.width > width || window.contentMinSize.height > height {
            dashboard.fit(to: final)
        }
        window.setFrame(final, display: true)
    }

    func check(_ truth: Bool, _ message: String) throws {
        if !truth { throw VisualFailure(message) }
    }

    func statusButton() throws -> NSStatusBarButton {
        for window in NSApp.windows {
            if let view = window.contentView, let button = descendants(view).first(where: { $0 is NSStatusBarButton }) as? NSStatusBarButton { return button }
        }
        throw VisualFailure("No live status item in test app")
    }

    func panelWindow() throws -> NSWindow {
        for candidate in NSApp.windows where candidate.isVisible && candidate !== window {
            if let root = candidate.contentView, descendants(root).contains(where: { $0.accessibilityLabel() == "Open Dashboard" }) { return candidate }
        }
        throw VisualFailure("Popover did not open")
    }

    func style(_ title: String) throws {
        let menu = tray.metricsMenuItem().submenu?.items.first { $0.title == "Display Style" }?.submenu
        guard let item = menu?.items.first(where: { $0.title == title }), let action = item.action,
              NSApp.sendAction(action, to: item.target, from: item) else { throw VisualFailure("Display style \(title) unavailable") }
        try check(item.state == .on, "Updated style \(title)")
    }

    func tick() {
        let time = max(0, Int((clock.systemUptime - beginning) / data.interval))
        guard time != lastTick else { return }
        lastTick = time
        let sample = data.reading(seconds: time * Int(data.interval), connection: network.state(), includeSensors: showFixtureSensors)
        if history.last?.timestamp == sample.timestamp { history.removeLast() }
        history.append(sample)
        dashboard.refresh(sample: sample, history: history, interval: data.interval)
        if !focusedSpeed { tray.display(sample, interval: data.interval) }
    }

    /// A separately timed capture loop is pumped on the real AppKit run loop.
    /// Stages only change the actual controls and chosen source window.
    func watch(_ title: String, _ seconds: Double = 2.6, action: () throws -> Void = {}) async throws {
        let previous = surface
        try action()
        // AppKit animates newly presented windows before their first composited frame.
        if surface != previous, surface == .about || surface == .popover {
            try await Task.sleep(nanoseconds: 350_000_000)
        }
        try await capture(title, seconds)
    }

    func capture(_ title: String, _ seconds: Double, onFrame: ((Double) throws -> Void)? = nil) async throws {
        scene += 1
        let start = clock.systemUptime
        print(String(format: "%5.1f  %@", start - beginning, title))
        fflush(stdout)
        repeat {
            let thisFrame = clock.systemUptime
            try onFrame?(min(1, (thisFrame - start) / (seconds * speed)))
            tick()
            page.layoutSubtreeIfNeeded()
            let image: CGImage
            let size: CGSize
            var statusAppearance: NSAppearance?
            switch surface {
            case .status:
                let button = try statusButton()
                image = try recorder.frame(status: button)
                size = button.bounds.size
                statusAppearance = button.effectiveAppearance
            case .dashboard, .popover, .about:
                let target: NSWindow
                if surface == .popover { target = try panelWindow() }
                else if surface == .about, let aboutPanel { target = aboutPanel }
                else { target = window }
                target.displayIfNeeded()
                image = try await recorder.frame(window: target)
                size = target.frame.size
            }
            if let snapshots, clock.systemUptime - start + 0.11 >= seconds * speed {
                let frame = NSBitmapImageRep(cgImage: image)
                let file = snapshots.appendingPathComponent(String(format: "%03d.png", scene))
                try frame.representation(using: .png, properties: [:])?.write(to: file)
            }
            let timestamp = recorder.frames == 0 ? 0 : thisFrame - beginning
            try await recorder.append(image: image, logicalSize: size, time: timestamp, caption: title, trayAppearance: statusAppearance)
            let wait = max(0.001, 0.10 - (clock.systemUptime - thisFrame))
            try await Task.sleep(nanoseconds: UInt64(wait * 1.0e9))
        } while clock.systemUptime - start < seconds * speed
    }

    func run(url: URL) async throws {
        if let fast = ProcessInfo.processInfo.environment["SG_QA_SPEED"], let scale = Double(fast) { speed = max(0.02, min(scale, 1)) }
        defer {
            testPasteboard.releaseGlobally()
            try? FileManager.default.removeItem(at: speedHistoryFile.deletingLastPathComponent())
        }
        recorder = try VisualRecorder(url: url)
        history = data.history()
        if !focusedSpeed {
            tray.seedHistory(Array(history.suffix(120)), interval: data.interval)
        }
        dashboard.present()
        bounds(1060, 692)
        // Leave the user's regular dashboard accessible while recording the
        // isolated window. A secondary display keeps both real windows visible.
        if let area = NSScreen.screens.last?.visibleFrame {
            window.setFrameTopLeftPoint(NSPoint(x: area.minX + 24, y: area.maxY - 32))
        }
        try await Task.sleep(nanoseconds: 350_000_000)
        beginning = clock.systemUptime
        if focusedSpeed {
            MonitorAppearance.dark.apply()
            try await targetedSpeedTour()
            try await finish(url)
            return
        }
        let readouts = tray.metricsMenuItem()
        options.addItem(readouts)
        NSApp.appearance = NSAppearance(named: .aqua)
        try await watch("F1NCH · system overview", 3.5)
        try verifyBranding()
        try verifyPalette()
        try await watch("Dark appearance · system overview", 3) {
            MonitorAppearance.dark.apply()
        }
        try await watch("Jump to peak CPU and inspect all three charts", 3.3) {
            try press("Jump to peak CPU", in:page)
            let charts = descendants(page).compactMap { $0 as? ScopePanel }.filter { !$0.isHiddenOrHasHiddenAncestor }
            let times = charts.compactMap { chart -> String? in
                let text = chart.accessibilityValue() as? String ?? ""
                guard let match = text.range(of:"Selected at ") else { return nil }
                return String(text[match.upperBound...].prefix(8))
            }
            try check(times.count == 3 && Set(times).count == 1, "All three charts inspect one exact peak time")
        }
        try await watch("Copy the pinned and live readings", 1.8) {
            try press("Copy comparison", in:page)
            let text = testPasteboard.string(forType:.string) ?? ""
            try check(text.contains("CPU\t") && text.contains("Upload\t") && !text.contains("Mac Studio"), "Comparison table contains only readings")
        }
        try await watch("Inspect the same moment in Compute") {
            try nav(.compute)
            page.layoutSubtreeIfNeeded()
            let table = try element("Pinned and live readings", in:page, as:ComparisonPanel.self)
            let time = table.comparison!.date
            try check(window.firstResponder is ScopePanel, "The chart has keyboard focus after changing page")
            try key(124,character:"\u{F703}")
            try check(table.comparison!.date > time, "Right arrow after changing page")
            try key(123,character:"\u{F702}")
            try check(table.comparison!.date == time, "Left arrow returns to the same reading")
        }
        try await watch("Compare readings in a compact window") {
            try nav(.overview)
            bounds(570,430)
            page.layoutSubtreeIfNeeded()
            _ = try element("Jump to peak", in:page, as:NSButton.self)
        }
        try await watch("Resume the live overview", 2.0) {
            bounds(1060,692)
            try press("Return to live readings", in:page)
            try check(!allVisibleText().contains("Selected at "), "All charts left the pinned time")
        }
        try await watch("Isolate the GPU curve", 2.1) {
            let chart = try element("Resource utilization history", in:page, as:ScopePanel.self)
            try check(window.makeFirstResponder(chart), "Focus the overview chart")
            try key(19, character:"2")
            try check((chart.accessibilityValue() as? String)?.contains("Focused on GPU") == true, "Solo GPU")
        }
        try await watch("Restore all traces", 1.6) {
            try key(53, character:"\u{1B}")
            try check(!allVisibleText().contains("Focused on GPU"), "Escape clears solo")
        }
        try await watch("About F1NCH · product icon and version", 2.8) {
            let existing = Set(NSApp.windows.filter(\.isVisible).map(ObjectIdentifier.init))
            NSApp.orderFrontStandardAboutPanel(nil)
            guard let panel = NSApp.windows.first(where: { $0.isVisible && !existing.contains(ObjectIdentifier($0)) }) else {
                throw VisualFailure("The native About panel did not open")
            }
            aboutPanel = panel
            surface = .about
        }
        aboutPanel?.close()
        aboutPanel = nil
        surface = .dashboard
        window.makeKeyAndOrderFront(nil)
        try await watch("Open Compute from the CPU card") { try nav(.compute, using: "CPU utilization") }
        try await watch("Show the last ten minutes") {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            try select(0, "Chart history range")
        }
        var inspected: ScopePanel!
        try await watch("Inspect a point on the CPU chart") {
            inspected = try element(ScopeKind.cpu.title + " history", in: page, as: ScopePanel.self)
            let point = inspected.convert(NSPoint(x: inspected.bounds.midX, y: inspected.bounds.midY), to: nil)
            guard let event = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [],
                                                timestamp: clock.systemUptime, windowNumber: window.windowNumber,
                                                context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else {
                throw VisualFailure("Cannot generate chart click")
            }
            // Validate AppKit's hit test before invoking the same mouse handler.
            // NSWindow.sendEvent can consume an artificial mouse-down solely
            // to activate a window on a different display.
            let location = inspected.convert(event.locationInWindow, from: nil)
            let hit = inspected.hitTest(inspected.convert(location, to: inspected.superview))
            try check(hit === inspected || hit?.isDescendant(of: inspected) == true, "Chart sample falls inside the visible control")
            inspected.mouseDown(with: event)
            try check(window.firstResponder === inspected && (inspected.accessibilityValue() as? String)?.contains("Selected at") == true, "Chart point selected")
        }
        try await watch("Move to the next sample with the arrow key") {
            let previous = inspected.accessibilityValue() as? String
            try key(124, character: "\u{F703}")
            try check(previous != inspected.accessibilityValue() as? String, "Arrow key moved pinned sample")
        }
        try await watch("Clear the selection with Escape", 1.5) {
            try key(53, character: "\u{1B}")
            try check((inspected.accessibilityValue() as? String)?.contains("Selected at") == false, "Escape clears chart selection")
        }
        try await watch("Switch back to light appearance", 2.2) { MonitorAppearance.light.apply() }
        try await watch("Show the last 24 hours") { try select(2, "Chart history range") }
        try await watch("Inspect disk activity and interfaces") { try nav(.io); try select(1, "Chart history range") }
        try await watch("Return to the overview", 1.65) { try nav(.overview) }
        try await watch("Open Network from the overview") { try nav(.network, using: "Open Network") }
        try await networkTour()
        try await sensorTour()
        try await watch("Rank processes by CPU use") { try nav(.processes); try rows(9) }
        try await watch("Rank processes by memory use") { try select(1, "Sort processes by") }
        try await watch("Compare processes matching a name") { try search("er") }
        try await watch("Follow a process in the live ranking") {
            let table = try element("Processes sorted by CPU or memory", in:page, as:NSTableView.self)
            table.selectRowIndexes(IndexSet(integer:0), byExtendingSelection:false)
            try press("Show selected process in list", in:page)
        }
        try await watch("Find a process by name") { try search("Safari"); try rows(1) }
        try await watch("Search for a process with no results") { try search("no-match"); try rows(0) }
        try await watch("Find a process by PID") { try search("423"); try rows(1) }
        try await watch("Clear the search field") { try search(""); try rows(9) }
        try await watch("Switch to dark appearance", 2.4) { MonitorAppearance.dark.apply() }
        try await watch("Resize the dashboard", 2.8) {
            try nav(.overview)
            let initial = page.bounds.size
            let start = clock.systemUptime
            let duration = max(0.05, 0.85 * speed)
            let timer = Timer(timeInterval: 0.035, repeats: true) { [weak self] timer in
                MainActor.assumeIsolated {
                    guard let self else { timer.invalidate(); return }
                    let fraction = min(1, (self.clock.systemUptime - start) / duration)
                    self.bounds(initial.width + (760 - initial.width) * fraction, initial.height + (515 - initial.height) * fraction)
                    if fraction == 1 { timer.invalidate() }
                }
            }
            RunLoop.main.add(timer, forMode: .common)
        }
        try check(abs(page.bounds.width - 760) < 1 && abs(page.bounds.height - 515) < 1, "Compact viewport dimensions")
        for section in DashboardSection.allCases where section != .overview {
            try await watch("Compact layout · " + section.name, 1.75) { try nav(section) }
        }
        try await watch("Scroll through the compact network view", 2.6) {
            try nav(.network)
            page.layoutSubtreeIfNeeded()
            guard let scroll = descendants(page).compactMap({ $0 as? NSScrollView }).first(where: {
                $0.identifier?.rawValue == "Dashboard scroll area" || $0 === page
            }), let document = scroll.documentView else { throw VisualFailure("Dashboard scrolling control missing") }
            let maximum = max(0, document.bounds.height - scroll.contentView.bounds.height)
            try check(maximum > 0, "Compact network view has no scrollable details")
            scroll.contentView.scroll(to: NSPoint(x: 0, y: maximum))
            scroll.reflectScrolledClipView(scroll.contentView)
            try check(scroll.contentView.bounds.origin.y > 0, "Reached lower part of compact page")
        }
        try await watch("Open Speed Test directly without starting a transfer") {
            dashboard.showSpeedTest()
            try check(!speedTester.isRunning, "Opening Speed Test must never start a transfer")
            let picker = try element("Network views", in: page, as: NSSegmentedControl.self)
            try check(picker.selectedSegment == NetworkPage.speedTest.rawValue, "Speed Test shortcut opens its tab")
        }
        try await watch("Menu bar · graphs and values", 3.1) {
            surface = .status
            let button = try statusButton()
            button.appearance = NSAppearance(named: .darkAqua)
            try check(button.image != nil && (button.accessibilityLabel() ?? "").contains("System Power"), "All menu bar meters")
        }
        try await recordMenu(readouts.submenu!)
        try await watch("Menu bar · light appearance") { try statusButton().appearance = NSAppearance(named: .aqua) }
        try await watch("Menu bar · graphs only") { try style("Graphs Only") }
        try await watch("Menu bar · values only") { try style("Values Only") }
        try await watch("Open the live menu bar panel", 3.5) {
            try style("Graphs and Values")
            let button = try statusButton()
            button.appearance = NSAppearance(named: .darkAqua)
            guard let action = button.action else { throw VisualFailure("Status button has no action") }
            try check(button.sendAction(action, to: button.target), "Menu bar opens its panel")
            surface = .popover
        }
        for (index, label) in [(0, "one minute"), (1, "five minutes"), (2, "ten minutes")] {
            try await watch("Panel history · " + label, 1.8) {
                let panel = try panelWindow()
                let tabs = try element("Panel history range", in: panel.contentView!, as: NSSegmentedControl.self)
                tabs.selectedSegment = index
                guard let action = tabs.action else { throw VisualFailure("Missing panel range action") }
                try check(tabs.sendAction(action, to: tabs.target), "Panel range action")
                try check(tabs.selectedSegment == index, "Panel retained the selected range")
            }
        }
        try await watch("Open sensors from the power module", 2.5) {
            let panel = try panelWindow()
            try press("Power", in: panel.contentView!)
            try check(dashboard.currentSection == .sensors, "Power module opens Sensors")
            surface = .dashboard
        }
        try await watch("Restore the full-size overview", 3.2) { bounds(1060, 692); try nav(.overview) }
        try await finish(url)
    }

    private func finish(_ url: URL) async throws {
        try await recorder.finish()
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        let tracks = try await asset.loadTracks(withMediaType: .video)
        guard let video = tracks.first, try await video.load(.naturalSize) == VisualRecorder.size,
              duration > 0.85 * (clock.systemUptime - beginning) else { throw VisualFailure("Final video metadata is inconsistent") }
        if !focusedSpeed { try verifyDashboardLayouts() }
        try await verifySpeedWindowLifecycle()
        print("PASS: \(recorder.frames) captured frames, \(String(format: "%.2f", duration)) s, 1440 × 960, H.264.")
    }
}
