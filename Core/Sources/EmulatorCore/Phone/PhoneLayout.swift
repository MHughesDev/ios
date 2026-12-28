import Foundation

/// A quarter-turn orientation of the phone. `quarterTurns` counts clockwise turns from portrait.
public struct PhoneOrientation: Equatable, Hashable, Sendable {
    public let quarterTurns: Int

    public init(quarterTurns: Int) { self.quarterTurns = ((quarterTurns % 4) + 4) % 4 }

    public static let portrait = PhoneOrientation(quarterTurns: 0)
    public static let landscapeRight = PhoneOrientation(quarterTurns: 1)
    public static let upsideDown = PhoneOrientation(quarterTurns: 2)
    public static let landscapeLeft = PhoneOrientation(quarterTurns: 3)

    /// `devicelab-emu/1`'s `set_orientation` names, as UIKit's device orientations: `landscape_left` has the top of the
    /// device on the left (a quarter turn counter-clockwise), `landscape_right` on the right.
    public init?(protocolName: String) {
        switch protocolName {
        case "portrait": self = .portrait
        case "landscape_right": self = .landscapeRight
        case "portrait_upside_down": self = .upsideDown
        case "landscape_left": self = .landscapeLeft
        default: return nil
        }
    }

    public var protocolName: String {
        switch quarterTurns {
        case 1: return "landscape_right"
        case 2: return "portrait_upside_down"
        case 3: return "landscape_left"
        default: return "portrait"
        }
    }

    public var isLandscape: Bool { quarterTurns % 2 == 1 }
    public var degrees: Double { Double(quarterTurns) * 90 }

    public var rotatedClockwise: PhoneOrientation { PhoneOrientation(quarterTurns: quarterTurns + 1) }
    public var rotatedCounterClockwise: PhoneOrientation { PhoneOrientation(quarterTurns: quarterTurns - 1) }

    /// The shortest turn in degrees from `other` to this orientation: -90, 0, 90 or 180. Animation uses it so
    /// that landscapeLeft to portrait turns a quarter, not three.
    public func shortestTurn(from other: PhoneOrientation) -> Double {
        switch (quarterTurns - other.quarterTurns + 4) % 4 {
        case 1: return 90
        case 2: return 180
        case 3: return -90
        default: return 0
        }
    }
}

/// The scale options of the window.
public enum ScaleOption: String, CaseIterable, Codable, Sendable {
    case percent50 = "50%"
    case percent75 = "75%"
    case percent100 = "100%"
    /// One screen pixel of the simulator on one pixel of the Mac's display.
    case pixelAccurate = "Pixel accurate"

    /// Window points per device point. At 100% the screen is as big as on the device (its size in points); pixel
    /// accurate is `displayScale / backingScale` (a 3x phone on a 2x display is drawn at 1.5).
    public func zoom(displayScale: Int, backingScale: Double) -> Double {
        switch self {
        case .percent50: return 0.5
        case .percent75: return 0.75
        case .percent100: return 1
        case .pixelAccurate: return Double(max(displayScale, 1)) / max(backingScale, 1)
        }
    }
}

/// Where everything is in the window, in window points, for one skin, orientation and scale. Pure arithmetic: the
/// SwiftUI views read it and the tests pin it.
public struct PhoneLayout: Equatable, Sendable {
    /// Room around the body for its shadow.
    public static let shadowMargin = 20.0

    public let skin: Skin
    public let display: Display
    public let orientation: PhoneOrientation
    public let scale: ScaleOption
    public let backingScale: Double
    /// Window points per device point.
    public let zoom: Double

    public init(skin: Skin, display: Display, orientation: PhoneOrientation = .portrait, scale: ScaleOption = .percent75, backingScale: Double = 2) {
        self.skin = skin
        self.display = display
        self.orientation = orientation
        self.scale = scale
        self.backingScale = backingScale
        self.zoom = scale.zoom(displayScale: display.scale, backingScale: backingScale)
    }

    /// The screen in device points, as the user sees it (width and height swap in landscape).
    public var screenPoints: PhoneSize {
        let portrait = PhoneSize(width: display.widthPoints, height: display.heightPoints)
        return orientation.isLandscape ? PhoneSize(width: portrait.height, height: portrait.width) : portrait
    }

    /// The screen in window points.
    public var screenSize: PhoneSize { PhoneSize(width: screenPoints.width * zoom, height: screenPoints.height * zoom) }

    /// The live screen alone, fitted to the current monitor without clipping or stretching.
    /// Use the simulator pixels, independently of the saved window zoom and Mac backing scale.
    public func fullScreenSize(in viewport: PhoneSize) -> PhoneSize {
        let width = Double(orientation.isLandscape ? display.heightPixels : display.widthPixels)
        let height = Double(orientation.isLandscape ? display.widthPixels : display.heightPixels)
        guard viewport.width.isFinite, viewport.height.isFinite, viewport.width > 0, viewport.height > 0,
              width > 0, height > 0 else { return PhoneSize(width: 0, height: 0) }
        let factor = min(viewport.width / width, viewport.height / height)
        return PhoneSize(width: width * factor, height: height * factor)
    }

    /// The bezel in window points, turned with the phone.
    public var bezel: PhoneInsets {
        let b = skin.bezel.rotated(quarterTurns: orientation.quarterTurns)
        return PhoneInsets(top: b.top * zoom, left: b.left * zoom, bottom: b.bottom * zoom, right: b.right * zoom)
    }

    public var bodySize: PhoneSize {
        PhoneSize(width: screenSize.width + bezel.horizontal, height: screenSize.height + bezel.vertical)
    }

    /// The screen's top left inside the body.
    public var screenOrigin: PhonePoint { PhonePoint(x: bezel.left, y: bezel.top) }

    /// The phone plus its shadow margin: what the window's content (and so the window) measures, without the toolbar.
    public var phoneAreaSize: PhoneSize {
        PhoneSize(width: bodySize.width + Self.shadowMargin * 2, height: bodySize.height + Self.shadowMargin * 2)
    }

    /// The window around the phone and its toolbar: the toolbar's width and gap, and room for its height.
    public func windowSize(toolbarWidth: Double = 46, toolbarHeight: Double = 480, gap: Double = 8) -> PhoneSize {
        PhoneSize(
            width: phoneAreaSize.width + gap + toolbarWidth,
            height: max(phoneAreaSize.height, toolbarHeight + Self.shadowMargin * 2))
    }

    /// The body's corner radius, window points.
    public var bodyCornerRadius: Double { skin.bodyCornerRadius * zoom }
    public var screenCornerRadius: Double { skin.screenCornerRadius * zoom }

    /// The size to ask `DeviceManager.frame` for: the portrait width in Mac pixels, never more than the screen's own.
    /// Pixel accurate asks for 0, the screen's native size.
    public var frameMaxWidth: Int {
        if scale == .pixelAccurate { return 0 }
        let wanted = Int((Double(display.widthPoints) * zoom * max(backingScale, 1)).rounded(.up))
        return min(wanted, display.widthPixels)
    }

    /// A readable dump of the layout for golden-text tests.
    public var snapshot: String {
        func f(_ v: Double) -> String { String(format: "%.1f", v) }
        return [
            "skin \(skin.style.rawValue) \(orientation.degrees == 0 ? "portrait" : "rot\(Int(orientation.degrees))") \(scale.rawValue) zoom \(f(zoom))",
            "screen \(f(screenSize.width))x\(f(screenSize.height)) at \(f(screenOrigin.x)),\(f(screenOrigin.y))",
            "body \(f(bodySize.width))x\(f(bodySize.height)) r\(f(bodyCornerRadius)) screen-r\(f(screenCornerRadius))",
            "window \(f(windowSize().width))x\(f(windowSize().height)) frame-max-width \(frameMaxWidth)",
        ].joined(separator: "\n")
    }
}
