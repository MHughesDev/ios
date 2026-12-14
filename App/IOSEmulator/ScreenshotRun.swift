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

    static func runAndExit(into directory: URL) -> Never {
        var failures = 0
        func write<V: View>(_ name: String, _ view: V) {
            let framed = view
                .padding(16)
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
            } catch {
                FileHandle.standardError.write(Data("could not write \(name): \(error)\n".utf8))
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
            write(name, PhoneStage(controller: PhoneController(preview: m, scale: .percent50), interactive: false))
        }

        // The four scales.
        for option in ScaleOption.allCases {
            let slug = option.rawValue.lowercased().replacingOccurrences(of: " ", with: "-").replacingOccurrences(of: "%", with: "")
            write("scale-" + slug, PhoneStage(controller: PhoneController(preview: iphone, scale: option), interactive: false))
        }
        exit(failures == 0 ? 0 : 1)
    }
}
