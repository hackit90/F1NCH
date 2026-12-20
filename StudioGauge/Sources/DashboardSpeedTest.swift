import AppKit

private final class SpeedReading: PanelView {
    private let name: NSTextField
    private let reading: NSTextField
    private let dot: PanelView
    private let unit: String
    private let large: Bool
    init(_ label: String, unit: String, color: NSColor, large: Bool) {
        self.large = large; self.unit = unit
        name = PanelInk.text(label+" · "+unit,size:large ? 12 : 11,weight:.medium,tone:large ? PanelInk.axis : PanelInk.muted)
        reading = PanelInk.text("—",size:large ? 37 : 23,weight:.medium,tone:large ? PanelInk.white : PanelInk.ink,mono:true)
        dot = PanelView(color,corners:3)
        super.init(.clear)
        for v in [dot,name,reading] as [NSView] { addSubview(v) }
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
        dot.frame = .init(x:0,y:6,width:6,height:6)
        name.frame = .init(x:10,y:0,width:max(1,w-10),height:18)
        reading.font = PanelInk.fittedFont(reading.stringValue,width:w-3,size:large ? 37 : 23,minimum:15,mono:true)
        reading.frame = .init(x:0,y:17,width:w,height:large ? 46 : 30)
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
            PanelInk.field(text,in:.init(x:x,y:6,width:col,height:15),color:i==active ? s.2 : PanelInk.axis,size:10,mono:false)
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
    private let throughput = PanelView(PanelInk.plot,corners:10)
    private let chart = SpeedChart()
    private let stages = SpeedStages()
    private let down = SpeedReading("Download",unit:"Mbps",color:PanelInk.cyan,large:true)
    private let up = SpeedReading("Upload",unit:"Mbps",color:PanelInk.amber,large:true)
    private let latency = PanelView(PanelInk.paper,border:true,corners:8)
    private let delay = [
        SpeedReading("Idle",unit:"ms",color:PanelInk.rgb(0x677994),large:false),
        SpeedReading("Download load",unit:"ms",color:PanelInk.rgb(0x087C91),large:false),
        SpeedReading("Upload load",unit:"ms",color:PanelInk.orangeInk,large:false),
        SpeedReading("Idle jitter",unit:"ms",color:PanelInk.rgb(0x806AC2),large:false)
    ]
    private let control = PanelView(PanelInk.paper,border:true,corners:8)
    private let status = PanelInk.text("Ready to test",size:17,weight:.semibold)
    private let message = NSTextField(wrappingLabelWithString:"")
    private let liveInfo = PanelInk.text(size:10.5,tone:PanelInk.axis,mono:true)
    private let start = NSButton(title:"Start speed test",target:nil,action:nil)
    private let stop = NSButton(title:"Cancel speed test",target:nil,action:nil)
    private let copy = NSButton(title:"Copy result",target:nil,action:nil)
    private let showHistory = NSButton(title:"History",target:nil,action:nil)
    private let progress = NSProgressIndicator()
    private var state: State = .ready
    private var online: Bool?
    private var generation = 0
    private var timer: Timer?
    private var announcedRunning = false
    private var saved: [SpeedTestResult] = []
    private var storageIssue: String?
    private var samples: [SpeedTestProgress] = []
    private var observed: SpeedTestProgress?
    private var traceDate: Date?
    private var liveDown: Double?
    private var liveUp: Double?
    private var liveLatency: [SpeedTestPhase: Double] = [:]
    var onResize: (() -> Void)?
    var onRunningChange: (() -> Void)?
    private static let explanation = "Three parallel HTTPS transfers per direction to speed.cloudflare.com. Total test payload stays below 250 MB."
    private var selectedResult: SpeedTestResult? {
        switch state { case .complete(let r), .saved(let r): return r; default: return nil }
    }

    init(tester: SpeedTesting, pasteboard: NSPasteboard, historyStore: SpeedTestHistory) {
        self.tester = tester; self.pasteboard = pasteboard; self.store = historyStore
        super.init(.clear)
        for v in [control,throughput,latency,history] { addSubview(v) }
        for v in [down,up,chart,stages,liveInfo] as [NSView] { throughput.addSubview(v) }
        for d in delay { latency.addSubview(d) }
        for v in [status,message,progress,start,stop,copy,showHistory] as [NSView] { control.addSubview(v) }
        status.font = PanelInk.displayFont(size:18)
        liveInfo.alignment = .right; liveInfo.setAccessibilityLabel("Test transfer details")
        message.font = .systemFont(ofSize:12); message.textColor = PanelInk.muted
        message.maximumNumberOfLines = 0; message.lineBreakMode = .byWordWrapping
        progress.style = .spinning; progress.controlSize = .small; progress.isIndeterminate = true; progress.isDisplayedWhenStopped = false
        for b in [start,stop,copy,showHistory] {
            b.bezelStyle = .rounded; b.target = self; b.setAccessibilityLabel(b.title)
        }
        start.action = #selector(runTest); stop.action = #selector(cancelByUser)
        copy.action = #selector(copyResult); showHistory.action = #selector(historyRequested)
        showHistory.image = NSImage(systemSymbolName:"clock.arrow.circlepath",accessibilityDescription:nil)
        showHistory.imagePosition = .imageLeading
        start.contentTintColor = PanelInk.rgb(0x006D82)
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
        observed = nil; samples.removeAll(keepingCapacity:true); traceDate = nil
        liveDown = nil; liveUp = nil; liveLatency.removeAll()
        state = .running(Date()); render()
        tester.start(progress:{ [weak self] event in
            guard let self, self.generation == job, self.isRunning else { return }
            self.updateProgress(event)
        },completion:{ [weak self] outcome in
            guard let self, self.generation == job, self.isRunning else { return }
            switch outcome {
            case let .success(result):
                self.traceDate = result.finishedAt; self.state = .complete(result)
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
        status.stringValue = label+" · "+String(max(0,Int(-since.timeIntervalSinceNow)))+" s"
    }
    private func refreshMetrics() {
        let r = selectedResult
        let showTrace = r.map { $0.finishedAt == traceDate && !samples.isEmpty } ?? (isRunning || !samples.isEmpty)
        let partial = r == nil && showTrace
        down.set(r?.downloadMbps ?? (partial ? liveDown : nil)); up.set(r?.uploadMbps ?? (partial ? liveUp : nil))
        delay[0].set(r?.idleLatencyMS ?? (partial ? liveLatency[.latency] : nil))
        delay[1].set(r?.downloadLatencyMS ?? (partial ? liveLatency[.download] : nil))
        delay[2].set(r?.uploadLatencyMS ?? (partial ? liveLatency[.upload] : nil))
        let idleSamples = partial ? samples.compactMap { $0.phase == .latency ? $0.latencyMS : nil } : []
        delay[3].set(r?.idleJitterMS ?? (partial ? SpeedTestStatistics.jitter(idleSamples) : nil))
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
            chart.completed(records,selected:r?.finishedAt)
        }
        let received = r?.receivedBytes ?? (partial ? observed?.receivedBytes : nil)
        let sent = r?.sentBytes ?? (partial ? observed?.sentBytes : nil)
        let data = [(received,"received"),(sent,"sent")].compactMap { bytes, label -> String? in
            guard let bytes, bytes >= 0 else { return nil }
            return PanelValue.bytes(UInt64(bytes))+" "+label
        }.joined(separator:" · ")
        liveInfo.stringValue = data
    }
    private func render() {
        let r = selectedResult
        var info = Self.explanation
        switch state {
        case .ready: status.stringValue = online == false ? "Offline" : (online == nil ? "Checking connection…" : "Ready to test")
        case .running:
            elapsedStatus()
            info = "Cloudflare · speed.cloudflare.com · Less than 250 MB of payload. You can minimize Fluxfinch while testing."
        case .complete: status.stringValue = "Test complete"
        case .saved: status.stringValue = "Saved test"
        case .failed(let reason): status.stringValue = "Test failed"; info = reason+" "+Self.explanation
        case .stopped(let reason): status.stringValue = "Test stopped"; info = reason+" "+Self.explanation
        }
        if let r {
            let endpoint = r.endpoint ?? SpeedHistoryPanel.provider(r)
            info = ([SpeedHistoryPanel.stamp(r.finishedAt),endpoint,r.interfaceName].compactMap{$0}.joined(separator:" · "))+"\n"+Self.explanation
        }
        if online == false { info += " Connect to a network to start a test." }
        message.stringValue = info
        start.isEnabled = online == true; start.isHidden = isRunning; stop.isHidden = !isRunning
        copy.isHidden = r == nil; copy.title = "Copy result"
        if isRunning {
            progress.startAnimation(nil)
            if timer == nil {
                let clock = Timer(timeInterval:1,repeats:true) { [weak self] _ in self?.elapsedStatus() }
                timer = clock; RunLoop.main.add(clock,forMode:.common)
            }
        } else { timer?.invalidate(); timer = nil; progress.stopAnimation(nil) }
        refreshMetrics()
        history.display(saved,selected:r?.finishedAt,running:isRunning,problem:storageIssue)
        needsLayout = true; onResize?()
        if announcedRunning != isRunning { announcedRunning = isRunning; onRunningChange?() }
    }
    func height(at width: CGFloat, place: Bool = false) -> CGFloat {
        let pad: CGFloat = 14, inner = max(1,width-2*pad), gap: CGFloat = 10
        let wide = width >= 635
        let infoH = max(18,ceil(message.cell?.cellSize(forBounds:.init(x:0,y:0,width:inner,height:100_000)).height ?? 30))
        let controlH = wide ? 50+infoH : 79+infoH
        let heroY = controlH+gap, heroH: CGFloat = 226
        let delayY = heroY+heroH+gap, delayH: CGFloat = 68
        let historyY = delayY+delayH+gap, historyH = history.height(at:width)
        if place {
            control.frame = .init(x:0,y:0,width:width,height:controlH)
            let actionY = wide ? 7 : controlH-35
            let mainX = wide ? width-(copy.isHidden ? 245 : 348) : pad-2
            let titleLeft = isRunning ? pad+22 : pad
            status.frame = .init(x:titleLeft,y:10,width:max(1,(wide ? mainX : width-pad)-titleLeft-4),height:23)
            progress.frame = .init(x:pad,y:14,width:16,height:16)
            message.frame = .init(x:pad,y:38,width:inner,height:infoH)
            start.frame = .init(x:mainX,y:actionY,width:122,height:27)
            stop.frame = .init(x:mainX,y:actionY,width:134,height:27)
            copy.frame = .init(x:mainX+125,y:actionY,width:104,height:27)
            showHistory.frame = .init(x:width-109,y:actionY,width:98,height:27)
            throughput.frame = .init(x:0,y:heroY,width:width,height:heroH)
            inColumns([down,up],rect:.init(x:pad+2,y:9,width:inner-4,height:63),gap:18)
            chart.frame = .init(x:pad,y:77,width:inner,height:112)
            liveInfo.frame = .init(x:pad+max(125,inner*0.39),y:77,width:max(1,inner-max(125,inner*0.39)),height:16)
            stages.frame = .init(x:pad,y:194,width:inner,height:25)
            latency.frame = .init(x:0,y:delayY,width:width,height:delayH)
            inColumns(delay,rect:.init(x:pad,y:10,width:inner,height:48),gap:7)
            history.frame = .init(x:0,y:historyY,width:width,height:historyH)
        }
        return historyY+historyH
    }
    override func layout() { super.layout(); _ = height(at:bounds.width,place:true) }
    deinit { timer?.invalidate() }
}
