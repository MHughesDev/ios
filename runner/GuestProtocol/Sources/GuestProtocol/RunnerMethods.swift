import Foundation

/// A system or app alert as `alerts` lists it.
public struct AlertInfo: Equatable {
    public var title: String
    public var message: String
    public var buttons: [String]
    /// "app" (the foreground app's alert) or "system" (SpringBoard: permission prompts and the like). Not in the
    /// protocol's list of fields; result fields it does not list are allowed and ignored by the host.
    public var source: String

    public init(title: String, message: String = "", buttons: [String], source: String) {
        self.title = title
        self.message = message
        self.buttons = buttons
        self.source = source
    }

    var json: JSON {
        [
            "title": .string(title), "message": .string(message),
            "buttons": .array(buttons.map { .string($0) }), "source": .string(source),
        ]
    }
}

public enum AlertAction: String {
    case accept, dismiss
}

/// What the runner methods need from the UI layer. The XCUITest side implements it with XCUIApplication; tests use a
/// fake. Coordinates are screen pixels. Throw `GuestError` (`failed`, `unsupported`, ...) to answer with an error.
public protocol RunnerDriver: AnyObject {
    /// The optional methods this driver implements; only these are registered and advertised.
    var capabilities: Set<RunnerCapability> { get }
    /// Extra fields for `health` (e.g. the foreground app). Must be cheap.
    func healthInfo() throws -> [String: JSON]
    func screen() throws -> ScreenGeometry
    /// Snapshots of what is on screen: `bundleID`'s app (nil: the foreground app) first, then system UI
    /// (SpringBoard alerts). Returns the roots and the bundle id of the app read.
    func snapshot(bundleID: String?) throws -> (roots: [RawElement], app: String?)
    /// A tap at pixel coordinates; `holdMs` > 0 presses that long (a long press).
    func tap(x: Int, y: Int, holdMs: Int) throws
    /// Types into the element that has keyboard focus.
    func typeText(_ text: String) throws
    func swipe(fromX: Int, fromY: Int, toX: Int, toY: Int, durationMs: Int) throws
    /// Brings an installed app to the front; with `args`, (re)launches it with those arguments.
    func launchApp(bundleID: String, args: [String]) throws
    /// Returns whether the app was running.
    func terminateApp(bundleID: String) throws -> Bool
    /// Alerts on screen, frontmost first.
    func alerts() throws -> [AlertInfo]
    /// Presses the frontmost alert's button labelled `button`, or its default (accept) or cancel (dismiss) button.
    /// Returns false when no alert is showing; throws `failed` when it has no button with that label.
    func handleAlert(_ action: AlertAction, button: String?) throws -> Bool
}

/// The runner's optional methods; each capability name is the method's name.
public enum RunnerCapability: String, CaseIterable {
    case uiTree = "ui_tree"
    case tap
    case typeText = "type_text"
    case swipe
    case launchApp = "launch_app"
    case terminateApp = "terminate_app"
    case alerts
}

/// Registers `health` and every runner method the driver implements, with the parameter checks of
/// guest-protocol.md. Parameters a method does not know are ignored, as the protocol requires.
public final class RunnerMethods {
    public static let maxTextLength = 10_000
    public static let maxDurationMs = 10_000

    private let driver: RunnerDriver
    private let started: Date
    private let clock: () -> Date

    public init(driver: RunnerDriver, clock: @escaping () -> Date = Date.init) {
        self.driver = driver
        self.clock = clock
        started = clock()
    }

    public func register(in registry: MethodRegistry) {
        registry.register("health") { _ in try self.health() }
        let caps = driver.capabilities
        func add(_ cap: RunnerCapability, _ handler: @escaping MethodHandler) {
            if caps.contains(cap) { registry.register(cap.rawValue, handler) }
        }
        add(.uiTree) { p in try self.uiTree(p) }
        add(.tap) { p in try self.tap(p) }
        add(.typeText) { p in try self.typeText(p) }
        add(.swipe) { p in try self.swipe(p) }
        add(.launchApp) { p in try self.launchApp(p) }
        add(.terminateApp) { p in try self.terminateApp(p) }
        add(.alerts) { p in try self.alerts(p) }
    }

    // MARK: methods

    /// `{"ok": true}` plus `uptime_ms` and the driver's fields (fields the protocol does not list are allowed).
    func health() throws -> JSON {
        var o = try driver.healthInfo()
        o["ok"] = true
        o["uptime_ms"] = .int(Int(clock().timeIntervalSince(started) * 1000))
        return .object(o)
    }

    /// `bundle_id`? (an additive devicelab-guest/1 parameter): read that app instead of the foreground app.
    func uiTree(_ p: [String: JSON]) throws -> JSON {
        let bundleID = try Params.optionalBundleID(p, "bundle_id")
        var limits = TreeLimits()
        if let raw = p["max_nodes"] {
            guard let n = raw.intValue, (1...TreeLimits.maxMaxNodes).contains(n) else {
                throw GuestError.badParams("max_nodes must be an integer from 1 to \(TreeLimits.maxMaxNodes)")
            }
            limits.maxNodes = n
        }
        let screen = try driver.screen()
        let snap = try driver.snapshot(bundleID: bundleID)
        return UITreeBuilder.build(roots: snap.roots, screen: screen, app: snap.app, limits: limits).json
    }

    func tap(_ p: [String: JSON]) throws -> JSON {
        let hold = try Params.optionalDuration(p, "duration_ms", default: 0, min: 0)
        let (x, y) = try Params.point(p, "x", "y", screen: try driver.screen())
        try driver.tap(x: x, y: y, holdMs: hold)
        return [:]
    }

    func typeText(_ p: [String: JSON]) throws -> JSON {
        guard let text = p["text"]?.stringValue, !text.isEmpty else {
            throw GuestError.badParams("text must be a non-empty string")
        }
        guard text.count <= RunnerMethods.maxTextLength else {
            throw GuestError.badParams("text is longer than \(RunnerMethods.maxTextLength) characters")
        }
        try driver.typeText(text)
        return [:]
    }

    func swipe(_ p: [String: JSON]) throws -> JSON {
        let screen = try driver.screen()
        let (x1, y1) = try Params.point(p, "x1", "y1", screen: screen)
        let (x2, y2) = try Params.point(p, "x2", "y2", screen: screen)
        let duration = try Params.optionalDuration(p, "duration_ms", default: 300, min: 50)
        try driver.swipe(fromX: x1, fromY: y1, toX: x2, toY: y2, durationMs: duration)
        return [:]
    }

    /// Result `{}`: XCUITest has no public API for the app's pid, so the optional `pid` is left out.
    func launchApp(_ p: [String: JSON]) throws -> JSON {
        let bundleID = try Params.bundleID(p, "bundle_id")
        var args: [String] = []
        if let raw = p["args"] {
            guard let a = raw.arrayValue, a.allSatisfy({ $0.stringValue != nil }) else {
                throw GuestError.badParams("args must be a list of strings")
            }
            args = a.compactMap(\.stringValue)
        }
        try driver.launchApp(bundleID: bundleID, args: args)
        return [:]
    }

    func terminateApp(_ p: [String: JSON]) throws -> JSON {
        let bundleID = try Params.bundleID(p, "bundle_id")
        return ["terminated": .bool(try driver.terminateApp(bundleID: bundleID))]
    }

    func alerts(_ p: [String: JSON]) throws -> JSON {
        guard let action = p["action"]?.stringValue else {
            throw GuestError.badParams("action must be list, accept or dismiss")
        }
        switch action {
        case "list":
            return ["alerts": .array(try driver.alerts().map(\.json))]
        case "accept", "dismiss":
            var button: String?
            if let raw = p["button"] {
                guard let b = raw.stringValue, !b.isEmpty else {
                    throw GuestError.badParams("button must be a non-empty string")
                }
                button = b
            }
            return ["handled": .bool(try driver.handleAlert(AlertAction(rawValue: action)!, button: button))]
        default:
            throw GuestError.badParams("action must be list, accept or dismiss")
        }
    }
}

/// Parameter checks shared by the methods.
enum Params {
    static func point(_ p: [String: JSON], _ kx: String, _ ky: String, screen: ScreenGeometry) throws -> (Int, Int) {
        guard let xv = p[kx]?.doubleValue, let yv = p[ky]?.doubleValue, xv.isFinite, yv.isFinite else {
            throw GuestError.badParams("\(kx) and \(ky) must be numbers (screen pixels)")
        }
        let x = Int(xv.rounded())
        let y = Int(yv.rounded())
        guard (0..<max(1, screen.widthPixels)).contains(x), (0..<max(1, screen.heightPixels)).contains(y) else {
            throw GuestError.badParams(
                "(\(x), \(y)) is off the \(screen.widthPixels)x\(screen.heightPixels) screen")
        }
        return (x, y)
    }

    static func optionalDuration(_ p: [String: JSON], _ key: String, default d: Int, min lo: Int) throws -> Int {
        guard let raw = p[key] else { return d }
        guard let ms = raw.intValue, (lo...RunnerMethods.maxDurationMs).contains(ms) else {
            throw GuestError.badParams("\(key) must be an integer from \(lo) to \(RunnerMethods.maxDurationMs)")
        }
        return ms
    }

    static func bundleID(_ p: [String: JSON], _ key: String) throws -> String {
        guard let id = try optionalBundleID(p, key) else {
            throw GuestError.badParams("\(key) is required")
        }
        return id
    }

    static func optionalBundleID(_ p: [String: JSON], _ key: String) throws -> String? {
        guard let raw = p[key], raw != .null else { return nil }
        guard let s = raw.stringValue, isBundleID(s) else {
            throw GuestError.badParams("\(key) must be a bundle id such as com.example.app")
        }
        return s
    }

    static func isBundleID(_ s: String) -> Bool {
        guard !s.isEmpty, s.utf8.count <= 255, !s.hasPrefix("."), !s.hasSuffix("."), !s.contains("..") else {
            return false
        }
        return s.unicodeScalars.allSatisfy { c in
            (c >= "a" && c <= "z") || (c >= "A" && c <= "Z") || (c >= "0" && c <= "9") || c == "." || c == "-"
        }
    }
}

/// Wires a driver to a dispatcher: `health` plus the driver's runner methods, behind the token handshake.
public func makeRunnerDispatcher(config: RunnerConfig, identity: GuestIdentity, driver: RunnerDriver,
                                 clock: @escaping () -> Date = Date.init) -> Dispatcher
{
    let registry = MethodRegistry()
    RunnerMethods(driver: driver, clock: clock).register(in: registry)
    return Dispatcher(token: config.token, identity: identity, registry: registry)
}
