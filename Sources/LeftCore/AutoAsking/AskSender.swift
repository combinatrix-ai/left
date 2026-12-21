import Foundation

public enum AskKind: Equatable, Sendable {
    case startWindow
    case prompt(String, directory: String)
}

public struct AskRequest: Equatable, Sendable {
    public let account: AccountID
    public let kind: AskKind

    public init(account: AccountID, kind: AskKind) {
        self.account = account
        self.kind = kind
    }
}

public struct AskResult: Equatable, Sendable {
    public let outcome: AskOutcome
    /// The reply, or why it failed.
    public let reply: String?

    public init(_ outcome: AskOutcome, reply: String? = nil) {
        self.outcome = outcome
        self.reply = reply
    }
}

/// Sends one message through an account's own CLI. Never throws: every problem is a `failed` result.
public protocol AskSender: Sendable {
    func send(_ request: AskRequest) async -> AskResult
}

/// How each vendor CLI is called. Kept apart from spawning so the exact command lines can be checked.
enum AskCommandLine {
    struct Command: Equatable {
        let executable: String
        let arguments: [String]
        let environment: [String: String?]
    }

    static func make(_ request: AskRequest, home: URL) -> Command {
        let hi: Bool
        let prompt: String
        switch request.kind {
        case .startWindow: (hi, prompt) = (true, "hi")
        case .prompt(let text, _): (hi, prompt) = (false, text)
        }
        switch request.account.kind {
        case .claude:
            let args = hi
                ? ["-p", prompt, "--model", "haiku", "--no-session-persistence", "--tools", "", "--setting-sources", "",
                   "--strict-mcp-config", "--disable-slash-commands", "--system-prompt", "Reply with OK.", "--output-format", "json"]
                : ["-p", prompt, "--permission-mode", "auto", "--output-format", "json"]
            return Command(executable: "claude", arguments: args, environment: ["CLAUDE_CONFIG_DIR": request.account.absoluteDir(home: home)])
        case .codex:
            let args = hi ? ["exec", "--ephemeral", "--skip-git-repo-check", "-s", "read-only", prompt] : ["exec", "--skip-git-repo-check", "--approve-for-me", prompt]
            return Command(executable: "codex", arguments: args, environment: ["CODEX_HOME": request.account.absoluteDir(home: home)])
        case .antigravity:
            let args = hi ? ["-p", prompt] : ["-p", prompt, "--mode", "auto", "--output-format", "json"]
            return Command(executable: "agy", arguments: args, environment: ["AGY_CLI_DISABLE_AUTO_UPDATE": "true"])
        }
    }
}

/// Turns what a CLI printed into an outcome.
enum AskReply {
    static let maxLength = 20_000

    static func interpret(_ request: AskRequest, status: Int32, output: Data) -> AskResult {
        let isHi = request.kind == .startWindow
        let raw = String(decoding: output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        var text = raw
        var failed = status != 0
        var stopped = false

        if request.account.kind == .claude, let result = claudeResult(output) {
            text = result.text
            failed = failed || result.isError
            stopped = result.denials > 0
        }
        if text.count > maxLength { text = String(text.prefix(maxLength)) + "…" }

        if failed { return AskResult(.failed, reply: text.isEmpty ? "Exited with status \(status)" : text) }
        if stopped && !isHi { return AskResult(.stopped, reply: text) }
        return AskResult(isHi ? .ok : .done, reply: isHi ? nil : text)
    }

    /// `claude -p --output-format json` prints one result object; older versions printed an array of messages.
    static func claudeResult(_ data: Data) -> (isError: Bool, text: String, denials: Int)? {
        let parsed = try? JSONSerialization.jsonObject(with: data)
        let object = (parsed as? [String: Any]) ?? (parsed as? [[String: Any]])?.last { $0["type"] as? String == "result" }
        guard let object, object["type"] as? String == "result" else { return nil }
        return (object["is_error"] as? Bool ?? false, object["result"] as? String ?? "", (object["permission_denials"] as? [Any])?.count ?? 0)
    }
}

public struct LiveAskSender: AskSender {
    public var home: URL
    public var startTimeout: Double = 120
    public var taskTimeout: Double = 30 * 60

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.home = home
    }

    public func send(_ request: AskRequest) async -> AskResult {
        let command = AskCommandLine.make(request, home: home)
        guard let executable = Executables.find(command.executable) else { return AskResult(.failed, reply: "\(command.executable) is not installed") }
        if request.account.kind != .antigravity, let dir = request.account.absoluteDir(home: home), !Self.isDirectory(dir) {
            return AskResult(.failed, reply: "\(request.account.dir ?? dir) does not exist")
        }

        let directory: URL
        let isPrivate: Bool
        switch request.kind {
        case .startWindow:
            // A "hi" runs in an empty folder so no project file or setting is read.
            directory = FileManager.default.temporaryDirectory.appendingPathComponent("left-ask-\(UUID().uuidString)")
            do { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) } catch {
                return AskResult(.failed, reply: "\(error)")
            }
            isPrivate = true
        case .prompt(_, let written):
            let path = written == "~" ? home.path : written.hasPrefix("~/") ? home.appendingPathComponent(String(written.dropFirst(2))).path : written
            guard Self.isDirectory(path) else { return AskResult(.failed, reply: "\(path) does not exist") }
            directory = URL(fileURLWithPath: path)
            isPrivate = false
        }
        defer { if isPrivate { try? FileManager.default.removeItem(at: directory) } }

        let spec = SpawnSpec(executable: executable, arguments: command.arguments, environment: command.environment, workingDirectory: directory)
        do {
            guard let (status, output) = try await runCapturing(spec, timeout: isPrivate ? startTimeout : taskTimeout) else {
                return AskResult(.failed, reply: "Timed out")
            }
            return AskReply.interpret(request, status: status, output: output)
        } catch {
            return AskResult(.failed, reply: "\(error)")
        }
    }

    private static func isDirectory(_ path: String) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
    }
}
