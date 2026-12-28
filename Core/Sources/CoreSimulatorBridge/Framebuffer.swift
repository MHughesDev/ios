#if os(macOS)
import CoreGraphics
import CoreImage
import EmulatorCore
import Foundation
import ImageIO
import IOSurface

/// The simulator's screen: the display port's IOSurface, encoded as JPEG or PNG.
final class Framebuffer: @unchecked Sendable {
    private let target: SimTarget
    private let context = CIContext(options: [CIContextOption.cacheIntermediates: false])
    private let lock = NSLock()
    private var needsPortRefresh = true

    init(target: SimTarget) {
        self.target = target
    }

    func surface() throws -> IOSurfaceRef {
        guard let io = ObjC.object(target.device, "io") else {
            throw PrivateAPI.missing("SimDevice.io")
        }
        // A new headless session can start with an empty port cache. Refresh
        // before discovery, then reuse the cache while the display is healthy.
        if needsPortRefresh, let refresh = ObjC.method(io, "updateIOPorts") {
            typealias RefreshPorts = @convention(c) (AnyObject, Selector) -> Void
            unsafeBitCast(refresh.0, to: RefreshPorts.self)(io, refresh.1)
        }
        guard let ports = ObjC.object(io, "ioPorts") as? [AnyObject] else {
            throw PrivateAPI.missing("SimDeviceIOClient.ioPorts")
        }
        for port in ports {
            guard let descriptor = ObjC.object(port, "descriptor") else {
                continue
            }
            // displayClass 0 is the main screen; other ports are external displays, audio, HID, ...
            if let displayClass = ObjC.number(descriptor, "displayClass"), displayClass.intValue != 0 {
                continue
            }
            for key in ["framebufferSurface", "ioSurface"] {
                // The getter returns an IOSurfaceRef (a CF object); check its type before using it.
                if let obj = ObjC.object(descriptor, key), CFGetTypeID(obj) == IOSurfaceGetTypeID() {
                    needsPortRefresh = false
                    return unsafeBitCast(obj, to: IOSurfaceRef.self)
                }
            }
        }
        // A headless, booted simulator may have a working screen before the private
        // IOSurface appears. Let RealSimulatorBackend take a public simctl screenshot
        // for this frame. The next request will try the private surface again.
        needsPortRefresh = true
        throw BackendError.unavailable("the simulator has no display surface yet")
    }

    func capture(_ request: FrameRequest) throws -> Frame {
        lock.lock()
        defer { lock.unlock() }
        let s = try surface()
        guard IOSurfaceLock(s, .readOnly, nil) == 0 else {
            throw BackendError.unavailable("could not lock the simulator display")
        }
        defer { IOSurfaceUnlock(s, .readOnly, nil) }
        let image = CIImage(ioSurface: s)
        guard let cg = context.createCGImage(image, from: image.extent) else {
            throw BackendError.unavailable("could not read the simulator display")
        }
        let out = Framebuffer.downscaled(cg, maxWidth: request.maxWidth)
        guard let data = Framebuffer.encode(out, format: request.format, quality: request.quality) else {
            throw BackendError.unavailable("could not encode the frame")
        }
        return Frame(data: data, format: request.format, width: cg.width, height: cg.height)
    }

    /// Encode a CGImage as JPEG or PNG. `quality` is 0...1 and applies to JPEG only.
    static func encode(_ image: CGImage, format: FrameFormat, quality: Double) -> Data? {
        let data = NSMutableData()
        let type = (format == .png ? "public.png" : "public.jpeg") as CFString
        guard let dest = CGImageDestinationCreateWithData(data as CFMutableData, type, 1, nil) else {
            return nil
        }
        var props: [CFString: Any] = [:]
        if format != .png {
            props[kCGImageDestinationLossyCompressionQuality] = max(0.1, min(1.0, quality))
        }
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            return nil
        }
        return data as Data
    }

    /// Scale an image down so it is at most `maxWidth` pixels wide; the image itself otherwise.
    static func downscaled(_ image: CGImage, maxWidth: Int) -> CGImage {
        if maxWidth <= 0 || image.width <= maxWidth {
            return image
        }
        let width = maxWidth
        let height = max(1, Int(Double(image.height) * Double(maxWidth) / Double(image.width)))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
              )
        else {
            return image
        }
        ctx.interpolationQuality = .medium
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage() ?? image
    }
}
#endif
