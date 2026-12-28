import Foundation

/// What the headless command was given besides `--headless`.
public struct HeadlessOptions: Equatable, Sendable {
    /// `--data-dir`: where DeviceLab keeps this emulator's devices. Without it the emulator's own default.
    public var dataDirectory: String?
    /// `--token-file`: the control token, as the whole file.
    public var tokenFile: String?
    /// `--port`: 0 or absent lets the system pick.
    public var port: Int?

    public init(dataDirectory: String? = nil, tokenFile: String? = nil, port: Int? = nil) {
        self.dataDirectory = dataDirectory
        self.tokenFile = tokenFile
        self.port = port
    }
}

/// What `ios-emulator` was asked to do. Parsing is pure so it is tested on Linux.
public enum EmulatorCommand: Equatable, Sendable {
    case version
    case help
    /// `--protocols`: one JSON line and exit 0.
    case protocols
    case checkBundledRunner
    case headless(HeadlessOptions)
    /// Bad arguments: the message to print before the usage (exit status 2).
    case usageError(String)

    public static let usage = """
        usage: ios-emulator --headless [--data-dir DIR] [--token-file PATH] [--port N]
               ios-emulator --protocols | --check-bundled-runner | --version | --help

          --headless      run without a window, for DeviceLab: serves \(EmulatorControlProtocol.name) on 127.0.0.1
          --data-dir DIR  keep the devices in DIR (DeviceLab always passes it)
          --token-file P  read the control token from file P; otherwise it comes from DEVICELAB_EMU_TOKEN
                          (never from the command line)
          --port N        listen on port N (default: a free one; the ready line says which)
          --protocols     print the protocols this build speaks, as one JSON line, and exit
          --check-bundled-runner  check the embedded UI runner and print its version without starting a device
          --version       print the version and exit
          --help          print this help and exit

        Exit status: 0 a normal end, 1 it could not start, 2 a usage error, 3 no headless mode.
        """

    public static func parse(_ arguments: [String]) -> EmulatorCommand {
        var headless = false
        var protocols = false
        var bundledRunner = false
        var version = false
        var help = false
        var options = HeadlessOptions()
        var seen = Set<String>()
        var index = 0
        while index < arguments.count {
            var argument = arguments[index]
            index += 1
            var inline: String?
            if argument.hasPrefix("--"), let equals = argument.firstIndex(of: "=") {
                inline = String(argument[argument.index(after: equals)...])
                argument = String(argument[..<equals])
            }
            func value() -> String? {
                if let inline { return inline }
                guard index < arguments.count else { return nil }
                index += 1
                return arguments[index - 1]
            }
            if !seen.insert(argument).inserted { return .usageError("\(argument) given twice") }
            switch argument {
            case "--headless": headless = true
            case "--protocols": protocols = true
            case "--check-bundled-runner":
                guard inline == nil else { return .usageError("--check-bundled-runner takes no value") }
                bundledRunner = true
            case "--version", "-V": version = true
            case "--help", "-h": help = true
            case "--data-dir":
                guard let path = value(), !path.isEmpty else { return .usageError("--data-dir needs a directory") }
                options.dataDirectory = path
            case "--token-file":
                guard let path = value(), !path.isEmpty else { return .usageError("--token-file needs a path") }
                options.tokenFile = path
            case "--port":
                guard let text = value(), let port = Int(text), (0...65535).contains(port) else {
                    return .usageError("--port needs a number from 0 to 65535")
                }
                options.port = port
            case "--token":
                return .usageError("there is no --token option: the token comes from DEVICELAB_EMU_TOKEN or --token-file")
            default:
                return .usageError("unknown option \(argument)")
            }
        }
        let modes = [headless, protocols, bundledRunner, version, help].filter { $0 }.count
        if arguments.isEmpty { return .usageError("no option given") }
        if modes != 1 { return .usageError("give one option") }
        if !headless, options != HeadlessOptions() {
            return .usageError("--data-dir, --token-file and --port go with --headless")
        }
        if version { return .version }
        if help { return .help }
        if protocols { return .protocols }
        if bundledRunner { return .checkBundledRunner }
        return .headless(options)
    }

    /// The `--version` line.
    public static var versionLine: String {
        "ios-emulator \(EmulatorVersion.current) \(EmulatorControlProtocol.name)"
    }

    /// The `--protocols` line: the name, the version and the protocols, with no token, window or socket.
    public static var protocolsLine: String {
        String(
            decoding: JSONValue.object([
                "name": .string(EmulatorControlProtocol.emulatorName), "version": .string(EmulatorVersion.current),
                "protocols": [.string(EmulatorControlProtocol.name)],
            ]).encoded(), as: UTF8.self)
    }
}
