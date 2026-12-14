// CoreSimulatorBridge: the one module in this repository that uses CoreSimulator's and SimulatorKit's private API.
//
// ============================================================================================================
// PRIVATE API WARNING. The simulator's screen (the display's IOSurface) and its input (Indigo HID messages) have no
// public API. This module reaches them the way Meta's idb_companion (MIT licence) does, and the way DeviceLab's parked
// `ios_sim` helper did, from which it is ported:
//   * SimServiceContext / SimDeviceSet / SimDevice             (CoreSimulator.framework)
//   * SimDevice.io.ioPorts[].descriptor.framebufferSurface    (the display's IOSurface)
//   * SimulatorKit.SimDeviceLegacyHIDClient                    (sends Indigo HID messages to the device)
//   * IndigoHIDMessageForMouseNSEvent / ...ForKeyboardArbitrary / ...ForButton / ...ForHIDArbitrary (C functions)
//
// Rules for this module, so a changed private API fails cleanly and nothing else depends on it:
//   1. Nothing private is linked. The frameworks are loaded with dlopen, classes come from NSClassFromString, a method
//      is called only after class_respondsToSelector says it exists, and C functions come from dlsym.
//   2. A version guard (`EmulatorCore.XcodeSupport`) runs before any private framework is loaded. On an Xcode outside
//      the supported range `openSession` throws `BackendError.unsupportedXcode` ("unsupported Xcode version ...").
//   3. A missing or changed class, method or symbol throws `BackendError.unavailable` naming it. The simulator
//      control that goes through public `simctl` is unaffected, and frames fall back to `simctl io screenshot`.
//   4. No other module imports a private type: the rest of the code sees `SimulatorIOSession` (EmulatorCore).
// The Indigo touch message layout follows idb's PrivateHeaders/SimulatorApp/Indigo.h (#pragma pack(4)).
// ============================================================================================================

import EmulatorCore
import Foundation

public enum SimulatorBridge {
    #if os(macOS)
    /// Whether this build contains the bridge. It exists only on macOS.
    public static let isSupportedPlatform = true
    #else
    public static let isSupportedPlatform = false
    #endif

    /// The provider `RealSimulatorBackend` takes for frames and input; nil where there is no bridge.
    public static func makeProvider() -> (any SimulatorIOProvider)? {
        #if os(macOS)
        return CoreSimulatorIOProvider()
        #else
        return nil
        #endif
    }

    /// The backend with everything the app and the headless binary use: the private device set, the bridge, and the UI
    /// runner when its build is found (`RunnerArtifact.locate`).
    public static func makeBackend(
        paths: EmulatorPaths = .current(), environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> RealSimulatorBackend {
        let runner = try? RealSimulatorBackend.runnerSetup(paths: paths, environment: environment).get()
        return RealSimulatorBackend(paths: paths, io: makeProvider(), runner: runner)
    }
}
