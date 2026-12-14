import Foundation

/// A rectangle in points (UIKit's coordinate space), as XCUIElement reports frames.
public struct PointRect: Equatable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

/// One element of an accessibility snapshot, free of XCTest types: the XCUITest side fills it from an
/// `XCUIElementSnapshot`, tests build it by hand.
public struct RawElement: Equatable {
    /// The XCUIElement.ElementType case name, e.g. "button", "staticText", "secureTextField", "other".
    public var type: String
    public var label: String
    public var identifier: String
    public var value: String?
    public var placeholder: String?
    public var frame: PointRect
    public var enabled: Bool
    public var selected: Bool
    public var focused: Bool
    public var children: [RawElement]

    public init(type: String, label: String = "", identifier: String = "", value: String? = nil,
                placeholder: String? = nil, frame: PointRect, enabled: Bool = true, selected: Bool = false,
                focused: Bool = false, children: [RawElement] = [])
    {
        self.type = type
        self.label = label
        self.identifier = identifier
        self.value = value
        self.placeholder = placeholder
        self.frame = frame
        self.enabled = enabled
        self.selected = selected
        self.focused = focused
        self.children = children
    }
}

/// The screen the tree is laid out on: its size in points and the points-to-pixels scale.
public struct ScreenGeometry: Equatable {
    public var widthPoints: Double
    public var heightPoints: Double
    public var scale: Double

    public init(widthPoints: Double, heightPoints: Double, scale: Double) {
        self.widthPoints = widthPoints
        self.heightPoints = heightPoints
        self.scale = scale > 0 ? scale : 1
    }

    public var widthPixels: Int { Int((widthPoints * scale).rounded()) }
    public var heightPixels: Int { Int((heightPoints * scale).rounded()) }
}

/// Pixel bounds `[x, y, w, h]`.
public struct PixelBounds: Equatable {
    public var x: Int
    public var y: Int
    public var w: Int
    public var h: Int

    public init(x: Int, y: Int, w: Int, h: Int) {
        self.x = x
        self.y = y
        self.w = w
        self.h = h
    }

    public var center: (x: Int, y: Int) { (x + w / 2, y + h / 2) }
    var json: JSON { [.int(x), .int(y), .int(w), .int(h)] }
}

/// The unified UI tree of guest-protocol.md's `ui_tree` (`EngineDevice.ui_tree` in DeviceLab's `app/engines/spi.py`):
/// `{"nodes": [{id, role, name, value, bounds: [x, y, w, h], focused, enabled, secure, children: [ids]}],
///   "root": id, "screen": {w, h}}` plus optional `app`, `title`, and per node `checked`, `selected`, `filled`.
/// Bounds and screen are in screen pixels (points times the screen scale), the coordinates `tap` and `swipe` take;
/// `scale` says the factor (a field the protocol does not list; the host ignores it). A secure field (`secureTextField`) carries no value and its children are not read; it
/// says only whether it is `filled`.
public struct UITree: Equatable {
    public struct Node: Equatable {
        public var id: String
        public var role: String
        public var name: String
        public var value: String?
        public var bounds: PixelBounds
        public var focused: Bool
        public var enabled: Bool
        public var secure: Bool
        public var children: [String]
        public var identifier: String?
        public var checked: Bool?
        public var selected: Bool?
        public var filled: Bool?

        var json: JSON {
            var o: [String: JSON] = [
                "id": .string(id), "role": .string(role), "name": .string(name),
                "value": value.map { .string($0) } ?? .null, "bounds": bounds.json,
                "focused": .bool(focused), "enabled": .bool(enabled), "secure": .bool(secure),
                "children": .array(children.map { .string($0) }),
            ]
            if let identifier, !identifier.isEmpty { o["identifier"] = .string(identifier) }
            if let checked { o["checked"] = .bool(checked) }
            if let selected { o["selected"] = .bool(selected) }
            if let filled { o["filled"] = .bool(filled) }
            return .object(o)
        }
    }

    public var nodes: [Node]
    public var root: String
    public var screen: ScreenGeometry
    public var app: String?
    public var title: String?
    /// "nodes" when `maxNodes` stopped the walk.
    public var truncated: String?

    public var json: JSON {
        var o: [String: JSON] = [
            "nodes": .array(nodes.map(\.json)),
            "root": .string(root),
            "screen": ["w": .int(screen.widthPixels), "h": .int(screen.heightPixels)],
            "scale": .double(screen.scale),
        ]
        if let app { o["app"] = .string(app) }
        if let title, !title.isEmpty { o["title"] = .string(title) }
        if let truncated { o["truncated"] = .string(truncated) }
        return .object(o)
    }

    public func node(_ id: String) -> Node? { nodes.first { $0.id == id } }
}

/// XCUIElement.ElementType case name -> the unified tree's role (guest-protocol.md, `ui_tree`). A type with no
/// unified word keeps its own name in lower case (e.g. "disclosureTriangle" -> "disclosuretriangle").
public let roleByElementType: [String: String] = [
    "application": "application",
    "window": "window",
    "other": "group",
    "group": "group",
    "alert": "alert",
    "sheet": "dialog",
    "dialog": "dialog",
    "popover": "dialog",
    "button": "button",
    "key": "button",
    "link": "link",
    "staticText": "statictext",
    "textField": "textbox",
    "textView": "textbox",
    "secureTextField": "passwordtext",
    "searchField": "searchbox",
    "switch": "switch",
    "toggle": "switch",
    "checkBox": "checkbox",
    "radioButton": "radiobutton",
    "slider": "slider",
    "stepper": "spinbutton",
    "picker": "combobox",
    "pickerWheel": "combobox",
    "datePicker": "combobox",
    "segmentedControl": "tablist",
    "tabBar": "tablist",
    "tab": "tab",
    "tabGroup": "tablist",
    "image": "image",
    "icon": "image",
    "cell": "cell",
    "table": "list",
    "outline": "list",
    "collectionView": "grid",
    "scrollView": "scrollable",
    "navigationBar": "toolbar",
    "toolbar": "toolbar",
    "statusBar": "statusbar",
    "menu": "menu",
    "menuItem": "menuitem",
    "menuBar": "menubar",
    "progressIndicator": "progressbar",
    "activityIndicator": "progressbar",
    "pageIndicator": "progressbar",
    "webView": "webview",
    "keyboard": "keyboard",
    "map": "map",
]

/// Element types whose `value` is an on/off state ("1"/"0") reported as `checked`.
let checkableTypes: Set<String> = ["switch", "toggle", "checkBox", "radioButton"]

public struct TreeLimits: Equatable {
    public static let defaultMaxNodes = 2500
    public static let maxMaxNodes = 10000
    public var maxNodes: Int

    public init(maxNodes: Int = TreeLimits.defaultMaxNodes) { self.maxNodes = maxNodes }
}

/// Turns raw snapshots into the unified tree. The root is the screen; its children are the snapshot roots in order
/// (the foreground app first, then system UI such as SpringBoard alerts). Elements that lie wholly off the screen
/// are left out with their subtrees.
public enum UITreeBuilder {
    public static func build(roots: [RawElement], screen: ScreenGeometry, app: String?,
                             limits: TreeLimits = TreeLimits()) -> UITree
    {
        var nodes: [UITree.Node] = []
        var counter = 0
        var truncated: String?
        var title: String?
        let sw = screen.widthPixels
        let sh = screen.heightPixels

        func pixels(_ f: PointRect) -> PixelBounds? {
            let x0 = max(0, Int((f.x * screen.scale).rounded()))
            let y0 = max(0, Int((f.y * screen.scale).rounded()))
            let x1 = min(sw, Int(((f.x + f.width) * screen.scale).rounded()))
            let y1 = min(sh, Int(((f.y + f.height) * screen.scale).rounded()))
            guard x1 > x0, y1 > y0 else { return nil }
            return PixelBounds(x: x0, y: y0, w: x1 - x0, h: y1 - y0)
        }

        func visit(_ e: RawElement) -> String? {
            guard let bounds = pixels(e.frame) else { return nil }
            guard nodes.count < limits.maxNodes else {
                truncated = "nodes"
                return nil
            }
            let id = "n\(counter)"
            counter += 1
            let secure = e.type == "secureTextField"
            var node = UITree.Node(
                id: id,
                role: roleByElementType[e.type] ?? e.type.lowercased(),
                name: !e.label.isEmpty ? e.label : (e.placeholder ?? ""),
                value: nil,
                bounds: bounds,
                focused: e.focused,
                enabled: e.enabled,
                secure: secure,
                children: [],
                identifier: e.identifier.isEmpty ? nil : e.identifier)
            if secure {
                let v = e.value ?? ""
                node.filled = !v.isEmpty && v != e.placeholder
            } else if checkableTypes.contains(e.type) {
                node.checked = e.value == "1"
            } else if let v = e.value, !v.isEmpty, v != e.placeholder {
                node.value = v
            }
            if e.selected { node.selected = true }
            if title == nil, e.type == "navigationBar", !e.identifier.isEmpty || !e.label.isEmpty {
                title = e.label.isEmpty ? e.identifier : e.label
            }
            let index = nodes.count
            nodes.append(node)
            if !secure {
                var kids: [String] = []
                for c in e.children {
                    if let cid = visit(c) { kids.append(cid) }
                }
                nodes[index].children = kids
            }
            return id
        }

        let rootNode = UITree.Node(
            id: "root", role: "screen", name: "", value: nil,
            bounds: PixelBounds(x: 0, y: 0, w: sw, h: sh),
            focused: false, enabled: true, secure: false, children: [])
        nodes.append(rootNode)
        var kids: [String] = []
        for r in roots {
            if let id = visit(r) { kids.append(id) }
        }
        nodes[0].children = kids
        return UITree(nodes: nodes, root: "root", screen: screen, app: app, title: title, truncated: truncated)
    }
}
