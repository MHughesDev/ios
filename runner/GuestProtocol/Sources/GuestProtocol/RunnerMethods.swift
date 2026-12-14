import Foundation

/// A system or app alert as `alerts` lists it.
public struct AlertInfo: Equatable {
    public var title: String
    public var message: String
    public var buttons: [String]
    /// "app" (the foreground app's alert) or "system" (SpringBoard: permission prompts and the like).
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
    /// The optional capabilities this driver implements (names from `RunnerCapability`); only these are registered
    /// and advertised.
    var capabilities: Set<RunnerCapability> { get }
    /// Extra fields for `health` (e.g. the foreground app). Must be cheap.
    func healthInfo() throws -> [String: JSON]
    func screen() throws -> ScreenGeometry
    /// Snapshots of what is on screen: the foreground app (or `bundleID`'s app) first, then system UI. Returns the
    /// roots and the bundle id of the app read.
    func snapshot(bundleID: String?) throws -> (roots: [RawElement], app: String?)
    /// A tap at pixel coordinates; `holdMs` > 0 presses that long (a long press).
    func tap(x: Int, y: Int, holdMs: Int) throws
    /// Types into the element that has keyboard focus.
    func typeText(_ text: String) throws
    func swipe(fromX: Int, fromY: Int, toX: Int, toY: Int, durationMs: Int) throws
    func launchApp(bundleID: String, arguments: [String], environment: [String: String]) throws
    /// Returns whether the app was running.
    func terminateApp(bundleID: String) throws -> Bool
    func alerts() throws -> [AlertInfo]
    /// Accepts or dismisses the frontmost alert, or presses its button labelled `button`. Returns the label of the
    /// button pressed.
    func handleAlert(_ action: AlertAction, button: String?) throws -> String
}

/// The runner's optional capabilities; each gates the method of the same name.
public enum RunnerCapability: String, CaseIterable {
    case uiTree = "ui_tree"
    case tap
    case typeText = "type_text"
    case swipe
    case launchApp = "launch_app"
    case terminateApp = "terminate_app"
    case alerts
}

/// Registers `health` and every runner method the driver implements, with parameter checks. Keeps the last
/// `ui_tree` so `tap` can take an element id from it.
public final class RunnerMethods {
    public static let maxTextLength = 10_000
    public static let maxDurationMs = 10_000

    private let driver: RunnerDriver
    private let started: Date
    private let clock: () -> Date
    private var lastTree: UITree?

    public init(driver: RunnerDriver, clock: @escaping () -> Date = Date.init) {
        self.driver = driver
        self.clock = clock
        started = clock()
    }

    public func register(in registry: MethodRegistry) {
        registry.register("health", capability: nil) { _ in try self.health() }
        let caps = driver.capabilities
        func add(_ cap: RunnerCapability, _ handler: @escaping MethodHandler) {
            if caps.contains(cap) { registry.register(cap.rawValue, capability: cap.rawValue, handler) }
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

    func health() throws -> JSON {
        var o = try driver.healthInfo()
        o["ok"] = true
        o["uptime_ms"] = .int(Int(clock().timeIntervalSince(started) * 1000))
        return .object(o)
    }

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
        let tree = UITreeBuilder.build(roots: snap.roots, screen: screen, app: snap.app, limits: limits)
        lastTree = tree
        return tree.json
    }

    func tap(_ p: [String: JSON]) throws -> JSON {
        let hold = try Params.optionalDuration(p, "duration_ms", default: 0, min: 0)
        if let element = p["element"] {
            guard let id = element.stringValue, !id.isEmpty else {
                throw GuestError.badParams("element must be a node id from ui_tree")
            }
            guard p["x"] == nil, p["y"] == nil else {
                throw GuestError.badParams("give either element or x and y, not both")
            }
            guard let node = lastTree?.node(id) else {
                throw GuestError.badParams("unknown element \(id); call ui_tree first")
            }
            let c = node.bounds.center
            try driver.tap(x: c.x, y: c.y, holdMs: hold)
            return ["x": .int(c.x), "y": .int(c.y)]
        }
        let (x, y) = try Params.point(p, "x", "y", screen: try driver.screen())
        try driver.tap(x: x, y: y, holdMs: hold)
        return ["x": .int(x), "y": .int(y)]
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
        let (x, y) = try Params.point(p, "x", "y", screen: screen)
        let (x2, y2) = try Params.point(p, "x2", "y2", screen: screen)
        let duration = try Params.optionalDuration(p, "duration_ms", default: 300, min: 50)
        try driver.swipe(fromX: x, fromY: y, toX: x2, toY: y2, durationMs: duration)
        return [:]
    }

    func launchApp(_ p: [String: JSON]) throws -> JSON {
        let bundleID = try Params.bundleID(p, "bundle_id")
        var arguments: [String] = []
        if let raw = p["arguments"] {
            guard let a = raw.arrayValue, a.allSatisfy({ $0.stringValue != nil }) else {
                throw GuestError.badParams("arguments must be a list of strings")
            }
            arguments = a.compactMap(\.stringValue)
        }
        var environment: [String: String] = [:]
        if let raw = p["environment"] {
            guard let o = raw.objectValue, o.values.allSatisfy({ $0.stringValue != nil }) else {
                throw GuestError.badParams("environment must be an object of strings")
            }
            environment = o.compactMapValues(\.stringValue)
        }
        try driver.launchApp(bundleID: bundleID, arguments: arguments, environment: environment)
        return ["bundle_id": .string(bundleID)]
    }

    func terminateApp(_ p: [String: JSON]) throws -> JSON {
        let bundleID = try Params.bundleID(p, "bundle_id")
        let wasRunning = try driver.terminateApp(bundleID: bundleID)
        return ["bundle_id": .string(bundleID), "was_running": .bool(wasRunning)]
    }

    func alerts(_ p: [String: JSON]) throws -> JSON {
        let action = p["action"]?.stringValue ?? "list"
        var button: String?
        if let raw = p["button"] {
            guard let b = raw.stringValue, !b.isEmpty else {
                throw GuestError.badParams("button must be a non-empty string")
            }
            button = b
        }
        switch action {
        case "list":
            guard button == nil else { throw GuestError.badParams("button goes with accept or dismiss") }
            return ["alerts": .array(try driver.alerts().map(\.json))]
        case "accept", "dismiss":
            let pressed = try driver.handleAlert(AlertAction(rawValue: action)!, button: button)
            return ["button": .string(pressed)]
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
        guard let raw = p[key] else { return nil }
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
