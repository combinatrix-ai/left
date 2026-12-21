import Foundation

public enum AccountEditError: Error, Equatable, LocalizedError {
    case relativeDir(String)
    case duplicate(existing: String)
    case dirOnAntigravity

    public var errorDescription: String? {
        switch self {
        case .relativeDir(let path): "'\(path)' is not an absolute path"
        case .duplicate(let name): "Already listed as \(name)"
        case .dirOnAntigravity: "Antigravity has a single account and takes no folder"
        }
    }
}

/// What "−" does to an account: discovery would bring it straight back, so it is hidden; otherwise its entry goes.
public enum RemovalOutcome: Equatable, Sendable {
    case hidden
    case removed
}

extension AccountID {
    /// The directory as stored in config: `~/...` under home, absolute elsewhere, nil for the provider's default
    /// folder (empty input, or the default folder spelled out). Relative paths are refused.
    public static func normalizedDir(_ input: String, kind: ProviderKind, home: URL) throws -> String? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, kind != .antigravity else { return nil }
        let absolute: String
        if text == "~" {
            absolute = home.path
        } else if text.hasPrefix("~/") {
            absolute = home.appendingPathComponent(String(text.dropFirst(2))).path
        } else if text.hasPrefix("/") {
            absolute = text
        } else {
            throw AccountEditError.relativeDir(text)
        }
        let path = URL(fileURLWithPath: absolute).standardized.path
        let homePath = URL(fileURLWithPath: home.path).standardized.path
        if path == homePath + "/." + kind.rawValue { return nil }
        if path == homePath { return "~" }
        return path.hasPrefix(homePath + "/") ? "~" + path.dropFirst(homePath.count) : path
    }
}

extension Config {
    /// Writes the new account into `accounts`, after the ones already there, and returns it.
    /// A duplicate of anything listed (hidden ones included) is refused, naming the existing account.
    @discardableResult
    public mutating func addAccount(_ id: AccountID, discovered: [AccountID]) throws -> ResolvedAccount {
        if id.kind == .antigravity, id.dir != nil { throw AccountEditError.dirOnAntigravity }
        let listed = resolve(discovered: discovered)
        if let existing = listed.first(where: { $0.id == id }) { throw AccountEditError.duplicate(existing: existing.name) }
        adopt(listed)
        accounts.append(AccountConfig(id: id.description, key: "", title: id.dir == nil ? .min : .off))
        let resolved = resolve(discovered: discovered)
        adopt(resolved)
        return resolved.first { $0.id == id }!
    }

    /// Hides a discovered account and deletes a manual one. Nil when no listed account has this id.
    @discardableResult
    public mutating func removeAccount(_ id: AccountID, discovered: [AccountID]) -> RemovalOutcome? {
        let listed = resolve(discovered: discovered)
        guard listed.contains(where: { $0.id == id }) else { return nil }
        adopt(listed)
        guard discovered.contains(id) else {
            accounts.removeAll { $0.id == id.description }
            return .removed
        }
        guard let index = accounts.firstIndex(where: { $0.id == id.description }) else { return nil }
        accounts[index].hidden = true
        return .hidden
    }

    /// An account by its full id (`claude:~/.claude-acme`) or its key letter.
    public static func find(_ text: String, in accounts: [ResolvedAccount]) -> ResolvedAccount? {
        accounts.first { $0.id.description == text } ?? accounts.first { $0.key == text }
    }
}

extension ResolvedAccount {
    public func removalOutcome(discovered: [AccountID]) -> RemovalOutcome {
        discovered.contains(id) ? .hidden : .removed
    }
}
