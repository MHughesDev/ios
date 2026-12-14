#if os(macOS)
import EmulatorCore
import Darwin
import Foundation

/// Loading the private frameworks.
enum PrivateAPI {
    static var coreSimulator: UnsafeMutableRawPointer?
    static var simulatorKit: UnsafeMutableRawPointer?
    static var loadErrors: [String] = []
    static var developerDir = "/Applications/Xcode.app/Contents/Developer"
    private static let lock = NSLock()
    private static var loaded = false

    static func resolveDeveloperDir() -> String {
        if let env = ProcessInfo.processInfo.environment["DEVELOPER_DIR"], !env.isEmpty {
            return env
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
        p.arguments = ["-p"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do {
            try p.run()
        } catch {
            return developerDir
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let out = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return out.isEmpty ? developerDir : out
    }

    /// Loads CoreSimulator and SimulatorKit once. Call only after the Xcode version guard passed.
    static func load() {
        lock.lock()
        defer { lock.unlock() }
        if loaded { return }
        loaded = true
        developerDir = resolveDeveloperDir()
        coreSimulator = openFramework(
            [
                "/Library/Developer/PrivateFrameworks/CoreSimulator.framework/CoreSimulator",
                developerDir + "/Library/PrivateFrameworks/CoreSimulator.framework/CoreSimulator",
            ],
            name: "CoreSimulator"
        )
        simulatorKit = openFramework(
            [developerDir + "/Library/PrivateFrameworks/SimulatorKit.framework/SimulatorKit"],
            name: "SimulatorKit"
        )
    }

    private static func openFramework(_ paths: [String], name: String) -> UnsafeMutableRawPointer? {
        for path in paths where FileManager.default.fileExists(atPath: path) {
            if let handle = dlopen(path, RTLD_NOW | RTLD_GLOBAL) {
                return handle
            }
            if let err = dlerror() {
                loadErrors.append("\(name): \(String(cString: err))")
            }
        }
        loadErrors.append("\(name) was not found (is Xcode installed and selected?)")
        return nil
    }

    static func symbol(_ name: String) -> UnsafeMutableRawPointer? {
        for handle in [simulatorKit, coreSimulator] {
            if let handle, let sym = dlsym(handle, name) {
                return sym
            }
        }
        return nil
    }

    static func missing(_ what: String) -> BackendError {
        .unavailable("the CoreSimulator private API changed: \(what) is missing")
    }
}

/// Guarded Objective-C runtime calls: every private method is checked before it is called.
enum ObjC {
    static func method(_ target: AnyObject, _ name: String) -> (IMP, Selector)? {
        let sel = NSSelectorFromString(name)
        guard let cls: AnyClass = object_getClass(target), class_respondsToSelector(cls, sel),
              let imp = class_getMethodImplementation(cls, sel)
        else {
            return nil
        }
        return (imp, sel)
    }

    /// [target getter] for a method returning an object (or a CF object such as IOSurfaceRef).
    static func object(_ target: AnyObject, _ name: String) -> AnyObject? {
        guard let m = method(target, name) else {
            return nil
        }
        typealias Fn = @convention(c) (AnyObject, Selector) -> Unmanaged<AnyObject>?
        return unsafeBitCast(m.0, to: Fn.self)(target, m.1)?.takeUnretainedValue()
    }

    /// [target name:arg error:NULL] for a method returning an object.
    static func object(_ target: AnyObject, _ name: String, _ arg: AnyObject) -> AnyObject? {
        guard let m = method(target, name) else {
            return nil
        }
        typealias Fn = @convention(c) (AnyObject, Selector, AnyObject, UnsafeMutableRawPointer?) -> Unmanaged<AnyObject>?
        return unsafeBitCast(m.0, to: Fn.self)(target, m.1, arg, nil)?.takeUnretainedValue()
    }

    /// A scalar property through KVC, only if the object answers the getter (KVC on a missing key would raise).
    static func number(_ target: AnyObject, _ key: String) -> NSNumber? {
        guard let obj = target as? NSObject, obj.responds(to: NSSelectorFromString(key)) else {
            return nil
        }
        return obj.value(forKey: key) as? NSNumber
    }
}

/// One simulator in the private device set.
final class SimTarget: @unchecked Sendable {
    let device: AnyObject

    init(setPath: String, udid: String) throws {
        guard PrivateAPI.coreSimulator != nil else {
            throw BackendError.unavailable(
                "CoreSimulator could not be loaded: \(PrivateAPI.loadErrors.joined(separator: "; "))")
        }
        guard let contextClass: AnyClass = NSClassFromString("SimServiceContext") else {
            throw PrivateAPI.missing("the SimServiceContext class")
        }
        guard let context = ObjC.object(
            contextClass as AnyObject, "sharedServiceContextForDeveloperDir:error:",
            PrivateAPI.developerDir as NSString
        ) else {
            throw BackendError.unavailable("the CoreSimulator service context is unavailable")
        }
        guard let set = ObjC.object(context, "deviceSetWithPath:error:", setPath as NSString) else {
            throw BackendError.unavailable("CoreSimulator cannot open the device set \(setPath)")
        }
        guard let devices = ObjC.object(set, "devices") as? [AnyObject] else {
            throw PrivateAPI.missing("SimDeviceSet.devices")
        }
        let wanted = udid.uppercased()
        for d in devices {
            if let u = ObjC.object(d, "UDID") as? NSUUID, u.uuidString.uppercased() == wanted {
                device = d
                return
            }
        }
        throw BackendError.unknownSimulator(udid)
    }

    /// SimDeviceState: 0 Creating, 1 Shutdown, 2 Booting, 3 Booted, 4 ShuttingDown; -1 unknown.
    var state: Int {
        ObjC.number(device, "state")?.intValue ?? -1
    }
}
#endif
