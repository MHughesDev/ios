import Foundation

public struct CommandResult: Equatable, Sendable {
    public var exitCode: Int32
    public var stdout: Data
    public var stderr: Data

    public init(exitCode: Int32, stdout: Data = Data(), stderr: Data = Data()) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }

    public var out: String { String(decoding: stdout, as: UTF8.self) }
    public var err: String { String(decoding: stderr, as: UTF8.self) }
}

/// A process that keeps running after it was started (the UI runner's `xcodebuild` session).
public protocol RunningProcess: Sendable {
    var isRunning: Bool { get }
    /// The last few lines the process printed, for an error message when it dies.
    var outputTail: String { get }
    func terminate()
}

/// The seam for every program the backend runs (`xcrun simctl ...`, `xcrun xcodebuild ...`). The real runner starts
/// processes; tests run a scripted fake `xcrun` through the same runner, or substitute their own.
public protocol CommandRunner: Sendable {
    /// Runs to completion. Throws `BackendError.unavailable` when the program cannot be started and
    /// `BackendError.failed` when it exceeds `timeout` (it is terminated). A non-zero exit is not an error here.
    func run(_ executable: String, arguments: [String], environment: [String: String]?, timeout: TimeInterval)
        async throws -> CommandResult
    /// Starts a long-running process and returns at once.
    func start(_ executable: String, arguments: [String], environment: [String: String]?) throws -> any RunningProcess
}

private final class Buffer: @unchecked Sendable {
    private let lock = NSLock()
    private var bytes = Data()
    func append(_ data: Data) { lock.lock(); bytes.append(data); lock.unlock() }
    var data: Data { lock.lock(); defer { lock.unlock() }; return bytes }
}

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set() { lock.lock(); value = true; lock.unlock() }
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
}

private final class ProcessHandle: RunningProcess, @unchecked Sendable {
    private let process: Process
    private let tail = Buffer()

    init(_ process: Process, output: Pipe) {
        self.process = process
        let tail = self.tail
        output.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
            } else {
                tail.append(chunk)
            }
        }
    }

    var isRunning: Bool { process.isRunning }

    var outputTail: String {
        let text = String(decoding: tail.data, as: UTF8.self)
        return text.split(separator: "\n", omittingEmptySubsequences: true).suffix(8).joined(separator: "\n")
    }

    func terminate() {
        if process.isRunning { process.terminate() }
    }
}

/// Runs real processes with `Foundation.Process`.
public struct SystemCommandRunner: CommandRunner {
    public init() {}

    public func run(
        _ executable: String, arguments: [String], environment: [String: String]?, timeout: TimeInterval
    ) async throws -> CommandResult {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global().async {
                do {
                    continuation.resume(
                        returning: try Self.runSync(executable, arguments, environment, timeout))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    public func start(
        _ executable: String, arguments: [String], environment: [String: String]?
    ) throws -> any RunningProcess {
        let process = Self.makeProcess(executable, arguments, environment)
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { throw Self.launchError(executable, error) }
        return ProcessHandle(process, output: output)
    }

    private static func makeProcess(_ executable: String, _ arguments: [String], _ environment: [String: String]?)
        -> Process
    {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let environment {
            process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, new in new }
        }
        return process
    }

    private static func launchError(_ executable: String, _ error: Error) -> BackendError {
        .unavailable("cannot run \(executable): \(error.localizedDescription). Is Xcode installed and selected?")
    }

    private static func runSync(
        _ executable: String, _ arguments: [String], _ environment: [String: String]?, _ timeout: TimeInterval
    ) throws -> CommandResult {
        let process = makeProcess(executable, arguments, environment)
        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { throw launchError(executable, error) }

        let outBuffer = Buffer()
        let errBuffer = Buffer()
        let group = DispatchGroup()
        let readingClipboard = arguments.count >= 4 && arguments.prefix(2).elementsEqual(["simctl", "--set"])
            && arguments[3] == "pbpaste"
        for (pipe, buffer) in [(out, outBuffer), (err, errBuffer)] {
            group.enter()
            DispatchQueue.global().async {
                // Drain the entire pipe so a large pasteboard cannot block simctl. Keep one
                // extra byte to distinguish an oversized read from an exact fit.
                let handle = pipe.fileHandleForReading
                if readingClipboard {
                    var remaining = Clipboard.maxBytes + 1
                    while true {
                        let part = handle.readData(ofLength: 64 * 1024)
                        if part.isEmpty { break }
                        let kept = min(remaining, part.count)
                        buffer.append(part.prefix(kept))
                        remaining -= kept
                    }
                } else {
                    buffer.append(handle.readDataToEndOfFile())
                }
                group.leave()
            }
        }
        let timedOut = Flag()
        let killer = DispatchWorkItem {
            timedOut.set()
            process.terminate()
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
        process.waitUntilExit()
        killer.cancel()
        group.wait()
        if timedOut.isSet {
            // Only include the command name. Arguments can contain private paths,
            // pasted content, notification JSON and URLs.
            var command = arguments.first ?? "command"
            if arguments.count > 3, arguments.prefix(2).elementsEqual(["simctl", "--set"]) {
                command += " " + arguments[3]
                if arguments[3] == "list", arguments.count == 6,
                    ["devices", "devicetypes", "runtimes"].contains(arguments[5])
                {
                    command += " " + arguments[5]
                }
            }
            throw BackendError.failed("\(command) timed out after \(Int(timeout)) s")
        }
        return CommandResult(exitCode: process.terminationStatus, stdout: outBuffer.data, stderr: errBuffer.data)
    }
}
