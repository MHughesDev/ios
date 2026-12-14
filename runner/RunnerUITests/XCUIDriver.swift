import Foundation
import GuestProtocol
import UIKit
import XCTest

/// Captures XCTest issues raised by XCUIElement calls while a request runs, so a failed query or gesture becomes a
/// `failed` protocol error instead of failing (and ending) the long-running test. Main thread only.
final class IssueTrap {
    static let shared = IssueTrap()
    private var active = false
    private var issues: [String] = []

    /// Called from the test case's `record(_:)`; true when the issue was captured.
    func capture(_ description: String) -> Bool {
        guard active else { return false }
        issues.append(description)
        return true
    }

    func run<T>(_ body: () throws -> T) throws -> T {
        precondition(Thread.isMainThread, "XCUIElement calls run on the main thread")
        let outer = active
        if !outer { issues = [] }
        active = true
        defer { if !outer { active = false } }
        let result = try body()
        if !outer, let first = issues.first {
            throw GuestError.failed(first)
        }
        return result
    }
}

/// RunnerDriver on XCUITest. Coordinates are screen pixels; XCUITest works in points, so they are divided by the
/// screen scale. Gestures are made relative to SpringBoard, whose frame is the whole screen.
final class XCUIDriver: RunnerDriver {
    static let springboardID = "com.apple.springboard"

    let capabilities: Set<RunnerCapability> = Set(RunnerCapability.allCases)
    private let springboard = XCUIApplication(bundleIdentifier: XCUIDriver.springboardID)
    /// Apps this runner launched or was asked about, most recent first: the candidates for "the foreground app"
    /// (XCUITest has no public API that names the foreground app).
    private var known: [(id: String, app: XCUIApplication)] = []

    private func app(_ bundleID: String) -> XCUIApplication {
        if let i = known.firstIndex(where: { $0.id == bundleID }) {
            let entry = known.remove(at: i)
            known.insert(entry, at: 0)
            return entry.app
        }
        let a = XCUIApplication(bundleIdentifier: bundleID)
        known.insert((bundleID, a), at: 0)
        if known.count > 16 { known.removeLast() }
        return a
    }

    private func foreground() -> (id: String, app: XCUIApplication) {
        for entry in known where entry.app.state == .runningForeground {
            return entry
        }
        return (XCUIDriver.springboardID, springboard)
    }

    // MARK: RunnerDriver

    func healthInfo() throws -> [String: JSON] {
        try IssueTrap.shared.run { ["app": .string(foreground().id)] }
    }

    func screen() throws -> ScreenGeometry {
        let s = UIScreen.main
        return ScreenGeometry(widthPoints: Double(s.bounds.width), heightPoints: Double(s.bounds.height),
                              scale: Double(s.scale))
    }

    /// `bundleID`: that app (`XCUIApplication(bundleIdentifier:)`), whether or not it is in front; nil: the
    /// foreground app. SpringBoard's alerts are added either way.
    func snapshot(bundleID: String?) throws -> (roots: [RawElement], app: String?) {
        try IssueTrap.shared.run {
            let target: (id: String, app: XCUIApplication) =
                bundleID.map { (id: $0, app: app($0)) } ?? foreground()
            var roots = [raw(try target.app.snapshot())]
            if target.id != XCUIDriver.springboardID {
                // System alerts (permission prompts) are SpringBoard's, drawn over the app.
                for alert in springboard.alerts.allElementsBoundByIndex where alert.exists {
                    roots.append(raw(try alert.snapshot()))
                }
            }
            return (roots, target.id)
        }
    }

    func tap(x: Int, y: Int, holdMs: Int) throws {
        try IssueTrap.shared.run {
            let c = try coordinate(x, y)
            if holdMs > 0 { c.press(forDuration: Double(holdMs) / 1000) } else { c.tap() }
        }
    }

    func typeText(_ text: String) throws {
        try IssueTrap.shared.run { foreground().app.typeText(text) }
    }

    func swipe(fromX: Int, fromY: Int, toX: Int, toY: Int, durationMs: Int) throws {
        try IssueTrap.shared.run {
            let scale = try screen().scale
            let start = try coordinate(fromX, fromY)
            let end = try coordinate(toX, toY)
            let distance = hypot(Double(toX - fromX), Double(toY - fromY)) / scale
            let velocity = max(distance / (Double(durationMs) / 1000), 1)
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: XCUIGestureVelocity(CGFloat(velocity)),
                        thenHoldForDuration: 0)
        }
    }

    /// Without `args`, `activate()` brings the installed app to the front (launching it if it is not running) and
    /// leaves a running app as it is. With `args`, `launch()` relaunches it with those arguments.
    func launchApp(bundleID: String, args: [String]) throws {
        try IssueTrap.shared.run {
            let a = app(bundleID)
            if args.isEmpty {
                a.activate()
            } else {
                a.launchArguments = args
                a.launch()
            }
        }
    }

    func terminateApp(bundleID: String) throws -> Bool {
        try IssueTrap.shared.run {
            let a = app(bundleID)
            let wasRunning = a.state != .notRunning && a.state != .unknown
            if wasRunning { a.terminate() }
            return wasRunning
        }
    }

    func alerts() throws -> [AlertInfo] {
        try IssueTrap.shared.run { try currentAlerts().map { $0.1 } }
    }

    /// Accept presses the alert's default button and dismiss its cancel button. XCUITest does not say which is
    /// which, so accept takes the last button (iOS puts the default action, e.g. "Allow", on the right or at the
    /// bottom) and dismiss the first ("Don't Allow", "Cancel"); a one-button alert's button does both. `button`
    /// picks by label. False when no alert is showing.
    func handleAlert(_ action: AlertAction, button: String?) throws -> Bool {
        try IssueTrap.shared.run {
            guard case let (alert, info)? = try currentAlerts().first else { return false }
            let label: String
            if let button {
                guard info.buttons.contains(button) else {
                    throw GuestError.failed("the alert has no button labelled \(button)")
                }
                label = button
            } else {
                guard let pick = action == .accept ? info.buttons.last : info.buttons.first else {
                    throw GuestError.failed("the alert has no buttons")
                }
                label = pick
            }
            alert.buttons[label].firstMatch.tap()
            return true
        }
    }

    // MARK: helpers

    private func coordinate(_ x: Int, _ y: Int) throws -> XCUICoordinate {
        let scale = try screen().scale
        return springboard.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0))
            .withOffset(CGVector(dx: Double(x) / scale, dy: Double(y) / scale))
    }

    /// System alerts first (they are on top), then the foreground app's.
    private func currentAlerts() throws -> [(XCUIElement, AlertInfo)] {
        var out: [(XCUIElement, AlertInfo)] = []
        let fg = foreground()
        var sources: [(XCUIApplication, String)] = [(springboard, "system")]
        if fg.id != XCUIDriver.springboardID { sources.append((fg.app, "app")) }
        for (owner, source) in sources {
            for alert in owner.alerts.allElementsBoundByIndex where alert.exists {
                let snap = try alert.snapshot()
                out.append((alert, alertInfo(snap, source: source)))
            }
        }
        return out
    }

    private func alertInfo(_ s: XCUIElementSnapshot, source: String) -> AlertInfo {
        var texts: [String] = []
        var buttons: [String] = []
        func walk(_ e: XCUIElementSnapshot) {
            switch e.elementType {
            case .button: if !e.label.isEmpty { buttons.append(e.label) }
            case .staticText: if !e.label.isEmpty { texts.append(e.label) }
            default: break
            }
            e.children.forEach(walk)
        }
        s.children.forEach(walk)
        let title = s.label.isEmpty ? (texts.first ?? "") : s.label
        let message = texts.filter { $0 != title }.joined(separator: "\n")
        return AlertInfo(title: title, message: message, buttons: buttons, source: source)
    }

    private func raw(_ s: XCUIElementSnapshot) -> RawElement {
        RawElement(
            type: elementTypeName(s.elementType),
            label: s.label,
            identifier: s.identifier,
            value: stringValue(s.value),
            placeholder: s.placeholderValue,
            frame: PointRect(x: Double(s.frame.origin.x), y: Double(s.frame.origin.y),
                             width: Double(s.frame.width), height: Double(s.frame.height)),
            enabled: s.isEnabled,
            selected: s.isSelected,
            focused: s.hasFocus,
            children: s.children.map(raw))
    }

    private func stringValue(_ v: Any?) -> String? {
        switch v {
        case let s as String: return s
        case let n as NSNumber: return n.stringValue
        default: return nil
        }
    }
}

/// XCUIElement.ElementType -> its case name, the key of GuestProtocol's role table.
func elementTypeName(_ t: XCUIElement.ElementType) -> String {
    switch t {
    case .any: return "any"
    case .other: return "other"
    case .application: return "application"
    case .group: return "group"
    case .window: return "window"
    case .sheet: return "sheet"
    case .drawer: return "drawer"
    case .alert: return "alert"
    case .dialog: return "dialog"
    case .button: return "button"
    case .radioButton: return "radioButton"
    case .radioGroup: return "radioGroup"
    case .checkBox: return "checkBox"
    case .disclosureTriangle: return "disclosureTriangle"
    case .popUpButton: return "popUpButton"
    case .comboBox: return "comboBox"
    case .menuButton: return "menuButton"
    case .toolbarButton: return "toolbarButton"
    case .popover: return "popover"
    case .keyboard: return "keyboard"
    case .key: return "key"
    case .navigationBar: return "navigationBar"
    case .tabBar: return "tabBar"
    case .tabGroup: return "tabGroup"
    case .toolbar: return "toolbar"
    case .statusBar: return "statusBar"
    case .table: return "table"
    case .tableRow: return "tableRow"
    case .tableColumn: return "tableColumn"
    case .outline: return "outline"
    case .outlineRow: return "outlineRow"
    case .browser: return "browser"
    case .collectionView: return "collectionView"
    case .slider: return "slider"
    case .pageIndicator: return "pageIndicator"
    case .progressIndicator: return "progressIndicator"
    case .activityIndicator: return "activityIndicator"
    case .segmentedControl: return "segmentedControl"
    case .picker: return "picker"
    case .pickerWheel: return "pickerWheel"
    case .switch: return "switch"
    case .toggle: return "toggle"
    case .link: return "link"
    case .image: return "image"
    case .icon: return "icon"
    case .searchField: return "searchField"
    case .scrollView: return "scrollView"
    case .scrollBar: return "scrollBar"
    case .staticText: return "staticText"
    case .textField: return "textField"
    case .secureTextField: return "secureTextField"
    case .datePicker: return "datePicker"
    case .textView: return "textView"
    case .menu: return "menu"
    case .menuItem: return "menuItem"
    case .menuBar: return "menuBar"
    case .menuBarItem: return "menuBarItem"
    case .map: return "map"
    case .webView: return "webView"
    case .incrementArrow: return "incrementArrow"
    case .decrementArrow: return "decrementArrow"
    case .timeline: return "timeline"
    case .ratingIndicator: return "ratingIndicator"
    case .valueIndicator: return "valueIndicator"
    case .splitGroup: return "splitGroup"
    case .splitter: return "splitter"
    case .relevanceIndicator: return "relevanceIndicator"
    case .colorWell: return "colorWell"
    case .helpTag: return "helpTag"
    case .matte: return "matte"
    case .dockItem: return "dockItem"
    case .ruler: return "ruler"
    case .rulerMarker: return "rulerMarker"
    case .grid: return "grid"
    case .levelIndicator: return "levelIndicator"
    case .cell: return "cell"
    case .layoutArea: return "layoutArea"
    case .layoutItem: return "layoutItem"
    case .handle: return "handle"
    case .stepper: return "stepper"
    case .tab: return "tab"
    case .touchBar: return "touchBar"
    case .statusItem: return "statusItem"
    @unknown default: return "other"
    }
}
