import AppKit
import UniformTypeIdentifiers

struct IncomingServices {
    var read: () throws -> IncomingSnapshot = IncomingSnapshot.read
    var firewall = AppFirewall()
    var canQuit: (FirewallApp, IncomingSocket) -> Bool = { runningApp($0,$1) != nil }
    var quit: (FirewallApp, IncomingSocket) -> Bool = { runningApp($0,$1)?.terminate() ?? false }

    private static func runningApp(_ app: FirewallApp, _ socket: IncomingSocket) -> NSRunningApplication? {
        guard let running = NSRunningApplication(processIdentifier:socket.pid),
              socket.pid != getpid(), running.activationPolicy == .regular, !running.isTerminated,
              running.bundleIdentifier == app.identifier, running.executableURL?.resolvingSymlinksInPath().path == app.executable,
              let start = socket.startedAt, let launched = running.launchDate,
              abs(launched.timeIntervalSince1970 - Double(start)/1_000_000) < 5 else { return nil }
        return running
    }
}

private extension IncomingSocket {
    var local: String {
        if localAddress == "0.0.0.0" { return "Any IPv4 · \(localPort)" }
        if localAddress == "::" { return "Any IPv6 · \(localPort)" }
        return endpoint(localAddress,localPort)
    }
    var peer: String {
        guard let address = remoteAddress, let port = remotePort else { return "—" }
        return endpoint(address,port)
    }
    func endpoint(_ address: String, _ port: Int) -> String {
        address.contains(":") ? "[\(address)]:\(port)" : "\(address):\(port)"
    }
    var detail: String { "\(process) · PID \(pid) · \(local)" + (isListener ? "" : " · Peer \(peer)") }
}

final class IncomingPanel: PanelView, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    private let services: IncomingServices
    private let queue = DispatchQueue(label:"F1NCH.incoming",qos:.utility)
    private let heading = PanelInk.text("Incoming TCP",size:17,weight:.semibold)
    private let summary = PanelInk.text(size:12,tone:PanelInk.muted)
    private let monitorLabel = PanelInk.text("Monitor",size:13,weight:.medium)
    private let toggle = NSSwitch()
    private let kind = PanelSelector(["Listening","Likely inbound"],label:"Socket type")
    private let loopback = NSButton(checkboxWithTitle:"Include localhost",target:nil,action:nil)
    private let search = NSSearchField()
    private let table = TelemetryTable(label:"Incoming TCP sockets",height:30)
    private let scroll = NSScrollView()
    private let empty = PanelInk.text(size:14,weight:.medium)
    private let helper = NSTextField(wrappingLabelWithString:"")
    private let detail = NSTextField(wrappingLabelWithString:"")
    private let rule = PanelView(PanelInk.rule)
    private let status = PanelInk.text(size:14,weight:.semibold)
    private let settings = NSButton(title:"Firewall Settings…",target:nil,action:nil)
    private let context = NSTextField(wrappingLabelWithString:"")
    private let block = NSButton(title:"Block App…",target:nil,action:nil)
    private let undo = NSButton(title:"Undo Block…",target:nil,action:nil)
    private let quit = NSButton(title:"Quit App…",target:nil,action:nil)

    private var timer: Timer?
    private var visible = false
    private var generation = 0
    private var pending = false
    private var latest: IncomingSnapshot?
    private var failed = false
    private var seen = [IncomingSocket:Date]()
    private var baseline: Set<IncomingSocket>?
    private var rows = [IncomingSocket]()
    private var state = FirewallState(mode:.unknown)
    private var nextStateRead = Date.distantPast
    private var changes = [FirewallChange]()
    private var busy = false
    private var selected: IncomingSocket? { rows.indices.contains(table.selectedRow) ? rows[table.selectedRow] : nil }

    init(services: IncomingServices) {
        self.services = services
        super.init(PanelInk.paper,border:true,corners:14)
        for field in [context,helper] {
            field.font = .systemFont(ofSize:12)
            field.textColor = PanelInk.muted
        }
        detail.font = .systemFont(ofSize:12,weight:.medium)
        detail.textColor = PanelInk.ink
        detail.isSelectable = true
        helper.alignment = .center
        kind.setToolTip("Connections matched to a listening port in the same process. Direction is inferred.",forSegment:1)
        kind.setAccessibilityHelp("Likely inbound connections share a local port and process with a listener. Short sessions can be missed.")
        empty.alignment = .center
        toggle.setAccessibilityLabel("Monitor incoming TCP")
        toggle.toolTip = "Read visible TCP sockets every two seconds while this view is visible. Turning it off clears this list."
        toggle.setAccessibilityHelp(toggle.toolTip)
        toggle.target = self; toggle.action = #selector(monitorChanged)
        kind.target = self; kind.action = #selector(filterChanged)
        loopback.target = self; loopback.action = #selector(filterChanged)
        search.placeholderString = "Process, PID, IP or port"
        search.setAccessibilityLabel("Filter incoming connections")
        search.delegate = self
        for (button, action) in [(settings,#selector(openSettings)),(block,#selector(blockApp)),
                                 (undo,#selector(undoBlock)),(quit,#selector(quitApp))] {
            button.bezelStyle = .rounded
            button.target = self; button.action = action
        }
        table.dataSource = self; table.delegate = self
        for (id,title,width) in [("process","Process",164),("pid","PID",64),("local","Local address",172),
                                 ("peer","Remote address",174),("time","First seen",84)] {
            let column = NSTableColumn(identifier:.init(id))
            column.title = title; column.width = CGFloat(width); column.minWidth = 70
            column.resizingMask = id == "process" ? .autoresizingMask : []
            table.addTableColumn(column)
        }
        table.attach(to:scroll)
        for view in [heading,summary,monitorLabel,toggle,kind,loopback,search,scroll,empty,helper,
                     detail,rule,status,settings,context,block,undo,quit] as [NSView] { addSubview(view) }
        updateRows()
    }
    required init?(coder:NSCoder) { fatalError() }
    deinit { timer?.invalidate() }
    func focusSearch() {
        if search.isEnabled { window?.makeFirstResponder(search); search.currentEditor()?.selectAll(nil) }
        else { window?.makeFirstResponder(toggle) }
    }

    func setVisible(_ value: Bool) {
        guard value != visible else { return }
        visible = value
        restart()
    }
    func stop() {
        visible = false
        toggle.state = .off
        restart()
    }
    @objc private func monitorChanged() { restart() }

    private func restart() {
        generation += 1
        timer?.invalidate(); timer = nil
        pending = false
        latest = nil; failed = false; seen.removeAll(); baseline = nil
        if toggle.state == .off {
            search.stringValue = ""
            loopback.state = .off
            kind.selectedSegment = 0
        }
        nextStateRead = .distantPast
        updateRows()
        guard visible else { return }
        poll()
        let timer = Timer(timeInterval:2,repeats:true) { [weak self] _ in self?.poll() }
        timer.tolerance = 0.25
        RunLoop.main.add(timer,forMode:.common)
        self.timer = timer
    }

    private func poll() {
        let monitor = toggle.state == .on, refresh = Date() >= nextStateRead
        guard visible, !pending, !busy, monitor || refresh else { return }
        pending = true
        let epoch = generation, services = self.services
        queue.async { [weak self] in
            let snapshot = monitor ? try? services.read() : nil
            let firewall = refresh ? services.firewall.read() : nil
            DispatchQueue.main.async {
                guard let self, self.generation == epoch else { return }
                self.pending = false
                if let firewall {
                    self.record(firewall)
                    self.nextStateRead = Date().addingTimeInterval(10)
                }
                self.failed = monitor && snapshot == nil
                self.latest = snapshot
                var first = [IncomingSocket:Date]()
                if let snapshot {
                    // Drop closed sockets even from the baseline. A reappearing
                    // endpoint is new, including after a process restarts.
                    let live = Set(snapshot.sockets)
                    self.baseline = self.baseline?.intersection(live) ?? live
                    for item in snapshot.sockets { first[item] = self.seen[item] ?? snapshot.sampledAt }
                }
                self.seen = first
                self.updateRows()
            }
        }
    }

    private func record(_ firewall: FirewallState) {
        state = firewall
        guard firewall.mode == .on, let rules = firewall.rules else { return }
        changes.removeAll { rules[$0.app.path] != .blocked }
    }

    func controlTextDidChange(_ notification: Notification) { filterChanged() }
    @objc private func filterChanged() { updateRows() }
    private func updateRows() {
        let monitor = toggle.state == .on, listeners = kind.selectedSegment == 0
        let sockets = (latest?.sockets ?? []).filter { loopback.state == .on || !$0.isLoopback }
        let count = sockets.filter(\.isListener).count
        let term = search.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
        let matches = sockets.filter { $0.isListener == listeners && (term.isEmpty || $0.detail.localizedCaseInsensitiveContains(term)) }
        let next = matches.sorted { (seen[$0] ?? .distantPast) > (seen[$1] ?? .distantPast) }
        if rows != next {
            let old = selected
            rows = next
            table.reloadData()
            if let old, let index = rows.firstIndex(of:old) {
                table.selectRowIndexes(IndexSet(integer:index),byExtendingSelection:false)
            } else { table.deselectAll(nil) }
        }
        kind.setLabel(monitor ? "Listening  \(count)" : "Listening",forSegment:0)
        kind.setLabel(monitor ? "Likely inbound  \(sockets.count-count)" : "Likely inbound",forSegment:1)
        for control in [kind,loopback,search] as [NSControl] { control.isEnabled = monitor }
        let newCount = sockets.filter { baseline?.contains($0) == false }.count
        let activity = newCount == 0 ? "Checks visible TCP sockets every 2 s." : "\(newCount) new since monitoring began."
        summary.stringValue = monitor ? activity + " Short sessions may be missed." : "Monitoring is off. No socket history is saved."
        summary.toolTip = "New marks active sockets first seen after the initial check. Leaving this view clears the list."
        empty.isHidden = !rows.isEmpty
        helper.isHidden = !rows.isEmpty
        if !monitor {
            empty.stringValue = "Turn on Monitor to see local activity"
            helper.stringValue = "View listening ports and likely incoming connections. Monitoring pauses when you leave this view."
        } else if failed {
            empty.stringValue = "Can’t read TCP sockets"
            helper.stringValue = "F1NCH will try again in two seconds."
        } else if latest == nil {
            empty.stringValue = "Reading visible sockets…"; helper.stringValue = ""
        } else {
            empty.stringValue = !term.isEmpty ? "No matches" : (listeners ? "No visible listeners" : "No likely inbound connections")
            helper.stringValue = !term.isEmpty ? "Try another process, address or port." :
                (loopback.state == .off ? "Include localhost to see traffic within this Mac." : "macOS limits which processes are visible.")
        }
        updateActions()
        needsLayout = true
    }

    private func updateActions() {
        let socket = selected
        let app = socket?.executable.flatMap(services.firewall.resolve)
        let valid = app != nil && socket?.startedAt != nil && socket?.pid != getpid()
        let editable = state.mode == .on && state.rules != nil && !busy
        let blocked = app.map { state.rules?[$0.path] == .blocked } ?? false
        let conflict = app.map { state.rules?[$0.executable] != nil } ?? false
        block.isEnabled = editable && !blocked && !conflict && (socket == nil || valid)
        block.title = blocked ? "Blocked" : (socket == nil ? "Block an App…" : "Block App…")
        block.toolTip = "Block new incoming connections for an installed app on this Mac."
        undo.isHidden = changes.isEmpty
        undo.isEnabled = editable
        undo.toolTip = changes.count > 1 ? "Choose a rule to restore" : changes.last.map { "Restore the previous rule for " + $0.app.name }
        quit.isHidden = socket == nil
        if valid, let app, let socket { quit.isEnabled = !busy && services.canQuit(app,socket) }
        else { quit.isEnabled = false }
        quit.toolTip = "Ask the entire app to quit, including all its windows and connections."
        let listeners = kind.selectedSegment == 0
        let information: String
        if let socket {
            let first = seen[socket].map { PanelValue.clock.string(from:$0) } ?? "—"
            let observed = "PID \(socket.pid) · First seen \(first)"
            let label = listeners ? "Listening" : "Likely inbound · Matches a listener"
            let endpoints = socket.local + (listeners ? "" : "   ←   " + socket.peer)
            information = "\(label) · \(observed)\n\(endpoints)"
        } else {
            information = listeners ? "A listening port may still be unreachable from the network."
                : "Direction is inferred from a matching listener in the same process. Some sessions may be missing."
        }
        if detail.stringValue != information { detail.stringValue = information }
        detail.toolTip = [socket?.executable, information].compactMap { $0 }.joined(separator:"\n")
        detail.setAccessibilityHelp(detail.toolTip)
        status.textColor = state.mode == .on ? PanelInk.ink : PanelInk.warm
        switch state.mode {
        case .unknown:
            status.stringValue = "Firewall status unavailable"
            context.stringValue = "Check the macOS firewall in System Settings."
        case .off:
            status.stringValue = "macOS firewall is off"
            context.stringValue = "Turn it on in System Settings to block new incoming connections by app."
        case .blockAll:
            status.stringValue = "Block all is on"
            context.stringValue = "macOS controls incoming connections. App rules are unavailable in this mode."
        case .on:
            status.stringValue = "macOS firewall is on"
            if state.rules == nil || conflict { context.stringValue = "Can’t verify app rules. Review them in Firewall Settings." }
            else if blocked { context.stringValue = "This app has a block rule. Existing connections may continue." }
            else { context.stringValue = "Rules affect new connections to the whole app. Existing sessions may continue." }
        }
        if socket != nil && !valid {
            context.stringValue = "Only main processes of third-party apps in Applications can be controlled."
        }
        if busy { context.stringValue = "Checking the selected app…" }
        needsLayout = true
    }
    func tableViewSelectionDidChange(_ notification: Notification) { updateActions() }
    func numberOfRows(in tableView:NSTableView) -> Int { rows.count }
    func tableView(_ tableView:NSTableView,didAdd rowView:NSTableRowView,forRow row:Int) { table.decorate(rowView,row:row) }
    func tableView(_ tableView:NSTableView,viewFor tableColumn:NSTableColumn?,row:Int) -> NSView? {
        guard let column = tableColumn, rows.indices.contains(row) else { return nil }
        let socket = rows[row], id = column.identifier
        let field = table.textCell(id,numeric:false,weight:id.rawValue == "process" ? .medium : .regular)
        switch id.rawValue {
        case "pid": field.stringValue = String(socket.pid)
        case "local": field.stringValue = socket.local
        case "peer": field.stringValue = socket.peer
        case "time": field.stringValue = seen[socket].map { PanelValue.clock.string(from:$0) } ?? "—"
        default: field.stringValue = baseline?.contains(socket) == false ? "New · " + socket.process : socket.process
        }
        field.toolTip = socket.detail + " · First seen " + (seen[socket].map { PanelValue.clock.string(from:$0) } ?? "—")
        field.setAccessibilityLabel(column.title)
        field.setAccessibilityValue(field.stringValue)
        return field
    }

    @objc private func openSettings() {
        if let url = URL(string:"x-apple.systempreferences:com.apple.Network-Settings.extension?Firewall") {
            NSWorkspace.shared.open(url)
        }
    }
    @objc private func blockApp() {
        guard block.isEnabled, let window else { return }
        if let socket = selected, let app = socket.executable.flatMap(services.firewall.resolve) {
            proposeBlock(app, socket:socket)
        } else if selected == nil {
            let picker = NSOpenPanel()
            picker.title = "Choose an app to block"
            picker.prompt = "Review Rule"
            picker.allowedContentTypes = [.applicationBundle]
            picker.directoryURL = URL(fileURLWithPath:"/Applications")
            picker.beginSheetModal(for:window) { [weak self] response in
                guard let self, response == .OK, let path = picker.url?.path else { return }
                guard let app = self.services.firewall.resolve(path) else {
                    self.notice("Choose an installed app", "Choose a third-party app from Applications. System apps, helpers and F1NCH are excluded.")
                    return
                }
                self.proposeBlock(app, socket:nil)
            }
        }
    }
    private func proposeBlock(_ app: FirewallApp, socket: IncomingSocket?) {
        guard state.mode == .on, let rules = state.rules, rules[app.executable] == nil, rules[app.path] != .blocked else {
            notice("Check the existing rule", "Review this app in Firewall Settings before making changes.")
            return
        }
        let change = FirewallChange(app:app,original:rules[app.path],restoring:false)
        let effect = change.original == .allowed ? "This replaces an Allow rule. " : ""
        confirm("Block new incoming connections to \(app.name)?",app:app,action:"Block App",
                explanation:effect + "The block applies to all users and ports for this app. Existing sessions may continue. Undo it here before closing the window, or later in Firewall Settings.") { [weak self] in
            self?.perform(change, socket:socket)
        }
    }
    @objc private func undoBlock() {
        guard undo.isEnabled, !changes.isEmpty else { return }
        if changes.count == 1 { proposeUndo(changes[0]); return }
        let menu = NSMenu()
        for change in changes.reversed() {
            let item = menu.addItem(withTitle:change.app.path,action:#selector(chooseUndo(_:)),keyEquivalent:"")
            item.target = self
            item.representedObject = change
        }
        menu.popUp(positioning:nil,at:.init(x:0,y:undo.bounds.maxY),in:undo)
    }
    @objc private func chooseUndo(_ item:NSMenuItem) {
        if let change = item.representedObject as? FirewallChange, changes.contains(change) { proposeUndo(change) }
    }
    private func proposeUndo(_ change: FirewallChange) {
        let previous = change.original == nil ? "Remove the rule added by F1NCH." : "Restore the previous Allow rule."
        confirm("Undo the block for \(change.app.name)?",app:change.app,action:"Undo Block",
                explanation:previous + " This may allow new incoming connections to the app.") { [weak self] in
            self?.perform(change.undo, socket:nil)
        }
    }
    private func perform(_ change: FirewallChange, socket: IncomingSocket?) {
        guard !busy else { return }
        busy = true; updateActions()
        let services = self.services
        queue.async { [weak self] in
            let current = socket.map { item in
                item.startedAt != nil && (try? services.read().sockets.contains(item)) == true
            } ?? true
            let result: AppFirewall.Result = current ? services.firewall.apply(change) : .stale
            let updated = services.firewall.read()
            DispatchQueue.main.async {
                guard let self else { return }
                self.busy = false
                self.record(updated)
                switch result {
                case .verified:
                    if change.restoring { self.changes.removeAll { $0.app == change.app } }
                    else { self.changes.append(change) }
                    self.notice(change.restoring ? "Previous rule restored" : "Block rule verified",
                                "macOS reported the requested rule for \(change.app.name). Existing connections may continue.")
                case .cancelled: break
                case .failed: self.notice("Rule unchanged","macOS still reports the previous setting.")
                case .uncertain:
                    let message = updated.rules?[change.app.path] == .allowed && !change.restoring
                        ? "macOS currently reports Allow for this app. Review it in Firewall Settings now."
                        : "The rule may have changed. Review it in Firewall Settings before trying again."
                    self.notice("Couldn’t verify the change",message)
                case .stale: self.notice("Review the app again","The connection, app or firewall settings changed. F1NCH didn’t submit the rule.")
                }
                self.updateActions()
            }
        }
    }
    @objc private func quitApp() {
        guard quit.isEnabled, let socket = selected, let app = socket.executable.flatMap(services.firewall.resolve) else { return }
        confirm("Ask \(app.name) to quit?",app:app,action:"Quit App",
                explanation:"Save your work first. Quitting closes all windows and connections for this app, including outgoing ones. The app can decline. No firewall rule will change.") { [weak self] in
            guard let self, !self.busy else { return }
            self.busy = true; self.updateActions()
            let services = self.services
            self.queue.async { [weak self] in
                let current = (try? services.read().sockets.contains(socket)) == true
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.busy = false
                    guard current, self.visible, self.toggle.state == .on,
                          services.firewall.resolve(app.path) == app, services.quit(app,socket) else {
                        self.updateActions()
                        self.notice("Couldn’t request a quit","Check that the same app and connection are still active. Only regular desktop apps can be asked to quit.")
                        return
                    }
                    self.updateActions()
                    self.poll()
                }
            }
        }
    }
    private func confirm(_ title: String, app: FirewallApp, action: String, explanation: String, then: @escaping () -> Void) {
        guard let window, visible, !busy else { return }
        let sheet = NSAlert()
        sheet.alertStyle = .warning
        sheet.messageText = title
        sheet.informativeText = "\(app.path)\n\n\(explanation)"
        sheet.addButton(withTitle:"Cancel")
        sheet.addButton(withTitle:action).hasDestructiveAction = true
        sheet.beginSheetModal(for:window) { [weak self] response in
            if response == .alertSecondButtonReturn, self?.visible == true { then() }
        }
    }
    private func notice(_ title:String,_ text:String) {
        guard let window, window.isVisible else { return }
        let sheet = NSAlert()
        sheet.messageText = title; sheet.informativeText = text
        sheet.beginSheetModal(for:window)
    }

    func minimumHeight(at width:CGFloat) -> CGFloat { width < 660 ? 524 : 452 }
    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height, compact = w < 660
        heading.frame = .init(x:16,y:13,width:w-168,height:24)
        monitorLabel.frame = .init(x:w-126,y:18,width:65,height:22)
        toggle.frame = .init(x:w-59,y:15,width:43,height:26)
        summary.frame = .init(x:16,y:41,width:w-32,height:20)
        let bar: CGFloat = 69
        kind.frame = .init(x:13,y:bar,width:269,height:30)
        loopback.frame = .init(x:compact ? w-152 : 293,y:bar+3,width:142,height:24)
        search.frame = .init(x:compact ? 15 : max(443,w-263),y:compact ? bar+35 : bar+1,
                             width:compact ? w-30 : min(248,w-458),height:28)
        let top: CGFloat = compact ? 142 : 108
        let count = 1 + (undo.isHidden ? 0 : 1) + (quit.isHidden ? 0 : 1)
        let stacked = compact || (count == 3 && w < 790)
        let extra: CGFloat = compact ? 37 : 22
        let bottom: CGFloat = h-(stacked ? 161 : 129)-extra
        scroll.frame = .init(x:10,y:top,width:w-20,height:max(110,bottom-top))
        let columns = table.tableColumns
        let listeners = kind.selectedSegment == 0
        let hidden = [false,w < 585,false,listeners,w < (listeners ? 554 : 745)]
        for (i,column) in columns.enumerated() where column.isHidden != hidden[i] { column.isHidden = hidden[i] }
        let available = scroll.contentSize.width - 12*CGFloat(columns.filter { !$0.isHidden }.count)
        let width = available - columns[1].width*(hidden[1] ? 0 : 1) - columns[4].width*(hidden[4] ? 0 : 1)
        let process = max(90,(width*(listeners ? 0.5 : 0.31)).rounded(.down))
        let endpoint = max(90,((width-process)/(listeners ? 1 : 2)).rounded(.down))
        for (i,target) in [(0,process),(2,endpoint),(3,endpoint)] where columns[i].width != target { columns[i].width = target }
        empty.frame = .init(x:14,y:scroll.frame.midY-21,width:w-28,height:22)
        helper.frame = .init(x:24,y:scroll.frame.midY+6,width:w-48,height:44)
        detail.frame = .init(x:16,y:bottom+7,width:w-32,height:20+extra)
        let footer = bottom + extra
        rule.frame = .init(x:0,y:footer+34,width:w,height:1)
        status.frame = .init(x:16,y:footer+47,width:w-190,height:23)
        settings.frame = .init(x:w-173,y:footer+43,width:160,height:30)
        let actionsWidth = CGFloat(count)*123
        context.frame = .init(x:16,y:footer+76,width:w-32-(stacked ? 0 : actionsWidth+6),height:39)
        var right = w-11
        for button in [block,undo,quit] where !button.isHidden {
            right -= 123
            button.frame = .init(x:right,y:stacked ? h-41 : footer+77,width:120,height:30)
        }
    }
}
