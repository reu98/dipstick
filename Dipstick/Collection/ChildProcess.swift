import Foundation

/// Runs a one-shot command. Cancelling the task or passing the time limit kills its process group.
nonisolated enum ChildProcess {
    struct Output {
        let status: Int32
        let data: Data
    }

    struct TimedOut: Error {}

    // Bounds the memory a runaway command can take, and the final drain when a background job keeps writing.
    private static let outputLimit = 4_000_000

    /// `input` is a pipe this process holds open, and only the caller writes to or closes; nil is `/dev/null`.
    ///
    /// `onLine` gets each complete line of output on the reading queue, then nil once when the output ends,
    /// which can be before the process does.
    static func run(
        _ path: String,
        arguments: [String] = [],
        searchPath: [String]? = nil,
        input: Pipe? = Pipe(),
        timeLimit: Duration? = nil,
        onLine: (@Sendable (Data?) -> Void)? = nil
    ) async throws -> Output {
        let process = Process()
        process.executableURL = URL(filePath: path)
        process.arguments = arguments
        if let searchPath {
            var environment = ProcessInfo.processInfo.environment
            environment["PATH"] = searchPath.joined(separator: ":")
            process.environment = environment
        }
        let output = Pipe()
        process.standardInput = input ?? FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice

        let child = Child(process)
        let timer = timeLimit.map { limit in
            Task {
                try await Task.sleep(for: limit)
                child.end(TimedOut())
            }
        }
        defer { timer?.cancel() }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let queue = DispatchQueue(label: "ChildProcess")
                let descriptor = output.fileHandleForReading.fileDescriptor
                _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
                let received = Received()
                let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
                @Sendable func deliverLines() {
                    guard let onLine else { return }
                    while let end = received.data[received.lineStart...].firstIndex(of: UInt8(ascii: "\n")) {
                        onLine(received.data.subdata(in: received.lineStart..<end))
                        received.lineStart = end + 1
                    }
                }
                @Sendable func finish() {
                    source.cancel()
                    guard !received.isFinished else { return }
                    received.isFinished = true
                    onLine?(nil)
                }
                @Sendable func drain() {
                    var buffer = [UInt8](repeating: 0, count: 65_536)
                    while received.data.count < outputLimit {
                        let count = read(descriptor, &buffer, buffer.count)
                        if count == 0 { finish() }
                        guard count > 0 else { return }
                        received.data.append(contentsOf: buffer[..<count])
                        deliverLines()
                    }
                    finish()
                }
                source.setEventHandler { drain() }
                // Keeps the descriptor open for as long as the source watches it.
                source.setCancelHandler { _ = output }
                // The end of the process decides, not the end of output: a background job can keep that open.
                process.terminationHandler = { process in
                    queue.async {
                        if !source.isCancelled { drain() }
                        finish()
                        if let reason = child.reason {
                            continuation.resume(throwing: reason)
                        } else {
                            continuation.resume(returning: Output(status: process.terminationStatus, data: received.data))
                        }
                    }
                }
                source.resume()
                do {
                    try child.start()
                } catch {
                    source.cancel()
                    continuation.resume(throwing: error)
                }
            }
        } onCancel: {
            child.end(CancellationError())
        }
    }

    /// Touched only on the reading queue.
    private final class Received: @unchecked Sendable {
        var data = Data()
        var lineStart = 0
        var isFinished = false
    }

    private final class Child: @unchecked Sendable {
        private let process: Process
        private let lock = NSLock()
        private var endReason: (any Error)?

        init(_ process: Process) { self.process = process }

        var reason: (any Error)? { lock.withLock { endReason } }

        func start() throws {
            try lock.withLock {
                if let endReason { throw endReason }
                try process.run()
            }
        }

        func end(_ reason: any Error) {
            lock.withLock {
                guard endReason == nil else { return }
                endReason = reason
                guard process.isRunning else { return }
                let pid = process.processIdentifier
                // That Foundation puts a child in its own group is not documented.
                if getpgid(pid) == pid {
                    killpg(pid, SIGKILL)
                } else {
                    kill(pid, SIGKILL)
                }
            }
        }
    }
}
