import Foundation

public enum AskKind: Equatable, Sendable {
    /// `group`: the Antigravity quota group to start; the "hi" goes to a model of that group.
    case startWindow(group: String?)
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

    /// `model` is the Antigravity model a group's "hi" goes to; other accounts ignore it.
    static func make(_ request: AskRequest, home: URL, model: String? = nil) -> Command {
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
            let args = hi ? ["-p", prompt] + (model.map { ["--model", $0] } ?? []) : ["-p", prompt, "--mode", "auto", "--output-format", "json"]
            return Command(executable: "agy", arguments: args, environment: ["AGY_CLI_DISABLE_AUTO_UPDATE": "true"])
        }
    }
}

extension AskKind {
    var isStart: Bool {
        if case .startWindow = self { return true }
        return false
    }
}

/// Which `agy` model starts a quota group's window. Pure, so the choice can be tested on real `agy models` output.
enum AntigravityModels {
    /// Ids in `group`, from `agy models` output (`<id>\t<display name>` per line, after a "Fetching…" line).
    /// "Gemini" holds the `gemini-` ids; any other group holds the rest.
    static func ids(in output: String, group: String) -> [String] {
        let isGemini = group.lowercased() == "gemini"
        return output.split(whereSeparator: \.isNewline).compactMap { line -> String? in
            guard line.contains("\t"), let id = line.split(separator: "\t").first.map({ $0.trimmingCharacters(in: .whitespaces) }),
                  !id.isEmpty, id.hasPrefix("gemini-") == isGemini else { return nil }
            return id
        }
    }

    /// The lightest model of the group: a `-low` one if any, preferring haiku, flash, mini, then sonnet, else the first.
    static func lightest(in output: String, group: String) -> String? {
        let all = ids(in: output, group: group)
        let pool = all.filter { $0.hasSuffix("-low") }
        let candidates = pool.isEmpty ? all : pool
        for word in ["haiku", "flash", "mini", "sonnet"] {
            if let match = candidates.first(where: { $0.contains(word) }) { return match }
        }
        return candidates.first
    }
}

/// Turns what a CLI printed into an outcome.
enum AskReply {
    static let maxLength = 20_000

    static func interpret(_ request: AskRequest, status: Int32, output: Data) -> AskResult {
        let isHi = request.kind.isStart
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
    public var modelsTimeout: Double = 20

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.home = home
    }

    public func send(_ request: AskRequest) async -> AskResult {
        var model: String?
        if request.account.kind == .antigravity, case .startWindow(let group?) = request.kind {
            let (id, failure) = await antigravityModel(group: group)
            if let failure { return failure }
            model = id
        }
        let command = AskCommandLine.make(request, home: home, model: model)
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

    /// Asks `agy models` for a model of the group. Sends nothing to a model.
    private func antigravityModel(group: String) async -> (model: String?, failure: AskResult?) {
        guard let agy = Executables.find("agy") else { return (nil, AskResult(.failed, reply: "agy is not installed")) }
        let spec = SpawnSpec(
            executable: agy, arguments: ["models"], environment: ["AGY_CLI_DISABLE_AUTO_UPDATE": "true"],
            workingDirectory: FileManager.default.temporaryDirectory)
        do {
            guard let (status, output) = try await runCapturing(spec, timeout: modelsTimeout), status == 0 else {
                return (nil, AskResult(.failed, reply: "agy models failed, so no \(group) model was chosen"))
            }
            guard let id = AntigravityModels.lightest(in: String(decoding: output, as: UTF8.self), group: group) else {
                return (nil, AskResult(.failed, reply: "No \(group) model found in agy models"))
            }
            return (id, nil)
        } catch {
            return (nil, AskResult(.failed, reply: "\(error)"))
        }
    }

    private static func isDirectory(_ path: String) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
    }
}
