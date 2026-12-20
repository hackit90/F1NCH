import AppKit

enum NetworkPage: Int, CaseIterable {
    case traffic, connection, wifi, diagnostics, speedTest
    var title: String { ["Traffic", "Connection", "Wi-Fi", "Diagnostics", "Speed Test"][rawValue] }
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
    var wifi: WiFiSnapshot? { didSet { needsDisplay = true } }
    init() { super.init(.clear); setAccessibilityElement(false) }
    required init?(coder:NSCoder) { fatalError() }
    override func draw(_ dirtyRect:NSRect) {
        super.draw(dirtyRect)
        let left: CGFloat = 52, right = bounds.width-22
        guard right > left+40 else { return }
        for (i,row) in [("Signal",wifi?.rssiDBm,PanelInk.ink),("Noise",wifi?.noiseDBm,PanelInk.orangeInk)].enumerated() {
            let y = CGFloat(9+i*17)
            PanelInk.field(row.0,in:NSRect(x:0,y:y-7,width:left-5,height:16),color:PanelInk.muted,size:10.5,mono:false)
            PanelInk.rule.setFill()
            NSBezierPath(roundedRect:NSRect(x:left,y:y-1,width:right-left,height:2),xRadius:1,yRadius:1).fill()
            if let value = row.1 {
                let ratio = min(1,max(0,CGFloat(value+110)/90))
                let x = left + ratio*(right-left)
                row.2.setFill()
                NSBezierPath(ovalIn:NSRect(x:x-4,y:y-4,width:8,height:8)).fill()
            }
        }
        for (i,label) in ["−110","−80","−50","−20 dBm"].enumerated() {
            let x = left+CGFloat(i)*(right-left)/3
            PanelInk.field(label,in:NSRect(x:x-23,y:33,width:46,height:15),color:PanelInk.muted,size:9,alignment:.center)
        }
    }
}

private final class NetworkInfoCard: PanelView {
    private let title = PanelInk.text(size:16,weight:.semibold)
    private let note = wrappedNetworkLabel(size:12,color:PanelInk.muted)
    private let icon = NSImageView()
    private var fields: [NetworkField] = []
    private var rows: [(NSTextField,NSTextField)] = []
    var accessory: NSView? {
        didSet {
            if oldValue !== accessory { oldValue?.removeFromSuperview(); if let accessory { addSubview(accessory) } }
        }
    }

    init() {
        super.init(PanelInk.paper,border:true,corners:8)
        for v in [title,note,icon] as [NSView] { addSubview(v) }
        icon.imageScaling = .scaleProportionallyDown
        icon.contentTintColor = PanelInk.ink
        setAccessibilityRole(.group)
    }
    required init?(coder:NSCoder) { fatalError() }
    func put(_ name: String, _ detail: String, _ symbol: String, _ values: [NetworkField]) {
        title.stringValue = name
        note.stringValue = detail
        setAccessibilityLabel(name)
        icon.image = NSImage(systemSymbolName:symbol,accessibilityDescription:nil)?
            .withSymbolConfiguration(.init(pointSize:16,weight:.medium))
        needsLayout = true
        needsDisplay = true
        guard fields != values else { return }
        fields = values
        while rows.count > fields.count {
            let row = rows.removeLast()
            row.0.removeFromSuperview(); row.1.removeFromSuperview()
        }
        for (i,item) in fields.enumerated() {
            if i == rows.count {
                let key = wrappedNetworkLabel(size:11.5,color:PanelInk.muted)
                key.isSelectable = false
                let value = wrappedNetworkLabel(size:12,color:PanelInk.ink,mono:true)
                rows.append((key,value)); addSubview(key); addSubview(value)
            }
            rows[i].0.stringValue = item.label
            rows[i].1.stringValue = item.value
            rows[i].1.setAccessibilityLabel(item.label)
            rows[i].1.toolTip = item.value
        }
        needsLayout = true
        needsDisplay = true
    }
    // Use the same measurements in the parent scroll layout and in the card.
    func height(at width: CGFloat, place: Bool = false) -> CGFloat {
        let inset: CGFloat = 15
        let inner = max(1,width-2*inset)
        if place {
            icon.frame = NSRect(x:inset,y:15,width:19,height:19)
            title.frame = NSRect(x:inset+27,y:12,width:max(1,inner-27),height:24)
        }
        var y: CGFloat = 42
        if !note.stringValue.isEmpty {
            let h = networkTextHeight(note,width:inner)
            if place { note.frame = NSRect(x:inset,y:y,width:inner,height:h) }
            y += h+10
        } else if place { note.frame = .zero }
        if let accessory {
            let h: CGFloat = accessory is RadioScale ? 50 : 28
            if place { accessory.frame = NSRect(x:inset-2,y:y,width:inner+4,height:h) }
            y += h+8
        }
        let column = min(135,max(84,floor(inner*0.33)))
        let rightWidth = max(1,inner-column-12)
        for (key,value) in rows {
            let rowH = max(networkTextHeight(key,width:column),networkTextHeight(value,width:rightWidth))
            if place {
                key.frame = NSRect(x:inset,y:y+3,width:column,height:rowH)
                value.frame = NSRect(x:inset+column+12,y:y+3,width:rightWidth,height:rowH)
            }
            y += rowH+9
        }
        return y+8
    }
    override func layout() { super.layout(); _ = height(at:bounds.width,place:true) }
    override func draw(_ dirtyRect:NSRect) {
        super.draw(dirtyRect)
        PanelInk.rule.withAlphaComponent(0.7).setFill()
        for row in rows {
            NSBezierPath(rect:NSRect(x:15,y:row.0.frame.minY-4,width:max(1,bounds.width-30),height:0.6)).fill()
        }
    }
}

final class NetworkDetailView: PanelView {
    private let speed: SpeedTestPanel
    private let radioScale = RadioScale()
    private let primary = NetworkInfoCard()
    private let secondary = NetworkInfoCard()
    private let selected = NetworkInfoCard()
    private let interfacePicker = NSPopUpButton()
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
    private var gateway: String? { gatewayPicker.selectedItem?.representedObject as? String }
    var onResize: (() -> Void)?
    var onSpeedRunningChange: (() -> Void)?
    var speedIsRunning: Bool { speed.isRunning }
    func stopActiveTests() { clearTests(); speed.leave() }

    init(probe: NetworkDiagnosing, speedTester: SpeedTesting = InternetSpeedTest(), pasteboard: NSPasteboard = .general, speedHistory: SpeedTestHistory = SpeedTestHistory()) {
        self.probe = probe
        self.speed = SpeedTestPanel(tester:speedTester,pasteboard:pasteboard,historyStore:speedHistory)
        super.init(.clear)
        speed.onRunningChange = { [weak self] in self?.onSpeedRunningChange?() }
        speed.onResize = { [weak self] in self?.needsLayout = true; self?.onResize?() }
        for v in [primary,secondary,selected,ping,trace,cancel,speed] as [NSView] { addSubview(v) }
        for b in [ping,trace,cancel] {
            b.target = self
            b.bezelStyle = .rounded
            b.setAccessibilityLabel(b.title)
        }
        ping.action = #selector(startPing)
        trace.action = #selector(startTrace)
        cancel.action = #selector(cancelTest)
        interfacePicker.target = self; interfacePicker.action = #selector(pickInterface)
        interfacePicker.setAccessibilityLabel("Inspect network interface")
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
        if next == nil { chosenInterface = nil }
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
        primary.isHidden = page == .traffic || page == .speedTest
        secondary.isHidden = page == .traffic || page == .speedTest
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

    private func path(from sources: [String], to gateway: String?) -> String {
        guard let gateway else { return "No gateway reported" }
        guard let source = sources.first else { return gateway }
        return source + " → " + gateway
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
        primary.put("Current route",routeNote,"arrow.triangle.swap",[
            .init("IPv4 interface",s.primaryIPv4Interface ?? absent),
            .init("Local → gateway",path(from:s.ipv4Addresses,to:s.ipv4Gateway)),
            .init("IPv6 interface",s.primaryIPv6Interface ?? absent),
            .init("Local → gateway",path(from:s.ipv6Addresses,to:s.ipv6Gateway))])
        secondary.put("Local addresses","Addresses reported for the primary connection.","network",[
            .init("IPv4",lines(s.ipv4Addresses)),
            .init("IPv6",lines(s.ipv6Addresses)),
            .init("DNS servers",lines(s.dnsServers))])
        let links = s.links.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let options = links.map { ("\($0.name)  ·  \($0.type.title)",$0.name) }
        let preferred = links.contains(where:{ $0.name == chosenInterface }) ? chosenInterface : s.primaryInterface
        updatePicker(interfacePicker,choices:options,preferred:preferred)
        chosenInterface = interfacePicker.selectedItem?.representedObject as? String
        selected.accessory = options.isEmpty ? nil : interfacePicker
        guard let link = links.first(where:{ $0.name == chosenInterface }) else {
            selected.put("Interface details","No network interfaces were reported.","cable.connector",[])
            return
        }
        func count(_ n:UInt64?) -> String { n.map { $0.formatted() } ?? "Unavailable" }
        selected.put("Interface details","Packet and error counters belong to the selected interface.","cable.connector",[
            .init("Link state",link.isUp ? "Up" : "Down"),
            .init("MTU",link.mtu.map { "\($0) bytes" } ?? "Unavailable"),
            .init("Nominal link rate",link.linkRateBps.map { PanelValue.n(Double($0)/1_000_000,1)+" Mbps" } ?? "Unavailable"),
            .init("IPv4 addresses",lines(link.ipv4Addresses)), .init("IPv6 addresses",lines(link.ipv6Addresses)),
            .init("Received packets",count(link.rxPackets)), .init("Sent packets",count(link.txPackets)),
            .init("Receive errors",count(link.rxErrors)), .init("Send errors",count(link.txErrors))])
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
        secondary.put("Radio readings","Signal closer to 0 dBm is stronger. Link rate is the negotiated radio speed.","waveform",[
            .init("Signal (RSSI)",signal), .init("Noise floor",noise),
            .init("Signal to noise",snr), .init("Transmit link rate",tx)])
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
                    "Test your local router or trace the external IPv4 route to Cloudflare (1.1.1.1).",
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
            case nil: message = notice ?? "Choose a test above to measure this connection."
            }
            secondary.put("Test result",message,"waveform.path.ecg",[])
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
        if page == .traffic { return 0 }
        if page == .speedTest {
            let h = speed.height(at:width)
            if place { speed.frame = NSRect(x:0,y:0,width:width,height:h) }
            return h
        }
        if page == .diagnostics {
            y += card(primary,0,y,width)+4
            var x: CGFloat = 9
            for b in [ping,trace,cancel] where !b.isHidden {
                let w = max(94,b.fittingSize.width+6)
                if x+w > width && x > 9 { x = 9; y += 32 }
                if place { b.frame = NSRect(x:x,y:y,width:w,height:30) }
                x += w+6
            }
            y += 36
            y += card(secondary,0,y,width)
        } else if !secondary.isHidden && width >= 660 {
            let leftWidth = floor((width-gap)/2), rightWidth = width-leftWidth-gap
            let a = card(primary,0,0,leftWidth), b = card(secondary,leftWidth+gap,0,rightWidth)
            y = max(a,b)
        } else {
            y = card(primary,0,0,width)
            if !secondary.isHidden { y += gap; y += card(secondary,0,y,width) }
        }
        if !selected.isHidden { y += gap; y += card(selected,0,y,width) }
        return y
    }
    override func layout() { super.layout(); _ = height(at:bounds.width,place:true) }
}
