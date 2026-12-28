import AppKit
import EmulatorCore
import SwiftUI

/// A transparent view over the screen that turns the mouse into touch, the trackpad's scroll into a finger drag and
/// the hardware keyboard into HID keys. It covers only the screen, so dragging the bezel still moves the window.
struct ScreenInput: NSViewRepresentable {
    @ObservedObject var controller: PhoneController

    func makeNSView(context: Context) -> InputView {
        let view = InputView()
        view.bind(controller)
        return view
    }

    func updateNSView(_ view: InputView, context: Context) { view.bind(controller) }
}

final class InputView: NSView {
    private weak var controller: PhoneController?
    private var drag: ScrollDragSynthesizer?
    private var liftTask: DispatchWorkItem?
    private var modifiers: NSEvent.ModifierFlags = []
    private var session = PhoneInputSession()

    func bind(_ next: PhoneController) {
        if controller !== next || !next.canInteract || (session.deviceID != nil && session.deviceID != next.deviceID) {
            releaseInput()
        }
        controller = next
    }

    private func send(_ event: PhoneInputSession.Event) {
        guard let controller else { return }
        bind(controller)
        guard controller.canInteract, let id = controller.deviceID, session.accept(event, on: id) else { return }
        controller.sendScreenInput(event, to: id)
    }

    private func touch(_ phase: TouchPhase, at point: PhonePoint, drawn: PhoneSize) {
        guard let controller else { return }
        let fractions = TouchMapper.fractions(point: point, drawn: drawn, orientation: controller.orientation)
        send(.touch(phase, fractions))
    }

    private func releaseInput() {
        liftTask?.cancel()
        liftTask = nil
        drag = nil
        modifiers = []
        guard let held = session.release() else { return }
        for event in held.events { controller?.sendScreenInput(event, to: held.deviceID) }
    }

    @objc private func windowLostFocus(_ notification: Notification) { releaseInput() }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        releaseInput()
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: window)
        if let newWindow {
            NotificationCenter.default.addObserver(
                self, selector: #selector(windowLostFocus(_:)), name: NSWindow.didResignKeyNotification, object: newWindow)
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        releaseInput()
        return true
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.window?.makeFirstResponder(self)
        }
    }

    private var drawn: PhoneSize { PhoneSize(width: Double(bounds.width), height: Double(bounds.height)) }

    private func point(_ event: NSEvent) -> PhonePoint {
        let p = convert(event.locationInWindow, from: nil)
        return PhonePoint(x: Double(p.x), y: Double(p.y))
    }

    // MARK: Mouse to touch

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        lift()
        touch(.down, at: point(event), drawn: drawn)
    }

    override func mouseDragged(with event: NSEvent) { touch(.move, at: point(event), drawn: drawn) }
    override func mouseUp(with event: NSEvent) { touch(.up, at: point(event), drawn: drawn) }

    // MARK: Scroll to drag

    override func scrollWheel(with event: NSEvent) {
        guard let controller else { return }
        bind(controller)
        guard controller.canInteract, !session.isTouching || drag != nil else { return }
        let size = drawn
        // A wheel mouse has no phases: one short drag per notch.
        if event.phase.isEmpty && event.momentumPhase.isEmpty {
            lift()
            var d = ScrollDragSynthesizer(start: point(event), bounds: size)
            touch(.down, at: d.start, drawn: size)
            let scale = event.hasPreciseScrollingDeltas ? 1.0 : 10.0
            let end = d.scroll(dx: Double(event.scrollingDeltaX) * scale, dy: Double(event.scrollingDeltaY) * scale)
            touch(.move, at: end, drawn: size)
            touch(.up, at: end, drawn: size)
            return
        }
        if event.phase.contains(.mayBegin) { return }
        liftTask?.cancel()
        if drag == nil {
            // A previous view's momentum cannot start a drag on this device.
            guard event.phase.contains(.began) else { return }
            let start = point(event)
            drag = ScrollDragSynthesizer(start: start, bounds: size)
            touch(.down, at: start, drawn: size)
        }
        let p = drag?.scroll(dx: Double(event.scrollingDeltaX), dy: Double(event.scrollingDeltaY))
        if let p, event.scrollingDeltaX != 0 || event.scrollingDeltaY != 0 {
            touch(.move, at: p, drawn: size)
        }
        if event.momentumPhase.contains(.ended) || event.momentumPhase.contains(.cancelled) {
            lift()
        } else if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
            // Momentum events follow a flick; if none arrives soon the finger lifts.
            let work = DispatchWorkItem { [weak self] in self?.lift() }
            liftTask = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: work)
        }
    }

    private func lift() {
        liftTask?.cancel()
        liftTask = nil
        guard let end = drag?.current else { return }
        touch(.up, at: end, drawn: drawn)
        drag = nil
    }

    // MARK: Hardware keyboard to HID

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53, controller?.isFullScreen == true {
            controller?.toggleFullScreen()
            return
        }
        if event.modifierFlags.contains(.command) { return super.keyDown(with: event) }
        guard !event.isARepeat, let usage = HIDKeyMap.usage(forMacKeyCode: event.keyCode) else { return }
        send(.key(usage, true))
    }

    override func keyUp(with event: NSEvent) {
        // Escape can restore a different input view before key-up. Only release
        // keys whose down event was actually delivered by this view.
        guard let usage = HIDKeyMap.usage(forMacKeyCode: event.keyCode) else { return }
        send(.key(usage, false))
    }

    /// Shift, control and option arrive as flag changes. Command stays with the Mac's menus.
    override func flagsChanged(with event: NSEvent) {
        let now = event.modifierFlags
        for (mask, usage) in HIDKeyMap.modifiers where mask != NSEvent.ModifierFlags.command.rawValue {
            let flag = NSEvent.ModifierFlags(rawValue: mask)
            if now.contains(flag) != modifiers.contains(flag) {
                send(.key(usage, now.contains(flag)))
            }
        }
        modifiers = now
    }
}
