/// The host contract DeviceLab drives the headless emulator with: `devicelab-emu/1` (DeviceLab's
/// `docs/api/emulator-protocol.md`, ADR-0030 decision 2). Headless mode serves it (`EmulatorControlServer`) and passes
/// the conformance vectors pinned in `Core/conformance/`.
public enum EmulatorControlProtocol {
    public static let name = "devicelab-emu/1"
    /// Whether this build serves the protocol.
    public static let implemented = true
    /// The headless command's name (`hello`'s `emulator.name` and `--protocols`).
    public static let emulatorName = "ios-emulator"
    /// The methods the emulator serves besides the always-served ones, in `hello`'s `capabilities`. A capability is
    /// listed only where it is implemented: no snapshots (CoreSimulator has none), no `set_display` (every model's
    /// display is fixed), no `set_rotation` (the bridge sends no orientation yet), no `input_pointer` (touch screen),
    /// and no `set_network`: `simctl` cannot shape a simulator's network (`NetworkConditions`). The other extended
    /// controls are served (IOS-E5), and revision 1.1's (IOS-E8): `open_url`, `set_location_route`,
    /// `increased_contrast` (a flag of `set_appearance`) and `set_orientation`. The last is declared the way the
    /// protocol allows: it goes through the window's seam (`DeviceManager.setOrientation`), and answers `unsupported`
    /// for a device whose bridge has no orientation call (`DeviceGaps.orientation`: none on any Xcode verified so far).
    /// `shake` is in every model's `buttons`, not here.
    public static let capabilities = [
        "set_location", "set_appearance", "set_battery", "push_notification", "set_permission", "set_status_bar", "biometric",
        "clipboard_get", "clipboard_set", "input_touch", "input_key", "input_text", "input_button",
        "open_url", "set_location_route", "set_orientation", "increased_contrast",
    ]
    /// Methods `/1` defines that need no capability.
    static let alwaysServed: Set<String> = [
        "hello", "health", "logs", "list", "shutdown", "create", "start", "stop", "reset", "delete", "screen",
        "guest_connect",
    ]
    /// Every method `/1` defines. Another name is `unknown_method`; one of these that is neither always served nor in
    /// `capabilities` is `unsupported`.
    static let defined: Set<String> = alwaysServed.union([
        "snapshot_save", "snapshot_restore", "snapshot_list", "snapshot_delete", "set_display", "set_rotation",
        "set_location", "set_network", "set_appearance", "set_battery", "push_notification", "set_permission",
        "set_status_bar", "biometric", "clipboard_get", "clipboard_set", "input_pointer", "input_touch", "input_key",
        "input_text", "input_button", "open_url", "set_location_route", "set_orientation",
    ])
    /// The most a message may hold, newline excluded.
    public static let messageLimit = 4_194_304
}

public enum ControlServerError: Error, Equatable, CustomStringConvertible {
    case cannotListen(String)

    public var description: String {
        switch self {
        case .cannotListen(let why): return why
        }
    }
}
