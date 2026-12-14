/// The side toolbar's hardware controls. The window's buttons and, later, `devicelab-emu/1` input name the same
/// controls. None of them does anything yet (IOS-E4).
public enum DeviceControl: String, CaseIterable, Codable, Sendable {
    case rotateLeft = "rotate_left"
    case rotateRight = "rotate_right"
    case home
    case lock
    case volumeUp = "volume_up"
    case volumeDown = "volume_down"
    case screenshot
    case shake

    public var title: String {
        switch self {
        case .rotateLeft: return "Rotate left"
        case .rotateRight: return "Rotate right"
        case .home: return "Home"
        case .lock: return "Lock"
        case .volumeUp: return "Volume up"
        case .volumeDown: return "Volume down"
        case .screenshot: return "Screenshot"
        case .shake: return "Shake"
        }
    }

    /// The SF Symbol the window shows for it.
    public var symbol: String {
        switch self {
        case .rotateLeft: return "rotate.left"
        case .rotateRight: return "rotate.right"
        case .home: return "house"
        case .lock: return "lock"
        case .volumeUp: return "speaker.plus"
        case .volumeDown: return "speaker.minus"
        case .screenshot: return "camera"
        case .shake: return "iphone.radiowaves.left.and.right"
        }
    }
}
