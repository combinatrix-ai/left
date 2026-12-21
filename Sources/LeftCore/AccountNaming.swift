import Foundation

extension AccountID {
    /// `claude`, `claude · acme`, `claude · team/acme`, `codex · acme`, `antigravity`.
    public var displayName: String {
        guard let suffix = Self.suffix(kind: kind, dir: dir) else { return kind.rawValue }
        return "\(kind.rawValue) · \(suffix)"
    }

    /// The part of the directory name after `.claude-` / `.codex-`, nested levels joined by `/`.
    static func suffix(kind: ProviderKind, dir: String?) -> String? {
        guard let dir else { return nil }
        let prefix = ".\(kind.rawValue)"
        let parts = dir.split(separator: "/").map(String.init).filter { $0 != "~" }
        let suffixes = parts.compactMap { part -> String? in
            guard part.hasPrefix(prefix) else { return nil }
            let rest = part.dropFirst(prefix.count).drop { $0 == "-" }
            return rest.isEmpty ? nil : String(rest)
        }
        return suffixes.isEmpty ? parts.last : suffixes.joined(separator: "/")
    }

    /// Absolute path handed to the provider CLI, or nil for its default location.
    public func absoluteDir(home: URL) -> String? {
        guard let dir else { return nil }
        if dir == "~" { return home.path }
        if dir.hasPrefix("~/") { return home.appendingPathComponent(String(dir.dropFirst(2))).path }
        return dir
    }
}

public func abbreviateHome(_ url: URL, home: URL) -> String {
    let path = url.path
    let homePath = home.path
    return path.hasPrefix(homePath + "/") ? "~" + path.dropFirst(homePath.count) : path
}
