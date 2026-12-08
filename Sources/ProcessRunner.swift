import Foundation

struct ProcessOutput: Sendable {
    var status: Int32
    var stdout = Data()
    var stderr = ""
    var timedOut = false

    var succeeded: Bool { status == 0 && !timedOut }
    var text: String {
        String(decoding: stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Runs a command line tool without ever blocking the caller:
/// both pipes are always drained, and cancellation or a timeout stops the tool.
final class ProcessRunner: @unchecked Sendable {
    private let process = Process()
    private let lock = NSLock()
    private var isStopped = false
    private var didTimeOut = false

    /// - Parameter onLine: called on a background thread for each stdout line.
    ///   When set, stdout is streamed instead of collected.
    static func run(
        _ path: String,
        _ arguments: [String],
        environment: [String: String]? = nil,
        timeout: TimeInterval? = nil,
        onLine: (@Sendable (String) -> Void)? = nil
    ) async -> ProcessOutput {
        let runner = ProcessRunner()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(returning: runner.execute(path, arguments, environment, timeout, onLine))
                }
            }
        } onCancel: {
            runner.stop()
        }
    }

    private func execute(
        _ path: String, _ arguments: [String], _ environment: [String: String]?,
        _ timeout: TimeInterval?, _ onLine: (@Sendable (String) -> Void)?
    ) -> ProcessOutput {
        let out = Pipe(), err = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        if let environment { process.environment = environment }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = out
        process.standardError = err

        lock.lock()
        if isStopped {
            lock.unlock()
            return ProcessOutput(status: -1, stderr: "Cancelled")
        }
        do {
            try process.run()
            lock.unlock()
        } catch {
            lock.unlock()
            return ProcessOutput(status: -1, stderr: error.localizedDescription)
        }

        let collected = Collected()
        let readers = DispatchGroup()
        DispatchQueue.global(qos: .userInitiated).async(group: readers) {
            Self.read(out.fileHandleForReading, into: collected, onLine: onLine)
        }
        DispatchQueue.global(qos: .utility).async(group: readers) {
            while let chunk = try? err.fileHandleForReading.read(upToCount: 65_536), !chunk.isEmpty {
                collected.appendError(chunk)
            }
        }

        var watchdog: DispatchWorkItem?
        if let timeout {
            let item = DispatchWorkItem { [weak self] in self?.stop(timedOut: true) }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: item)
            watchdog = item
        }

        process.waitUntilExit()
        watchdog?.cancel()
        // A leftover grandchild can keep the pipes open, so don't wait for EOF forever.
        _ = readers.wait(timeout: .now() + 5)

        lock.lock()
        defer { lock.unlock() }
        let (stdout, stderr) = collected.snapshot()
        return ProcessOutput(status: process.terminationStatus, stdout: stdout, stderr: stderr, timedOut: didTimeOut)
    }

    private func stop(timedOut: Bool = false) {
        lock.lock()
        defer { lock.unlock() }
        isStopped = true
        guard process.isRunning else { return }
        didTimeOut = timedOut
        // SIGINT lets yt-dlp stop its own ffmpeg child; SIGKILL is the fallback.
        process.interrupt()
        DispatchQueue.global().asyncAfter(deadline: .now() + 3) { [process] in
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
    }

    private static func read(_ handle: FileHandle, into collected: Collected, onLine: (@Sendable (String) -> Void)?) {
        var buffer = Data()
        func emit(_ data: Data) {
            let line = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            if !line.isEmpty { onLine?(line) }
        }
        // availableData returns as soon as there is output, which live progress needs.
        while case let chunk = handle.availableData, !chunk.isEmpty {
            guard onLine != nil else {
                collected.appendOutput(chunk)
                continue
            }
            buffer.append(chunk)
            while let newline = buffer.firstIndex(of: 0x0A) {
                emit(Data(buffer[..<newline]))
                buffer = Data(buffer[buffer.index(after: newline)...])
            }
        }
        emit(buffer)
    }

    private final class Collected: @unchecked Sendable {
        private let lock = NSLock()
        private var output = Data()
        private var error = Data()

        func appendOutput(_ data: Data) { lock.withLock { output.append(data) } }
        func appendError(_ data: Data) {
            lock.withLock {
                error.append(data)
                if error.count > 65_536 { error = Data(error.suffix(32_768)) }
            }
        }
        func snapshot() -> (Data, String) {
            lock.withLock {
                (output, String(decoding: error, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
    }
}
