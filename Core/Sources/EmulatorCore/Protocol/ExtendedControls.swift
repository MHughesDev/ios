import Foundation

/// The extended controls of `devicelab-emu/1` (IOS-E5): `set_location`, `set_appearance`, `set_battery`,
/// `push_notification`, `set_permission`, `set_status_bar`, `biometric`, `clipboard_get` and `clipboard_set`.
/// `set_network` is not served (`NetworkConditions`). Every one validates its parameters first (`ControlSchemas`,
/// before the device is looked at), then needs a `running` device, and goes through `DeviceManager`: the window's
/// panels call the same methods.
extension EmulatorControlServer {
    /// The device must exist (`not_found`) and be running (`invalid_state`).
    private func target(_ deviceID: String, _ method: String) async throws -> DeviceRecord {
        let record = try await lookup(deviceID)
        try require(record, in: ["running"], "\(method) needs a running device.")
        return record
    }

    func prepareSetLocation(_ p: Params) throws -> Prepared {
        let (device, point) = try ControlSchemas.setLocation(p)
        return .device(device) {
            let record = try await self.target(device, "set_location")
            try await self.manager.setLocation(record.id, point)
            self.logs.append("Location set to \(point.simctlText).", device: device)
            return Outcome([:])
        }
    }

    func prepareSetAppearance(_ p: Params) throws -> Prepared {
        let (device, appearance, contrast) = try ControlSchemas.setAppearance(p)
        return .device(device) {
            let record = try await self.target(device, "set_appearance")
            try await self.manager.setAppearance(record.id, appearance)
            self.logs.append("Appearance set to \(appearance.rawValue).", device: device)
            if let contrast {
                try await self.manager.setIncreasedContrast(record.id, contrast)
                self.logs.append("Increase Contrast \(contrast ? "on" : "off").", device: device)
            }
            return Outcome([:])
        }
    }

    func prepareOpenURL(_ p: Params) throws -> Prepared {
        let (device, url) = try ControlSchemas.openURL(p)
        return .device(device) {
            let record = try await self.target(device, "open_url")
            try await self.manager.openURL(record.id, url)
            self.logs.append("Opened \(url.prefix(200)).", device: device)
            return Outcome([:])
        }
    }

    func prepareSetLocationRoute(_ p: Params) throws -> Prepared {
        let (device, route) = try ControlSchemas.setLocationRoute(p)
        return .device(device) {
            let record = try await self.target(device, "set_location_route")
            try await self.manager.playRoute(record.id, route)
            self.logs.append("Location route started: \(route.waypoints.count) points at \(route.speed) m/s.", device: device)
            return Outcome([:])
        }
    }

    /// The window's rotate buttons call the same `DeviceManager.setOrientation`. Where the bridge has no orientation
    /// call it throws `unavailable`, which is `unsupported` here: "not here", not a fault.
    func prepareSetOrientation(_ p: Params) throws -> Prepared {
        let (device, orientation) = try ControlSchemas.setOrientation(p)
        return .device(device) {
            let record = try await self.target(device, "set_orientation")
            do {
                try await self.manager.setOrientation(record.id, orientation)
            } catch BackendError.unavailable(let why) {
                throw EmuError.unsupported(why)
            }
            self.logs.append("Orientation set to \(orientation.protocolName).", device: device)
            return Outcome([:])
        }
    }

    func prepareSetBattery(_ p: Params) throws -> Prepared {
        let (device, level, state) = try ControlSchemas.setBattery(p)
        return .device(device) {
            let record = try await self.target(device, "set_battery")
            try await self.manager.setBattery(record.id, level: level, state: state)
            self.logs.append("Battery shown as \(level)% \(state.rawValue).", device: device)
            return Outcome([:])
        }
    }

    func preparePush(_ p: Params) throws -> Prepared {
        let (device, bundle, payload) = try ControlSchemas.pushNotification(p)
        return .device(device) {
            let record = try await self.target(device, "push_notification")
            try await self.manager.pushNotification(record.id, bundleID: bundle, payload: payload)
            self.logs.append("Push delivered to \(bundle).", device: device)
            return Outcome([:])
        }
    }

    func prepareSetPermission(_ p: Params) throws -> Prepared {
        let (device, bundle, service, action) = try ControlSchemas.setPermission(p)
        return .device(device) {
            let record = try await self.target(device, "set_permission")
            try await self.manager.setPermission(record.id, bundleID: bundle, service: service, action: action)
            self.logs.append("Permission \(service.rawValue) \(action.rawValue) for \(bundle).", device: device)
            return Outcome([:])
        }
    }

    func prepareSetStatusBar(_ p: Params) throws -> Prepared {
        let (device, request) = try ControlSchemas.setStatusBar(p)
        return .device(device) {
            let record = try await self.target(device, "set_status_bar")
            switch request {
            case .clear:
                try await self.manager.clearStatusBar(record.id)
                self.logs.append("Status bar override cleared.", device: device)
            case .override(let override):
                if !override.isEmpty {
                    try await self.manager.overrideStatusBar(record.id, override)
                    self.logs.append("Status bar overridden.", device: device)
                }
            }
            return Outcome([:])
        }
    }

    func prepareBiometric(_ p: Params) throws -> Prepared {
        let (device, action) = try ControlSchemas.biometric(p)
        return .device(device) {
            let record = try await self.target(device, "biometric")
            try await self.manager.biometric(record.id, action)
            self.logs.append("Biometric \(action.rawValue).", device: device)
            return Outcome([:])
        }
    }

    func prepareClipboardGet(_ p: Params) throws -> Prepared {
        let device = try ControlSchemas.clipboardGet(p)
        return .device(device) {
            let record = try await self.target(device, "clipboard_get")
            let text = try await self.manager.pasteboardText(record.id)
            return Outcome(["text": text.map(JSONValue.string) ?? .null])
        }
    }

    func prepareClipboardSet(_ p: Params) throws -> Prepared {
        let (device, text) = try ControlSchemas.clipboardSet(p)
        return .device(device) {
            let record = try await self.target(device, "clipboard_set")
            try await self.manager.pasteboard(record.id, text: text)
            return Outcome([:])
        }
    }
}
