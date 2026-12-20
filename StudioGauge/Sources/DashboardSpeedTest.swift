import AppKit

/// The transfer action stays in one place as a measurement starts or stops.
private final class SpeedActionButton: NSButton {
    private let symbol: String
    private let fill: NSColor
    private var hovering = false { didSet { needsDisplay = true } }

    init(_ label: String, symbol: String, fill: NSColor) {
        self.symbol = symbol
        self.fill = fill
        super.init(frame: .zero)
        title = label
        isBordered = false
        setButtonType(.momentaryPushIn)
        focusRingType = .exterior
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeInKeyWindow, .mouseEnteredAndExited],
                                       owner: self, userInfo: nil))
    }
    required init?(coder: NSCoder) { fatalError() }
    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill() }

    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8)
        (isEnabled ? fill : PanelInk.inset).setFill()
        shape.fill()
        if isEnabled && (hovering || isHighlighted) {
            PanelInk.ink.withAlphaComponent(isHighlighted ? 0.26 : 0.12).setFill()
            shape.fill()
        }
        let text = isEnabled ? PanelInk.paper : PanelInk.muted
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13, weight: .semibold),
                                                  .foregroundColor: text]
        let size = (title as NSString).size(withAttributes: attrs)
        let left = round((bounds.width-size.width-18)/2)
        let config = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold).applying(.init(paletteColors: [text]))
        NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(config)?
            .draw(in: .init(x: left, y: bounds.midY-6, width: 12, height: 12), from: .zero,
                  operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        (title as NSString).draw(at: .init(x: left+18, y: round((bounds.height-size.height)/2)), withAttributes: attrs)
    }
}

private final class SpeedReading: PanelView {
    private let name: NSTextField
    private let reading: NSTextField
    private let icon = NSImageView()
    private let unit: String
    private let large: Bool

    init(_ label: String, symbol: String, color: NSColor, large: Bool = false) {
        self.large = large
        unit = large ? "Mbps" : "ms"
        name = PanelInk.text(large ? label+" · Mbps" : label, size: large ? 13 : 12,
                             weight: large ? .semibold : .medium, tone: large ? color : PanelInk.muted)
        reading = PanelInk.text("—", tone: large ? PanelInk.white : PanelInk.ink)
        super.init(.clear)
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: large ? 14 : 13, weight: .semibold))
        icon.contentTintColor = color
        for v in [icon,name,reading] as [NSView] { addSubview(v) }
        reading.alignment = large ? .left : .right
        setAccessibilityElement(true); setAccessibilityRole(.group); setAccessibilityLabel(label)
    }
    required init?(coder:NSCoder) { fatalError() }
    func set(_ value: Double?) {
        let formatted = value.flatMap { $0.isFinite && $0 >= 0 ? PanelValue.n($0,large ? 2 : 1) : nil }
        let next = formatted ?? "—"
        if reading.stringValue != next { reading.stringValue = next; needsLayout = true }
        setAccessibilityValue(formatted.map { $0+" "+unit } ?? "Unavailable")
    }
    override func layout() {
        super.layout()
        let w = max(1,bounds.width)
        let labelY = large ? 0 : round(bounds.midY-9)
        icon.frame = .init(x: 0, y: labelY, width: 17, height: 18)
        let labelW = large ? max(1,w-22) : 96
        name.frame = .init(x: 21, y: labelY, width: labelW, height: 18)
        let metricW = large ? w : max(1, w-labelW-24)
        let size: CGFloat = large ? 38 : 20
        let font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: .semibold)
        let measured = (reading.stringValue as NSString).size(withAttributes:[.font:font]).width
        let fitted = max(12, min(size, floor(size*(metricW-4)/max(1,measured))))
        reading.font = .monospacedDigitSystemFont(ofSize: fitted, weight: .semibold)
        let line = ceil(fitted*1.25)
        reading.frame = .init(x: w-metricW, y: large ? 18 : floor((bounds.height-line)/2),
                              width: metricW, height: line+1)
    }
}

private final class SpeedStages: NSView {
    var phase: SpeedTestPhase? { didSet { needsDisplay = true } }
    var fraction: Double = 0 { didSet { needsDisplay = true } }
    var finished = false { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect:NSRect) {
        super.draw(dirtyRect)
        let stages: [(SpeedTestPhase,String,NSColor)] = [(.latency,"Idle latency",PanelInk.blue),(.download,"Download",PanelInk.cyan),(.upload,"Upload",PanelInk.amber)]
        let active = phase.flatMap { p in stages.firstIndex { $0.0 == p } } ?? -1
        let gap: CGFloat = 8, col = max(1,(bounds.width-2*gap)/3)
        for (i,s) in stages.enumerated() {
            let x = CGFloat(i)*(col+gap), progress = finished || i < active ? 1 : (i == active ? min(1,max(0,fraction)) : 0)
            PanelInk.grid.setFill(); NSBezierPath(roundedRect:.init(x:x,y:0,width:col,height:3),xRadius:1.5,yRadius:1.5).fill()
            if progress > 0 {
                s.2.setFill(); NSBezierPath(roundedRect:.init(x:x,y:0,width:col*progress,height:3),xRadius:1.5,yRadius:1.5).fill()
            }
            let text = !finished && i == active ? s.1+" "+PanelValue.n(progress*100,0)+"%" : s.1
            PanelInk.field(text,in:.init(x:x,y:6,width:col,height:15),color:i==active ? s.2 : PanelInk.axis,size:11,mono:false,weight:.medium)
        }
    }
}

final class SpeedTestPanel: PanelView {
    private enum State {
        case ready, running(Date), complete(SpeedTestResult), saved(SpeedTestResult), failed(String), stopped(String)
    }
    private let tester: SpeedTesting
    private let pasteboard: NSPasteboard
    private let store: SpeedTestHistory
    private let history = SpeedHistoryPanel()
    private let throughput = PanelView(PanelInk.plot,corners:14)
    private let chart = SpeedChart()
    private let stages = SpeedStages()
    private let divider = PanelView(PanelInk.grid)
    private let down = SpeedReading("Download",symbol:"arrow.down.circle.fill",color:PanelInk.cyan,large:true)
    private let up = SpeedReading("Upload",symbol:"arrow.up.circle.fill",color:PanelInk.amber,large:true)
    private let latency = PanelView(PanelInk.paper,border:true,corners:14)
    private let latencyTitle = PanelInk.text("Latency",size:16,weight:.semibold)
    private let latencyUnit = PanelInk.text("ms",size:12,weight:.medium,tone:PanelInk.muted)
    private let delay = [
        SpeedReading("Idle",symbol:"timer",color:PanelInk.violet),
        SpeedReading("Download load",symbol:"arrow.down.circle.fill",color:PanelInk.accent),
        SpeedReading("Upload load",symbol:"arrow.up.circle.fill",color:PanelInk.warm),
        SpeedReading("Idle jitter",symbol:"waveform.path.ecg",color:PanelInk.violet)
    ]
    private let latencyRules = (0..<4).map { _ in PanelView(PanelInk.rule) }
    private let control = PanelView(PanelInk.paper,border:true,corners:14)
    private let status = PanelInk.text("Ready to test",size:17,weight:.semibold)
    private let message = NSTextField(wrappingLabelWithString:"")
    private let liveInfo = PanelInk.text(size:10.5,tone:PanelInk.axis,mono:true)
    private let start = SpeedActionButton("Start speed test", symbol: "play.fill", fill: PanelInk.accent)
    private let stop = SpeedActionButton("Cancel speed test", symbol: "stop.fill", fill: PanelInk.danger)
    private let copy = NSButton(title:"Copy result",target:nil,action:nil)
    private let showHistory = NSButton(title:"History",target:nil,action:nil)
    private let progress = NSProgressIndicator()
    private var state: State = .ready
    private var online: Bool?
    private var generation = 0
    private var timer: Timer?
    private var announcedRunning = false
    private var saved: [SpeedTestResult] = [] { didSet { history.replace(saved) } }
    private var storageIssue: String?
    private var samples: [SpeedTestProgress] = []
    private var observed: SpeedTestProgress?
    private var liveDown: Double?
    private var liveUp: Double?
    private var liveLatency: [SpeedTestPhase: Double] = [:]
    var onResize: (() -> Void)?
    var onRunningChange: (() -> Void)?
    private static let explanation = "Each test transfers under 250 MB with Cloudflare over HTTPS."
    private var selectedResult: SpeedTestResult? {
        switch state { case .complete(let r), .saved(let r): return r; default: return nil }
    }

    init(tester: SpeedTesting, pasteboard: NSPasteboard, historyStore: SpeedTestHistory) {
        self.tester = tester; self.pasteboard = pasteboard; self.store = historyStore
        super.init(.clear)
        for v in [control,throughput,latency,history] { addSubview(v) }
        for v in [down,up,divider,chart,stages,liveInfo] as [NSView] { throughput.addSubview(v) }
        latency.addSubview(latencyTitle)
        latency.addSubview(latencyUnit)
        latencyUnit.alignment = .right
        for d in delay { latency.addSubview(d) }
        for line in latencyRules { latency.addSubview(line) }
        for v in [status,message,progress,start,stop,copy,showHistory] as [NSView] { control.addSubview(v) }
        liveInfo.alignment = .right; liveInfo.setAccessibilityLabel("Test transfer details")
        message.font = .systemFont(ofSize:12); message.textColor = PanelInk.muted
        message.maximumNumberOfLines = 0; message.lineBreakMode = .byWordWrapping
        progress.style = .spinning; progress.controlSize = .small; progress.isIndeterminate = true; progress.isDisplayedWhenStopped = false
        for button in [start, stop, copy, showHistory] {
            button.target = self
            button.setAccessibilityLabel(button.title)
        }
        for (b, symbol) in [(copy, "doc.on.doc"), (showHistory,"clock.arrow.circlepath")] {
            b.image = NSImage(systemSymbolName:symbol, accessibilityDescription:nil)?
                .withSymbolConfiguration(.init(pointSize:12,weight:.medium))
            b.imagePosition = .imageLeading
            b.bezelStyle = .rounded
        }
        start.action = #selector(runTest); stop.action = #selector(cancelByUser)
        copy.action = #selector(copyResult); showHistory.action = #selector(historyRequested)
        start.toolTip = "Use three parallel HTTPS connections per direction to speed.cloudflare.com. "+Self.explanation
        copy.toolTip = "Copy this measurement as JSON."
        showHistory.toolTip = "Browse the last "+String(SpeedTestHistory.limit)+" completed tests on this Mac."
        chart.onSelect = { [weak self] date in
            guard let self, !self.isRunning, let row = self.saved.first(where: { $0.finishedAt == date }) else { return }
            self.state = .saved(row)
            self.render()
        }
        latency.toolTip = "Idle and loaded latency come from HTTP probes. Idle jitter is the average absolute change between successive idle probes."
        history.onPick = { [weak self] result in
            guard let self, !self.isRunning else { return }
            self.state = .saved(result); self.render()
        }
        history.onInspect = { [weak self] in guard let self else { return }; self.scrollToVisible(self.control.frame) }
        render()
    }
    required init?(coder:NSCoder) { fatalError() }
    func open() {
        do {
            saved = try store.load(); storageIssue = nil
            switch state {
            case .ready: if let newest = saved.first { state = .saved(newest) }
            case .saved(let old) where !saved.contains(where:{$0.finishedAt == old.finishedAt}):
                state = saved.first.map(State.saved) ?? .ready
            default: break
            }
        } catch { storageIssue = "Could not read test history. "+error.localizedDescription }
        render()
    }
    func connection(_ snapshot: NetworkSnapshot?, changed: Bool) {
        let value = snapshot.map { $0.connectionType != .offline }
        if changed && isRunning { cancel(snapshot == nil ? "Network monitoring paused." : "The connection changed during measurement.") }
        if value != online { online = value; render() }
    }
    func leave() { if isRunning { cancel("The active measurement stopped when this view closed.") } }
    var isRunning: Bool { if case .running = state { return true }; return false }
    private func cancel(_ reason: String) {
        guard isRunning else { return }
        generation += 1; state = .stopped(reason); tester.cancel(); render()
    }
    @objc private func cancelByUser() { cancel("You cancelled the measurement.") }
    @objc private func historyRequested() {
        layoutSubtreeIfNeeded()
        scrollToVisible(history.frame)
        history.focusTable()
    }
    @objc private func runTest() {
        guard online == true, !isRunning else { return }
        generation += 1
        let job = generation
        observed = nil; samples.removeAll(keepingCapacity:true)
        liveDown = nil; liveUp = nil; liveLatency.removeAll()
        state = .running(Date()); render()
        tester.start(progress:{ [weak self] event in
            guard let self, self.generation == job, self.isRunning else { return }
            self.updateProgress(event)
        },completion:{ [weak self] outcome in
            guard let self, self.generation == job, self.isRunning else { return }
            switch outcome {
            case let .success(result):
                self.state = .complete(result)
                do { self.saved = try self.store.record(result); self.storageIssue = nil }
                catch { self.storageIssue = "The test finished, but its result could not be saved. "+error.localizedDescription }
            case let .failure(error): self.state = .failed(error.localizedDescription)
            }
            self.render()
        })
    }
    private func updateProgress(_ event: SpeedTestProgress) {
        guard event.elapsed.isFinite, event.elapsed >= 0, event.phaseFraction.isFinite else { return }
        observed = event
        if let value = event.mbps, value.isFinite, value >= 0 {
            if event.phase == .download { liveDown = value }
            if event.phase == .upload { liveUp = value }
        }
        if let ms = event.latencyMS, ms.isFinite, ms >= 0 { liveLatency[event.phase] = ms }
        if event.mbps != nil || event.latencyMS != nil {
            if let last = samples.last, last.phase == event.phase, last.elapsed == event.elapsed {
                samples[samples.count-1] = SpeedTestProgress(phase:event.phase,elapsed:event.elapsed,phaseFraction:event.phaseFraction,
                    mbps:event.mbps ?? last.mbps,latencyMS:event.latencyMS ?? last.latencyMS,receivedBytes:event.receivedBytes,sentBytes:event.sentBytes)
            } else { samples.append(event) }
        }
        elapsedStatus(); refreshMetrics()
    }
    @objc private func copyResult() {
        guard let result = selectedResult else { return }
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601; encoder.outputFormatting = [.prettyPrinted,.sortedKeys]
        guard let data = try? encoder.encode(result), let text = String(data:data,encoding:.utf8) else { return }
        pasteboard.clearContents()
        copy.title = pasteboard.setString(text,forType:.string) ? "Result copied" : "Copy failed"
    }
    private func elapsedStatus() {
        guard case let .running(since) = state else { return }
        let label: String
        switch observed?.phase { case .latency: label = "Measuring latency"; case .download: label = "Testing download"; case .upload: label = "Testing upload"; case nil: label = "Connecting" }
        let elapsed = max(0, observed?.elapsed ?? 0, -since.timeIntervalSinceNow)
        status.stringValue = label+" · "+PanelValue.n(floor(elapsed),0)+" s"
    }
    private func refreshMetrics() {
        let r = selectedResult
        let showTrace: Bool
        if case .saved = state { showTrace = false }
        else { showTrace = isRunning || !samples.isEmpty }
        let partial = r == nil && showTrace
        down.set(r?.downloadMbps ?? (partial ? liveDown : nil)); up.set(r?.uploadMbps ?? (partial ? liveUp : nil))
        delay[0].set(r?.idleLatencyMS ?? (partial ? liveLatency[.latency] : nil))
        delay[1].set(r?.downloadLatencyMS ?? (partial ? liveLatency[.download] : nil))
        delay[2].set(r?.uploadLatencyMS ?? (partial ? liveLatency[.upload] : nil))
        let idleSamples = partial ? samples.compactMap { $0.phase == .latency ? $0.latencyMS : nil } : []
        delay[3].set(r?.idleJitterMS ?? (partial ? SpeedTestStatistics.jitter(idleSamples) : nil))
        stages.isHidden = !showTrace && !saved.isEmpty
        stages.phase = showTrace ? observed?.phase : nil
        stages.finished = r != nil
        stages.fraction = showTrace ? (observed?.phaseFraction ?? 0) : 0
        if showTrace {
            chart.measured(samples,phase:observed?.phase,elapsed:observed?.elapsed ?? 0,partial:!isRunning)
        } else {
            var records = saved
            if let r, !records.contains(where:{ $0.finishedAt == r.finishedAt }) {
                records.append(r); records.sort { $0.finishedAt > $1.finishedAt }
            }
            chart.completed(records,selected:r?.finishedAt,online:online == true)
        }
        let received = r?.receivedBytes ?? (partial ? observed?.receivedBytes : nil)
        let sent = r?.sentBytes ?? (partial ? observed?.sentBytes : nil)
        let data = [(received,"received"),(sent,"sent")].compactMap { bytes, label -> String? in
            guard let bytes, bytes >= 0 else { return nil }
            return PanelValue.bytes(UInt64(bytes))+" "+label
        }.joined(separator:" · ")
        liveInfo.stringValue = data
        liveInfo.toolTip = data
    }
    private func render() {
        let r = selectedResult
        var info = Self.explanation
        status.textColor = PanelInk.ink
        switch state {
        case .ready: status.stringValue = online == false ? "Offline" : (online == nil ? "Checking connection…" : "Ready to test")
        case .running:
            elapsedStatus()
            info = "Cloudflare · Under 250 MB. You can minimize F1NCH while testing."
        case .complete: status.textColor = PanelInk.accent; status.stringValue = "Test complete"
        case .saved: status.stringValue = "Saved test"
        case .failed(let reason): status.textColor = PanelInk.danger; status.stringValue = "Test failed"; info = reason+" "+Self.explanation
        case .stopped(let reason): status.textColor = PanelInk.warm; status.stringValue = "Test stopped"; info = reason+" "+Self.explanation
        }
        if let r {
            let endpoint = r.endpoint ?? SpeedHistoryPanel.provider(r)
            info = ([SpeedHistoryPanel.stamp(r.finishedAt),endpoint,r.interfaceName].compactMap{$0}.joined(separator:" · "))+"\n"+Self.explanation
        }
        if online == false {
            if r == nil && !isRunning { info = info.replacingOccurrences(of: Self.explanation, with: "") }
            info += " Connect to a network to start a test."
        }
        info = info.trimmingCharacters(in: .whitespacesAndNewlines)
        if message.stringValue != info { message.stringValue = info }
        let responder = window?.firstResponder
        start.isEnabled = online == true; start.isHidden = isRunning; stop.isHidden = !isRunning
        if isRunning && (responder === chart || responder === start) {
            window?.makeFirstResponder(stop)
        } else if !isRunning && responder === stop {
            window?.makeFirstResponder(start.isEnabled ? start : showHistory)
        }
        copy.isHidden = r == nil; copy.title = "Copy result"
        if isRunning {
            progress.startAnimation(nil)
            if timer == nil {
                let clock = Timer(timeInterval:1,repeats:true) { [weak self] _ in self?.elapsedStatus() }
                timer = clock; RunLoop.main.add(clock,forMode:.common)
            }
        } else { timer?.invalidate(); timer = nil; progress.stopAnimation(nil) }
        refreshMetrics()
        history.display(selected:r?.finishedAt,running:isRunning,problem:storageIssue)
        needsLayout = true; onResize?()
        if announcedRunning != isRunning { announcedRunning = isRunning; onRunningChange?() }
    }
    func height(at width: CGFloat, place: Bool = false) -> CGFloat {
        let pad: CGFloat = 16, inner = max(1,width-2*pad), gap: CGFloat = 12
        let sameLine = width >= 638
        let infoH = max(18,ceil(message.cell?.cellSize(forBounds:.init(x:0,y:0,width:inner,height:100_000)).height ?? 30))
        let controlH = (sameLine ? 51 : 87)+infoH
        let heroY = controlH+gap, heroH: CGFloat = 246
        let sideBySide = width >= 742
        let delayW = sideBySide ? min(292,max(244,floor(width*0.30))) : width
        let heroW = sideBySide ? width-delayW-gap : width
        let delayY = sideBySide ? heroY : heroY+heroH+gap
        let delayH: CGFloat = sideBySide ? heroH : 136
        let historyY = delayY+delayH+gap, historyH = history.height(at:width)
        if place {
            control.frame = .init(x:0,y:0,width:width,height:controlH)
            let actionY = sameLine ? 9 : controlH-39
            let actionX = width-pad-148
            start.frame = .init(x:actionX,y:actionY,width:150,height:29)
            stop.frame = .init(x:actionX-8,y:actionY,width:158,height:29)
            copy.frame = .init(x:actionX-134,y:actionY,width:128,height:29)
            let historyX = sameLine ? (copy.isHidden ? actionX-116 : copy.frame.minX-108) : pad-2
            showHistory.frame = .init(x:historyX,y:actionY,width:102,height:29)
            let titleLeft = isRunning ? pad+22 : pad
            status.frame = .init(x:titleLeft,y:12,width:max(1,(sameLine ? historyX : width-pad)-titleLeft-4),height:23)
            progress.frame = .init(x:pad,y:15,width:16,height:16)
            message.frame = .init(x:pad,y:39,width:inner,height:infoH)

            throughput.frame = .init(x:0,y:heroY,width:heroW,height:heroH)
            let chartW = max(1,heroW-2*pad)
            inColumns([down,up],rect:.init(x:pad,y:14,width:chartW,height:68),gap:36)
            divider.frame = .init(x:floor(heroW/2),y:16,width:1,height:56)
            chart.frame = .init(x:pad,y:87,width:chartW,height:stages.isHidden ? 145 : 113)
            let infoW = max(1,chartW-156)
            liveInfo.frame = .init(x:heroW-pad-infoW,y:87,width:infoW,height:16)
            stages.frame = .init(x:pad,y:209,width:chartW,height:25)

            latency.frame = .init(x:width-delayW,y:delayY,width:delayW,height:delayH)
            latencyTitle.frame = .init(x:pad,y:13,width:delayW-2*pad-40,height:22)
            latencyUnit.frame = .init(x:delayW-pad-40,y:16,width:40,height:18)
            let cols = sideBySide ? 1 : 2
            let colW = floor((delayW-2*pad-(sideBySide ? 0 : 24))/CGFloat(cols))
            let rowH = floor((delayH-52)/CGFloat(4/cols))
            for i in delay.indices {
                let x = pad+CGFloat(i%cols)*(colW+24)
                let y = 43+CGFloat(i/cols)*rowH
                latencyRules[i].frame = .init(x:x,y:y,width:colW,height:1)
                delay[i].frame = .init(x:x,y:y,width:colW,height:rowH)
            }
            history.frame = .init(x:0,y:historyY,width:width,height:historyH)
        }
        return historyY+historyH
    }
    override func layout() { super.layout(); _ = height(at:bounds.width,place:true) }
    deinit { timer?.invalidate() }
}
