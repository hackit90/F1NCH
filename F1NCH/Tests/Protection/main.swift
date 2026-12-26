import AppKit

// A live AppKit window with documentation-only addresses, a synthetic process
// and an in-memory firewall. Nothing here can launch, quit or block a real app.
let application = NSApplication.shared
application.setActivationPolicy(.accessory)
application.finishLaunching()
let fixture = FirewallApp(path:"/Applications/Photo Desk.app",
                          executable:"/Applications/Photo Desk.app/Contents/MacOS/Photo Desk",
                          identifier:"example.photo",file:1,volume:2,modified:.distantPast)
let listener = IncomingSocket(pid:4032,process:"Photo Desk",executable:fixture.executable,
                              localAddress:"0.0.0.0",localPort:8080,remoteAddress:nil,remotePort:nil,startedAt:1)
let loopback = IncomingSocket(pid:6999,process:"Local Service",executable:nil,
                            localAddress:"127.0.0.1",localPort:49214,remoteAddress:nil,remotePort:nil,startedAt:2)
let accepted = IncomingSocket(pid:4032,process:"Photo Desk",executable:fixture.executable,
                              localAddress:"192.0.2.45",localPort:8080,remoteAddress:"198.51.100.5",remotePort:51749,startedAt:1)
let extra: [IncomingSocket] = (1...4).map { (i:Int) -> IncomingSocket in
    IncomingSocket(pid:Int32(300+i),process:["Media Library","Screen Sharing","Sync Service","Preview Server"][i-1],
                   executable:nil,localAddress:i == 2 ? "::" : "192.0.2.45",localPort:[9000,5900,8022,8888][i-1],
                   remoteAddress:nil,remotePort:nil,startedAt:3)
}
let lock = NSLock()
var active = [listener,loopback,accepted] + extra
var reads = 0, writes = 0, quits = 0
var state = FirewallState(mode:.on,rules:[:])
let services = IncomingServices(read:{
    lock.lock(); defer { lock.unlock() }
    reads += 1
    return IncomingSnapshot(sockets:active,sampledAt:Date())
},firewall:AppFirewall(read:{ lock.lock(); defer { lock.unlock() }; return state },
                        resolve:{ $0 == fixture.path || $0 == fixture.executable ? fixture : nil },
                        authorize:{ change in
    lock.lock(); defer { lock.unlock() }
    writes += 1
    state.rules?[fixture.path] = change.restoring ? nil : .blocked
    return .finished
}),canQuit:{ _,_ in true },quit:{ app, socket in
    precondition(app == fixture && socket == accepted)
    quits += 1
    return true
})

func waitFor(_ message:String, _ condition:() -> Bool) {
    let deadline = Date().addingTimeInterval(4)
    while !condition() && Date() < deadline {
        if let event = NSApp.nextEvent(matching:.any,until:Date().addingTimeInterval(0.02),inMode:.default,dequeue:true) {
            NSApp.sendEvent(event)
        }
    }
    precondition(condition(), message)
}
func descend(_ v:NSView) -> [NSView] { [v] + v.subviews.flatMap(descend) }
let dashboard = DashboardController(machine:"Demo Mac",readNetwork:{ fatalError("No connection read on Incoming") },incomingServices:services)
let window = dashboard.window!
// Incoming intentionally clears the selected socket if an ordinary window
// covers it. Keep the fixture visible until the explicit orderOut test below.
window.level = .floating
let screen = window.contentView!
dashboard.showIncoming()
dashboard.present()
let panel = descend(screen).compactMap { $0 as? IncomingPanel }.first!

func element<T:NSView>(_ label:String,_ type:T.Type) -> T {
    guard let view = descend(panel).compactMap({ $0 as? T }).first(where:{
        $0.accessibilityLabel() == label || ($0 as? NSButton)?.title == label
    }) else { fatalError("Missing control " + label) }
    return view
}
func button(_ title:String) -> NSButton { element(title,NSButton.self) }
func fire(_ control:NSControl) {
    precondition(control.isEnabled && control.sendAction(control.action!,to:control.target),"Control must be interactive")
}
func snapshot(_ name:String, width:CGFloat = 1020, height:CGFloat = 680, dark:Bool = false) {
    window.appearance = NSAppearance(named:dark ? .darkAqua : .aqua)
    window.setContentSize(.init(width:width,height:height))
    screen.layoutSubtreeIfNeeded()
    RunLoop.current.run(until:Date().addingTimeInterval(0.1))
    window.displayIfNeeded()
    for view in panel.subviews where !view.isHidden {
        precondition(view.frame.minX >= 0 && view.frame.maxX <= panel.bounds.width && view.frame.maxY <= panel.bounds.height, "View outside panel")
    }
    let buttons = panel.subviews.compactMap { $0 as? NSButton }.filter { !$0.isHidden }
    for text in panel.subviews.compactMap({ $0 as? NSTextField }) where !text.isHidden {
        for action in buttons { precondition(!text.frame.intersects(action.frame), "Text must not overlap a button") }
    }
    guard let dir = ProcessInfo.processInfo.environment["F1NCH_REVIEW_DIR"] else { return }
    let rep = screen.bitmapImageRepForCachingDisplay(in:screen.bounds)!
    screen.cacheDisplay(in:screen.bounds,to:rep)
    try! rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:dir).appendingPathComponent(name+".png"))
}
func answer(_ response:NSApplication.ModalResponse) {
    waitFor("Expected confirmation or notice") { window.attachedSheet != nil }
    let sheet = window.attachedSheet!
    window.endSheet(sheet,returnCode:response)
    waitFor("Sheet should close") { window.attachedSheet == nil }
    RunLoop.current.run(until:Date().addingTimeInterval(0.2))
}
let toggle = element("Monitor incoming TCP",NSSwitch.self)
let table = element("Incoming TCP sockets",NSTableView.self)
let tabs = element("Socket type",NSSegmentedControl.self)
let search = element("Filter incoming connections",NSSearchField.self)
waitFor("Load read-only firewall status") { button("Block an App…").isEnabled }
dashboard.findInView()
precondition(toggle.state == .off && table.numberOfRows == 0 && reads == 0 && search.currentEditor() == nil)
snapshot("incoming-idle")
toggle.state = .on; fire(toggle)
waitFor("Show non-loopback listeners") { table.numberOfRows == 5 }
snapshot("listeners")
let include = button("Include localhost")
include.state = .on; fire(include)
precondition(table.numberOfRows == 6)
table.selectRowIndexes([1],byExtendingSelection:false)
precondition(!button("Block App…").isEnabled && !button("Quit App…").isEnabled)
dashboard.findInView()
precondition(search.currentEditor() != nil)
search.stringValue = "49214"
panel.controlTextDidChange(.init(name:NSControl.textDidChangeNotification,object:search))
precondition(table.numberOfRows == 1)
search.stringValue = ""
tabs.selectedSegment = 1; fire(tabs)
precondition(table.numberOfRows == 1)
table.selectRowIndexes([0],byExtendingSelection:false)
window.makeFirstResponder(table)
snapshot("inbound",dark:true)
snapshot("compact",width:570,height:430)
func showFooter() {
    let area = panel.enclosingScrollView!
    let document = area.documentView!
    area.contentView.scroll(to:.init(x:0,y:document.bounds.height-area.contentSize.height))
    area.reflectScrolledClipView(area.contentView)
    let frame = button("Block App…").convert(button("Block App…").bounds,to:document)
    precondition(area.documentVisibleRect.contains(frame),"Compact window must reach the firewall actions")
}
showFooter()
snapshot("compact-footer",width:570,height:430)
snapshot("medium",width:802,height:670)
// The same control changes its title after the worker verifies the new rule.
// Keep its identity and wait for the UI transition instead of looking up a
// transient title as soon as AppKit dismisses the sheet.
let blockButton = button("Block App…")
fire(blockButton)
answer(.alertFirstButtonReturn)
precondition(writes == 0)
fire(blockButton)
answer(.alertSecondButtonReturn)
answer(.alertFirstButtonReturn)
waitFor("The selected app must show its verified block and offer undo") {
    table.selectedRow == 0 && blockButton.title == "Blocked" &&
        !blockButton.isEnabled && !button("Undo Block…").isHidden && button("Undo Block…").isEnabled
}
precondition(writes == 1 && state.rules?[fixture.path] == .blocked)
snapshot("undo",width:802,height:670)
fire(button("Undo Block…"))
answer(.alertSecondButtonReturn)
answer(.alertFirstButtonReturn)
waitFor("Undo must restore the block action for the selected app") {
    blockButton.title == "Block App…" && blockButton.isEnabled && button("Undo Block…").isHidden
}
precondition(writes == 2 && state.rules?[fixture.path] == nil)
fire(button("Quit App…"))
answer(.alertSecondButtonReturn)
waitFor("Explicit quit request") { quits == 1 }
fire(button("Block App…"))
lock.lock()
active = [listener]
lock.unlock()
answer(.alertSecondButtonReturn)
answer(.alertFirstButtonReturn)
precondition(writes == 2,"Stale connection must not authorize")
waitFor("Prune disconnected sessions") { table.numberOfRows == 0 }
let ipv6 = IncomingSocket(pid:501,process:"IPv6 Server",executable:nil,
    localAddress:"2001:db8:aaaa:bbbb:cccc:dddd:eeee:ffff",localPort:65535,
    remoteAddress:"2001:db8:ffff:eeee:dddd:cccc:bbbb:aaaa",remotePort:64123,startedAt:2)
lock.lock()
active = [listener,ipv6]
lock.unlock()
waitFor("Detect a new peer") { table.numberOfRows == 1 }
let arrival = table.view(atColumn:0,row:0,makeIfNecessary:true) as? NSTextField
precondition(arrival?.stringValue == "New · IPv6 Server")
table.selectRowIndexes([0],byExtendingSelection:false)
window.setContentSize(.init(width:570,height:430))
screen.layoutSubtreeIfNeeded()
showFooter()
snapshot("ipv6",width:570,height:430)
let selectedInfo = panel.subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue.contains("First seen") }!
precondition(selectedInfo.stringValue.contains(ipv6.localAddress) && selectedInfo.stringValue.contains(ipv6.remoteAddress!))
precondition(selectedInfo.cell!.cellSize(forBounds:NSRect(x:0,y:0,width:selectedInfo.bounds.width,height:1000)).height <= selectedInfo.bounds.height)
lock.lock()
state = FirewallState(mode:.off)
lock.unlock()
toggle.state = .off; fire(toggle)
waitFor("Off must disable all firewall writes") { !button("Block an App…").isEnabled }
snapshot("off",width:730,height:632,dark:true)
toggle.state = .on; fire(toggle)
waitFor("Resume") { table.numberOfRows == 1 }
window.orderOut(nil)
waitFor("Occlusion clears socket records") { table.numberOfRows == 0 }
dashboard.present()
waitFor("Visible window resumes opted-in monitoring") { table.numberOfRows == 1 }
dashboard.showSection(.overview)
precondition(table.numberOfRows == 0,"Hidden socket records cleared")
window.close()
precondition(toggle.state == .off && writes == 2 && quits == 1)
print("PASS Incoming AppKit monitoring, search, pause, stale rows, simulated confirmation, rule, undo and quit.")
