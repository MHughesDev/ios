/// What `ios-emulator` was asked to do. Parsing is pure so it is tested on Linux.
public enum EmulatorCommand: Equatable, Sendable {
    case version
    case help
    case headless
    /// Bad arguments: the message to print before the usage.
    case usageError(String)

    public static let usage = """
        usage: ios-emulator --headless | --version | --help

          --headless  run without a window, for DeviceLab: serves \(EmulatorControlProtocol.name) on loopback
                      (not implemented yet)
          --version   print the version and exit
          --help      print this help and exit

        Without arguments, open the iOS Emulator app instead.
        """

    public static func parse(_ arguments: [String]) -> EmulatorCommand {
        switch arguments {
        case ["--version"], ["-V"]: return .version
        case ["--help"], ["-h"]: return .help
        case ["--headless"]: return .headless
        case []: return .usageError("no option given")
        default:
            let unknown = arguments.filter { !["--version", "-V", "--help", "-h", "--headless"].contains($0) }
            if let first = unknown.first { return .usageError("unknown option \(first)") }
            return .usageError("give one option")
        }
    }

    /// The `--version` line.
    public static var versionLine: String {
        let state = EmulatorControlProtocol.implemented ? "" : " (not implemented)"
        return "ios-emulator \(EmulatorVersion.current) \(EmulatorControlProtocol.name)\(state)"
    }
}
