import Foundation
import LeftCore

let usage = """
left - how much quota is left on your AI coding subscriptions

usage: left [options]
       left accounts [add|remove|check ...]
       left graph [key]
       left history [key|id] [--json]

  (none)             one line: title accounts only
  -v, --verbose      every visible window, reset times, pace (%/day, surplus), spend and reset credits
  --short            compact title text from the template (default: C63 X73 G100)
  --format <tmpl>    render a template: {key} {min} {5h} {week} {month} {pace} {reset}, {each}...{/each}
  --json             the raw snapshot as JSON
  --refresh          ignore the 60 s cache and fetch now
  accounts           list accounts with key, category, status and directory
  accounts add <claude|codex|antigravity> [dir]
                     add an account discovery does not find; [dir] is CLAUDE_CONFIG_DIR / CODEX_HOME
  accounts remove <id-or-key>
                     hide a discovered account, or delete a manually added one
  accounts check <claude|codex|antigravity> [dir]
                     read the quota once and print it (exit 0 ok, 2 failed); never logs in
  graph [key]        ASCII chart of the current week and month of each account (or one account)
  history [key|id]   the latest logged readings and fetch outcomes; --json for the raw lines
  -h, --help         this help

exit codes: 0 ok, 1 a title window is below the warn level, 2 an account failed
config: ~/.config/left/config.json (optional)
"""

enum Mode {
    case line, verbose, short, format(String), json, accounts
}

struct Options {
    var mode = Mode.line
    var refresh = false
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("left: \(message)\n".utf8))
    exit(64)
}

func parse(_ arguments: [String]) -> Options {
    var options = Options()
    var index = 0
    while index < arguments.count {
        switch arguments[index] {
        case "-h", "--help": print(usage); exit(0)
        case "--version": print("left \(leftVersion)"); exit(0)
        case "-v", "--verbose": options.mode = .verbose
        case "--short": options.mode = .short
        case "--json": options.mode = .json
        case "--refresh": options.refresh = true
        case "accounts": options.mode = .accounts
        case "--format":
            index += 1
            guard index < arguments.count else { fail("--format needs a template") }
            options.mode = .format(arguments[index])
        default: fail("unknown argument '\(arguments[index])' (try --help)")
        }
        index += 1
    }
    return options
}

let arguments = Array(CommandLine.arguments.dropFirst())
let home = FileManager.default.homeDirectoryForCurrentUser
let paths = LeftPaths.standard(home: home)

func accountID(_ words: ArraySlice<String>) -> AccountID {
    guard let kind = words.first.flatMap(ProviderKind.init(rawValue:)) else { fail("expected claude, codex or antigravity") }
    guard words.count <= 2 else { fail("too many arguments (try --help)") }
    var dir = words.dropFirst().first ?? ""
    if !dir.isEmpty, !dir.hasPrefix("/"), !dir.hasPrefix("~") {
        dir = URL(fileURLWithPath: dir, relativeTo: URL(fileURLWithPath: FileManager.default.currentDirectoryPath)).standardized.path
    }
    do {
        guard kind != .antigravity || dir.isEmpty else { throw AccountEditError.dirOnAntigravity }
        return AccountID(kind: kind, dir: try AccountID.normalizedDir(dir, kind: kind, home: home))
    } catch { fail("\(error.localizedDescription)") }
}

/// `left accounts add|remove|check`. Editing refuses to touch a config it cannot read.
func runAccountsCommand(_ words: ArraySlice<String>) async -> Never {
    let discovered = Discovery.accounts(home: home)
    switch words.first {
    case "check":
        let id = accountID(words.dropFirst())
        let status = await LiveFetcher(home: home).fetch(id)
        print(([id.description] + AccountCheck.lines(status)).joined(separator: "\n"))
        exit(AccountCheck.exitCode(status))
    case "add", "remove":
        var config: Config
        do { config = try Config.load(from: paths.config) } catch { fail("unreadable \(paths.config.path): \(error)") }
        do {
            if words.first == "add" {
                let added = try config.addAccount(accountID(words.dropFirst()), discovered: discovered)
                try config.save(to: paths.config)
                print("added \(added.id) as \(added.key)")
            } else {
                guard words.count == 2, let target = Config.find(words[words.startIndex + 1], in: config.resolve(discovered: discovered)) else {
                    fail("no account matches; use an id or key from `left accounts`")
                }
                let outcome = config.removeAccount(target.id, discovered: discovered)
                try config.save(to: paths.config)
                print("\(outcome == .hidden ? "hid" : "removed") \(target.id)")
            }
        } catch { fail("\(error.localizedDescription)") }
        exit(0)
    default:
        fail("accounts takes add, remove or check (try --help)")
    }
}

if arguments.first == "accounts", arguments.count > 1 { await runAccountsCommand(arguments.dropFirst()) }

func loadedConfig() -> Config {
    do { return try Config.load(from: paths.config) } catch {
        FileHandle.standardError.write(Data("left: ignoring unreadable \(paths.config.path): \(error)\n".utf8))
        return Config()
    }
}

/// An account named on the command line (id or key), or every visible account.
func accountsNamed(_ words: [String], in resolved: [ResolvedAccount]) -> [ResolvedAccount] {
    guard let word = words.first else { return resolved.filter { !$0.hidden } }
    guard words.count == 1, let account = Config.find(word, in: resolved) else { fail("no account matches; use an id or key from `left accounts`") }
    return [account]
}

/// `left history [key|id] [--json]`: reads the log only, never fetches.
func runHistoryCommand(_ words: [String]) -> Never {
    let config = loadedConfig()
    let resolved = config.resolve(discovered: Discovery.accounts(home: home))
    let wantsJSON = words.contains("--json")
    let selected = accountsNamed(words.filter { $0 != "--json" }, in: resolved)
    let store = HistoryStore(directory: paths.historyDirectory)
    let report = GraphReport()
    if wantsJSON {
        let encoder = LeftJSON.encoder(pretty: true)
        struct Log: Encodable { let account: String; let entries: [HistoryEntry] }
        do { print(String(decoding: try encoder.encode(selected.map { Log(account: $0.id.description, entries: store.entries($0.id)) }), as: UTF8.self)) }
        catch { fail("\(error)") }
    } else {
        for account in selected { print("\(account.name)\n\(report.history(store.entries(account.id)))") }
    }
    exit(0)
}

if arguments.first == "history" { runHistoryCommand(Array(arguments.dropFirst())) }
let isGraph = arguments.first == "graph"
let options = parse(isGraph ? [] : arguments)

var config = Config()
do { config = try Config.load(from: paths.config) } catch {
    FileHandle.standardError.write(Data("left: ignoring unreadable \(paths.config.path): \(error)\n".utf8))
}
let resolved = config.resolve(discovered: Discovery.accounts(home: home))
let fetchable = resolved.filter { !$0.hidden }.map(\.id)

let now = Date()
let snapshot = await Refresher.snapshot(
    accounts: fetchable, fetcher: LiveFetcher(home: home), paths: paths, forceRefresh: options.refresh, now: now)

if isGraph {
    let selected = accountsNamed(Array(arguments.dropFirst()), in: resolved)
    let store = HistoryStore(directory: paths.historyDirectory)
    var cycles: [(account: String, graph: CycleGraph)] = []
    for account in selected {
        guard case .ok(_, let windows, _)? = snapshot.accounts.first(where: { $0.account == account.id })?.status else { continue }
        let history = store.entries(account.id)
        let shown = windows.filter { account.showsInDropdown($0.id) }
        cycles += CycleGraph.cycles(windows: shown, history: history, now: now).map { (account.name, $0) }
    }
    print(GraphReport(now: now).graph(cycles))
    exit(0)
}

let views = Report.views(snapshot: snapshot, accounts: resolved, now: now)
let titleViews = Report.titleViews(views, accounts: resolved, display: config.display, now: now)
let color = isatty(STDOUT_FILENO) == 1 && ProcessInfo.processInfo.environment["NO_COLOR"] == nil
let renderer = Renderer(display: config.display, now: now, color: color)

switch options.mode {
case .line: print(renderer.oneLine(titleViews))
case .verbose: print(renderer.verbose(views))
case .short: print(Template.render(config.display.effectiveTemplate, views: titleViews, groupPick: config.display.groupPick, now: now, resetFormat: config.display.resetFormat).replacingOccurrences(of: "\n", with: " "))
case .format(let template): print(Template.render(template, views: titleViews, groupPick: config.display.groupPick, now: now, resetFormat: config.display.resetFormat))
case .json:
    let encoder = LeftJSON.encoder(pretty: true)
    encoder.userInfo[LeftJSON.paceClock] = now
    print(String(decoding: try encoder.encode(snapshot), as: UTF8.self))
case .accounts: print(renderer.accounts(resolved, snapshot: snapshot))
}
exit(Report.exitCode(views: views, titleViews: titleViews, display: config.display))
