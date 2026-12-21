import Foundation

struct SpawnSpec: Sendable {
    let executable: URL
    let arguments: [String]
    /// Set to a value, or `nil` to remove the variable from the inherited environment.
    let environment: [String: String?]
    let workingDirectory: URL
}

enum SpawnError: Error {
    case cannotLaunch(String)
}

/// A child process we talk to in lines. Stdout arrives as an `AsyncStream` of lines; stderr is discarded.
/// One task reads (`nextLine`), any task may `send` or `terminate`.
final class ProcessSession: @unchecked Sendable {
    private let process = Process()
    private let input = Pipe()
    private var iterator: AsyncStream<String>.Iterator

    init(_ spec: SpawnSpec) throws {
        signal(SIGPIPE, SIG_IGN)
        var environment = ProcessInfo.processInfo.environment
        for (key, value) in spec.environment { environment[key] = value }
        process.executableURL = spec.executable
        process.arguments = spec.arguments
        process.environment = environment
        process.currentDirectoryURL = spec.workingDirectory
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice

        let buffer = LineBuffer()
        let stream = AsyncStream<String> { continuation in
            output.fileHandleForReading.readabilityHandler = { handle in
                let chunk = handle.availableData
                guard !chunk.isEmpty else {
                    handle.readabilityHandler = nil
                    continuation.finish()
                    return
                }
                for line in buffer.append(chunk) { continuation.yield(line) }
            }
        }
        iterator = stream.makeAsyncIterator()
        do { try process.run() } catch { throw SpawnError.cannotLaunch(error.localizedDescription) }
    }

    func send(_ line: String) {
        try? input.fileHandleForWriting.write(contentsOf: Data((line + "\n").utf8))
    }

    /// The next stdout line, or nil once the process closed stdout (or the task was cancelled).
    func nextLine() async -> String? { await iterator.next() }

    func closeInput() { try? input.fileHandleForWriting.close() }

    func terminate() {
        closeInput()
        if process.isRunning { process.terminate() }
    }
}

private final class LineBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var pending = Data()

    func append(_ chunk: Data) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        pending.append(chunk)
        var lines: [String] = []
        while let newline = pending.firstIndex(of: 0x0A) {
            lines.append(String(decoding: pending[pending.startIndex..<newline], as: UTF8.self))
            pending = Data(pending[(newline + 1)...])
        }
        return lines
    }
}

/// Runs `body` and gives up after `seconds`, cancelling it. Returns nil on timeout.
func withTimeout<T: Sendable>(seconds: Double, _ body: @escaping @Sendable () async -> T) async -> T? {
    await withTaskGroup(of: T?.self) { group in
        group.addTask { await body() }
        group.addTask {
            try? await Task.sleep(for: .seconds(seconds))
            return nil
        }
        let first = await group.next() ?? nil
        group.cancelAll()
        return first
    }
}

/// Runs a command to completion and returns stdout; nil on timeout. Stdin is closed immediately.
func runOnce(_ spec: SpawnSpec, timeout: Double) async throws -> Data? {
    let session = try ProcessSession(spec)
    defer { session.terminate() }
    session.closeInput()
    return await withTimeout(seconds: timeout) { () async -> Data in
        var text = ""
        while let line = await session.nextLine() { text += line + "\n" }
        return Data(text.utf8)
    }
}
