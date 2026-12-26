import Foundation
import OSAKit
import CryptoKit

private let fixture = FirewallApp(
    path: "/Applications/Fixture's \"quoted\" $ demo.app",
    executable: "/Applications/Fixture's \"quoted\" $ demo.app/Contents/MacOS/Fixture",
    identifier: "example.firewall.fixture", file: 101, volume: 20, modified: Date(timeIntervalSince1970: 1000)
)

private func checkParsing() {
    let enabled = "Firewall is enabled. (State = 1)"
    let inactive = "Firewall is disabled. (State = 0)"
    let blockAll = "Firewall has block all state set to enabled."
    let appRules = "Firewall has block all state set to disabled."
    let list = """
    Total number of apps = 2
    1 : \(fixture.path)
         (Allow incoming connections)
    2 : /Applications/Colon: Fixture.app
         (Block incoming connections)
    """
    precondition(FirewallState.parse(enabled, appRules, list) ==
                 FirewallState(mode: .on, rules: [fixture.path: .allowed, "/Applications/Colon: Fixture.app": .blocked]))
    precondition(FirewallState.parse(inactive, blockAll, list) == FirewallState(mode: .off))
    precondition(FirewallState.parse("Firewall is enabled. (State = 2)", nil, nil) == FirewallState(mode: .blockAll))
    precondition(FirewallState.parse(enabled, blockAll, list) == FirewallState(mode: .blockAll))
    precondition(FirewallState.parse(nil, appRules, list) == FirewallState(mode: .unknown))
    precondition(FirewallState.parse(enabled, nil, list) == FirewallState(mode: .unknown))
    precondition(FirewallState.parse(enabled, "Unknown", list) == FirewallState(mode: .unknown))
    precondition(FirewallState.parse(enabled, appRules, "Total number of apps = 0") == FirewallState(mode: .on, rules: [:]))
    for unreadable in [
        nil,
        "",
        list.replacingOccurrences(of: "number of apps = 2", with: "number of apps = 3"),
        list.replacingOccurrences(of: "number of apps = 2", with: "number of apps = -1"),
        list.replacingOccurrences(of: "2 :", with: "3 :"),
        list.replacingOccurrences(of: "/Applications/Colon: Fixture.app", with: fixture.path),
        list.replacingOccurrences(of: "/Applications/Colon: Fixture.app", with: "relative.app"),
        list.replacingOccurrences(of: "Block incoming connections", with: "Unknown action"),
        list + "\nExtra output"
    ] {
        precondition(FirewallState.parse(enabled, appRules, unreadable) == FirewallState(mode: .on),
                     "Unreadable rules must remain unknown")
    }
}

private final class FakeFirewall {
    var state: FirewallState
    var target: FirewallApp? = fixture
    var readCount = 0
    var resolvedPaths = [String]()
    var authorizedChanges = [FirewallChange]()
    var authorize: (FakeFirewall, FirewallChange) -> AppFirewall.Authorization = { _, _ in
        fatalError("Unexpected authorization request")
    }

    init(_ state: FirewallState) {
        self.state = state
    }

    func apply(_ change: FirewallChange) -> AppFirewall.Result {
        AppFirewall(
            read: {
                self.readCount += 1
                return self.state
            },
            resolve: { path in
                self.resolvedPaths.append(path)
                return self.target
            },
            authorize: { requested in
                self.authorizedChanges.append(requested)
                return self.authorize(self, requested)
            }
        ).apply(change)
    }
}

private func checkBlockAndUndo(priorRule: FirewallState.Rule?) {
    let fake = FakeFirewall(FirewallState(mode: .on, rules: priorRule.map { [fixture.path: $0] } ?? [:]))
    let change = FirewallChange(app: fixture, original: priorRule, restoring: false)
    fake.authorize = { service, requested in
        precondition(requested == change)
        service.state.rules?[requested.app.path] = .blocked
        return .finished
    }
    precondition(fake.apply(change) == .verified)
    precondition(fake.state.rules?[fixture.path] == .blocked)
    precondition(fake.readCount == 2 && fake.resolvedPaths == [fixture.path, fixture.path])

    fake.authorize = { service, requested in
        precondition(requested == change.undo)
        service.state.rules?[requested.app.path] = requested.original
        return .finished
    }
    precondition(fake.apply(change.undo) == .verified)
    precondition(fake.state.rules != nil && fake.state.rules?[fixture.path] == priorRule)
    precondition(fake.readCount == 4 && fake.authorizedChanges == [change, change.undo])
}

private func checkStaleChanges() {
    let newBlock = FirewallChange(app: fixture, original: nil, restoring: false)
    for state in [
        FirewallState(mode: .off, rules: [:]),
        FirewallState(mode: .blockAll, rules: [:]),
        FirewallState(mode: .unknown),
        FirewallState(mode: .on),
        FirewallState(mode: .on, rules: [fixture.path: .allowed]),
        FirewallState(mode: .on, rules: [fixture.path: .blocked]),
        FirewallState(mode: .on, rules: [fixture.executable: .allowed]),
        FirewallState(mode: .on, rules: [fixture.executable: .blocked])
    ] {
        let fake = FakeFirewall(state)
        precondition(fake.apply(newBlock) == .stale)
        precondition(fake.readCount == 1 && fake.authorizedChanges.isEmpty)
    }
    let replacement = FakeFirewall(FirewallState(mode: .on, rules: [:]))
    replacement.target = FirewallApp(
        path: fixture.path, executable: fixture.executable, identifier: fixture.identifier,
        file: fixture.file + 1, volume: fixture.volume, modified: fixture.modified
    )
    precondition(replacement.apply(newBlock) == .stale && replacement.authorizedChanges.isEmpty)

    let externallyAllowed = FakeFirewall(FirewallState(mode: .on, rules: [fixture.path: .allowed]))
    precondition(externallyAllowed.apply(newBlock.undo) == .stale && externallyAllowed.authorizedChanges.isEmpty)

    let alreadyBlocked = FakeFirewall(FirewallState(mode: .on, rules: [fixture.path: .blocked]))
    let existingBlock = FirewallChange(app: fixture, original: .blocked, restoring: false)
    precondition(alreadyBlocked.apply(existingBlock) == .stale && alreadyBlocked.authorizedChanges.isEmpty)
}

private func checkVerification() {
    let change = FirewallChange(app: fixture, original: nil, restoring: false)

    let cancelled = FakeFirewall(FirewallState(mode: .on, rules: [:]))
    cancelled.authorize = { _, _ in .cancelled }
    precondition(cancelled.apply(change) == .cancelled && cancelled.readCount == 1)
    precondition(cancelled.state.rules?[fixture.path] == nil && cancelled.authorizedChanges == [change])

    let untouched = FakeFirewall(FirewallState(mode: .on, rules: [:]))
    untouched.authorize = { _, _ in .failed }
    precondition(untouched.apply(change) == .failed && untouched.readCount == 2)

    let finishedButUnchanged = FakeFirewall(FirewallState(mode: .on, rules: [:]))
    finishedButUnchanged.authorize = { _, _ in .finished }
    precondition(finishedButUnchanged.apply(change) == .failed && finishedButUnchanged.readCount == 2)

    let addedButNotBlocked = FakeFirewall(FirewallState(mode: .on, rules: [:]))
    addedButNotBlocked.authorize = { service, _ in
        service.state.rules?[fixture.path] = .allowed
        return .failed
    }
    precondition(addedButNotBlocked.apply(change) == .uncertain)

    let blockedWithoutSuccess = FakeFirewall(FirewallState(mode: .on, rules: [:]))
    blockedWithoutSuccess.authorize = { service, _ in
        service.state.rules?[fixture.path] = .blocked
        return .failed
    }
    precondition(blockedWithoutSuccess.apply(change) == .uncertain)

    for after in [
        FirewallState(mode: .off, rules: [fixture.path: .blocked]),
        FirewallState(mode: .blockAll),
        FirewallState(mode: .on),
        FirewallState(mode: .on, rules: [fixture.path: .blocked, fixture.executable: .allowed])
    ] {
        let unverifiable = FakeFirewall(FirewallState(mode: .on, rules: [:]))
        unverifiable.authorize = { service, _ in
            service.state = after
            return .finished
        }
        precondition(unverifiable.apply(change) == .uncertain && unverifiable.readCount == 2)
    }

    let appDisappeared = FakeFirewall(FirewallState(mode: .on, rules: [:]))
    appDisappeared.authorize = { service, _ in
        service.state.rules?[fixture.path] = .blocked
        service.target = nil
        return .finished
    }
    precondition(appDisappeared.apply(change) == .uncertain)

    let failedUndo = FakeFirewall(FirewallState(mode: .on, rules: [fixture.path: .blocked]))
    failedUndo.authorize = { _, _ in .failed }
    precondition(failedUndo.apply(change.undo) == .failed)
    precondition(failedUndo.state.rules?[fixture.path] == .blocked)
}

private func checkScripts() {
    let newRule = FirewallChange(app: fixture, original: nil, restoring: false)
    let existing = FirewallChange(app: fixture, original: .allowed, restoring: false)
    let safeCommands = ["--add", "--blockapp", "--unblockapp", "--remove"]
    for (change, commands) in [
        (newRule, ["--add", "--blockapp"]),
        (existing, ["--blockapp"]),
        (newRule.undo, ["--remove"]),
        (existing.undo, ["--unblockapp"])
    ] {
        let source = AppFirewall.script(change)
        precondition(!source.contains(fixture.path) && !source.contains(fixture.executable))
        precondition(!source.contains(fixture.identifier))
        precondition(source.contains("quoted form of (item 1 of argv)"))
        precondition(source.contains("with administrator privileges") && source.contains("on error number -128"))
        for command in safeCommands {
            precondition(source.contains(AppFirewall.tool + " " + command + " ") == commands.contains(command))
        }
        precondition(source.contains(" && ") == (commands.count == 2))
        precondition(source.components(separatedBy: " & appPath").count - 1 == commands.count)

        precondition(AppFirewall.arguments(change).suffix(4) == [fixture.path, fixture.executable,"20:101:1000",""])
        precondition(source.contains("quoted form of (item 2 of argv)") && source.contains("quoted form of (item 3 of argv)"))
        precondition(source.contains("/usr/bin/stat -f") && source.contains("|| exit 1"))
        precondition(source.contains("checkMode & checkRules & checkPath") && source.contains("--listapps | /usr/bin/shasum"))
        precondition(source.contains("--getglobalstate") && source.contains("--getblockall"))
        // Compile every script with AppleScript. Never execute a firewall command.
        let script = OSAScript(source: source)
        var error: NSDictionary?
        precondition(script.compileAndReturnError(&error), "Generated firewall script did not compile")
    }
}

// Execute the argument handling and the post-prompt checks with a disposable
// stub. Absolute tool substitution and removal of privilege escalation are
// mandatory before invoking osascript. No real firewall commands are executed.
private func checkSimulatedPrompt() throws {
    let files = FileManager.default
    let root = URL(fileURLWithPath:"/private/tmp/f1nch-rule-" + UUID().uuidString)
    try files.createDirectory(at:root,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
    defer { try? files.removeItem(at:root) }
    let executable = root.appendingPathComponent("Test's binary")
    try Data([0]).write(to:executable)
    let attrs = try files.attributesOfItem(atPath:executable.path)
    let testApp = FirewallApp(path:fixture.path,executable:executable.path,identifier:fixture.identifier,
                              file:(attrs[.systemFileNumber] as! NSNumber).uint64Value,
                              volume:(attrs[.systemNumber] as! NSNumber).uint64Value,modified:attrs[.modificationDate] as! Date)
    let stub = root.appendingPathComponent("fixture")
    let output = root.appendingPathComponent("requests")
    let text = """
    #!/bin/sh
    case "$1" in
      --getglobalstate) echo 'Firewall is enabled. (State = 1)' ;;
      --getblockall) echo 'Firewall has block all state set to disabled.' ;;
      --listapps) echo 'Total number of apps = 0' ;;
      *) printf '%s %s\\n' "$1" "$2" >> '\(output.path)' ;;
    esac
    """
    try text.write(to:stub,atomically:true,encoding:.utf8)
    try files.setAttributes([.posixPermissions:0o700],ofItemAtPath:stub.path)
    let digest = SHA256.hash(data:Data("Total number of apps = 0\n".utf8)).map { String(format:"%02x",$0) }.joined()
    func simulate(_ digest: String) throws -> Bool {
        let change = FirewallChange(app:testApp,original:nil,restoring:false,listDigest:digest)
        var args = AppFirewall.arguments(change)
        args[1] = args[1].replacingOccurrences(of:AppFirewall.tool,with:stub.path)
            .replacingOccurrences(of:" with administrator privileges",with:"")
        guard !args[1].contains("socketfilterfw"), !args[1].contains("administrator"),
              args[1].contains(stub.path + " --blockapp") else { fatalError("Unsafe test setup") }
        let command = Process()
        command.executableURL = URL(fileURLWithPath:"/usr/bin/osascript")
        command.arguments = args
        command.standardOutput = FileHandle.nullDevice
        command.standardError = FileHandle.nullDevice
        try command.run()
        command.waitUntilExit()
        return command.terminationStatus == 0
    }
    let stale = try simulate(String(repeating:"0",count:64))
    precondition(!stale && !files.fileExists(atPath:output.path),"Changed rules must cancel before any write")
    let success = try simulate(digest)
    precondition(success,"Expected readback checks to pass against the isolated stub")
    let log = try String(contentsOf:output,encoding:.utf8)
    precondition(log == "--add \(fixture.path)\n--blockapp \(fixture.path)\n","Preserve quoted app names exactly")
    try files.removeItem(at:output)
    try files.removeItem(at:executable)
    let missing = try simulate(digest)
    precondition(!missing && !files.fileExists(atPath:output.path),"Do not apply a rule to a replaced executable")
}

try checkSimulatedPrompt()

checkParsing()
checkBlockAndUndo(priorRule: nil)
checkBlockAndUndo(priorRule: .allowed)
checkStaleChanges()
checkVerification()
checkScripts()
print("PASS firewall parsing, block and undo transitions, stale state, cancellation, verification, partial failure, and script compilation")
