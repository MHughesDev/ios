import Foundation

/// A size in the window's points (not CoreGraphics, so this file builds and is tested on Linux).
public struct PhoneSize: Equatable, Sendable {
    public var width: Double
    public var height: Double
    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }
}

public struct PhonePoint: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// The space between the body's edge and the screen, per side.
public struct PhoneInsets: Equatable, Sendable {
    public var top: Double
    public var left: Double
    public var bottom: Double
    public var right: Double

    public init(top: Double, left: Double, bottom: Double, right: Double) {
        self.top = top
        self.left = left
        self.bottom = bottom
        self.right = right
    }

    public init(all: Double) { self.init(top: all, left: all, bottom: all, right: all) }

    public var horizontal: Double { left + right }
    public var vertical: Double { top + bottom }

    /// The insets after turning the device `turns` quarter turns clockwise: what was on the top is then on the right.
    public func rotated(quarterTurns turns: Int) -> PhoneInsets {
        var result = self
        for _ in 0..<(((turns % 4) + 4) % 4) {
            result = PhoneInsets(top: result.left, left: result.bottom, bottom: result.right, right: result.top)
        }
        return result
    }
}

/// How a skin is built. The art is original (shapes drawn in SwiftUI), never Apple's images.
public enum SkinStyle: String, Codable, CaseIterable, Sendable {
    /// A phone with a home button under the screen (iPhone SE).
    case homeButton
    /// A phone with a notch cut into the top edge of the screen.
    case notch
    /// A phone with a Dynamic Island: a pill inside the screen.
    case dynamicIsland
    /// A tablet with a home button.
    case padHomeButton
    /// A tablet with a thin bezel all round.
    case padEdgeToEdge
}

/// The cutout in the screen, in device points, portrait, centred on the top edge.
public enum ScreenCutout: Equatable, Sendable {
    case none
    /// A notch hanging from the top edge.
    case notch(width: Double, height: Double)
    /// A pill floating `top` points below the top edge.
    case island(width: Double, height: Double, top: Double)
}

public enum SkinEdge: String, Sendable {
    case left
    case right
}

/// A hardware button drawn on the body's edge: volume, power or the action button. Portrait, from the top edge.
public struct SkinButton: Equatable, Sendable {
    public var name: String
    public var edge: SkinEdge
    public var offset: Double
    public var length: Double
}

/// The geometry of one device skin, in device points at portrait. Everything scales with the window zoom.
public struct Skin: Equatable, Sendable {
    public var style: SkinStyle
    public var family: DeviceFamily
    /// Body edge to screen edge.
    public var bezel: PhoneInsets
    public var bodyCornerRadius: Double
    public var screenCornerRadius: Double
    public var cutout: ScreenCutout
    /// The diameter of the home button under the screen, if there is one.
    public var homeButtonDiameter: Double?
    public var buttons: [SkinButton]

    public init(style: SkinStyle) {
        self.style = style
        switch style {
        case .homeButton:
            family = .phone
            bezel = PhoneInsets(top: 82, left: 20, bottom: 92, right: 20)
            bodyCornerRadius = 56
            screenCornerRadius = 4
            cutout = .none
            homeButtonDiameter = 54
            buttons = [
                SkinButton(name: "mute", edge: .left, offset: 100, length: 26),
                SkinButton(name: "volume up", edge: .left, offset: 150, length: 48),
                SkinButton(name: "volume down", edge: .left, offset: 210, length: 48),
                SkinButton(name: "power", edge: .right, offset: 150, length: 64),
            ]
        case .notch:
            family = .phone
            bezel = PhoneInsets(all: 13)
            bodyCornerRadius = 60
            screenCornerRadius = 47
            cutout = .notch(width: 209, height: 30)
            homeButtonDiameter = nil
            buttons = Skin.modernPhoneButtons
        case .dynamicIsland:
            family = .phone
            bezel = PhoneInsets(all: 14)
            bodyCornerRadius = 69
            screenCornerRadius = 55
            cutout = .island(width: 126, height: 37, top: 11)
            homeButtonDiameter = nil
            buttons = Skin.modernPhoneButtons
        case .padHomeButton:
            family = .pad
            bezel = PhoneInsets(top: 70, left: 38, bottom: 70, right: 38)
            bodyCornerRadius = 40
            screenCornerRadius = 4
            cutout = .none
            homeButtonDiameter = 46
            buttons = [
                SkinButton(name: "volume up", edge: .right, offset: 120, length: 50),
                SkinButton(name: "volume down", edge: .right, offset: 180, length: 50),
            ]
        case .padEdgeToEdge:
            family = .pad
            bezel = PhoneInsets(all: 24)
            bodyCornerRadius = 38
            screenCornerRadius = 20
            cutout = .none
            homeButtonDiameter = nil
            buttons = [
                SkinButton(name: "volume up", edge: .right, offset: 120, length: 50),
                SkinButton(name: "volume down", edge: .right, offset: 180, length: 50),
            ]
        }
    }

    private static let modernPhoneButtons = [
        SkinButton(name: "action", edge: .left, offset: 110, length: 28),
        SkinButton(name: "volume up", edge: .left, offset: 160, length: 56),
        SkinButton(name: "volume down", edge: .left, offset: 226, length: 56),
        SkinButton(name: "side", edge: .right, offset: 190, length: 90),
    ]

    /// The body's size around a screen of `screen` device points, portrait.
    public func bodySize(screen: PhoneSize) -> PhoneSize {
        PhoneSize(width: screen.width + bezel.horizontal, height: screen.height + bezel.vertical)
    }
}

/// Which skin a model gets, from its name: a home-button, notch or Dynamic Island phone, a tablet with or without a
/// home button. Unknown names get the newest style of their family.
public enum SkinCatalog {
    public static func skin(for model: DeviceModel) -> Skin {
        Skin(style: style(for: model))
    }

    public static func style(for model: DeviceModel) -> SkinStyle {
        let name = model.name.lowercased()
        switch model.family {
        case .pad:
            let legacy = ["(9th", "(8th", "(7th", "(6th", "(5th", "(4th", "air 2", "air (3rd", "mini (5th", "mini 4"]
            return legacy.contains { name.contains($0) } ? .padHomeButton : .padEdgeToEdge
        case .phone:
            if name.contains("iphone se") { return .homeButton }
            // "iPhone 8", "iPhone 7 Plus", "iPhone 6s" and older have a home button.
            if let number = generation(of: name) {
                if number <= 8 { return .homeButton }
                if number >= 15 || (number == 14 && name.contains("pro")) { return .dynamicIsland }
                return .notch
            }
            if name.contains("iphone x") { return .notch }
            if name.contains("air") { return .dynamicIsland }
            return .dynamicIsland
        }
    }

    /// The number after "iphone ", if the name has one ("iphone 16 pro max" is 16).
    static func generation(of lowercasedName: String) -> Int? {
        guard let range = lowercasedName.range(of: "iphone ") else { return nil }
        let digits = lowercasedName[range.upperBound...].prefix { $0.isNumber }
        return Int(digits)
    }
}

/// The DL-15 screen sizes (DeviceLab's iOS sizing profiles, `engines/ios_sim/catalog.json`): what a model's screen
/// is when nothing better is known. The first frame's size wins over this table.
public enum DisplayCatalog {
    public static func display(for model: DeviceModel) -> Display {
        let name = model.name.lowercased()
        switch model.family {
        case .phone:
            if name.contains("iphone se") { return Display(widthPixels: 750, heightPixels: 1334, scale: 2) }
            if name.contains("pro max") || name.contains("plus") {
                return Display(widthPixels: 1320, heightPixels: 2868, scale: 3)
            }
            return Display(widthPixels: 1179, heightPixels: 2556, scale: 3)
        case .pad:
            if let exact = ModelProfile.all.first(where: { $0.deviceTypeIdentifier == model.identifier }) {
                return exact.display
            }
            if name.contains("ipad air 11-inch") { return Display(widthPixels: 1640, heightPixels: 2360, scale: 2) }
            if name.contains("mini") { return Display(widthPixels: 1488, heightPixels: 2266, scale: 2) }
            if name.contains("13-inch") || name.contains("12.9-inch") {
                return Display(widthPixels: 2064, heightPixels: 2752, scale: 2)
            }
            return Display(widthPixels: 1668, heightPixels: 2420, scale: 2)
        }
    }
}
