import Foundation


/// Reads one account's quota. Never throws: every problem becomes `.failed`, so one account cannot sink the rest.
public protocol AccountFetcher: Sendable {
    func fetch(_ account: AccountID) async -> AccountStatus
}

/// Talks to the provider CLIs. They use their own sign-in; left only picks the account through
/// `CLAUDE_CONFIG_DIR` / `CODEX_HOME` and never reads or writes credentials.
public struct LiveFetcher: AccountFetcher {
    public var home: URL
    public var claudeTimeout: Double = 45
    public var codexTimeout: Double = 45
    public var antigravityTimeout: Double = 60

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.home = home
    }

    public func fetch(_ account: AccountID) async -> AccountStatus {
        if account.kind != .antigravity, let dir = account.absoluteDir(home: home), !Self.isDirectory(dir) {
            return .failed(.folderMissing(path: account.dir ?? dir))
        }
        switch account.kind {
        case .claude: return await fetchClaude(account)
        case .codex: return await fetchCodex(account)
        case .antigravity: return await fetchAntigravity(account)
        }
    }

    private static func isDirectory(_ path: String) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
    }

    // MARK: Claude

    private func fetchClaude(_ account: AccountID) async -> AccountStatus {
        await withPrivateDirectory { cwd in
            guard let executable = Executables.find("claude") else { return .failed(.cliMissing(name: "claude")) }
            let spec = SpawnSpec(
                executable: executable,
                arguments: ["--output-format", "stream-json", "--verbose", "--input-format", "stream-json"],
                environment: ["CLAUDE_CONFIG_DIR": account.absoluteDir(home: home)],
                workingDirectory: cwd)
            return await converse(spec, name: "claude", timeout: claudeTimeout) { session in
                session.send(#"{"type":"control_request","request_id":"i1","request":{"subtype":"initialize"}}"#)
                guard let initialized = await Self.awaitLine(session, matching: { Self.claudeRequestID($0) == "i1" }) else { return nil }
                if !Self.isSuccess(initialized) { return initialized }
                session.send(#"{"type":"control_request","request_id":"u1","request":{"subtype":"get_usage","skip_behaviors":true}}"#)
                return await Self.awaitLine(session, matching: { Self.claudeRequestID($0) == "u1" })
            } parse: {
                ClaudeUsageParser.parse($0, account: account, profile: try? Data(contentsOf: ClaudeUsageParser.profileURL(for: account, home: home)))
            }
        }
    }

    private static func claudeRequestID(_ line: Data) -> String? {
        let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any]
        guard object?["type"] as? String == "control_response" else { return nil }
        return (object?["response"] as? [String: Any])?["request_id"] as? String
    }

    private static func isSuccess(_ line: Data) -> Bool {
        let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any]
        return (object?["response"] as? [String: Any])?["subtype"] as? String == "success"
    }

    // MARK: Codex

    private func fetchCodex(_ account: AccountID) async -> AccountStatus {
        await withPrivateDirectory { cwd in
            guard let executable = Executables.find("codex") else { return .failed(.cliMissing(name: "codex")) }
            let spec = SpawnSpec(
                executable: executable, arguments: ["-s", "read-only", "-a", "never", "app-server"],
                environment: ["CODEX_HOME": account.absoluteDir(home: home)], workingDirectory: cwd)
            return await converse(spec, name: "codex", timeout: codexTimeout) { session in
                session.send(#"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"left","version":"\#(leftVersion)"},"capabilities":{"experimentalApi":true}}}"#)
                guard let initialized = await Self.awaitLine(session, matching: { Self.rpcID($0) == 1 }) else { return nil }
                if Self.hasRPCError(initialized) { return initialized }
                session.send(#"{"method":"initialized"}"#)
                session.send(#"{"id":2,"method":"account/rateLimits/read"}"#)
                return await Self.awaitLine(session, matching: { Self.rpcID($0) == 2 })
            } parse: { CodexRateLimitsParser.parse($0, account: account) }
        }
    }

    private static func rpcID(_ line: Data) -> Int? {
        (try? JSONSerialization.jsonObject(with: line) as? [String: Any])?["id"] as? Int
    }

    private static func hasRPCError(_ line: Data) -> Bool {
        (try? JSONSerialization.jsonObject(with: line) as? [String: Any])?["error"] != nil
    }

    // MARK: Antigravity

    private func fetchAntigravity(_ account: AccountID) async -> AccountStatus {
        await withPrivateDirectory { cwd in
            guard let executable = Executables.find("agy") else { return .failed(.cliMissing(name: "agy")) }
            let spec = SpawnSpec(
                executable: executable, arguments: ["usage", "--json"],
                environment: ["AGY_CLI_DISABLE_AUTO_UPDATE": "true"], workingDirectory: cwd)
            do {
                guard let output = try await runOnce(spec, timeout: antigravityTimeout) else { return .failed(.timedOut) }
                return AntigravityUsageParser.parse(output)
            } catch {
                return .failed(.unexpected(message: "\(error)"))
            }
        }
    }

    // MARK: Shared

    /// Spawns, runs `exchange` under the timeout, always kills the child, and parses the answer.
    private func converse(
        _ spec: SpawnSpec, name: String, timeout: Double,
        exchange: @escaping @Sendable (ProcessSession) async -> Data?,
        parse: (Data) -> AccountStatus
    ) async -> AccountStatus {
        let session: ProcessSession
        do { session = try ProcessSession(spec) } catch { return .failed(.unexpected(message: "\(error)")) }
        defer { session.terminate() }
        let outcome = await withTimeout(seconds: timeout) { await exchange(session) }
        guard let outcome else { return .failed(.timedOut) }
        guard let answer = outcome else { return .failed(.unexpected(message: "\(name) exited without answering")) }
        return parse(answer)
    }

    private static func awaitLine(_ session: ProcessSession, matching match: (Data) -> Bool) async -> Data? {
        while let line = await session.nextLine() {
            let data = Data(line.utf8)
            if match(data) { return data }
        }
        return nil
    }

    /// Each fetch gets a throwaway working directory so CLIs never pick up project settings or history.
    private func withPrivateDirectory(_ body: (URL) async -> AccountStatus) async -> AccountStatus {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("left-\(UUID().uuidString)")
        do { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) } catch {
            return .failed(.unexpected(message: "\(error)"))
        }
        defer { try? FileManager.default.removeItem(at: directory) }
        return await body(directory)
    }
}
