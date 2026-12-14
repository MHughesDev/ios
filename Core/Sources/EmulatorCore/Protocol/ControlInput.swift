import Foundation

/// `input_touch`, `input_key`, `input_text` and `input_button`: DeviceLab's `InputEvent`s onto the simulator's HID.
///
/// Touch points arrive in pixels of the screen as the frames endpoint shows it and go to the backend as fractions of it;
/// keys are W3C `KeyboardEvent.key` values and go as USB HID usages (page 7). A method checks, in this order: its
/// parameters (before the device), the device, what depends on the device (a point on the screen, a button the model
/// has), and the state.
extension EmulatorControlServer {
    private static let modifierNames = ["Control", "Shift", "Alt", "Meta"]
    private static let presses = ["press", "down", "up"]

    private func coordinate(_ p: Params, _ key: String) throws -> Int {
        let value = try p.int(key)
        guard value >= 0 else { throw EmuError.badParams("\(key) must be 0 or more.") }
        return value
    }

    private func modifiers(_ p: Params) throws -> [UInt32] {
        guard let names = try p.stringList("modifiers") else { return [] }
        guard Set(names).count == names.count else { throw EmuError.badParams("modifiers must not repeat.") }
        return try names.map {
            guard let usage = KeyMap.modifier($0) else { throw EmuError.badParams("\($0) is not a modifier.") }
            return usage
        }
    }

    private func press(_ p: Params) throws -> String {
        let action = try p.optionalString("action") ?? "press"
        guard Self.presses.contains(action) else { throw EmuError.badParams("action is press, down or up.") }
        return action
    }

    /// The device and the state, for a method that acts on a running device.
    private func running(_ deviceID: String, _ what: String) async throws -> DeviceRecord {
        let record = try await lookup(deviceID)
        try require(record, in: ["running"], what)
        return record
    }

    // MARK: touch

    func prepareTouch(_ p: Params) throws -> Prepared {
        let device = try p.string("device")
        let action = try p.string("action")
        guard ["tap", "long_press", "swipe", "down", "move", "up"].contains(action) else {
            throw EmuError.badParams("action is tap, long_press, swipe, down, move or up.")
        }
        let x = try coordinate(p, "x"), y = try coordinate(p, "y")
        var end: (Int, Int)?
        if p.has("x2") || p.has("y2") { end = (try coordinate(p, "x2"), try coordinate(p, "y2")) }
        if action == "swipe", end == nil { throw EmuError.badParams("A swipe needs x2 and y2.") }
        let duration = try p.optionalInt("duration_ms")
        if let duration, !(0...60_000).contains(duration) { throw EmuError.badParams("duration_ms is 0 to 60000.") }
        return .device(device) {
            let record = try await self.lookup(device)
            let screen = record.spec.display
            for (px, py) in [(x, y)] + (action == "swipe" ? [end!] : []) {
                guard px < screen.widthPixels, py < screen.heightPixels else {
                    throw EmuError.badParams("The point \(px),\(py) is outside the \(screen.widthPixels) by \(screen.heightPixels) screen.")
                }
            }
            try self.require(record, in: ["running"], "input needs a running device.")
            try await self.touch(record, action: action, from: (x, y), to: end, durationMs: duration)
            return Outcome([:])
        }
    }

    private func touch(
        _ record: DeviceRecord, action: String, from: (Int, Int), to: (Int, Int)?, durationMs: Int?
    ) async throws {
        let screen = record.spec.display
        func fraction(_ point: (Int, Int)) -> (Double, Double) {
            (Double(point.0) / Double(screen.widthPixels), Double(point.1) / Double(screen.heightPixels))
        }
        func send(_ phase: TouchPhase, _ point: (Int, Int)) async throws {
            let f = fraction(point)
            try await manager.touch(record.id, phase: phase, x: f.0, y: f.1)
        }
        func pause(_ milliseconds: Int) async throws {
            if milliseconds > 0 { try await Task.sleep(nanoseconds: UInt64(milliseconds) * 1_000_000) }
        }
        switch action {
        case "down": try await send(.down, from)
        case "move": try await send(.move, from)
        case "up": try await send(.up, from)
        case "tap":
            try await send(.down, from)
            try await pause(40)
            try await send(.up, from)
        case "long_press":
            try await send(.down, from)
            try await pause(durationMs ?? 800)
            try await send(.up, from)
        default:  // swipe: down, a few moves along the line, up
            let end = to ?? from
            let total = durationMs ?? 300
            let steps = max(2, min(30, total / 16))
            try await send(.down, from)
            for step in 1...steps {
                let t = Double(step) / Double(steps)
                try await pause(total / steps)
                try await send(.move, (from.0 + Int((Double(end.0 - from.0) * t).rounded()), from.1 + Int((Double(end.1 - from.1) * t).rounded())))
            }
            try await send(.up, end)
        }
    }

    // MARK: keys and text

    func prepareKey(_ p: Params) throws -> Prepared {
        let device = try p.string("device")
        let key = try p.string("key")
        guard (1...32).contains(key.count) else { throw EmuError.badParams("key is 1 to 32 characters.") }
        let action = try press(p)
        let held = try modifiers(p)
        let stroke = KeyMap.stroke(forKey: key)
        // One character, or a named key; anything else is not a key.
        guard stroke != nil || key.count == 1 else { throw EmuError.badParams("\(key) is not a key this emulator knows.") }
        return .device(device) {
            _ = try await self.running(device, "input needs a running device.")
            guard let stroke else { throw EmuError.failed("The simulator's keyboard has no key for \(key).") }
            let record = try await self.lookup(device)
            for usage in held { try await self.manager.key(record.id, usage: usage, down: true) }
            if stroke.shift && !held.contains(KeyMap.leftShift) { try await self.manager.key(record.id, usage: KeyMap.leftShift, down: true) }
            if action != "up" { try await self.manager.key(record.id, usage: stroke.usage, down: true) }
            if action != "down" { try await self.manager.key(record.id, usage: stroke.usage, down: false) }
            if stroke.shift && !held.contains(KeyMap.leftShift) { try await self.manager.key(record.id, usage: KeyMap.leftShift, down: false) }
            for usage in held.reversed() { try await self.manager.key(record.id, usage: usage, down: false) }
            return Outcome([:])
        }
    }

    func prepareText(_ p: Params) throws -> Prepared {
        let device = try p.string("device")
        let text = try p.string("text")
        guard (1...4096).contains(text.count) else { throw EmuError.badParams("text is 1 to 4096 characters.") }
        return .device(device) {
            let record = try await self.running(device, "input needs a running device.")
            try await self.type(text, on: record)
            return Outcome([:])
        }
    }

    /// Types what the US keyboard has as key strokes. What it has not (an umlaut, a Chinese character) goes through the
    /// simulator's pasteboard and Command-V, one run at a time, so the text arrives as it is.
    private func type(_ text: String, on record: DeviceRecord) async throws {
        var other = ""
        func paste() async throws {
            guard !other.isEmpty else { return }
            try await manager.pasteboard(record.id, text: other)
            try await manager.key(record.id, usage: KeyMap.leftMeta, down: true)
            try await manager.key(record.id, usage: 0x19, down: true)  // v
            try await manager.key(record.id, usage: 0x19, down: false)
            try await manager.key(record.id, usage: KeyMap.leftMeta, down: false)
            other = ""
        }
        for character in text {
            guard let stroke = KeyMap.stroke(for: character) else {
                other.append(character)
                continue
            }
            try await paste()
            if stroke.shift { try await manager.key(record.id, usage: KeyMap.leftShift, down: true) }
            try await manager.key(record.id, usage: stroke.usage, down: true)
            try await manager.key(record.id, usage: stroke.usage, down: false)
            if stroke.shift { try await manager.key(record.id, usage: KeyMap.leftShift, down: false) }
        }
        try await paste()
    }

    // MARK: buttons

    func prepareButton(_ p: Params) throws -> Prepared {
        let device = try p.string("device")
        let name = try p.string("name")
        guard ["home", "power", "volume_up", "volume_down", "shake", "siri"].contains(name) else {
            throw EmuError.badParams("name is home, power, volume_up, volume_down, shake or siri.")
        }
        let action = try press(p)
        return .device(device) {
            let record = try await self.lookup(device)
            let offered = ModelProfile.all.first { $0.id == record.control?.modelID } != nil ? ModelProfile.buttons : []
            guard offered.contains(name) else {
                throw EmuError.badParams("The model \(record.control?.modelID ?? "") has no \(name) button.")
            }
            try self.require(record, in: ["running"], "input needs a running device.")
            if name == "shake" {
                // A gesture, not a held key: it happens once, on `press` and on `down`.
                if action != "up" { try await self.manager.shake(record.id) }
                return Outcome([:])
            }
            guard let button = ModelProfile.hardwareButton(named: name) else {
                throw EmuError.badParams("The model \(record.control?.modelID ?? "") has no \(name) button.")
            }
            if action != "up" { try await self.manager.button(record.id, button, down: true) }
            if action != "down" { try await self.manager.button(record.id, button, down: false) }
            return Outcome([:])
        }
    }
}
