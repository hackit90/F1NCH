import AppKit

enum DashboardSection: Int, CaseIterable {
    case overview, compute, io, sensors, processes, network
    var name: String {
        switch self {
        case .overview: return "Overview"
        case .compute: return "Compute"
        case .io: return "I/O"
        case .network: return "Network"
        case .sensors: return "Sensors"
        case .processes: return "Processes"
        }
    }
    var title: String {
        switch self {
        case .overview: return "System overview"
        case .compute: return "Compute & memory"
        case .io: return "Disk & network"
        case .network: return "Network"
        case .sensors: return "Hardware sensors"
        case .processes: return "Processes"
        }
    }
    var symbol: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .compute: return "cpu"
        case .io: return "arrow.left.arrow.right"
        case .network: return "network"
        case .sensors: return "thermometer.medium"
        case .processes: return "list.bullet.rectangle"
        }
    }
}

private final class DashboardScreen: PanelView {
    let rail = Rail()
    let heading = PanelInk.text("System overview",size:30,weight:.semibold)
    let host = PanelInk.text(size:12.5,tone:PanelInk.muted)
    let range = PanelSelector(["10m","1h","24h"],label:"Chart history range")
    private let peaksButton = NSButton(title:"Peaks",target:nil,action:nil)
    private let resume = NSButton(title:"Live",target:nil,action:nil)
    private var peaks: [HistoryPeak] = []
    private var pinned: Date?
    private var timeline: ScopeTimeline?
    private var comparison: ComparisonPanel?
    private let copyComparison = NSButton(title:"Copy",target:nil,action:nil)
    private let machine: String
    let cards = (0..<3).map { _ in GaugeCard() }
    let memoryCard = MemoryCard()
    let networkCard = NetworkCard()
    private let incomingServices: IncomingServices
    private var incomingPanel: IncomingPanel?
    var showingIncoming: Bool { section == .network && networkPage == .incoming }
    func incomingVisible(_ visible: Bool) { incomingPanel?.setVisible(visible && showingIncoming) }
    func focusIncoming() { incomingPanel?.focusSearch() }
    private var networkDetail: NetworkDetailView?
    private let makeNetworkDetail: () -> NetworkDetailView
    private let networkTabs = PanelSelector(NetworkPage.allCases.map(\.title), label:"Network views")
    private let networkRefresh = NSButton()
    private let networkCopy = NSButton(title:"Copy connection JSON",target:nil,action:nil)
    private let networkPasteboard: NSPasteboard
    private var networkSnapshot: NetworkSnapshot?
    private let networkTime = PanelInk.text(size:11,tone:PanelInk.muted)
    private var networkPage: NetworkPage { NetworkPage(rawValue:networkTabs.selectedSegment) ?? .traffic }
    var detailedNetwork: Bool { section == .network && networkPage != .traffic }
    var onSpeedRunningChange: (() -> Void)?
    var speedIsRunning: Bool { networkDetail?.speedIsRunning == true }
    func stopActiveTests() { networkDetail?.stopActiveTests(); incomingPanel?.stop() }
    var onRefreshNetwork: (() -> Void)?
    var onNetworkPage: (() -> Void)?
    let strip = ReadingsStrip()
    // Table headers, row views, search fields and detail controls are built
    // on first use. The overview does not allocate any table views.
    private lazy var core = CorePanel()
    private lazy var links: ReadingList = {
        let list = ReadingList("Network interfaces",columns:["Interface","Download","Upload"])
        list.toolTip = Self.linkHelp
        return list
    }()
    lazy var cooling = SensorInventory()
    lazy var process = RankedPanel()
    private static let linkHelp = "Physical interfaces include local and internet traffic."
    private var detailPanel: NSView?
    private(set) var plots: [ScopeKind:ScopePanel] = [:]
    private let scroll = NSScrollView()
    private let canvas = PanelView(PanelInk.page)
    private(set) var section = DashboardSection.overview
    private var active: [ScopeKind] = []
    var onRange: (() -> Void)?

    init(machine: String, networkProbe: NetworkDiagnosing, networkPasteboard: NSPasteboard, speedTester: SpeedTesting, speedHistory: SpeedTestHistory,
         incomingServices: IncomingServices) {
        self.incomingServices = incomingServices
        self.machine = machine
        self.networkPasteboard = networkPasteboard
        makeNetworkDetail = {
            NetworkDetailView(probe:networkProbe, speedTester:speedTester, pasteboard:networkPasteboard, speedHistory:speedHistory)
        }
        super.init(PanelInk.page)
        networkTabs.target = self; networkTabs.action = #selector(changeNetworkPage)
        networkTabs.segmentStyle = .rounded
        networkTabs.font = .systemFont(ofSize:12,weight:.medium)
        networkRefresh.image = NSImage(systemSymbolName:"arrow.clockwise",accessibilityDescription:nil)
        networkRefresh.imagePosition = .imageOnly
        networkRefresh.bezelStyle = .rounded
        networkRefresh.target = self; networkRefresh.action = #selector(refreshNetwork)
        networkRefresh.setAccessibilityLabel("Refresh connection")
        networkRefresh.toolTip = "Refresh connection details"
        networkTime.alignment = .right
        networkCopy.bezelStyle = .rounded
        networkCopy.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
        networkCopy.imagePosition = .imageLeading
        networkCopy.isEnabled = false
        networkCopy.target = self; networkCopy.action = #selector(copyNetwork)
        networkCopy.setAccessibilityLabel("Copy connection JSON")
        networkCopy.toolTip = "Copy the current connection as JSON. It can contain local addresses, DNS servers and your Wi-Fi network name."
        host.stringValue = machine
        host.toolTip = machine
        scroll.identifier = .init("Dashboard scroll area")
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.scrollerStyle = .overlay
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = canvas
        let savedRange = UserDefaults.standard.object(forKey:"chartRange") as? Int ?? 1
        range.selectedSegment = (0...2).contains(savedRange) ? savedRange : 1
        for (i, label) in ["Last ten minutes", "Last hour", "Last 24 hours"].enumerated() {
            range.setToolTip(label, forSegment: i)
        }
        range.target = self; range.action = #selector(rangeChanged)
        peaksButton.image = NSImage(systemSymbolName:"mountain.2", accessibilityDescription:nil)
        peaksButton.setAccessibilityLabel("Jump to peak")
        peaksButton.toolTip = "Jump to a peak across all charts in the selected range"
        peaksButton.action = #selector(showPeaks)
        resume.image = NSImage(systemSymbolName:"arrow.uturn.backward", accessibilityDescription:nil)
        resume.setAccessibilityLabel("Return to live readings")
        resume.toolTip = "Clear the pinned time (Esc)"
        resume.action = #selector(returnToLive)
        resume.isHidden = true
        copyComparison.image = NSImage(systemSymbolName:"doc.on.doc", accessibilityDescription:nil)
        copyComparison.setAccessibilityLabel("Copy comparison")
        copyComparison.toolTip = "Copy the plotted readings, changes and UTC times as a table."
        copyComparison.action = #selector(copyReadings)
        copyComparison.isHidden = true
        for button in [peaksButton, resume, copyComparison] {
            button.bezelStyle = .rounded
            button.target = self
            button.imagePosition = .imageLeading
            button.font = .systemFont(ofSize:12,weight:.medium)
        }
        rail.peakList.onJump = { [weak self] peak in self?.jump(to: peak) }
        for v in [rail, heading, host, range, peaksButton, resume, copyComparison, networkTabs, networkTime, networkRefresh, networkCopy, scroll] as [NSView] { addSubview(v) }
        for v in [strip, memoryCard, networkCard] as [NSView] { canvas.addSubview(v) }
        for c in cards { canvas.addSubview(c) }
        networkCard.target = self
        networkCard.action = #selector(openNetwork)
        choose(.overview)
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func showPeaks() {
        let menu = NSMenu(title:"Peaks in view")
        for peak in peaks {
            let item = menu.addItem(withTitle:peak.label, action:#selector(choosePeak(_:)), keyEquivalent:"")
            item.representedObject = peak
            item.target = self
        }
        menu.popUp(positioning:nil, at:.init(x:peaksButton.frame.minX,y:peaksButton.frame.maxY+4), in:self)
    }
    @objc private func choosePeak(_ sender: NSMenuItem) {
        if let peak = sender.representedObject as? HistoryPeak { jump(to:peak) }
    }
    private func jump(to peak: HistoryPeak) {
        guard let kind = active.first(where: { $0.traces.contains(peak.metric) }), let plot = plots[kind] else { return }
        plot.reveal(peak.metric)
        plot.pin(peak.date)
        plot.scrollToVisible(plot.bounds)
    }
    @objc private func returnToLive() {
        inspect(nil, pinned:false, from:nil)
        window?.makeFirstResponder(nil)
    }
    @objc private func copyReadings() {
        guard let report = comparison?.comparison?.report else { return }
        networkPasteboard.clearContents()
        let copied = networkPasteboard.setString(report, forType:.string)
        let status = copied ? "Copied" : "Failed"
        copyComparison.title = status
        copyComparison.image = NSImage(systemSymbolName:copied ? "checkmark" : "exclamationmark.triangle", accessibilityDescription:nil)
        NSAccessibility.post(element:copyComparison, notification:.announcementRequested,
                             userInfo:[.announcement:status, .priority:NSAccessibilityPriorityLevel.medium.rawValue])
    }
    override func cancelOperation(_ sender: Any?) {
        if pinned != nil { returnToLive() } else { super.cancelOperation(sender) }
    }

    private func inspect(_ date: Date?, pinned lock: Bool, from source: ScopeKind?) {
        let next = lock ? date : nil
        if next != pinned {
            let wasPinned = pinned != nil
            pinned = next
            rail.peakList.highlight(next)
            updateComparison()
            if wasPinned != (next != nil) { needsLayout = true }
        }
        for kind in active where kind != source { plots[kind]?.follow(date, pinned:lock) }
    }
    private func updateComparison() {
        guard let pinned, let timeline, let live = timeline.points.last else {
            comparison?.comparison = nil
            host.stringValue = machine
            host.textColor = PanelInk.muted
            host.toolTip = machine
            return
        }
        let point = timeline.point(at:pinned)
        let data = HistoryComparison(date:pinned, selected:point, live:live, charts:active)
        if comparison == nil {
            let panel = ComparisonPanel()
            canvas.addSubview(panel)
            comparison = panel
        }
        comparison?.comparison = data
        let stamp = PanelValue.shortDate.string(from:pinned) + " " + PanelValue.clock.string(from:pinned)
        host.stringValue = "Pinned  " + stamp + (data.resolution == "Sample" ? "" : "  ·  " + data.resolution)
        host.textColor = PanelInk.accent
        host.toolTip = host.stringValue + ". Change is live minus pinned. Tables and status readings stay live."
        if copyComparison.title != "Copy" {
            copyComparison.title = "Copy"
            copyComparison.image = NSImage(systemSymbolName:"doc.on.doc", accessibilityDescription:nil)
        }
        needsLayout = true
    }

    func focusPinnedChart() {
        guard pinned != nil else { return }
        let charts = active.compactMap { plots[$0] }
        window?.makeFirstResponder(charts.first(where: { $0.hasData }) ?? charts.first)
    }
    func releaseHistory() {
        timeline = nil
        clearPeaks()
        for plot in plots.values { plot.discardHistory() }
    }
    private func clearPeaks(keepingPin: Bool = false) {
        if !keepingPin || pinned == nil { inspect(nil, pinned:false, from:nil) }
        peaks.removeAll()
        peaksButton.isEnabled = false
        rail.peakList.update([],range:"")
    }
    private func styleNetworkPage() {
        let traffic = !detailedNetwork
        networkTabs.isHidden = section != .network
        networkRefresh.isHidden = traffic || networkPage == .speedTest || showingIncoming
        networkTime.isHidden = networkRefresh.isHidden
        networkCopy.isHidden = networkRefresh.isHidden
        if showingIncoming && incomingPanel == nil {
            let panel = IncomingPanel(services:incomingServices)
            canvas.addSubview(panel)
            incomingPanel = panel
        }
        incomingPanel?.isHidden = !showingIncoming
        if !showingIncoming { incomingVisible(false) }
        if !traffic && !showingIncoming && networkDetail == nil {
            let detail = makeNetworkDetail()
            detail.onRefresh = { [weak self] in self?.onRefreshNetwork?() }
            detail.onSpeedRunningChange = { [weak self] in self?.onSpeedRunningChange?() }
            detail.onResize = { [weak self] in self?.needsLayout = true }
            canvas.addSubview(detail)
            networkDetail = detail
        }
        networkDetail?.isHidden = traffic || showingIncoming
        if section == .network {
            range.isHidden = !traffic
            strip.isHidden = !traffic; links.isHidden = !traffic
            for c in cards { c.isHidden = !traffic }
            plots[.network]?.isHidden = !traffic
        }
        networkDetail?.show(section == .network && !showingIncoming ? networkPage : .traffic)
    }
    func applyNetwork(_ snapshot: NetworkSnapshot?) {
        networkSnapshot = snapshot
        networkCopy.isEnabled = snapshot != nil
        networkCopy.title = "Copy connection JSON"
        networkTime.stringValue = snapshot.map { "Updated " + PanelValue.clock.string(from:$0.sampledAt) } ?? "Reading connection…"
        networkRefresh.toolTip = snapshot.map { "Last updated " + PanelValue.clock.string(from:$0.sampledAt) } ?? "Refresh connection details"
        networkDetail?.apply(snapshot)
    }
    @objc private func copyNetwork() {
        guard let networkSnapshot else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted,.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(networkSnapshot), let string = String(data:data,encoding:.utf8) else { return }
        networkPasteboard.clearContents()
        let copied = networkPasteboard.setString(string,forType:.string)
        networkCopy.title = copied ? "JSON copied" : "Copy failed"
    }
    @objc private func refreshNetwork() { onRefreshNetwork?() }
    @objc private func changeNetworkPage() {
        clearPeaks()
        styleNetworkPage()
        scroll.contentView.scroll(to:.zero)
        scroll.reflectScrolledClipView(scroll.contentView)
        onNetworkPage?()
        needsLayout = true
    }
    @objc private func openNetwork() { rail.onSelect?(.network) }
    @objc private func rangeChanged() {
        clearPeaks(keepingPin:true)
        UserDefaults.standard.set(range.selectedSegment, forKey: "chartRange")
        onRange?()
    }
    func selectIncoming() {
        networkTabs.selectedSegment = NetworkPage.incoming.rawValue
        changeNetworkPage()
    }
    func selectSpeedTest() {
        networkTabs.selectedSegment = NetworkPage.speedTest.rawValue
        changeNetworkPage()
    }
    func choose(_ section: DashboardSection) {
        clearPeaks(keepingPin:section != .processes)
        self.section = section
        networkTabs.selectedSegment = NetworkPage.traffic.rawValue
        scroll.contentView.scroll(to:.zero)
        scroll.reflectScrolledClipView(scroll.contentView)
        heading.stringValue = section.title; rail.select(section)
        switch section {
        case .overview: active = [.utilization,.disk,.network]
        case .compute: active = [.cpu,.ram]
        case .io: active = [.disk,.network]
        case .network: active = [.network]
        case .sensors: active = [.temperature,.power]
        case .processes: active = []
        }
        for kind in active where plots[kind] == nil {
            let plot = ScopePanel(kind)
            if kind == .network { plot.toolTip = Self.linkHelp }
            plot.onInspection = { [weak self] time, lock in
                self?.inspect(time, pinned:lock, from:kind)
            }
            canvas.addSubview(plot)
            plots[kind] = plot
        }
        for (kind, plot) in plots {
            plot.isHidden = !active.contains(kind)
            if plot.isHidden { plot.discardHistory() }
        }
        range.isHidden = active.isEmpty
        detailPanel?.isHidden = true
        switch section {
        case .compute: detailPanel = core
        case .io, .network: detailPanel = links
        case .sensors: detailPanel = cooling
        case .processes: detailPanel = process
        case .overview: detailPanel = nil
        }
        if let detailPanel {
            if detailPanel.superview == nil { canvas.addSubview(detailPanel) }
            detailPanel.isHidden = false
        }
        strip.isHidden = section == .processes
        memoryCard.isHidden = section != .overview && section != .compute
        for card in cards { card.isHidden = false }
        cards[2].isHidden = !memoryCard.isHidden
        let showCompute: (() -> Void)? = section == .overview ? { [weak self] in self?.rail.onSelect?(.compute) } : nil
        cards[0].openDetail = showCompute
        cards[1].openDetail = showCompute
        memoryCard.openDetail = showCompute
        networkCard.isHidden = section != .overview
        let names: [String]
        switch section {
        case .overview: names = ["CPU utilization","GPU utilization"]
        case .compute: names = ["User CPU","System CPU"]
        case .io: names = ["Startup volume free","Disk read","Network receive"]
        case .network: names = ["Download","Upload","Busiest interface"]
        case .sensors: names = ["CPU temperature","GPU temperature","System power"]
        case .processes: names = ["Readable processes","Highest CPU","Highest memory"]
        }
        for (card,name) in zip(cards,names) { card.put(name,"—","Waiting for sample") }
        styleNetworkPage()
        needsLayout = true; setNeedsDisplay(bounds)
    }
    override func layout() {
        super.layout()
        guard bounds.width > 0, bounds.height > 0 else { return }
        let compact = bounds.width < 1040
        let railWidth: CGFloat = compact ? 86 : 192
        let margin: CGFloat = compact ? 14 : 22
        rail.frame = NSRect(x:0, y:0, width:railWidth, height:bounds.height)
        let left = railWidth + margin
        let width = max(1,bounds.width - left - margin)
        let rangeWidth: CGFloat = width < 550 ? 134 : 160
        let rangeLeft = left + width - rangeWidth
        let inspecting = pinned != nil && !range.isHidden
        let iconOnly = width < (inspecting ? 750 : 610)
        let actionWidth: CGFloat = iconOnly ? 34 : 87
        peaksButton.isHidden = range.isHidden
        resume.isHidden = !inspecting
        copyComparison.isHidden = !inspecting
        var edge = rangeLeft
        for button in [peaksButton, resume, copyComparison] where !button.isHidden {
            button.imagePosition = iconOnly ? .imageOnly : .imageLeading
            edge -= actionWidth + 6
            button.frame = NSRect(x:edge, y:31, width:actionWidth, height:31)
        }
        let reserved = !range.isHidden ? left+width-edge : (networkCopy.isHidden ? 0 : 185)
        let headingWidth = max(1,width-reserved-10)
        let fullTitle = section.title
        let title = headingWidth < 240 ? section.name : fullTitle
        if heading.stringValue != title { heading.stringValue = title }
        heading.font = PanelInk.fittedFont(title, width:headingWidth-7, size:compact ? 25 : 29,
                                           minimum:19, mono:false, weight:.bold)
        heading.frame = NSRect(x:left-1, y:15, width:headingWidth, height:36)
        host.font = PanelInk.fittedFont(host.stringValue, width:headingWidth-5, size:12.5, minimum:10, mono:false, weight:.regular)
        host.frame = NSRect(x:left, y:52, width:headingWidth, height:19)
        range.frame = NSRect(x:rangeLeft, y:31, width:rangeWidth, height:31)

        let headerHeight: CGFloat = section == .network ? 126 : 86
        let tabWidth = min(580,width - (networkRefresh.isHidden ? 0 : 42))
        let compactNames = ["Traffic","Link","Wi-Fi","Tests","Speed","Incoming"]
        for page in NetworkPage.allCases {
            let index = page.rawValue
            let name = tabWidth < 530 ? compactNames[index] : page.title
            if networkTabs.label(forSegment:index) != name {
                networkTabs.setLabel(name,forSegment:index)
                networkTabs.setToolTip(page.title,forSegment:index)
            }
        }
        networkTabs.frame = NSRect(x:left-2,y:79,width:tabWidth,height:32)
        networkRefresh.frame = NSRect(x:left+width-34,y:79,width:34,height:31)
        networkCopy.frame = NSRect(x:left+width-185,y:31,width:185,height:31)
        let stampWidth = width-tabWidth-58
        networkTime.frame = NSRect(x:left+tabWidth+6,y:87,width:max(0,stampWidth),height:18)
        networkTime.isHidden = networkRefresh.isHidden || stampWidth < 135
        scroll.frame = NSRect(x:railWidth, y:headerHeight, width:max(1,bounds.width-railWidth), height:max(1,bounds.height-headerHeight))
        layoutContent(margin: margin)
        // With traditional scroll bars AppKit may claim or release a gutter
        // after the document height changes. Reflow once at the settled width.
        scroll.layoutSubtreeIfNeeded()
        if abs(canvas.bounds.width - scroll.contentSize.width) >= 1 {
            layoutContent(margin: margin)
        }
    }
    private func layoutContent(margin: CGFloat) {
        let x = margin
        let w = max(1,scroll.contentSize.width - 2*margin)
        let gap: CGFloat = 12
        if showingIncoming, let incomingPanel {
            comparison?.isHidden = true
            let height = max(scroll.contentSize.height-margin, incomingPanel.minimumHeight(at:w))
            incomingPanel.frame = NSRect(x:x,y:0,width:w,height:height)
            canvas.setFrameSize(NSSize(width:scroll.contentSize.width,height:height+margin))
            return
        }
        if detailedNetwork, let networkDetail {
            comparison?.isHidden = true
            let height = networkDetail.height(at:w)
            networkDetail.frame = NSRect(x:x,y:0,width:w,height:height)
            canvas.setFrameSize(NSSize(width:scroll.contentSize.width,height:max(scroll.contentSize.height,height+margin)))
            return
        }
        let shortMeters = (section == .processes || section == .sensors) && w < 600
        let meterHeight: CGFloat = shortMeters ? 83 : 104
        let overviewWrap = section == .overview && w < 780
        let otherWrap = section != .overview && !shortMeters && w < 600
        let meters = NSRect(x:x, y:0, width:w, height:meterHeight)
        let inspecting = pinned != nil
        comparison?.isHidden = !inspecting
        strip.markLive = inspecting && section != .network
        for card in cards { card.isHidden = inspecting }
        memoryCard.isHidden = inspecting || (section != .overview && section != .compute)
        cards[2].isHidden = inspecting || !memoryCard.isHidden
        networkCard.isHidden = inspecting || section != .overview
        if inspecting {
            let height = overviewWrap || otherWrap ? meterHeight*2 + gap : meterHeight
            comparison?.frame = NSRect(x:x, y:0, width:w, height:height)
        } else if section == .overview {
            if overviewWrap {
                inColumns([cards[0],cards[1]], rect:meters, gap:gap)
                inColumns([memoryCard,networkCard], rect:meters.offsetBy(dx:0,dy:meterHeight+gap), gap:gap)
            } else {
                let usable = w-3*gap
                let memoryWidth = max(230,(usable*0.295).rounded())
                let networkWidth = max(177,(usable*0.24).rounded())
                let cpuPair = NSRect(x:x,y:0,width:usable-memoryWidth-networkWidth+gap,height:meterHeight)
                inColumns([cards[0],cards[1]], rect:cpuPair, gap:gap)
                memoryCard.frame = NSRect(x:cpuPair.maxX+gap,y:0,width:memoryWidth,height:meterHeight)
                networkCard.frame = NSRect(x:memoryCard.frame.maxX+gap,y:0,width:networkWidth,height:meterHeight)
            }
        } else {
            if otherWrap {
                inColumns([cards[0],cards[1]], rect:meters, gap:gap)
                cards[2].frame = meters.offsetBy(dx:0,dy:meterHeight+gap)
            } else {
                inColumns(cards, rect:meters, gap:gap)
            }
            memoryCard.frame = cards[2].frame
        }
        var y = (overviewWrap || otherWrap ? 2*(meterHeight+gap) : meterHeight+gap)
        let stackPlots = w < 695
        let compactStrip = w < 600
        let stripHeight: CGFloat = compactStrip ? 92 : 48
        let footer = section == .processes ? margin : stripHeight+gap+margin
        let available = scroll.contentSize.height-y-footer
        func row(_ views: [NSView], height: CGFloat) {
            inColumns(views,rect:NSRect(x:x,y:y,width:w,height:height),gap:gap)
            y += height+gap
        }
        switch section {
        case .overview:
            if stackPlots {
                row([plots[.utilization]!], height:195)
                row([plots[.disk]!], height:172)
                row([plots[.network]!], height:172)
            } else {
                let space = max(333,available-gap)
                let first = floor(space * 0.54)
                row([plots[.utilization]!], height:first)
                row([plots[.disk]!,plots[.network]!], height:space-first)
            }
        case .sensors:
            row([cooling], height:w < 615 ? 292 : 306)
            let charts = active.compactMap { plots[$0] }
            if stackPlots {
                for chart in charts { row([chart],height:185) }
            } else { row(charts,height:max(185,available-318)) }
        case .compute,.io:
            let charts = active.compactMap { plots[$0] }
            let detail: NSView = section == .compute ? core : links
            if stackPlots {
                for chart in charts { row([chart], height:180) }
                row([detail], height:190)
            } else {
                let space = max(330,available-gap)
                let first = floor(space*0.53)
                row(charts, height:first)
                row([detail], height:space-first)
            }
        case .network:
            let space = max(340,available-gap)
            let first = floor(space*0.55)
            row([plots[.network]!], height:first)
            row([links], height:space-first)
        case .processes:
            row([process], height:max(235,available))
        }
        if !strip.isHidden {
            strip.frame = NSRect(x:x,y:y,width:w,height:stripHeight)
            y += stripHeight
        } else { y -= gap }
        canvas.setFrameSize(NSSize(width:scroll.contentSize.width,height:max(scroll.contentSize.height,y+margin)))
    }
    func chart(_ time: ScopeTimeline, sample: SystemSample, interval: TimeInterval) {
        guard !detailedNetwork else { return }
        if let pinned {
            // Never replace an exact sample with a different minute mean as history ages.
            let previous = timeline?.point(at:pinned)
            let current = time.point(at:pinned)
            if pinned < time.start || pinned > time.end || previous?.isMinuteAverage != current?.isMinuteAverage {
                inspect(nil, pinned:false, from:nil)
            }
        }
        timeline = time
        if pinned != nil { updateComparison() }
        for kind in active {
            plots[kind]?.update(time)
            if let pinned { plots[kind]?.follow(pinned, pinned:true) }
        }
        let groups = active.compactMap { plots[$0]?.peaks }
        peaks = groups.flatMap { $0 }
        peaksButton.isEnabled = !peaks.isEmpty
        rail.peakList.update(HistoryPeak.highlights(groups), range:range.label(forSegment:range.selectedSegment) ?? "")
        for card in cards where !card.isHidden || pinned != nil { card.trend(time) }
        if section == .network {
            let down = peaks.first { $0.metric == .receive }?.value ?? "—"
            let up = peaks.first { $0.metric == .send }?.value ?? "—"
            let count = sample.detail.map { String($0.interfaces.count) } ?? "—"
            strip.put([("Peak download in view",down),("Peak upload in view",up),
                       ("Physical interfaces",count),("Sample interval",PanelValue.n(interval,0)+" s")])
            strip.toolTip = "Peaks are the highest plotted values in the selected history range."
        } else { strip.toolTip = nil }
    }

    private func updateInterfaces(_ readings: [InterfaceUsage]) -> (name:String, rate:Double)? {
        func total(_ link: InterfaceUsage) -> Double? {
            guard let down = link.inBytesPerSecond, let up = link.outBytesPerSecond else { return nil }
            guard down.isFinite, up.isFinite, down >= 0, up >= 0 else { return nil }
            return down + up
        }
        let ordered = readings.sorted { a,b in
            let left = total(a) ?? -1, right = total(b) ?? -1
            return left == right ? a.name.localizedStandardCompare(b.name) == .orderedAscending : left > right
        }
        links.put(ordered.map { [$0.name,PanelValue.rate($0.inBytesPerSecond),PanelValue.rate($0.outBytesPerSecond)] })
        guard let busiest = ordered.first, let traffic = total(busiest), traffic > 0 else { return nil }
        return (busiest.name, traffic)
    }
    func update(_ s: SystemSample, interval: TimeInterval) {
        let d = s.detail
        rail.update(s.timestamp,interval:interval)
        guard !detailedNetwork else { return }
        let thermal = d?.thermalState ?? "—", pressure = d?.memoryPressure ?? "—"
        let bytes = PanelValue.bytes, rate = PanelValue.rate, pct = PanelValue.percent
        let power = PanelValue.units(d?.systemPowerWatts," W",1)
        switch section {
        case .overview:
            cards[0].put("CPU utilization",pct(s.cpuPercent),"1 min load   " + (s.loadAverage.first.map { PanelValue.n($0,2) } ?? "—"),s.cpuPercent, metric: .cpu)
            let gpuNote = d?.gpuTemperatureCelsius.map { "Peak temp   " + PanelValue.units($0," °C",1) } ?? "Temperature unavailable"
            cards[1].put("GPU utilization",pct(s.gpuPercent),gpuNote,s.gpuPercent, metric: .gpu)
            memoryCard.update(s.memoryBreakdown)
            networkCard.update(download:s.networkInBytesPerSecond, upload:s.networkOutBytesPerSecond)
            let optional = d?.systemPowerWatts != nil ? ("System power",power) : ("Swap used",bytes(s.swapUsedBytes))
            strip.put([("Memory pressure",pressure),("Thermal state",thermal),optional,("Uptime",PanelValue.uptime(d?.uptimeSeconds))])
        case .compute:
            cards[0].put("User CPU",pct(d?.cpuUserPercent),"1 min load   " + (s.loadAverage.first.map { PanelValue.n($0,2) } ?? "—"),d?.cpuUserPercent, metric: .user)
            cards[1].put("System CPU",pct(d?.cpuSystemPercent),"5 min load   " + (s.loadAverage.dropFirst().first.map { PanelValue.n($0,2) } ?? "—"),d?.cpuSystemPercent, metric: .system)
            memoryCard.update(s.memoryBreakdown)
            core.put(d?.cores ?? [])
            strip.put([("Memory pressure",pressure),("Wired memory",bytes(d?.wiredBytes)),("Compressed",bytes(d?.compressedBytes)),("Swap used",bytes(s.swapUsedBytes))])
        case .io:
            let free = d?.volumeFreeBytes, total = d?.volumeTotalBytes
            let volume = total.flatMap { capacity in free.flatMap { capacity > 0 ? 100*Double($0)/Double(capacity) : nil } }
            cards[0].put("Startup volume free",bytes(free),"Of "+bytes(total)+" capacity",volume, metric: .volume)
            cards[1].put("Disk read",rate(s.diskReadBytesPerSecond),"Writes  "+rate(s.diskWriteBytesPerSecond), metric: .read)
            cards[2].put("Network receive",rate(s.networkInBytesPerSecond),"Sends  "+rate(s.networkOutBytesPerSecond), metric: .receive)
            _ = updateInterfaces(d?.interfaces ?? [])
            strip.put([("Volume capacity",bytes(total)),("Volume free",pct(volume)),("Swap used",bytes(s.swapUsedBytes)),("Interfaces",d.map { String($0.interfaces.count) } ?? "—")])
        case .network:
            let interfaces = d?.interfaces ?? []
            let busiest = updateInterfaces(interfaces)
            cards[0].put("Download",rate(s.networkInBytesPerSecond),"All physical interfaces", metric: .receive)
            cards[1].put("Upload",rate(s.networkOutBytesPerSecond),"All physical interfaces", metric: .send)
            let measured = interfaces.contains { $0.inBytesPerSecond != nil && $0.outBytesPerSecond != nil }
            let activity = busiest.map { rate($0.rate)+" combined" } ?? (measured ? "No measured traffic" : "Waiting for interface rates")
            cards[2].put("Busiest interface",busiest?.name ?? "—",activity, metric: .interface)
        case .sensors:
            cards[0].put("CPU temperature",PanelValue.units(d?.cpuTemperatureCelsius," °C",1),"Hottest CPU zone", metric: .cpuTemp)
            cards[1].put("GPU temperature",PanelValue.units(d?.gpuTemperatureCelsius," °C",1),"Hottest GPU zone", metric: .gpuTemp)
            cards[2].put("System power",power,"Sampled every "+PanelValue.n(interval,0)+" s", metric: .watts)
            cooling.update(d)
            strip.put([("Thermal state",thermal),("Fan readings",d.map { String($0.fans.count) } ?? "—"),("Thermal interval","30 s"),("Uptime",PanelValue.uptime(d?.uptimeSeconds))])
        case .processes:
            let topCPU = s.processes.filter{$0.cpuPercent != nil}.max{($0.cpuPercent ?? 0) < ($1.cpuPercent ?? 0)}
            let topMem = s.processes.filter{$0.residentBytes != nil}.max{($0.residentBytes ?? 0) < ($1.residentBytes ?? 0)}
            cards[0].put("Readable processes",s.listedProcessCount > 0 ? String(s.readableProcessCount) : "—","Of " + String(s.listedProcessCount) + " listed", metric: .processes)
            cards[1].put("Highest CPU",pct(topCPU?.cpuPercent),topCPU?.name ?? "Waiting for scan", metric: .topCPU)
            cards[2].put("Highest memory",bytes(topMem?.residentBytes),topMem?.name ?? "Waiting for scan", metric: .topMemory)
            process.put(s)
        }
    }
}

final class DashboardController: NSWindowController {
    private static let minimumSize = NSSize(width:570,height:430)
    private let screen: DashboardScreen
    private let readNetwork: () -> NetworkSnapshot
    private let networkQueue = DispatchQueue(label:"F1NCH.connection",qos:.utility)
    private var monitoringNetwork = false
    private var transferTimer: Timer?
    private var lastRouteRead: TimeInterval?
    private var closing = false
    private var networkRead: DispatchWorkItem?
    private var refreshAfterRead = false
    private var networkGeneration = 0
    private var latest: SystemSample?
    private var history: [SystemSample] = []
    private var interval: TimeInterval = 10
    private(set) var currentSection: DashboardSection = .overview
    var onSectionChange: ((DashboardSection)->Void)?
    var needsChartHistory: Bool { currentSection != .processes && !screen.detailedNetwork }
    var optionsMenu: NSMenu? {
        get { screen.rail.optionsMenu }
        set { screen.rail.optionsMenu = newValue }
    }

    init(machine: String, readNetwork: @escaping () -> NetworkSnapshot = NetworkSnapshot.read,
         networkProbe: NetworkDiagnosing = NetworkProbe(), networkPasteboard: NSPasteboard = .general,
         speedTester: SpeedTesting = InternetSpeedTest(), speedHistory: SpeedTestHistory = SpeedTestHistory(),
         incomingServices: IncomingServices = IncomingServices()) {
        self.readNetwork = readNetwork
        screen = DashboardScreen(machine:machine,networkProbe:networkProbe,networkPasteboard:networkPasteboard,speedTester:speedTester,speedHistory:speedHistory,incomingServices:incomingServices)
        let w = NSWindow(contentRect:.init(x:0,y:0,width:1140,height:744),styleMask:[.titled,.closable,.miniaturizable,.resizable,.fullSizeContentView],backing:.buffered,defer:false)
        w.title = "F1NCH"; w.titleVisibility = .hidden; w.titlebarAppearsTransparent = true
        w.backgroundColor = PanelInk.page
        w.contentMinSize = Self.minimumSize; w.isReleasedWhenClosed = false
        super.init(window:w)
        w.contentView = screen
        screen.rail.onSelect = { [weak self] section in self?.showSection(section) }
        screen.onRange = { [weak self] in
            guard let self else { return }
            self.updateHistory()
            self.onSectionChange?(self.currentSection)
        }
        screen.onSpeedRunningChange = { [weak self] in self?.networkVisibilityChanged() }
        screen.onRefreshNetwork = { [weak self] in self?.requestNetwork(manual: true) }
        screen.onNetworkPage = { [weak self] in
            guard let self else { return }
            self.networkVisibilityChanged()
            if let latest = self.latest {
                self.screen.update(latest, interval:self.interval)
                self.updateHistory()
            }
            self.onSectionChange?(.network)
        }
        w.center()
        w.setFrameAutosaveName("StudioGaugeDashboard.v2")
        let notifications = NotificationCenter.default
        notifications.addObserver(self, selector:#selector(displayChanged), name:NSWindow.didChangeScreenNotification, object:w)
        notifications.addObserver(self, selector:#selector(displayChanged), name:NSApplication.didChangeScreenParametersNotification, object:nil)
        for note in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification,
                     NSWindow.didDeminiaturizeNotification, NSWindow.didBecomeKeyNotification] {
            notifications.addObserver(self,selector:#selector(networkVisibilityChanged),name:note,object:w)
        }
        for note in [NSApplication.didHideNotification,NSApplication.didUnhideNotification] {
            notifications.addObserver(self,selector:#selector(networkVisibilityChanged),name:note,object:NSApp)
        }
        notifications.addObserver(self,selector:#selector(windowClosing),name:NSWindow.willCloseNotification,object:w)
        displayChanged()
    }

    @objc private func networkVisibilityChanged() {
        guard !closing, screen.detailedNetwork, let w = window else { stopNetwork(); return }
        let visible = w.isVisible && !w.isMiniaturized && !NSApp.isHidden && w.occlusionState.contains(.visible)
        screen.incomingVisible(visible)
        if screen.showingIncoming && !screen.speedIsRunning { stopNetwork(); return }
        // A manual transfer keeps its route check alive until completion or cancellation.
        guard visible || screen.speedIsRunning else { stopNetwork(); return }
        if !monitoringNetwork {
            monitoringNetwork = true
            requestNetwork()
        }
        // Passive details ride the existing sample tick. Only a running
        // measurement needs independent route checks while minimized.
        if screen.speedIsRunning && transferTimer == nil {
            let timer = Timer(timeInterval:10,repeats:true) { [weak self] _ in self?.requestNetwork() }
            timer.tolerance = 1
            transferTimer = timer
            RunLoop.main.add(timer,forMode:.common)
        } else if !screen.speedIsRunning {
            transferTimer?.invalidate()
            transferTimer = nil
        }
    }
    @objc private func windowClosing() {
        closing = true
        screen.stopActiveTests()
        stopNetwork()
    }
    private func stopNetwork() {
        guard monitoringNetwork else { return }
        monitoringNetwork = false
        transferTimer?.invalidate()
        transferTimer = nil
        lastRouteRead = nil
        networkRead?.cancel()
        networkRead = nil
        refreshAfterRead = false
        networkGeneration += 1
        screen.applyNetwork(nil)
    }
    private func requestNetwork(manual: Bool = false) {
        guard monitoringNetwork else { return }
        guard networkRead == nil else {
            // A meter baseline must come from a read started after the click.
            if manual { refreshAfterRead = true }
            return
        }
        lastRouteRead = ProcessInfo.processInfo.systemUptime
        let generation = networkGeneration, reader = readNetwork
        let job = DispatchWorkItem { [weak self] in
            let next = reader()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.networkGeneration == generation, self.monitoringNetwork else { return }
                self.networkRead = nil
                if self.refreshAfterRead {
                    self.refreshAfterRead = false
                    self.requestNetwork()
                    return
                }
                self.screen.applyNetwork(next)
            }
        }
        networkRead = job
        networkQueue.async(execute:job)
    }
    deinit { transferTimer?.invalidate(); networkRead?.cancel() }
    @objc private func displayChanged() {
        guard let display = window?.screen ?? NSScreen.main else { return }
        fit(to:display.visibleFrame)
    }

    func fit(to visibleFrame: NSRect) {
        guard let w = window, !visibleFrame.isEmpty, !w.styleMask.contains(.fullScreen) else { return }
        let available = w.contentRect(forFrameRect:visibleFrame).size
        guard available.width > 0, available.height > 0 else { return }
        let normal = Self.minimumSize
        let minimum = NSSize(width:min(normal.width,available.width),height:min(normal.height,available.height))
        if w.contentMinSize != minimum { w.contentMinSize = minimum }
        let frame = w.frame
        // A window can intersect a reconnected display yet leave its title bar unreachable.
        let titleBar = NSRect(x:frame.minX,y:frame.maxY-24,width:frame.width,height:24)
        let handle = titleBar.intersection(visibleFrame)
        if frame.width <= visibleFrame.width && frame.height <= visibleFrame.height,
           handle.width >= min(160,frame.width), handle.height >= 16 { return }
        let size = NSSize(width:min(frame.width,visibleFrame.width),height:min(frame.height,visibleFrame.height))
        let origin = NSPoint(x:max(visibleFrame.minX,min(frame.minX,visibleFrame.maxX-size.width)),
                             y:max(visibleFrame.minY,min(frame.maxY-size.height,visibleFrame.maxY-size.height)))
        w.setFrame(NSRect(origin:origin,size:size),display:false)
    }
    required init?(coder:NSCoder) { fatalError() }
    func present() {
        closing = false
        let opening = window?.isVisible != true
        showWindow(nil); NSApp.activate(ignoringOtherApps:true); window?.makeKeyAndOrderFront(nil)
        networkVisibilityChanged()
        // No arbitrary chart is selected until the user clicks or tabs into one.
        if opening { window?.makeFirstResponder(nil) }
    }
    func showSection(_ section: DashboardSection) {
        guard currentSection != section else { return }
        window?.makeFirstResponder(nil)
        currentSection = section
        screen.choose(section)
        networkVisibilityChanged()
        if let latest { screen.update(latest,interval:interval); updateHistory() }
        screen.focusPinnedChart()
        onSectionChange?(section)
    }
    func showIncoming() {
        showSection(.network)
        screen.selectIncoming()
    }
    func showSpeedTest() {
        showSection(.network)
        screen.selectSpeedTest()
    }
    var chartDuration: TimeInterval {
        let ranges: [TimeInterval] = [600, 3600, 86400]
        return ranges[max(0,min(ranges.count-1,screen.range.selectedSegment))]
    }
    func releaseChartData() {
        history.removeAll()
        screen.releaseHistory()
    }
    func updateInterval(_ seconds: Double) {
        interval = seconds
        if let latest { screen.update(latest, interval:interval) }
    }
    func updateSensors(_ sample: SystemSample) {
        latest = sample
        screen.cooling.update(sample.detail)
    }
    func stopActiveTests() { screen.stopActiveTests() }
    func findInView() {
        if currentSection == .sensors { screen.cooling.focusSearch() }
        else if screen.showingIncoming { screen.focusIncoming() }
        else { findProcess() }
    }
    func findProcess() {
        showSection(.processes)
        screen.process.focusSearch()
    }
    func refresh(sample: SystemSample, history: [SystemSample], interval: TimeInterval) {
        if monitoringNetwork, !screen.speedIsRunning, let lastRouteRead,
           ProcessInfo.processInfo.systemUptime - lastRouteRead >= 9.9 { requestNetwork() }
        latest = sample
        self.history = needsChartHistory ? history : []
        self.interval = interval
        if self.history.last?.timestamp != sample.timestamp { self.history.append(sample) }
        screen.update(sample,interval:interval)
        updateHistory()
    }
    private func updateHistory() {
        guard needsChartHistory, let latest else { return }
        screen.chart(ScopeTimeline(points:history,end:latest.timestamp,range:chartDuration,interval:interval),
                     sample:latest, interval:interval)
    }
}
