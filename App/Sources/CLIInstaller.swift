import Foundation

/// Puts a symlink to the `left` binary bundled in Left.app on the user's PATH. Nothing is copied or overwritten:
/// an existing file that is not our symlink is left alone.
struct CLIInstaller {
    enum Status: Equatable {
        case bundledMissing
        case notInstalled
        case installed(URL)
        /// A `left` is there but it is not a link into this app (another copy, or a stale link).
        case conflict(URL)
    }

    let bundled: URL?
    let home: URL
    private let fm = FileManager.default

    init(bundled: URL? = Bundle.main.url(forResource: "left", withExtension: nil), home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.bundled = bundled
        self.home = home
    }

    var candidates: [URL] {
        [URL(fileURLWithPath: "/usr/local/bin/left"), home.appendingPathComponent(".local/bin/left")]
    }

    var status: Status {
        guard let bundled else { return .bundledMissing }
        for link in candidates {
            guard (try? fm.attributesOfItem(atPath: link.path)) != nil || (try? fm.destinationOfSymbolicLink(atPath: link.path)) != nil else { continue }
            if let target = try? fm.destinationOfSymbolicLink(atPath: link.path),
               URL(fileURLWithPath: target).standardizedFileURL == bundled.standardizedFileURL { return .installed(link) }
            return .conflict(link)
        }
        return .notInstalled
    }

    /// `/usr/local/bin` when it exists and is writable, otherwise `~/.local/bin`.
    var target: URL {
        let shared = candidates[0].deletingLastPathComponent()
        return fm.isWritableFile(atPath: shared.path) ? candidates[0] : candidates[1]
    }

    var targetIsOnPath: Bool {
        let dir = target.deletingLastPathComponent().path
        return (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").contains { String($0) == dir }
    }

    @discardableResult
    func install() throws -> URL {
        guard let bundled else { throw CocoaError(.fileNoSuchFile) }
        let link = target
        try fm.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        if (try? fm.destinationOfSymbolicLink(atPath: link.path)) != nil { try fm.removeItem(at: link) }
        try fm.createSymbolicLink(at: link, withDestinationURL: bundled)
        return link
    }

    func uninstall() throws {
        if case .installed(let link) = status { try fm.removeItem(at: link) }
    }
}
