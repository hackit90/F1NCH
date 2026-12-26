import AppKit
import Carbon
import IOKit
import ServiceManagement
import UniformTypeIdentifiers

private func systemString(_ key: String) -> String? {
    var size = 0
    guard sysctlbyname(key, nil, &size, nil, 0) == 0, size > 0 else { return nil }
    var storage = [CChar](repeating: 0, count: size)
    guard sysctlbyname(key, &storage, &size, nil, 0) == 0 else { return nil }
    let value = String(cString: storage)
    return value.isEmpty ? nil : value
}

private func machineDescription() -> String {
    let entry = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product")
    var parts = [String]()
    if entry != 0 {
        defer { IOObjectRelease(entry) }
        if let data = IORegistryEntryCreateCFProperty(entry, "product-name" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Data {
            let name = String(decoding: data.prefix(while: { $0 != 0 }), as: UTF8.self)
            if !name.isEmpty { parts.append(name) }
        }
    }
    if parts.isEmpty, let model = systemString("hw.model") { parts.append(model) }
    if let processor = systemString("machdep.cpu.brand_string") { parts.append(processor) }
    parts.append("\(ProcessInfo.processInfo.processorCount) CPU cores")
    return parts.joined(separator: "  ·  ")
}

private enum LoginItem {
    static var status: String {
        switch SMAppService.mainApp.status {
        case .enabled: return "enabled"
        case .requiresApproval: return "requires approval"
        case .notRegistered: return "off"
        case .notFound: return "not found"
        @unknown default: return "unknown"
        }
    }
}

final class F1NCHApp: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let engine = MonitorEngine()
    private var dashboard: DashboardController?
    private var tray: TrayController!
    private let settings = NSMenu(title: "F1NCH")
    private var latest: SystemSample?
    private var chartPoints: [SystemSample] = []
    private var chartDuration: TimeInterval = 0
    private var drawingDashboard = false
    private var hasMainMenu = false
    private var storageIssue: String?
    private var loginIssue: String?
    private static let choices = MonitorEngine.intervals
    private var interval: Int = {
        let stored = UserDefaults.standard.integer(forKey: "sampleInterval")
        return Int(MonitorEngine.validatedInterval(Double(stored)))
    }()

    func applicationDidFinishLaunching(_ notification: Notification) {
        MonitorAppearance.current.apply()
        UserDefaults.standard.set(interval, forKey: "sampleInterval")
        tray = TrayController(settingsMenu: settings) { [weak self] in self?.showDashboard() }
        tray.onSection = { [weak self] section in self?.showSection(section) }
        // Create menu contents when the user opens Options for the first time.
        settings.addItem(NSMenuItem())
        settings.delegate = self
        if CommandLine.arguments.contains("--enable-login"),
           [.notRegistered, .notFound].contains(SMAppService.mainApp.status) {
            do { try SMAppService.mainApp.register() } catch { loginIssue = error.localizedDescription }
        }
        let event = NSAppleEventManager.shared().currentAppleEvent
        let fromLogin = event?.paramDescriptor(forKeyword: AEKeyword(keyAELaunchedAsLogInItem)) != nil
            || event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
        let center = NotificationCenter.default
        for note in [NSApplication.didHideNotification, NSApplication.didUnhideNotification] {
            center.addObserver(self, selector: #selector(visibilityChanged), name: note, object: NSApp)
        }
        engine.onSample = { [weak self] sample, points, issue in self?.display(sample, points, issue) }
        engine.onSensorPreview = { [weak self] readings in
            guard let self, self.drawingDashboard, let dashboard = self.dashboard,
                  dashboard.currentSection == .sensors, var sample = self.latest else { return }
            sample.detail?.hardwareSensors = readings
            self.latest = sample
            dashboard.updateSensors(sample)
        }
        engine.onProcessPreview = { [weak self] snapshot in
            guard let self, self.drawingDashboard, let dashboard = self.dashboard,
                  dashboard.currentSection == .processes, var sample = self.latest else { return }
            sample.setProcesses(snapshot)
            self.latest = sample
            dashboard.refresh(sample: sample, history: [], interval: Double(self.interval))
        }
        engine.readHistory(duration: 600) { [weak self] points in
            guard let self else { return }
            self.tray.seedHistory(points, interval: Double(self.interval))
        }
        if !fromLogin && !CommandLine.arguments.contains("--menu-bar-only") { showDashboard() }
        engine.start(interval: Double(interval))
    }

    private func display(_ sample: SystemSample, _ points: [SystemSample], _ issue: String?) {
        latest = sample
        storageIssue = issue
        tray.display(sample, interval: Double(interval))
        guard drawingDashboard, let dashboard else { return }
        if !points.isEmpty && chartDuration > 0 { chartPoints = points }
        dashboard.refresh(sample: sample, history: chartPoints, interval: Double(interval))
    }

    @objc private func showDashboard() {
        if dashboard == nil {
            if !hasMainMenu { makeMainMenu(); hasMainMenu = true }
            let controller = DashboardController(machine: machineDescription())
            controller.optionsMenu = settings
            dashboard = controller
            controller.onSectionChange = { [weak self] _ in self?.visibilityChanged() }
            if let window = controller.window {
                let center = NotificationCenter.default
                for note in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification] {
                    center.addObserver(self, selector: #selector(visibilityChanged), name: note, object: window)
                }
                center.addObserver(self, selector: #selector(windowClosed(_:)), name: NSWindow.willCloseNotification, object: window)
            }
        }
        let leavingMenuBar = NSApp.activationPolicy() != .regular
        if leavingMenuBar { NSApp.setActivationPolicy(.regular) }
        if let window = dashboard?.window, window.isMiniaturized { window.deminiaturize(nil) }
        dashboard?.present()
        if leavingMenuBar, let controller = dashboard {
            // AppKit applies activation policy asynchronously when opening a tray-only app.
            DispatchQueue.main.async { [weak self, weak controller] in
                guard let self, let controller, self.dashboard === controller,
                      let window = controller.window, window.isVisible, !window.isMiniaturized else { return }
                NSApp.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
                window.orderFrontRegardless()
                self.visibilityChanged()
            }
        }
        visibilityChanged()
        if let latest, drawingDashboard { dashboard?.refresh(sample: latest, history: chartPoints, interval: Double(interval)) }
    }

    @objc private func visibilityChanged() {
        guard let dashboard, let w = dashboard.window else { return }
        drawingDashboard = w.isVisible && !w.isMiniaturized && !NSApp.isHidden && w.occlusionState.contains(.visible)
        let showProcesses = drawingDashboard && dashboard.currentSection == .processes
        let showSensors = drawingDashboard && dashboard.currentSection == .sensors
        let nextDuration = drawingDashboard && dashboard.needsChartHistory ? dashboard.chartDuration : 0
        engine.setDemand(history: nextDuration > 0, processes: showProcesses, sensors: showSensors, duration: nextDuration)
        if !showProcesses { latest?.setProcesses(.empty) }
        if !showSensors { latest?.detail?.hardwareSensors = nil }
        guard nextDuration != chartDuration else { return }
        chartDuration = nextDuration
        if nextDuration > 0 {
            engine.readHistory(duration: nextDuration) { [weak self, weak dashboard] points in
                guard let self, self.dashboard === dashboard, self.chartDuration == nextDuration, let latest = self.latest else { return }
                self.chartPoints = points
                self.dashboard?.refresh(sample: latest, history: points, interval: Double(self.interval))
            }
        } else {
            chartPoints.removeAll()
            dashboard.releaseChartData()
        }
    }

    @objc private func windowClosed(_ note: Notification) {
        if let window = note.object as? NSWindow {
            NotificationCenter.default.removeObserver(self, name: nil, object: window)
        }
        chartDuration = 0
        latest?.setProcesses(.empty)
        latest?.detail?.hardwareSensors = nil
        drawingDashboard = false
        engine.setDemand(history: false, processes: false)
        chartPoints.removeAll()
        dashboard = nil
        NSApp.setActivationPolicy(.accessory)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showDashboard()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        dashboard?.stopActiveTests()
        engine.stop()
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    private func item(_ name: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let result = NSMenuItem(title: name, action: action, keyEquivalent: key)
        result.target = self
        return result
    }

    private func makeMainMenu() {
        let bar = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "F1NCH")
        appMenu.addItem(item("About F1NCH", #selector(about)))
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide F1NCH", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Quit F1NCH", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        bar.addItem(appItem)
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        for (name, action, key) in [("Cut", "cut:", "x"), ("Copy", "copy:", "c"), ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a")] {
            edit.addItem(withTitle: name, action: NSSelectorFromString(action), keyEquivalent: key)
        }
        edit.addItem(.separator())
        edit.addItem(item("Find…", #selector(findInView), key: "f"))
        editItem.submenu = edit
        bar.addItem(editItem)
        let viewItem = NSMenuItem()
        let view = NSMenu(title: "View")
        view.delegate = self
        for section in DashboardSection.allCases {
            let entry = item(section.name, #selector(openSection(_:)), key: String(section.rawValue + 1))
            entry.tag = section.rawValue
            view.addItem(entry)
        }
        view.addItem(.separator())
        let speed = item("Show Speed Test", #selector(showSpeedTest), key: "t")
        speed.keyEquivalentModifierMask = [.command, .shift]
        view.addItem(speed)
        let connections = item("Show Incoming Connections", #selector(showIncoming), key: "i")
        connections.keyEquivalentModifierMask = [.command, .shift]
        view.addItem(connections)
        let panel = item("Show Menu Bar Panel", #selector(showMenuBarPanel), key: "m")
        panel.keyEquivalentModifierMask = [.command, .shift]
        view.addItem(panel)
        viewItem.submenu = view
        bar.addItem(viewItem)
        let monitor = NSMenuItem()
        let menu = NSMenu(title: "Monitor")
        populate(menu)
        menu.delegate = self
        monitor.submenu = menu
        bar.addItem(monitor)
        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowItem.submenu = windowMenu
        bar.addItem(windowItem)
        NSApp.mainMenu = bar
        NSApp.windowsMenu = windowMenu
    }

    private func populate(_ menu: NSMenu) {
        menu.addItem(item("Open Dashboard", #selector(showDashboard)))
        if menu === settings {
            menu.addItem(item("Find Process…", #selector(findProcess)))
            menu.addItem(item("Show Speed Test", #selector(showSpeedTest)))
            menu.addItem(item("Show Incoming Connections", #selector(showIncoming)))
            menu.addItem(.separator())
        }
        menu.addItem(tray.metricsMenuItem())
        let chooser = NSMenuItem(title: "Sample Interval", action: nil, keyEquivalent: "")
        let intervals = NSMenu()
        intervals.delegate = self
        for seconds in Self.choices {
            let label = seconds == 30 ? "30 seconds · Low power" : "\(seconds) seconds"
            let option = item(label, #selector(changeInterval(_:)))
            option.tag = seconds
            option.state = interval == seconds ? .on : .off
            intervals.addItem(option)
        }
        chooser.submenu = intervals
        menu.addItem(chooser)
        menu.addItem(item("Export History…", #selector(exportHistory), key: "e"))
        let notice = item("History Storage Issue…", #selector(showIssue))
        notice.isHidden = true
        menu.addItem(notice)
        menu.addItem(.separator())
        menu.addItem(item("Start at Login", #selector(toggleLogin)))
        if menu === settings {
            menu.addItem(.separator())
            menu.addItem(item("Quit F1NCH", #selector(quit), key: "q"))
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === settings, menu.numberOfItems == 1 {
            menu.removeAllItems()
            populate(menu)
        }
        for entry in menu.items {
            switch entry.action {
            case #selector(openSection(_:)):
                entry.state = dashboard?.currentSection.rawValue == entry.tag ? .on : .off
            case #selector(changeInterval(_:)):
                entry.state = interval == entry.tag ? .on : .off
            case #selector(showIssue):
                entry.isHidden = storageIssue == nil
                entry.toolTip = storageIssue
            case #selector(toggleLogin):
                let status = SMAppService.mainApp.status
                entry.title = status == .requiresApproval ? "Approve Login Item in Settings…" : "Start at Login"
                entry.state = status == .enabled ? .on : .off
                entry.toolTip = loginIssue
            default: break
            }
        }
    }

    @objc private func findInView() {
        showDashboard()
        dashboard?.findInView()
    }

    @objc private func showIncoming() {
        showDashboard()
        dashboard?.showIncoming()
    }

    @objc private func findProcess() {
        showDashboard()
        dashboard?.findProcess()
    }

    @objc private func openSection(_ sender: NSMenuItem) {
        guard let section = DashboardSection(rawValue: sender.tag) else { return }
        showSection(section)
    }

    private func showSection(_ section: DashboardSection) {
        showDashboard()
        dashboard?.showSection(section)
    }

    @objc private func showSpeedTest() {
        showDashboard()
        dashboard?.showSpeedTest()
    }

    @objc private func showMenuBarPanel() { tray.showPanel() }

    @objc private func changeInterval(_ sender: NSMenuItem) {
        guard Self.choices.contains(sender.tag), sender.tag != interval else { return }
        interval = sender.tag
        UserDefaults.standard.set(interval, forKey: "sampleInterval")
        tray.updateInterval(Double(interval))
        dashboard?.updateInterval(Double(interval))
        engine.start(interval: Double(interval))
    }

    @objc private func toggleLogin() {
        do {
            switch SMAppService.mainApp.status {
            case .enabled: try SMAppService.mainApp.unregister()
            case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
            default: try SMAppService.mainApp.register()
            }
            loginIssue = nil
        } catch {
            loginIssue = error.localizedDescription
            showAlert("Login item could not be changed", error.localizedDescription)
        }
    }

    @objc private func showIssue() { showAlert("History storage", storageIssue ?? "History is available.") }

    @objc private func exportHistory() {
        showDashboard()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "F1NCH History.csv"
        panel.canCreateDirectories = true
        guard let window = dashboard?.window else { return }
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            self.engine.export(to: url) { error in
                if let error { self.showAlert("Could not export history", error.localizedDescription) }
            }
        }
    }

    private func showAlert(_ title: String, _ message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.runModal()
    }

    @objc private func about() { NSApp.orderFrontStandardAboutPanel(nil) }
    @objc private func quit() { NSApp.terminate(nil) }
}

private func writeJSON<T: Encodable>(_ result: T) {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    do {
        FileHandle.standardOutput.write(try encoder.encode(result))
        print("")
    } catch {
        fputs("Could not encode result: \(error)\n", stderr)
        exit(1)
    }
}

let arguments = Array(CommandLine.arguments.dropFirst())
let reportCommands = ["--sensors-json", "--network-json", "--check-gateway", "--trace-route", "--speed-test", "--speed-history"]
let supportedFlags = Set(reportCommands + ["--sample", "--login-status", "--menu-bar-only", "--enable-login", "--help"])
if let unknown = arguments.first(where: { $0.hasPrefix("--") && !supportedFlags.contains($0) }) {
    fputs("Unknown F1NCH option: \(unknown). See --help.\n", stderr)
    exit(2)
}
if arguments.contains("--help") {
    print("""
    F1NCH for macOS
      --sensors-json    Print available hardware measurements and fan readings.
      --network-json    Print a passive local connection snapshot.
      --check-gateway   Send four echo requests to the current default gateway.
      --trace-route     Trace the IPv4 path to Cloudflare 1.1.1.1 (up to 12 hops).
      --speed-test      Measure upload, download and latency via Cloudflare and save a local result.
      --speed-history   Print the recent completed speed tests as JSON.
      --sample          Print a ten-second system sample.
      --login-status    Show the launch-at-login status.
      --menu-bar-only   Launch the monitor without opening the dashboard.
    """)
} else if let command = arguments.first(where: reportCommands.contains) {
    guard arguments == [command] else {
        fputs("Supply one report command without other arguments. See --help.\n", stderr)
        exit(2)
    }
    if command == "--sensors-json" {
        writeJSON(SensorSnapshot.read())
    } else if command == "--network-json" {
        writeJSON(NetworkSnapshot.read())
    } else if command == "--speed-history" {
        do { writeJSON(try SpeedTestHistory().load()) }
        catch { fputs("Could not read speed test history: " + error.localizedDescription + "\n", stderr); exit(1) }
    } else if command == "--speed-test" {
        let test = InternetSpeedTest()
        // Keep Ctrl-C and process termination from leaving a bandwidth test behind.
        let signals = [SIGINT, SIGTERM].map { code -> DispatchSourceSignal in
            signal(code, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: code, queue: .main)
            source.setEventHandler {
                test.cancel()
                exit(128 + code)
            }
            source.resume()
            return source
        }
        test.start(progress: { _ in }) { result in
            switch result {
            case .success(let measurement):
                do {
                    try SpeedTestHistory().record(measurement)
                    writeJSON(measurement)
                    exit(0)
                } catch {
                    writeJSON(measurement)
                    fputs("Could not save speed test history: " + error.localizedDescription + "\n", stderr)
                    exit(1)
                }
            case .failure(let error): fputs(error.localizedDescription + "\n", stderr); exit(1)
            }
        }
        withExtendedLifetime((test, signals)) { RunLoop.main.run() }
    } else {
        let probe = NetworkProbe()
        if command == "--trace-route" {
            probe.trace { result in writeJSON(result); exit(0) }
        } else {
            let snapshot = NetworkSnapshot.read()
            let gateway = [snapshot.ipv4Gateway, snapshot.ipv6Gateway].compactMap { $0 }
                .first { NetworkProbe.family(of: $0) != nil }
            probe.start(gateway: gateway ?? "") { result in writeJSON(result); exit(0) }
        }
        withExtendedLifetime(probe) { RunLoop.main.run() }
    }
} else if arguments.contains("--sample") {
    let sampler = Sampler()
    _ = sampler.sample()
    Thread.sleep(forTimeInterval: 10)
    writeJSON(sampler.sample())
} else if CommandLine.arguments.contains("--login-status") {
    print(LoginItem.status)
} else {
    let app = NSApplication.shared
    let delegate = F1NCHApp()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
