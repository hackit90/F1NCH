import Foundation
import CryptoKit

// A rule always applies to a whole app. Never guess a parent app for a helper,
// launchd service or shared interpreter, and never run a selected executable.
struct FirewallApp: Equatable {
    let path: String
    let executable: String
    let identifier: String
    let file: UInt64
    let volume: UInt64
    let modified: Date
    var name: String { URL(fileURLWithPath:path).lastPathComponent }

    static func resolve(_ input: String) -> Self? {
        func safe(_ path: String) -> Bool {
            path.hasPrefix("/") && !path.unicodeScalars.contains {
                CharacterSet.controlCharacters.contains($0) || $0.properties.isBidiControl
            }
        }
        guard safe(input) else { return nil }
        let source = URL(fileURLWithPath:input).standardizedFileURL.resolvingSymlinksInPath()
        let app = source.pathExtension == "app" ? source : source.deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")
        guard safe(app.path), app.pathExtension == "app", app.path.hasPrefix("/Applications/") || app.path.hasPrefix(home.path + "/"),
              !app.path.contains(".app/"), let bundle = Bundle(url:app),
              let id = bundle.bundleIdentifier, id != Bundle.main.bundleIdentifier,
              !id.hasPrefix("com.apple."), let main = bundle.executableURL?.resolvingSymlinksInPath(),
              safe(main.path), main.path.hasPrefix(app.path + "/Contents/MacOS/"), source.path == app.path || source.path == main.path,
              FileManager.default.isExecutableFile(atPath:main.path),
              let attributes = try? FileManager.default.attributesOfItem(atPath:main.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let file = attributes[.systemFileNumber] as? NSNumber,
              let volume = attributes[.systemNumber] as? NSNumber,
              let date = attributes[.modificationDate] as? Date else { return nil }
        return Self(path:app.path,executable:main.path,identifier:id,file:file.uint64Value,volume:volume.uint64Value,modified:date)
    }
}

struct FirewallState: Equatable {
    enum Mode { case unknown, off, on, blockAll }
    enum Rule { case allowed, blocked }
    var mode: Mode
    var rules: [String:Rule]? = nil
    var listDigest: String? = nil

    static func parse(_ global: String?, _ blockAll: String?, _ list: String?) -> Self {
        guard let global else { return Self(mode:.unknown) }
        if global.contains("(State = 0)") { return Self(mode:.off) }
        if global.contains("(State = 2)") { return Self(mode:.blockAll) }
        guard global.contains("(State = 1)"), let all = blockAll else { return Self(mode:.unknown) }
        if all.contains("set to enabled") { return Self(mode:.blockAll) }
        guard all.contains("set to disabled") else { return Self(mode:.unknown) }
        // Reject incomplete, localized or ambiguous output. An unreadable rule
        // list is never evidence that a rule was absent.
        return Self(mode:.on, rules:list.flatMap(parseList))
    }

    private static func parseList(_ output: String) -> [String:Rule]? {
        let rows = output.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in:.whitespaces) }
        let header = "Total number of apps = "
        guard let first = rows.first, first.hasPrefix(header), let count = Int(first.dropFirst(header.count)),
              count >= 0, count <= 100_000, rows.count == count * 2 + 1 else { return nil }
        var result = [String:Rule]()
        for index in 0..<count {
            let row = rows[index*2+1], state = rows[index*2+2]
            guard let colon = row.firstIndex(of:":"), Int(row[..<colon].trimmingCharacters(in:.whitespaces)) == index+1 else { return nil }
            let path = String(row[row.index(after:colon)...]).trimmingCharacters(in:.whitespaces)
            guard path.hasPrefix("/"), result[path] == nil else { return nil }
            switch state.filter({ !$0.isWhitespace }) {
            case "(Allowincomingconnections)": result[path] = .allowed
            case "(Blockincomingconnections)": result[path] = .blocked
            default: return nil
            }
        }
        return result
    }
}

struct FirewallChange: Equatable {
    let app: FirewallApp
    let original: FirewallState.Rule?
    let restoring: Bool
    var listDigest: String? = nil
    var undo: Self { Self(app:app,original:original,restoring:true) }
}

struct AppFirewall {
    enum Authorization { case finished, cancelled, failed }
    enum Result: Equatable { case verified, cancelled, stale, failed, uncertain }
    var read: () -> FirewallState = readSystem
    var resolve: (String) -> FirewallApp? = FirewallApp.resolve
    var authorize: (FirewallChange) -> Authorization = requestAuthorization

    func apply(_ change: FirewallChange) -> Result {
        let app = change.app, previous: FirewallState.Rule? = change.restoring ? .blocked : change.original
        let expected: FirewallState.Rule? = change.restoring ? change.original : .blocked
        let before = read()
        guard change.original != .blocked, before.mode == .on, let rules = before.rules,
              rules[app.path] == previous, rules[app.executable] == nil,
              resolve(app.path) == app else { return .stale }
        var checked = change
        checked.listDigest = before.listDigest
        let authorization = authorize(checked)
        if authorization == .cancelled { return .cancelled }
        let after = read()
        guard resolve(app.path) == app, after.mode == .on, let current = after.rules,
              current[app.executable] == nil else { return .uncertain }
        if current[app.path] == expected && authorization == .finished { return .verified }
        return current[app.path] == previous ? .failed : .uncertain
    }

    static let tool = "/usr/libexec/ApplicationFirewall/socketfilterfw"
    static func readSystem() -> FirewallState {
        let global = run(tool,["--getglobalstate"])
        guard global?.contains("(State = 1)") == true else { return .parse(global,nil,nil) }
        let all = run(tool,["--getblockall"])
        guard all?.contains("set to disabled") == true else { return .parse(global,all,nil) }
        let list = run(tool,["--listapps"])
        var state = FirewallState.parse(global,all,list)
        if let list, state.rules != nil {
            state.listDigest = SHA256.hash(data:Data(list.utf8)).map { String(format:"%02x",$0) }.joined()
        }
        return state
    }

    // Only fixed commands can enter the script. The user's app path is a
    // separate argv item quoted by AppleScript, never AppleScript source.
    static func script(_ change: FirewallChange) -> String {
        let command: String
        if change.restoring {
            command = change.original == nil ? "--remove" : "--unblockapp"
        } else {
            command = "--blockapp"
        }
        // A prompt may stay open for minutes. Recheck the executable and the
        // full ruleset after authorization. No rule paths enter the script.
        // A partial add is reported for manual review. Never issue a speculative
        // remove that might roll back a concurrent change made by the user.
        let registration = !change.restoring && change.original == nil
        let action = registration
            ? #""\#(tool) --add " & appPath & " && \#(tool) --blockapp " & appPath"#
            : #""\#(tool) \#(command) " & appPath"#
        return #"""
        on run argv
            set appPath to quoted form of (item 1 of argv)
            set executablePath to quoted form of (item 2 of argv)
            set fileIdentity to quoted form of (item 3 of argv)
            set checkPath to "test \"$(/usr/bin/stat -f '%d:%i:%m' " & executablePath & ")\" = " & fileIdentity & " || exit 1 ; "
            set expectedRules to quoted form of (item 4 of argv)
            set checkMode to "export LC_ALL=C LANG=C ; \#(tool) --getglobalstate | /usr/bin/grep -Fq '(State = 1)' || exit 1 ; \#(tool) --getblockall | /usr/bin/grep -Fq 'set to disabled' || exit 1 ; "
            set checkRules to "test \"$(\#(tool) --listapps | /usr/bin/shasum -a 256 | /usr/bin/cut -c1-64)\" = " & expectedRules & " || exit 1 ; "
            try
                do shell script (checkMode & checkRules & checkPath & \#(action)) with administrator privileges
                return "done"
            on error number -128
                return "cancelled"
            end try
        end run
        """#
    }
    static func arguments(_ change: FirewallChange) -> [String] {
        let app = change.app
        return ["-e",script(change),"--",app.path,app.executable,
                "\(app.volume):\(app.file):\(Int(app.modified.timeIntervalSince1970))",change.listDigest ?? ""]
    }
    private static func requestAuthorization(_ change: FirewallChange) -> Authorization {
        guard change.listDigest?.count == 64 else { return .failed }
        switch run("/usr/bin/osascript",arguments(change))?.trimmingCharacters(in:.whitespacesAndNewlines) {
        case "done": return .finished
        case "cancelled": return .cancelled
        default: return .failed
        }
    }

    private static func run(_ path: String, _ arguments: [String]) -> String? {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath:path)
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        process.environment = ["PATH":"/usr/bin:/bin:/usr/sbin:/sbin","LC_ALL":"C","LANG":"C"]
        do { try process.run() } catch { return nil }
        let timeout = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global(qos:.utility).asyncAfter(deadline:.now() + (path == tool ? 5 : 120),execute:timeout)
        defer { timeout.cancel() }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return String(data:data,encoding:.utf8)
    }
}
