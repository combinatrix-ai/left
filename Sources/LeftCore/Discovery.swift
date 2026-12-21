import Foundation

/// Finds signed-in-looking accounts from directory names alone. Only non-credential files are
/// checked for existence, and nothing is ever opened.
public enum Discovery {
    public static func accounts(home: URL, hasExecutable: (String) -> Bool = { Executables.find($0) != nil }) -> [AccountID] {
        var found: [AccountID] = []
        if isDirectory(home.appendingPathComponent(".claude")) { found.append(AccountID(kind: .claude, dir: nil)) }
        for name in children(of: home, prefix: ".claude-") {
            let dir = home.appendingPathComponent(name)
            if looksLikeClaudeConfig(dir) { found.append(AccountID(kind: .claude, dir: "~/\(name)")) }
            for nested in children(of: dir, prefix: ".claude") where looksLikeClaudeConfig(dir.appendingPathComponent(nested)) {
                found.append(AccountID(kind: .claude, dir: "~/\(name)/\(nested)"))
            }
        }
        if isDirectory(home.appendingPathComponent(".codex")) { found.append(AccountID(kind: .codex, dir: nil)) }
        for name in children(of: home, prefix: ".codex-") where looksLikeCodexHome(home.appendingPathComponent(name)) {
            found.append(AccountID(kind: .codex, dir: "~/\(name)"))
        }
        if hasExecutable("agy") { found.append(AccountID(kind: .antigravity, dir: nil)) }
        return found
    }

    private static func looksLikeClaudeConfig(_ dir: URL) -> Bool {
        exists(dir.appendingPathComponent(".claude.json")) || exists(dir.appendingPathComponent("settings.json"))
            || isDirectory(dir.appendingPathComponent("projects"))
    }

    private static func looksLikeCodexHome(_ dir: URL) -> Bool {
        exists(dir.appendingPathComponent("config.toml")) || isDirectory(dir.appendingPathComponent("sessions"))
    }

    private static func children(of dir: URL, prefix: String) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return names.filter { $0.hasPrefix(prefix) && isDirectory(dir.appendingPathComponent($0)) }.sorted()
    }

    private static func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    private static func isDirectory(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }
}

public enum Executables {
    /// Looks on PATH first, then the usual install locations a GUI-launched app would miss.
    public static func find(_ name: String, path: String? = ProcessInfo.processInfo.environment["PATH"]) -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let fallbacks = ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "\(home)/.claude/local", "\(home)/.antigravity/bin"]
        let directories = (path ?? "").split(separator: ":").map(String.init) + fallbacks
        for directory in directories {
            let candidate = URL(fileURLWithPath: directory).appendingPathComponent(name)
            if FileManager.default.isExecutableFile(atPath: candidate.path) { return candidate }
        }
        return nil
    }
}
