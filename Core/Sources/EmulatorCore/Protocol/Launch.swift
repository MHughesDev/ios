import Foundation

#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

/// The exit statuses of the headless command (`devicelab-emu/1`, "Exit status").
public enum LaunchStatus {
    public static let ok: Int32 = 0
    /// It could not start: the port is taken, the data directory cannot be used, the token file cannot be read, the
    /// backend is missing.
    public static let cannotStart: Int32 = 1
    /// A usage error: an unknown option, no token or two tokens, a malformed token.
    public static let usage: Int32 = 2
    /// This build has no headless mode, or speaks no protocol version DeviceLab can ask for.
    public static let noHeadless: Int32 = 3
}

/// A launch that ends before the ready line: one plain sentence for standard error, and the status.
public struct LaunchFailure: Error, Equatable {
    public var status: Int32
    public var message: String

    public init(_ status: Int32, _ message: String) {
        self.status = status
        self.message = message
    }
}

/// Starting the headless command as DeviceLab does: the token, the data directory, the backend check, the listener,
/// the ready line, and then living until standard input ends, a termination signal or `shutdown`.
public enum HeadlessLauncher {
    public static let tokenVariable = "DEVICELAB_EMU_TOKEN"

    /// The control token, from exactly one of the environment variable and the file. The token is 22 to 256
    /// characters of `A-Z a-z 0-9 - _`; a trailing newline in the file is ignored.
    public static func token(environment: [String: String], tokenFile: String?) throws -> String {
        let fromEnvironment = environment[tokenVariable].flatMap { $0.isEmpty ? nil : $0 }
        let token: String
        switch (fromEnvironment, tokenFile) {
        case (nil, nil):
            throw LaunchFailure(LaunchStatus.usage, "No control token: set \(tokenVariable) or pass --token-file.")
        case (.some, .some):
            throw LaunchFailure(LaunchStatus.usage, "Two control tokens: use \(tokenVariable) or --token-file, not both.")
        case (let value?, nil):
            token = value
        case (nil, let path?):
            guard let data = FileManager.default.contents(atPath: path) else {
                throw LaunchFailure(LaunchStatus.cannotStart, "Cannot read the token file \(path).")
            }
            var text = String(decoding: data, as: UTF8.self)
            // Swift treats CRLF as one Character, just like LF.
            if text.last == "\r\n" || text.last == "\n" { text.removeLast() }
            token = text
        }
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
        guard (22...256).contains(token.count), token.allSatisfy(allowed.contains) else {
            throw LaunchFailure(
                LaunchStatus.usage, "The control token is malformed: 22 to 256 characters from A-Z a-z 0-9 - _ are expected.")
        }
        return token
    }

    /// The emulator's paths: `--data-dir` (created when missing), else the emulator's own default.
    public static func paths(_ options: HeadlessOptions, environment: [String: String]) throws -> EmulatorPaths {
        let paths: EmulatorPaths
        if let directory = options.dataDirectory {
            paths = EmulatorPaths(dataDirectory: URL(fileURLWithPath: directory, isDirectory: true))
        } else {
            paths = EmulatorPaths.current(environment: environment)
        }
        do {
            for directory in [paths.dataDirectory, paths.devices, paths.deviceSet] {
                try FileManager.default.createDirectory(
                    at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            }
            let probe = paths.dataDirectory.appendingPathComponent(".write-test-\(getpid())")
            guard FileManager.default.createFile(atPath: probe.path, contents: Data()) else {
                throw LaunchFailure(LaunchStatus.cannotStart, "The data directory \(paths.dataDirectory.path) is not writable.")
            }
            try? FileManager.default.removeItem(at: probe)
        } catch let failure as LaunchFailure {
            throw failure
        } catch {
            throw LaunchFailure(LaunchStatus.cannotStart, "The data directory \(paths.dataDirectory.path) cannot be used: \(error.localizedDescription)")
        }
        return paths
    }

    /// Runs the headless command to its end and returns the exit status. `output` receives the ready line (standard
    /// output: nothing else before it). `stdinFD` is watched for end of file; with `handleSignals`, SIGTERM and SIGINT
    /// end it the same way.
    public static func run(
        options: HeadlessOptions, environment: [String: String], stdinFD: Int32 = 0,
        output: @escaping @Sendable (String) -> Void, error: @escaping @Sendable (String) -> Void,
        handleSignals: Bool = true, scrubToken: Bool = true,
        makeBackend: (EmulatorPaths) -> any SimulatorBackend
    ) async -> Int32 {
        do {
            let token = try token(environment: environment, tokenFile: options.tokenFile)
            // Nothing the emulator starts (simctl, xcodebuild) may see the token.
            if scrubToken { unsetenv(tokenVariable) }
            let paths = try paths(options, environment: environment)
            let ownership = try claimDirectory(paths.dataDirectory)
            defer { try? ownership.close() }
            let manager = DeviceManager(store: DeviceStore(directory: paths.devices), backend: makeBackend(paths))
            let server = EmulatorControlServer(
                manager: manager, configuration: .init(token: token, port: options.port ?? 0, mirrorLogs: true))
            do {
                try await manager.recoverHeadlessDevices()
                try await server.start()
            } catch let failure as ControlServerError {
                throw LaunchFailure(LaunchStatus.cannotStart, "Cannot start the control endpoint: \(failure).")
            } catch {
                throw LaunchFailure(
                    LaunchStatus.cannotStart, "The simulator backend is not usable (is Xcode installed, with an iOS runtime?): \(error)")
            }
            output("{\"protocol\": \"\(EmulatorControlProtocol.name)\", \"host\": \"\(Loopback.host)\", \"port\": \(server.port)}")
            watchStandardInput(stdinFD) { server.requestShutdown() }
            let signals = handleSignals ? watchSignals { server.requestShutdown() } : []
            await server.waitForShutdown()
            await server.stopDevices()
            signals.forEach { $0.cancel() }
            return LaunchStatus.ok
        } catch let failure as LaunchFailure {
            error(failure.message)
            return failure.status
        } catch {
            return LaunchStatus.cannotStart
        }
    }

    /// Only one headless process may recover and manage a given device set.
    /// Closing the descriptor (even on a crash) releases an advisory lock.
    /// Keep the lock file in place so all processes always lock the same inode.
    static func claimDirectory(_ directory: URL) throws -> FileHandle {
        let path = directory.appendingPathComponent(".headless.lock").path
        let descriptor = open(path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else {
            throw LaunchFailure(LaunchStatus.cannotStart, "Cannot open the headless directory lock.")
        }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            close(descriptor)
            throw LaunchFailure(LaunchStatus.cannotStart, "Cannot lock the data directory. Another emulator may be running.")
        }
        return FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    }

    /// End of file on standard input is how the emulator learns DeviceLab went away.
    private static func watchStandardInput(_ fd: Int32, _ onEnd: @escaping @Sendable () -> Void) {
        let thread = Thread {
            var buffer = [UInt8](repeating: 0, count: 4096)
            while true {
                let n = read(fd, &buffer, buffer.count)
                if n < 0 && errno == EINTR { continue }
                if n <= 0 { break }
            }
            onEnd()
        }
        thread.name = "ios-emulator-stdin"
        thread.start()
    }

    private static func watchSignals(_ onSignal: @escaping @Sendable () -> Void) -> [DispatchSourceSignal] {
        [SIGTERM, SIGINT].map { number in
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
            source.setEventHandler(handler: onSignal)
            source.resume()
            return source
        }
    }
}
