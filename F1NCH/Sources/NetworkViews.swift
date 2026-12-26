import AppKit

enum NetworkPage: Int, CaseIterable {
    case traffic, connection, wifi, diagnostics, speedTest, incoming
    var title: String { ["Traffic", "Connection", "Wi-Fi", "Diagnostics", "Speed Test", "Incoming"][rawValue] }
}

protocol NetworkDiagnosing: AnyObject {
    func start(gateway: String, completion: @escaping (NetworkProbeResult) -> Void)
    func trace(completion: @escaping (NetworkTraceResult) -> Void)
    func cancel()
}
extension NetworkProbe: NetworkDiagnosing {}

private struct NetworkField: Equatable {
    let label: String
    let value: String
    init(_ label: String, _ value: String) { self.label = label; self.value = value }
}

private func wrappedNetworkLabel(size: CGFloat, color: NSColor, mono: Bool = false) -> NSTextField {
    let field = NSTextField(wrappingLabelWithString:"")
    field.font = mono ? .monospacedSystemFont(ofSize:size, weight:.medium) : .systemFont(ofSize:size)
    field.textColor = color
    field.maximumNumberOfLines = 0
    field.isSelectable = true
    field.lineBreakMode = .byWordWrapping
    return field
}

private func networkTextHeight(_ field: NSTextField, width: CGFloat) -> CGFloat {
    let measured = field.cell?.cellSize(forBounds:NSRect(x:0,y:0,width:max(24,width),height:100_000)).height ?? 18
    return max(18,ceil(measured))
}

private final class RadioScale: PanelView {
    var wifi: WiFiSnapshot? { didSet { if wifi != oldValue { needsDisplay = true } } }
    init() { super.init(PanelInk.inset, corners: 9); setAccessibilityElement(false) }
    required init?(coder:NSCoder) { fatalError() }

    override func draw(_ dirtyRect:NSRect) {
        super.draw(dirtyRect)
        let left: CGFloat = 64, right = bounds.width - 32
        guard right > left + 40 else { return }
        for (i, row) in [("Signal", wifi?.rssiDBm, PanelInk.accent), ("Noise", wifi?.noiseDBm, PanelInk.warm)].enumerated() {
            let y = CGFloat(17 + i * 21)
            PanelInk.field(row.0, in: .init(x: 11, y: y-8, width: left-16, height: 17),
                           color: row.2, size: 11.5, mono: false, weight: .semibold)
            let track = NSRect(x: left, y: y-2, width: right-left, height: 4)
            PanelInk.rule.setFill()
            NSBezierPath(roundedRect: track, xRadius: 2, yRadius: 2).fill()
            if let value = row.1 {
                let ratio = min(1, max(0, CGFloat(value + 110) / 90))
                let x = left + ratio * (right-left)
                row.2.setFill()
                NSBezierPath(roundedRect: .init(x: left, y: y-2, width: x-left, height: 4), xRadius: 2, yRadius: 2).fill()
                NSBezierPath(ovalIn: .init(x: x-4.5, y: y-4.5, width: 9, height: 9)).fill()
            }
        }
        for (i, label) in ["−110", "−80", "−50", "−20 dBm"].enumerated() {
            let x = left + CGFloat(i) * (right-left) / 3
            PanelInk.field(label, in: .init(x: x-26, y: 49, width: 52, height: 16), color: PanelInk.muted, size: 10, alignment: .center)
        }
    }
}

private final class NetworkInfoCard: PanelView {
    private let title = PanelInk.text(size: 16, weight: .semibold)
    private let note = wrappedNetworkLabel(size: 12, color: PanelInk.muted)
    private let iconBG = PanelView(PanelInk.inset, corners: 10)
    private let icon = NSImageView()
    private let spinner = NSProgressIndicator()
    private var fields: [NetworkField] = []
    private var rows: [(NSTextField,NSTextField)] = []
    private var rules: [NSRect] = []
    private var buttons: [NSButton] = []
    private var splitIndex: Int?
    private var pairFirstRows = false
    var accessory: NSView? {
        didSet {
            if oldValue !== accessory {
                oldValue?.removeFromSuperview()
                if let accessory { addSubview(accessory) }
                needsLayout = true
            }
        }
    }

    init() {
        super.init(PanelInk.paper,border:true,corners:14)
        for v in [title, note, iconBG] as [NSView] { addSubview(v) }
        iconBG.addSubview(icon)
        iconBG.addSubview(spinner)
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        icon.imageScaling = .scaleProportionallyDown
        icon.contentTintColor = PanelInk.accent
        setAccessibilityRole(.group)
    }
    required init?(coder:NSCoder) { fatalError() }

    func installActions(_ actions: [NSButton]) {
        buttons = actions
        for button in actions { addSubview(button) }
    }

    func put(_ name: String, _ detail: String, _ symbol: String, _ values: [NetworkField],
             splitAt: Int? = nil, pairFirstRows: Bool = false, busy: Bool = false) {
        splitIndex = splitAt
        self.pairFirstRows = pairFirstRows
        title.stringValue = name
        if note.stringValue != detail { note.stringValue = detail }
        setAccessibilityLabel(name)
        icon.isHidden = busy
        if busy { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 16, weight: .semibold))
        needsLayout = true
        guard fields != values else { return }
        fields = values
        while rows.count > fields.count {
            let row = rows.removeLast()
            row.0.removeFromSuperview(); row.1.removeFromSuperview()
        }
        for (i, item) in fields.enumerated() {
            if i == rows.count {
                let key = wrappedNetworkLabel(size: 12, color: PanelInk.muted)
                key.isSelectable = false
                let value = wrappedNetworkLabel(size: 12, color: PanelInk.ink, mono: true)
                rows.append((key, value)); addSubview(key); addSubview(value)
            }
            let (key, value) = rows[i]
            key.stringValue = item.label
            // Leave unchanged values alone so selecting an address survives counter refreshes.
            if value.stringValue != item.value { value.stringValue = item.value }
            value.setAccessibilityLabel(item.label)
            value.toolTip = item.value
        }
    }

    // Measuring and placing use the same wrapped heights, including scoped IPv6 addresses.
    func height(at width: CGFloat, place: Bool = false) -> CGFloat {
        let inset: CGFloat = 16
        let inner = max(1, width-2*inset)
        let textWidth = max(1, inner-50)
        let noteHeight = note.stringValue.isEmpty ? 0 : networkTextHeight(note, width: textWidth)
        let headerH = max(38, 22+noteHeight)
        if place {
            rules.removeAll(keepingCapacity:true)
            iconBG.frame = .init(x: inset, y: 15, width: 38, height: 38)
            icon.frame = .init(x: 7, y: 7, width: 24, height: 24)
            spinner.frame = .init(x: 11, y: 11, width: 16, height: 16)
            title.frame = .init(x: inset+50, y: noteHeight == 0 ? 23 : 14, width: textWidth, height: 22)
            note.frame = .init(x: inset+50, y: 37, width: textWidth, height: noteHeight)
        }
        var y = 15 + headerH + 12
        if let accessory {
            let scale = accessory is RadioScale
            let h: CGFloat = scale ? 70 : 28
            let w = scale ? inner : min(inner, accessory is NSStackView ? 520 : 440)
            if place { accessory.frame = NSRect(x: inset, y: y, width: w, height: h) }
            y += h+10
        }

        func fieldsHeight(_ indices: Range<Int>, x: CGFloat, width: CGFloat) -> CGFloat {
            let column = min(132, max(84, floor(width*0.35)))
            let rightWidth = max(1, width-column-12)
            var offset = y
            for index in indices {
                let (key, value) = rows[index]
                let rowH = max(networkTextHeight(key, width: column), networkTextHeight(value, width: rightWidth))
                if place {
                    rules.append(.init(x: x, y: offset, width: width, height: 1))
                    key.frame = .init(x: x, y: offset+7, width: column, height: rowH)
                    value.frame = .init(x: x+column+12, y: offset+7, width: rightWidth, height: rowH)
                }
                offset += rowH + 12
            }
            return offset
        }
        if let splitIndex, width >= 730, rows.indices.contains(splitIndex) {
            let col = floor((inner-28)/2)
            // Keep the two meter values adjacent when the card collapses.
            let first = pairFirstRows && splitIndex >= 2 ? 2 : 0
            if first == 2 {
                y = max(fieldsHeight(0..<1, x: inset, width: col),
                        fieldsHeight(1..<2, x: inset+col+28, width: col))
            }
            y = max(fieldsHeight(first..<splitIndex, x: inset, width: col),
                    fieldsHeight(splitIndex..<rows.count, x: inset+col+28, width: col))
        } else {
            y = fieldsHeight(0..<rows.count, x: inset, width: inner)
        }

        let visible = buttons.filter { !$0.isHidden }
        if !visible.isEmpty {
            var x = inset-2
            for b in visible {
                let w = max(96, ceil(b.fittingSize.width)+6)
                if x+w > width-inset && x > inset-2 { x = inset-2; y += 34 }
                if place { b.frame = .init(x: x, y: y, width: w, height: 30) }
                x += w+6
            }
            y += 34
        }
        if place { needsDisplay = true }
        return y + (rows.isEmpty && visible.isEmpty ? 4 : 10)
    }
    override func layout() { super.layout(); _ = height(at:bounds.width,place:true) }
    override func draw(_ dirtyRect:NSRect) {
        super.draw(dirtyRect)
        PanelInk.rule.withAlphaComponent(0.68).setFill()
        for rule in rules { rule.fill() }
    }
}

final class NetworkDetailView: PanelView {
    private let speed: SpeedTestPanel
    private let radioScale = RadioScale()
    private let primary = NetworkInfoCard()
    private let secondary = NetworkInfoCard()
    private let selected = NetworkInfoCard()
    private let interfacePicker = NSPopUpButton()
    private let interfaceControls = NSStackView()
    private let moreCounters = NSButton(checkboxWithTitle:"More counters", target:nil, action:nil)
    private let meterButton = NSButton(title:"Start meter",target:nil,action:nil)
    private let clearMeter = NSButton(title:"Clear meter",target:nil,action:nil)
    private var meters = NetworkDataMeters()
    private let gatewayPicker = NSPopUpButton()
    private let ping = NSButton(title:"Test gateway",target:nil,action:nil)
    private let trace = NSButton(title:"Trace to 1.1.1.1",target:nil,action:nil)
    private let cancel = NSButton(title:"Cancel test",target:nil,action:nil)
    private let probe: NetworkDiagnosing
    private enum Operation { case ping, trace }
    private var running: Operation?
    private var result: NetworkProbeResult?
    private var route: NetworkTraceResult?
    private var notice: String?
    private var probeGeneration = 0
    private var snapshot: NetworkSnapshot?
    private var page: NetworkPage = .traffic
    private var chosenInterface: String?
    private var showsAdditionalCounters = false
    private var gateway: String? { gatewayPicker.selectedItem?.representedObject as? String }
    var onResize: (() -> Void)?
    var onRefresh: (() -> Void)?
    var onSpeedRunningChange: (() -> Void)?
    var speedIsRunning: Bool { speed.isRunning }
    func stopActiveTests() { clearTests(); speed.leave(); meters = NetworkDataMeters() }

    init(probe: NetworkDiagnosing, speedTester: SpeedTesting = InternetSpeedTest(), pasteboard: NSPasteboard = .general, speedHistory: SpeedTestHistory = SpeedTestHistory()) {
        self.probe = probe
        self.speed = SpeedTestPanel(tester:speedTester,pasteboard:pasteboard,historyStore:speedHistory)
        super.init(.clear)
        speed.onRunningChange = { [weak self] in self?.onSpeedRunningChange?() }
        speed.onResize = { [weak self] in self?.needsLayout = true; self?.onResize?() }
        primary.installActions([ping,trace,cancel])
        for v in [primary,secondary,selected,speed] as [NSView] { addSubview(v) }
        for (b, symbol) in [(ping, "waveform.path.ecg"), (trace, "point.topleft.down.to.point.bottomright.curvepath"), (cancel, "stop.fill")] {
            b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            b.imagePosition = .imageLeading
            b.target = self
            b.bezelStyle = .rounded
            b.setAccessibilityLabel(b.title)
        }
        ping.toolTip = "Send four requests to the selected gateway."
        trace.toolTip = "Follow the IPv4 route to Cloudflare, including intermediate hops."
        cancel.contentTintColor = PanelInk.danger
        ping.action = #selector(startPing)
        trace.action = #selector(startTrace)
        cancel.action = #selector(cancelTest)
        interfacePicker.target = self; interfacePicker.action = #selector(pickInterface)
        interfacePicker.setAccessibilityLabel("Inspect network interface")
        moreCounters.target = self
        moreCounters.action = #selector(toggleCounters)
        moreCounters.setAccessibilityLabel("Show additional interface counters")
        moreCounters.setContentHuggingPriority(.required, for:.horizontal)
        moreCounters.setContentCompressionResistancePriority(.required, for:.horizontal)
        for button in [meterButton, clearMeter] {
            button.bezelStyle = .rounded
            button.target = self
            button.setContentHuggingPriority(.required, for:.horizontal)
            button.setContentCompressionResistancePriority(.required, for:.horizontal)
        }
        meterButton.action = #selector(startMeter)
        clearMeter.action = #selector(stopMeter)
        clearMeter.image = NSImage(systemSymbolName:"xmark.circle", accessibilityDescription:nil)
        clearMeter.imagePosition = .imageOnly
        clearMeter.setAccessibilityLabel("Clear meter")
        clearMeter.toolTip = "Stop measuring this interface and clear its totals."
        interfaceControls.orientation = .horizontal
        interfaceControls.alignment = .centerY
        interfaceControls.spacing = 8
        interfaceControls.addArrangedSubview(interfacePicker)
        interfaceControls.addArrangedSubview(moreCounters)
        interfaceControls.addArrangedSubview(meterButton)
        interfaceControls.addArrangedSubview(clearMeter)
        for view in interfaceControls.arrangedSubviews {
            interfaceControls.setVisibilityPriority(.mustHold, for:view)
        }
        gatewayPicker.target = self; gatewayPicker.action = #selector(pickGateway)
        gatewayPicker.setAccessibilityLabel("Gateway address")
    }
    required init?(coder:NSCoder) { fatalError() }

    func show(_ newPage: NetworkPage) {
        if page == .diagnostics && newPage != .diagnostics { clearTests() }
        if page == .speedTest && newPage != .speedTest { speed.leave() }
        if page != .speedTest && newPage == .speedTest { speed.open() }
        page = newPage
        render()
    }
    func apply(_ next: NetworkSnapshot?) {
        let changed = snapshot?.primaryInterface != next?.primaryInterface
            || snapshot?.ipv4Gateway != next?.ipv4Gateway || snapshot?.ipv6Gateway != next?.ipv6Gateway
            || snapshot?.ipv4Addresses != next?.ipv4Addresses || snapshot?.ipv6Addresses != next?.ipv6Addresses
            || snapshot?.wifi?.ssid != next?.wifi?.ssid || next == nil
        if changed { clearTests() }
        speed.connection(next,changed:changed)
        snapshot = next
        if let next { meters.update(next) }
        render()
    }
    private func clearTests() {
        probeGeneration += 1
        if running != nil { probe.cancel() }
        running = nil; result = nil; route = nil; notice = nil
    }

    private func updatePicker(_ picker: NSPopUpButton, choices: [(String,String)], preferred: String?) {
        let current = picker.itemArray.map { ($0.title,$0.representedObject as? String ?? "") }
        if !current.elementsEqual(choices,by:{ $0.0 == $1.0 && $0.1 == $1.1 }) {
            picker.removeAllItems()
            for (title,key) in choices {
                picker.addItem(withTitle:title)
                picker.lastItem?.representedObject = key
            }
        }
        if let preferred, let i = choices.firstIndex(where:{ $0.1 == preferred }) { picker.selectItem(at:i) }
        picker.isEnabled = !choices.isEmpty
    }

    @objc private func pickInterface() {
        chosenInterface = interfacePicker.selectedItem?.representedObject as? String
        render()
    }
    @objc private func toggleCounters() {
        showsAdditionalCounters = moreCounters.state == .on
        render()
    }
    @objc private func startMeter() {
        guard page == .connection, let link = snapshot?.links.first(where: { $0.name == chosenInterface }),
              link.isUp, link.traffic != nil else { return }
        meters.start(link, at: Date())
        render()
        onRefresh?()
    }
    @objc private func stopMeter() {
        guard page == .connection, let chosenInterface else { return }
        meters.clear(chosenInterface)
        render()
        window?.makeFirstResponder(meterButton)
    }
    @objc private func pickGateway() { clearTests(); render() }
    @objc private func cancelTest() {
        guard let operation = running else { return }
        clearTests()
        notice = operation == .trace ? "Route trace cancelled." : "Gateway test cancelled."
        render()
    }
    @objc private func startPing() {
        guard page == .diagnostics, let gateway, snapshot != nil, running == nil else { return }
        clearTests()
        running = .ping
        let token = probeGeneration
        render()
        probe.start(gateway:gateway) { [weak self] reply in
            guard let self, self.probeGeneration == token else { return }
            self.running = nil; self.result = reply; self.render()
        }
    }
    @objc private func startTrace() {
        guard page == .diagnostics, let snapshot, snapshot.primaryIPv4Interface != nil, running == nil else { return }
        clearTests()
        running = .trace
        let token = probeGeneration
        render()
        probe.trace { [weak self] reply in
            guard let self, self.probeGeneration == token else { return }
            self.running = nil; self.route = reply; self.render()
        }
    }
    private func lines(_ values:[String], otherwise: String = "None reported") -> String {
        values.isEmpty ? otherwise : values.joined(separator:"\n")
    }
    private func render() {
        speed.isHidden = page != .speedTest
        let showsCards = page == .connection || page == .wifi || page == .diagnostics
        primary.isHidden = !showsCards
        secondary.isHidden = !showsCards
        selected.isHidden = page != .connection
        for b in [ping,trace,cancel] { b.isHidden = page != .diagnostics }
        if page != .diagnostics { primary.accessory = nil }
        if page != .connection { selected.accessory = nil }
        if page != .wifi { secondary.accessory = nil }
        if page == .diagnostics { showDiagnostics() }
        else if page == .connection { showConnection() }
        else if page == .wifi { showWiFi() }
        needsLayout = true
        onResize?()
    }

    private func showConnection() {
        guard let s = snapshot else {
            primary.put("Current route","Reading this Mac’s network configuration…","point.3.connected.trianglepath.dotted",[])
            secondary.isHidden = true; selected.isHidden = true
            return
        }
        let ifName = s.primaryInterface ?? "No primary interface"
        let active = s.primaryInterface != nil
        let routeNote = active ? "\(s.connectionType.title) · \(ifName)" : (s.connectionType == .unknown
            ? "Primary route configuration unavailable." : "No primary network interface. Local links may still be available.")
        let absent = s.connectionType == .unknown ? "Unavailable" : "No route"
        var routeFields: [NetworkField] = [.init("IPv4 interface",s.primaryIPv4Interface ?? absent)]
        if let method = s.ipv4Configuration { routeFields.append(.init("IPv4 configuration",method)) }
        routeFields.append(.init("IPv4 gateway",s.ipv4Gateway ?? (s.primaryIPv4Interface == nil ? absent : "None reported")))
        routeFields.append(.init("IPv6 interface",s.primaryIPv6Interface ?? absent))
        if let method = s.ipv6Configuration { routeFields.append(.init("IPv6 configuration",method)) }
        routeFields.append(.init("IPv6 gateway",s.ipv6Gateway ?? (s.primaryIPv6Interface == nil ? absent : "None reported")))
        primary.put("Current route",routeNote,"arrow.triangle.swap",routeFields)
        var local: [NetworkField] = [
            .init("IPv4",lines(s.ipv4Addresses)),
            .init("IPv6",lines(s.ipv6Addresses)),
            .init("DNS servers",lines(s.dnsServers))]
        if let modes = s.webProxyModes { local.append(.init("Global web proxies",modes.isEmpty ? "None enabled" : modes.joined(separator:", "))) }
        secondary.put("Local addresses","Primary connection and DNS servers","network",local)
        let links = s.links.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let options = links.map { ("\($0.name)  ·  \($0.type.title)",$0.name) }
        let preferred = links.contains(where:{ $0.name == chosenInterface }) ? chosenInterface : s.primaryInterface
        updatePicker(interfacePicker,choices:options,preferred:preferred)
        chosenInterface = interfacePicker.selectedItem?.representedObject as? String
        selected.accessory = options.isEmpty ? nil : interfaceControls
        guard let link = links.first(where:{ $0.name == chosenInterface }) else {
            selected.put("Interface details","No network interfaces were reported.","cable.connector",[])
            return
        }
        func count(_ n:UInt64?) -> String { n.map { $0.formatted() } ?? "Unavailable" }
        var properties: [NetworkField] = [
            .init("Link state",link.isUp ? "Up" : "Down"),
            .init("MTU",link.mtu.map { "\($0) bytes" } ?? "Unavailable"),
            .init("Nominal link rate",link.linkRateBps.map { PanelValue.n(Double($0)/1_000_000,1)+" Mbps" } ?? "Unavailable"),
            .init("IPv4 addresses",lines(link.addressesWithPrefixes(link.ipv4Addresses))),
            .init("IPv6 addresses",lines(link.addressesWithPrefixes(link.ipv6Addresses)))]
        if let flags = link.flags, !flags.isEmpty {
            properties.append(.init("Interface flags", flags.joined(separator:", ")))
        }
        var totals: [NetworkField] = [
            .init("Received packets",count(link.rxPackets)), .init("Sent packets",count(link.txPackets)),
            .init("Receive errors",count(link.rxErrors)), .init("Send errors",count(link.txErrors))]
        moreCounters.isEnabled = link.traffic != nil
        moreCounters.state = showsAdditionalCounters && moreCounters.isEnabled ? .on : .off
        moreCounters.toolTip = moreCounters.isEnabled ? "Show byte totals, multicast packets and queue drops." : "No additional counters reported for this interface."
        if moreCounters.state == .on, let traffic = link.traffic {
            totals += [.init("Data received",PanelValue.bytes(traffic.rxBytes)), .init("Data sent",PanelValue.bytes(traffic.txBytes)),
                       .init("Multicast received",count(traffic.rxMulticastPackets)), .init("Multicast sent",count(traffic.txMulticastPackets)),
                       .init("Receive queue drops",count(traffic.rxQueueDrops)), .init("Send queue drops",count(traffic.txQueueDrops))]
            if let collisions = traffic.collisions { totals.append(.init("Ethernet collisions",count(collisions))) }
        }
        let meter = meters[link.name]
        let available = link.isUp && link.traffic != nil
        meterButton.isEnabled = available && meter != .waiting
        clearMeter.isHidden = meter == nil
        var note = available ? "Start a meter for this interface. System totals can include earlier traffic."
                             : "The meter needs an active interface with byte counters."
        var meterFields = [NetworkField]()
        var action = "Start meter"
        switch meter {
        case .measuring(let since, let received, let sent):
            let stamp = PanelValue.clock.string(from: since)
            let day = Calendar.current.isDateInToday(since) ? "" : PanelValue.shortDate.string(from: since) + ", "
            note = "Meter since \(day)\(stamp). Other counters show system totals."
            action = "Reset meter"
            meterFields = [.init("Meter received",PanelValue.bytes(received)), .init("Meter sent",PanelValue.bytes(sent))]
        case .waiting:
            note = "Reading the current byte counters…"
            action = "Starting…"
        case .interrupted:
            note = "Meter stopped because the link or its counters changed."
        case nil:
            break
        }
        meterButton.title = action
        meterButton.setAccessibilityLabel(action)
        meterButton.toolTip = available ? "Count bytes on \(link.name) from the next reading until cleared or the dashboard closes." : note
        selected.put("Interface details",note,"cable.connector",
                     meterFields + properties + totals, splitAt: meterFields.count + properties.count,
                     pairFirstRows: !meterFields.isEmpty)
    }

    private func showWiFi() {
        guard let s = snapshot else {
            primary.put("Wi-Fi connection","Reading the wireless interface…","wifi",[])
            secondary.isHidden = true
            return
        }
        guard let w = s.wifi else {
            let available = s.links.contains(where:{ $0.type == .wifi })
            let note = available ? "No active Wi-Fi connection reported." : "No Wi-Fi interface reported."
            let path = s.primaryInterface.map { "\(s.connectionType.title) · \($0)" } ?? "No primary route"
            primary.put("Wi-Fi connection",note,"wifi.slash",[.init("Current route",path)])
            secondary.isHidden = true
            secondary.accessory = nil
            return
        }
        radioScale.wifi = w
        secondary.accessory = w.rssiDBm == nil && w.noiseDBm == nil ? nil : radioScale
        let note = w.ssid ?? "Network name unavailable"
        primary.put("Wi-Fi connection",note,"wifi",[
            .init("Interface",w.interfaceName), .init("Band",w.band ?? "Unavailable"),
            .init("Channel",w.channel.map(String.init) ?? "Unavailable"),
            .init("Channel width",w.channelWidthMHz.map { "\($0) MHz" } ?? "Unavailable"),
            .init("Radio standard",w.phyMode ?? "Unavailable"),
            .init("Security",w.security ?? "Unavailable")])
        let signal = w.rssiDBm.map { "\($0) dBm" } ?? "Unavailable"
        let noise = w.noiseDBm.map { "\($0) dBm" } ?? "Unavailable"
        let snr = w.snrDB.map { "\($0) dB" } ?? "Unavailable"
        let tx = w.txRateMbps.map { PanelValue.n($0,$0.rounded() == $0 ? 0 : 1) + " Mbps" } ?? "Unavailable"
        var radio: [NetworkField] = [
            .init("Signal (RSSI)",signal), .init("Noise floor",noise),
            .init("Signal to noise",snr), .init("Negotiated rate",tx)]
        if let power = w.transmitPowerMW { radio.append(.init("Transmit power","\(power) mW")) }
        secondary.put("Radio readings","A signal closer to 0 dBm is stronger.","waveform",radio)
    }

    private func showDiagnostics() {
        let choices = [("IPv4",snapshot?.ipv4Gateway),("IPv6",snapshot?.ipv6Gateway)].compactMap { family, address in
            address.map { ("\(family)   \($0)",$0) }
        }
        let previous = gateway
        updatePicker(gatewayPicker,choices:choices,preferred:previous)
        primary.accessory = choices.isEmpty ? nil : gatewayPicker
        gatewayPicker.isEnabled = running == nil && !choices.isEmpty
        ping.isEnabled = running == nil && !choices.isEmpty
        trace.isEnabled = running == nil && snapshot?.primaryIPv4Interface != nil
        cancel.isHidden = running == nil
        primary.put("Network diagnostics",
                    "Check the selected router or trace the IPv4 route to Cloudflare.",
                    "point.topleft.down.to.point.bottomright.curvepath",
                    choices.isEmpty ? [.init("Gateway",snapshot == nil ? "Reading configuration…" : "No gateway reported")] : [])

        if let r = result {
            func time(_ n:Double?) -> String { n.map { PanelValue.n($0,2)+" ms" } ?? "No reply" }
            let loss = r.lossPercent.map { PanelValue.n($0,$0.rounded() == $0 ? 0 : 1)+"%" } ?? "Unavailable"
            secondary.put("Gateway result",r.message,"waveform.path.ecg",[
                .init("Target",r.target), .init("Replies","\(r.received) of \(r.transmitted) packets"),
                .init("Average RTT",r.latencyMS != nil || r.received == 0 ? time(r.latencyMS) : "Unavailable"),
                .init("RTT std. dev.",r.jitterMS.map { PanelValue.n($0,2)+" ms" } ?? (r.received == 1 ? "Needs 2 replies" : "Unavailable")), .init("Packet loss",loss)])
        } else if let r = route {
            let hops = r.hops.map { hop -> NetworkField in
                let value = [hop.address ?? "No reply",hop.latencyMS.map { PanelValue.n($0,2)+" ms" },hop.note].compactMap{$0}.joined(separator:"  ·  ")
                return .init("Hop \(hop.number)",value)
            }
            secondary.put("Route to "+r.target,r.message+" An intermediate hop can forward traffic without replying.",
                          "point.3.connected.trianglepath.dotted",hops)
        } else {
            let message: String
            switch running {
            case .ping: message = "Waiting for replies from " + (gateway ?? "the gateway") + "…"
            case .trace: message = "Tracing the route to 1.1.1.1…"
            case nil:
                if let notice { message = notice }
                else if snapshot == nil { message = "Checking available routes…" }
                else if !ping.isEnabled && !trace.isEnabled { message = "Connect to a network to run diagnostics." }
                else if !trace.isEnabled { message = "Test the gateway. Tracing requires an IPv4 route." }
                else if !ping.isEnabled { message = "Trace the route. No gateway is available for a local test." }
                else { message = "Choose a test above to measure this connection." }
            }
            secondary.put("Test result",message,"waveform.path.ecg",[],busy:running != nil)
        }
    }

    func height(at width: CGFloat, place: Bool = false) -> CGFloat {
        let gap: CGFloat = 12
        var y: CGFloat = 0
        func card(_ c:NetworkInfoCard, _ x:CGFloat, _ y:CGFloat, _ width:CGFloat) -> CGFloat {
            let h = c.height(at:width)
            if place { c.frame = NSRect(x:x,y:y,width:width,height:h) }
            return h
        }
        if page == .traffic || page == .incoming { return 0 }
        if page == .speedTest {
            let h = speed.height(at:width)
            if place { speed.frame = NSRect(x:0,y:0,width:width,height:h) }
            return h
        }
        if page != .diagnostics && !secondary.isHidden && width >= 710 {
            let leftWidth = floor((width-gap)/2), rightWidth = width-leftWidth-gap
            y = max(primary.height(at:leftWidth), secondary.height(at:rightWidth))
            if place {
                primary.frame = .init(x:0,y:0,width:leftWidth,height:y)
                secondary.frame = .init(x:leftWidth+gap,y:0,width:rightWidth,height:y)
            }
        } else {
            y = card(primary,0,0,width)
            if !secondary.isHidden { y += gap; y += card(secondary,0,y,width) }
        }
        if !selected.isHidden {
            let position: NSControl.ImagePosition = width >= 540 ? .noImage : .imageOnly
            if place && clearMeter.imagePosition != position { clearMeter.imagePosition = position }
            y += gap
            y += card(selected,0,y,width)
        }
        return y
    }
    override func layout() { super.layout(); _ = height(at:bounds.width,place:true) }
}
