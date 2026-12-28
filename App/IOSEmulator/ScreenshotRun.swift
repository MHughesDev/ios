import AppKit
import EmulatorCore
import SwiftUI

/// `iOS Emulator --render-screenshots <dir>`: draws the phone window offscreen (SwiftUI's `ImageRenderer`, no window
/// server needed for the drawing) with a made-up home screen, writes PNGs and exits. The macOS CI job runs it and
/// uploads the pictures as an artifact, because nobody can look at the app on a runner.
@MainActor
enum ScreenshotRun {
    nonisolated static func directory(arguments: [String]) -> URL? {
        guard let i = arguments.firstIndex(of: "--render-screenshots"), arguments.indices.contains(i + 1) else { return nil }
        return URL(fileURLWithPath: arguments[i + 1], isDirectory: true)
    }

    private static func model(_ name: String, _ family: DeviceFamily = .phone) -> DeviceModel {
        DeviceModel(identifier: "com.apple.CoreSimulator.SimDeviceType." + name.replacingOccurrences(of: " ", with: "-"), name: name, family: family)
    }

    /// Exercise the actual fullscreen image path in both Debug CI and the packaged
    /// app. The test pattern has no black pixels, so a blank frame, a stretched
    /// image or a missing black bar is visible to the check as well as a reviewer.
    private static func checkFullScreen(_ phone: DeviceModel, into directory: URL) throws {
        let source = DemoHomeScreen(name: phone.name).frame(width: 393, height: 852)
        let sourceRenderer = ImageRenderer(content: source)
        guard let cg = sourceRenderer.cgImage else { throw BackendError.failed("Cannot render the test screen.") }
        let image = NSImage(cgImage: cg, size: NSSize(width: 393, height: 852))
        for orientation in [PhoneOrientation.portrait, .landscapeRight] {
            let controller = PhoneController(preview: phone, orientation: orientation, scale: .percent50)
            let view = FullScreenPhone(controller: controller, previewFrame: image).frame(width: 960, height: 540)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 1
            let name = orientation.isLandscape ? "fullscreen-landscape" : "fullscreen-portrait"
            guard let screen = renderer.cgImage, screen.width == 960, screen.height == 540 else {
                throw BackendError.failed("\(name) did not render at 960 × 540.")
            }
            let bitmap = NSBitmapImageRep(cgImage: screen)
            guard let png = bitmap.representation(using: .png, properties: [:]) else {
                throw BackendError.failed("Could not encode \(name).")
            }
            try png.write(to: directory.appendingPathComponent(name + ".png"))

            // Derive the expected edges from the test frame, independently of PhoneLayout.
            let w = orientation.isLandscape ? 960.0 : 540.0 * 393 / 852
            let h = orientation.isLandscape ? 960.0 * 393 / 852 : 540.0
            for y in stride(from: 2, to: screen.height, by: 5) {
                for x in stride(from: 2, to: screen.width, by: 5) {
                    let dx = abs(Double(x) + 0.5 - 480) - w / 2
                    let dy = abs(Double(y) + 0.5 - 270) - h / 2
                    let edge = max(dx, dy)
                    if abs(edge) < 2 { continue }  // fractional edge pixels may be antialiased
                    guard let pixel = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                          pixel.alphaComponent > 0.99 else {
                        throw BackendError.failed("\(name) transparent or unreadable pixel at \(x), \(y).")
                    }
                    let intensity = max(pixel.redComponent, pixel.greenComponent, pixel.blueComponent)
                    guard (edge > 0 ? intensity < 0.02 : intensity > 0.1) else {
                        throw BackendError.failed("\(name) unexpected screen or margin at \(x), \(y).")
                    }
                }
            }
        }
    }

    /// The offscreen renderer substitutes red-on-yellow tiles for unsupported
    /// AppKit controls. Check for those tiles and an empty toolbar in both turns.
    private static func checkToolbar(_ image: CGImage, scale: CGFloat, padding: CGFloat) throws {
        let bitmap = NSBitmapImageRep(cgImage: image)
        let right = image.width - Int((padding + CGFloat(PhoneLayout.shadowMargin) + 4) * scale)
        let left = right - Int(30 * scale)
        var darkSamples = 0
        for y in stride(from: 0, to: image.height, by: 4) {
            for x in stride(from: max(left, 0), to: right, by: 4) {
                guard let pixel = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                if pixel.redComponent > 0.8 && pixel.blueComponent < 0.3 {
                    throw BackendError.failed("Unsupported control in toolbar at \(x), \(y).")
                }
                if max(pixel.redComponent, pixel.greenComponent, pixel.blueComponent) < 0.45 { darkSamples += 1 }
            }
        }
        guard darkSamples > 20 else { throw BackendError.failed("Toolbar icons are missing.") }
    }

    // The tablet screen is centered inside equal top and bottom bezels. The
    // translucent dock must have a visible gap below it and span both sampled
    // rows. Compare against the local gradient to allow for color conversion.
    private static func checkTabletDock(_ image: CGImage, screen: PhoneSize, scale: CGFloat) throws {
        let bitmap = NSBitmapImageRep(cgImage: image)
        func green(_ x: Int, _ y: Int) throws -> CGFloat {
            guard let pixel = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else {
                throw BackendError.failed("Cannot inspect the tablet preview.")
            }
            return pixel.greenComponent
        }
        // Account for bitmap coordinate systems with either vertical origin.
        for direction in [-1, 1] {
            func y(_ inset: Double) -> Int {
                image.height / 2 + direction * Int((0.5 - inset) * screen.height * Double(scale))
            }
            var visible = true
            for offset in [-0.22, 0.0, 0.22] {
                let x = image.width / 2 + Int(offset * screen.width * Double(scale))
                let margin = try green(x, y(0.01))
                for inset in [0.05, 0.11] {
                    if try green(x, y(inset)) < margin + 0.1 { visible = false }
                }
            }
            if visible { return }
        }
        throw BackendError.failed("The iPad dock is missing or clipped.")
    }

    static func runAndExit(into directory: URL) -> Never {
        var failures = 0
        func write<V: View>(_ name: String, _ view: V, tabletScreen: PhoneSize? = nil) {
            let padding: CGFloat = 16
            let framed = view
                .padding(padding)
                .background(Color(white: 0.9))
                .environment(\.colorScheme, .light)
            let renderer = ImageRenderer(content: framed)
            renderer.scale = 2
            guard let cg = renderer.cgImage,
                let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
            else {
                FileHandle.standardError.write(Data("could not render \(name)\n".utf8))
                failures += 1
                return
            }
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try png.write(to: directory.appendingPathComponent(name + ".png"))
                if name.hasPrefix("window-") {
                    try checkToolbar(cg, scale: renderer.scale, padding: padding)
                }
                if let tabletScreen {
                    try checkTabletDock(cg, screen: tabletScreen, scale: renderer.scale)
                }
            } catch {
                FileHandle.standardError.write(Data("screenshot \(name) failed: \(error)\n".utf8))
                failures += 1
            }
        }

        // The whole window (phone and toolbar), upright and turned.
        let iphone = model("iPhone 16")
        write("window-iphone16-75", PhoneContent(controller: PhoneController(preview: iphone), interactive: false))
        write(
            "window-iphone16-landscape",
            PhoneContent(controller: PhoneController(preview: iphone, orientation: .landscapeRight), interactive: false))

        // One skin per model style, at 50%.
        let skins: [(String, DeviceModel)] = [
            ("skin-iphone-se-home-button", model("iPhone SE (3rd generation)")),
            ("skin-iphone-13-notch", model("iPhone 13")),
            ("skin-iphone-16-island", iphone),
            ("skin-iphone-16-pro-max", model("iPhone 16 Pro Max")),
            ("skin-ipad-9-home-button", model("iPad (9th generation)", .pad)),
            ("skin-ipad-air-edge-to-edge", model("iPad Air 11-inch (M2)", .pad)),
        ]
        for (name, m) in skins {
            let controller = PhoneController(preview: m, scale: .percent50)
            write(name, PhoneStage(controller: controller, interactive: false),
                  tabletScreen: m.family == .pad ? controller.layout.screenSize : nil)
        }

        // The four scales.
        for option in ScaleOption.allCases {
            let slug = option.rawValue.lowercased().replacingOccurrences(of: " ", with: "-").replacingOccurrences(of: "%", with: "")
            write("scale-" + slug, PhoneStage(controller: PhoneController(preview: iphone, scale: option), interactive: false))
        }
        do {
            try checkFullScreen(iphone, into: directory)
        } catch {
            FileHandle.standardError.write(Data("Fullscreen check failed: \(error)\n".utf8))
            failures += 1
        }
        exit(failures == 0 ? 0 : 1)
    }
}
