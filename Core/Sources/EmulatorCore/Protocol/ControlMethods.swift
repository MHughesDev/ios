import Foundation

/// The methods of `devicelab-emu/1`, one `prepare` that does check order step 6 (the parameters that need no device)
/// and returns the work for steps 7 to 10.
extension EmulatorControlServer {
    static let deviceIDPattern = try! NSRegularExpression(pattern: "^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$")
    static let tokenPattern = try! NSRegularExpression(pattern: "^[A-Za-z0-9_-]{22,256}$")

    static func matches(_ expression: NSRegularExpression, _ text: String) -> Bool {
        expression.firstMatch(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)) != nil
    }

    func prepare(_ method: String, _ p: Params) throws -> Prepared {
        switch method {
        case "list": return .immediate { try await self.list() }
        case "logs": return try prepareLogs(p)
        case "shutdown": return .immediate { Outcome([:], after: { self.requestShutdown() }) }
        case "health":
            if let device = try p.optionalString("device") { return .device(device) { try await self.health(device: device) } }
            return .immediate { await self.healthOfEmulator() }
        case "create": return try prepareCreate(p)
        case "start": return try onDevice(p) { try await self.start($0) }
        case "stop":
            let force = try p.optionalBool("force") ?? false
            if let timeout = try p.optionalInt("timeout_s"), !(1...600).contains(timeout) {
                throw EmuError.badParams("timeout_s must be 1 to 600.")
            }
            return try onDevice(p) { try await self.stop($0, force: force) }
        case "reset": return try onDevice(p) { try await self.reset($0) }
        case "delete": return try onDevice(p) { try await self.delete($0) }
        case "screen": return try prepareScreen(p)
        case "guest_connect": return try onDevice(p) { try await self.guestConnect($0) }
        case "input_touch": return try prepareTouch(p)
        case "input_key": return try prepareKey(p)
        case "input_text": return try prepareText(p)
        case "input_button": return try prepareButton(p)
        case "set_location": return try prepareSetLocation(p)
        case "set_appearance": return try prepareSetAppearance(p)
        case "set_battery": return try prepareSetBattery(p)
        case "push_notification": return try preparePush(p)
        case "set_permission": return try prepareSetPermission(p)
        case "set_status_bar": return try prepareSetStatusBar(p)
        case "biometric": return try prepareBiometric(p)
        case "clipboard_get": return try prepareClipboardGet(p)
        case "clipboard_set": return try prepareClipboardSet(p)
        case "open_url": return try prepareOpenURL(p)
        case "set_location_route": return try prepareSetLocationRoute(p)
        case "set_orientation": return try prepareSetOrientation(p)
        default: throw EmuError.unsupported("This emulator does not serve \(method).")
        }
    }

    private func onDevice(_ p: Params, _ work: @escaping (String) async throws -> Outcome) throws -> Prepared {
        let device = try p.string("device")
        return .device(device) { try await work(device) }
    }

    // MARK: hello

    func helloResult() async throws -> JSONValue {
        let catalog = try await catalog()
        let images: [JSONValue] = catalog.images.map { image in
            .object([
                "id": .string(image.id),
                "os": ["family": "ios", "name": "iOS", "version": .string(image.runtime.version)],
                "arch": .string(HostInfo.arch), "ready": true, "setup": "automatic",
            ])
        }
        let models: [JSONValue] = catalog.models.map { model in
            let display = model.profile.display
            return .object([
                "id": .string(model.profile.id), "name": .string(model.profile.name), "kind": .string(model.profile.kind),
                "display": Self.displayJSON(display), "fixed_display": true,
                "buttons": .array(ModelProfile.buttons.map(JSONValue.string)),
            ])
        }
        return .object([
            "protocol": .string(EmulatorControlProtocol.name),
            "emulator": ["name": .string(configuration.name), "version": .string(configuration.version), "backend": "coresimulator"],
            "host": ["os": .string(HostInfo.os), "arch": .string(HostInfo.arch), "accelerator": .null],
            "capabilities": .array(EmulatorControlProtocol.capabilities.map(JSONValue.string)),
            "screens": ["frames"],
            "images": .array(images),
            "models": .array(models),
            // A simulator shares the Mac's CPUs, memory and disk: the emulator bounds none of them (null), and every
            // model's display is fixed (null).
            "limits": ["cpus": .null, "memory_mb": .null, "disk_gb": .null, "display": .null],
        ])
    }

    static func displayJSON(_ display: Display, rotation: Int? = nil) -> JSONValue {
        var object: [String: JSONValue] = [
            "width": .int(display.widthPixels), "height": .int(display.heightPixels), "scale": .int(display.scale),
        ]
        if let rotation { object["rotation"] = .int(rotation) }
        return .object(object)
    }

    // MARK: Records

    func recordJSON(_ record: DeviceRecord) -> JSONValue {
        let control = record.control
        let state = Self.protocolState(record.state)
        var object: [String: JSONValue] = [
            "id": .string(control?.deviceID ?? record.id.uuidString.lowercased()),
            "state": .string(state),
            "image": .string(control?.imageID ?? ""),
            "model": .string(control?.modelID ?? ""),
            "setup": "done",
            "spec": .object([
                "image": .string(control?.imageID ?? ""), "model": .string(control?.modelID ?? ""),
                "cpus": .int(control?.cpus ?? 1), "memory_mb": .int(control?.memoryMB ?? 1), "disk_gb": .int(control?.diskGB ?? 1),
                "display": Self.displayJSON(record.spec.display),
            ]),
            "applied": appliedJSON(record),
        ]
        if state == "error" { object["error"] = ["code": "failed", "message": .string(record.lastError ?? "The device failed.")] }
        return .object(object)
    }

    /// What the device has. The simulator shares the Mac's CPUs, memory and disk, so those are null; the display is the
    /// model's, unrotated (nothing here rotates a device).
    func appliedJSON(_ record: DeviceRecord) -> JSONValue {
        ["cpus": .null, "memory_mb": .null, "disk_gb": .null, "display": Self.displayJSON(record.spec.display, rotation: 0)]
    }

    /// Check order step 7: the device, or `not_found`.
    func lookup(_ deviceID: String) async throws -> DeviceRecord {
        guard let record = try await manager.device(deviceID: deviceID) else {
            throw EmuError.notFound("No device with the id \(deviceID).")
        }
        return record
    }

    /// Check order step 9: the state must be one of `allowed` (as the protocol names states).
    func require(_ record: DeviceRecord, in allowed: Set<String>, _ what: String) throws {
        let state = Self.protocolState(record.state)
        guard allowed.contains(state) else {
            throw EmuError.invalidState(state, "The device is \(state): \(what)")
        }
    }

    // MARK: list, health, logs

    func list() async throws -> Outcome {
        Outcome(["devices": .array(try await manager.controlDevices().map(recordJSON))])
    }

    func healthOfEmulator() async -> Outcome {
        do {
            _ = try await catalog()
            return Outcome(["ok": true])
        } catch {
            return Outcome(["ok": false, "message": .string("The simulator backend is not working: \(error)")])
        }
    }

    /// A running device is healthy when its screen can be read: the simulator is drawing. (The runner's own health is the
    /// guest's, asked over the bridge.)
    func health(device deviceID: String) async throws -> Outcome {
        let record = try await lookup(deviceID)
        try require(record, in: ["running"], "health needs a running device.")
        do {
            _ = try await manager.frame(record.id, request: FrameRequest(format: .jpeg, quality: 0.1, maxWidth: 64))
            return Outcome(["ok": true])
        } catch {
            return Outcome(["ok": false, "message": .string("The simulator's screen cannot be read: \(error)")])
        }
    }

    private func prepareLogs(_ p: Params) throws -> Prepared {
        let device = try p.optionalString("device")
        var since: Int64?
        if let text = try p.optionalString("since") {
            guard let micro = RFC3339.parse(text) else { throw EmuError.badParams("since is not an RFC 3339 timestamp.") }
            since = micro
        }
        let limit = try p.optionalInt("limit") ?? 200
        guard (1...1000).contains(limit) else { throw EmuError.badParams("limit must be 1 to 1000.") }
        return .immediate {
            if let device { _ = try await self.lookup(device) }
            let (entries, more) = self.logs.read(device: device, since: since, limit: limit)
            return Outcome(["entries": .array(entries.map(\.json)), "more": .bool(more)])
        }
    }

    // MARK: create, start, stop, reset, delete

    private func prepareCreate(_ p: Params) throws -> Prepared {
        let deviceID = try p.string("device")
        guard Self.matches(Self.deviceIDPattern, deviceID) else {
            throw EmuError.badParams("A device id is 1 to 64 letters, digits, dots, dashes and underscores, starting with a letter or digit.")
        }
        let spec = try p.object("spec")
        let imageID = try spec.string("image")
        let modelID = try spec.string("model")
        let cpus = try spec.int("cpus")
        let memory = try spec.int("memory_mb")
        let disk = try spec.int("disk_gb")
        guard cpus >= 1, memory >= 1, disk >= 1 else { throw EmuError.badParams("cpus, memory_mb and disk_gb are at least 1.") }
        var asked: (width: Int, height: Int, scale: Int?)?
        if let display = try spec.optionalObject("display") {
            let width = try display.int("width"), height = try display.int("height")
            let scale = try display.optionalInt("scale")
            guard width >= 1, height >= 1 else { throw EmuError.badParams("A display is at least 1 by 1 pixels.") }
            if let scale, !(1...3).contains(scale) { throw EmuError.badParams("scale is 1, 2 or 3.") }
            asked = (width, height, scale)
        }
        let guestToken = try p.string("guest_token")
        guard Self.matches(Self.tokenPattern, guestToken) else {
            throw EmuError.badParams("guest_token is 22 to 256 URL-safe characters.")
        }
        let label = try p.optionalString("name")
        return .device(deviceID) {
            if try await self.manager.device(deviceID: deviceID) != nil {
                throw EmuError.badParams("A device with the id \(deviceID) exists.")
            }
            let catalog = try await self.catalog()
            guard let image = catalog.image(imageID) else { throw EmuError.badParams("This emulator has no image \(imageID).") }
            guard let model = catalog.model(modelID) else { throw EmuError.badParams("This emulator has no model \(modelID).") }
            let native = model.profile.display
            if let asked, (asked.width, asked.height, asked.scale ?? native.scale) != (native.widthPixels, native.heightPixels, native.scale) {
                throw EmuError.badParams("The display of \(modelID) is fixed at \(native.widthPixels) by \(native.heightPixels), scale \(native.scale).")
            }
            let simulatorSpec = DeviceSpec(model: model.deviceModel, runtime: image.runtime, display: native)
            let control = ControlInfo(
                deviceID: deviceID, imageID: image.id, modelID: model.profile.id, cpus: cpus, memoryMB: memory, diskGB: disk, label: label)
            self.logs.hide(guestToken)
            let record = try await self.manager.beginCreate(
                name: label ?? deviceID, spec: simulatorSpec, control: control, guestToken: guestToken)
            self.logs.append("Creating a \(model.profile.name) with \(image.runtime.displayName).", device: deviceID)
            let manager = self.manager
            return Outcome(["device": self.recordJSON(record)], after: { _ = try? await manager.continueCreate(record.id) })
        }
    }

    func start(_ deviceID: String) async throws -> Outcome {
        let record = try await lookup(deviceID)
        try require(record, in: ["stopped", "error"], "start needs a stopped device.")
        let op = try await manager.beginStart(record.id)
        logs.append("Starting.", device: deviceID)
        let manager = self.manager
        return Outcome(
            ["state": "starting", "applied": appliedJSON(record)], after: { _ = try? await manager.continueStart(op) })
    }

    func stop(_ deviceID: String, force: Bool) async throws -> Outcome {
        let record = try await lookup(deviceID)
        if Self.protocolState(record.state) == "stopping" {
            guard force else { throw EmuError.invalidState("stopping", "The device is already stopping; stop with force cuts it short.") }
            return Outcome(["state": "stopping"])
        }
        try require(record, in: ["starting", "running"], "stop needs a starting or running device.")
        let op = try await manager.beginStop(record.id)
        logs.append(force ? "Stopping (forced)." : "Stopping.", device: deviceID)
        let manager = self.manager
        return Outcome(["state": "stopping"], after: { _ = try? await manager.continueStop(op) })
    }

    func reset(_ deviceID: String) async throws -> Outcome {
        let record = try await lookup(deviceID)
        try require(record, in: ["stopped", "error"], "reset needs a stopped device.")
        let op = try await manager.beginReset(record.id)
        logs.append("Resetting to the baseline.", device: deviceID)
        let manager = self.manager
        return Outcome(["state": "resetting"], after: { _ = try? await manager.continueReset(op) })
    }

    func delete(_ deviceID: String) async throws -> Outcome {
        let record = try await lookup(deviceID)
        try require(record, in: ["stopped", "error"], "delete needs a stopped device.")
        try await manager.delete(record.id)
        releaseEndpoints(of: deviceID)
        logs.drop(device: deviceID)
        return Outcome([:])
    }

    // MARK: screen and guest_connect

    private func prepareScreen(_ p: Params) throws -> Prepared {
        let device = try p.string("device")
        if let kind = p.object["kind"], kind != .null {
            guard case let .string(name) = kind, ["rfb", "frames"].contains(name) else {
                throw EmuError.badParams("kind is rfb or frames.")
            }
            guard name == "frames" else { throw EmuError.unsupported("This emulator serves frames screens only.") }
        }
        return .device(device) { try await self.screen(device) }
    }

    func screen(_ deviceID: String) async throws -> Outcome {
        let record = try await lookup(deviceID)
        try require(record, in: ["running"], "screen needs a running device.")
        guard let frames else { throw EmuError.failed("The frames server is not running.") }
        let display = record.spec.display
        let endpoint = frames.endpoint(deviceID: deviceID, id: record.id, width: display.widthPixels, height: display.heightPixels)
        return Outcome([
            "kind": "frames", "url": .string(frames.url(for: endpoint)), "token": .string(endpoint.token),
            "encodings": .array(endpoint.encodings.map(JSONValue.string)),
            "width": .int(endpoint.width), "height": .int(endpoint.height),
        ])
    }

    func guestConnect(_ deviceID: String) async throws -> Outcome {
        let record = try await lookup(deviceID)
        try require(record, in: ["running"], "guest_connect needs a running device.")
        let bridge = try bridge(for: record)
        return Outcome(["transport": "http", "host": .string(Loopback.host), "port": .int(bridge.port)])
    }
}
