import Cocoa
import Carbon

final class Sharing: ObservableObject {
    enum Phase { case off, setup, waiting, joining, verify, confirmed, paired }
    @Published var phase = Phase.off
    @Published var custom = true
    @Published var code = ""
    @Published var issue: String?
    enum Direction { case local, sending, receiving }
    @Published private(set) var direction = Direction.local {
        didSet {
            // Includes disconnect, tap timeout and losing a simultaneous crossing.
            if oldValue == .sending && direction != .sending { associateMouse(true) }
        }
    }
    var remote: Bool { direction != .local }
    var host = false
    var home: Mode { host ? .studio : .macbook }
    var peer: Mode { host ? .macbook : .studio }
    var changed: () -> Void = {}
    var switchVideo: (Mode) -> Void = { _ in }
    var layoutReceived: (Mode) -> Void = { _ in }
    var mode: Mode? {
        didSet {
            if mode != .split && direction == .local { cursorHidden = false }
        }
    }
    var reversed = false
    var busy = false
    var link: Link?
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var point = CGPoint.zero
    private var keys = Set<UInt16>()
    private var buttons = Set<Int>()
    private var flags = CGEventFlags()
    private var entry = 0.5
    private var pending = false
    var toggleRegistered = false
    private var toggleHeld = false
    private var previous: CGPoint?
    private var returnAtRight = false
    private var exitLeft: Bool { mode == .split ? host == reversed : !host }
    private static let injected: Int64 = 0x44454C4C4B564D
    // CoreGraphics counts hide calls, so a parked cursor must not be hidden twice.
    private var cursorHidden = false {
        didSet { if oldValue != cursorHidden { setHidden(cursorHidden) } }
    }
    // Keep the macOS input boundary separate so tests never move the real cursor.
    var associateMouse: (Bool) -> Void = { connected in
        CGAssociateMouseAndMouseCursorPosition(connected ? 1 : 0)
    }
    var setHidden: (Bool) -> Void = { hidden in
        if hidden { CGDisplayHideCursor(CGMainDisplayID()) }
        else { CGDisplayShowCursor(CGMainDisplayID()) }
    }
    var warp: (CGPoint) -> Void = { CGWarpMouseCursorPosition($0) }
    var inject: (CGEvent) -> Void = { $0.post(tap: .cghidEventTap) }
    var bounds: () -> CGRect? = {
        guard let screen = NSScreen.screens.first(where: { $0.localizedName.contains("U4025QW") }),
              let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 else { return nil }
        return CGDisplayBounds(id)
    }

    func pair(host: Bool) {
        guard phase == .setup else { return }
        guard AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) else {
            issue = "Allow Dell KVM in Privacy & Security → Accessibility, then try again."
            changed(); return
        }
        if !CGPreflightListenEventAccess() {
            CGRequestListenEventAccess()
            issue = "Allow Input Monitoring, then reopen Dell KVM."
            changed(); return
        }
        self.host = host
        guard custom || !Link.words.isEmpty else {
            issue = "Missing pairing words. Reinstall Dell KVM."
            changed(); return
        }
        if host && !custom { code = Link.newCode() }
        guard let phrase = Link.normalizedCode(code, custom: custom) else {
            issue = custom ? "Enter a word or PIN." : "Check all nine words and their spelling."
            changed(); return
        }
        if custom { code = "" }
        issue = nil
        phase = host ? .waiting : .joining
        let session = Link()
        link = session
        session.verify = { [weak self] number in
            guard let self else { return }
            self.code = number
            self.phase = .verify
            self.changed()
        }
        session.ready = { [weak self] in
            guard let self else { return }
            self.code = ""
            self.phase = .paired
            guard self.installTap() else { self.stop("Allow Accessibility and Input Monitoring, then reopen the app."); return }
            if host, let mode = self.mode { self.link?.send(.layout(mode.rawValue, self.reversed)) }
            self.changed()
        }
        session.failed = { [weak self, weak session] reason in
            if self?.link === session { self?.stop(reason) }
        }
        session.received = { [weak self] in self?.receive($0) }
        do { try session.start(code: phrase, host: host, custom: custom) }
        catch { stop(error.localizedDescription) }
        changed()
    }

    func stop(_ reason: String? = nil) {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil; source = nil
        link?.stop(); link = nil
        let restore = (direction == .sending || pending) && mode != .split
        cursorHidden = false
        if direction == .receiving { releaseInput() }
        pending = false; direction = .local; previous = nil; code = ""; issue = reason
        toggleHeld = false
        phase = reason == nil ? .off : .setup
        if restore { switchVideo(home) }
        changed()
    }

    // Use only the Dell's frame, never a laptop's built-in display or the whole desktop.
    private func installTap() -> Bool {
        let types: [CGEventType] = [.mouseMoved, .leftMouseDown, .leftMouseUp, .leftMouseDragged,
            .rightMouseDown, .rightMouseUp, .rightMouseDragged, .otherMouseDown, .otherMouseUp,
            .otherMouseDragged, .scrollWheel, .keyDown, .keyUp, .flagsChanged]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: mask, callback: { _, type, event, context in
                let sharing = Unmanaged<Sharing>.fromOpaque(context!).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    sharing.stop("Input sharing paused by macOS. Pair again.")
                } else if sharing.handle(event) { return nil }
                return Unmanaged.passUnretained(event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque())
        guard let tap else { return false }
        source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        return true
    }

    // A trackpad sample can skip the last pixel and land on an adjacent built-in display.
    private static func crossed(_ location: CGPoint, from previous: CGPoint?, dx: Int, frame: CGRect, left: Bool) -> Bool {
        guard location.y >= frame.minY, location.y < frame.maxY,
              frame.contains(location) || previous.map(frame.contains) == true else { return false }
        return left ? dx < 0 && location.x <= frame.minX + 1 : dx > 0 && location.x >= frame.maxX - 2
    }

    func toggleMac() {
        guard !busy, !pending, let mode else { return }
        if mode != .split {
            if direction == .receiving { sendBack(0.5) }
            else { switchVideo(mode == .studio ? .macbook : .studio) }
            return
        }
        guard phase == .paired else { return }
        if direction == .sending { returnHome(0.5) }
        else if buttons.isEmpty && keys.isEmpty && flags.isEmpty { cross(at: 0.5) }
    }

    private func cross(at y: Double) {
        entry = y
        // End the old direction before taking control on the same ordered link.
        if direction == .receiving { sendBack(entry) }
        if mode == .split { forward() }
        else { pending = true; switchVideo(peer) }
    }

    func handle(_ event: CGEvent) -> Bool {
        guard event.getIntegerValueField(.eventSourceUserData) != Self.injected else { return false }
        if direction == .local && cursorHidden {
            switch event.type {
            case .keyDown, .keyUp, .flagsChanged: break
            default: cursorHidden = false
            }
        }
        // Let Carbon see both halves even if the modifiers are released first.
        if toggleRegistered, event.type == .keyDown || event.type == .keyUp,
           event.getIntegerValueField(.keyboardEventKeycode) == kVK_Space {
            if event.type == .keyDown && event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
                toggleHeld = event.flags.intersection([.maskControl, .maskAlternate, .maskCommand, .maskShift]) == [.maskControl, .maskAlternate]
            }
            if toggleHeld {
                if event.type == .keyUp { toggleHeld = false }
                return false
            }
        }
        let dx = Int(event.getIntegerValueField(.mouseEventDeltaX))
        if direction == .receiving {
            if event.type == .keyDown && event.getIntegerValueField(.keyboardEventKeycode) == kVK_Escape {
                sendBack(0.5); return true
            }
            guard mode == .split, buttons.isEmpty, keys.isEmpty, flags.isEmpty else { return false }
        }
        if direction != .sending {
            guard event.type == .mouseMoved else { return false }
            let last = previous
            previous = event.location
            guard !busy, !pending, let mode, mode != peer, let frame = bounds(),
                  event.flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift]).isEmpty else { return false }
            guard Self.crossed(event.location, from: last, dx: dx, frame: frame, left: exitLeft) else { return false }
            cross(at: (event.location.y - frame.minY) / frame.height)
            return true
        }
        let key = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
        switch event.type {
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            link?.send(.move(dx, Int(event.getIntegerValueField(.mouseEventDeltaY))))
        case .leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseUp, .rightMouseUp, .otherMouseUp:
            link?.send(.button(Int(event.getIntegerValueField(.mouseEventButtonNumber)), [.leftMouseDown,.rightMouseDown,.otherMouseDown].contains(event.type)))
        case .scrollWheel:
            link?.send(.scroll(Int(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)), Int(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2))))
        case .flagsChanged: link?.send(.modifier(key, event.flags.rawValue))
        case .keyDown, .keyUp:
            if event.flags.contains([.maskControl, .maskAlternate]), [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3].contains(Int(key)) {
                return false
            }
            if key == kVK_Escape && event.type == .keyDown {
                returnHome(0.5); return true
            }
            link?.send(.key(key, event.type == .keyDown, event.getIntegerValueField(.keyboardEventAutorepeat) != 0))
        default: return false
        }
        return true
    }

    func videoChanged(_ newMode: Mode?, reversed: Bool, requested: Mode?) {
        mode = newMode
        self.reversed = reversed
        guard phase == .paired else { return }
        let crossing = pending
        pending = false
        if let newMode, requested != nil || newMode == .split { link?.send(.layout(newMode.rawValue, reversed)) }
        if direction == .receiving && requested != nil { sendBack(0.5) }
        if newMode == peer && (crossing || requested == peer) && !remote {
            if !crossing { entry = 0.5 }
            forward()
        } else if direction == .sending && (newMode == home || newMode == nil || requested == .split) { returnHome(0.5) }
    }

    private func forward() {
        guard let link, link.connected else { return }
        direction = .sending
        cursorHidden = true
        // Keep relative mouse deltas for the peer without moving the local cursor.
        associateMouse(false)
        link.send(.take(entry, exitLeft))
        changed()
    }

    private func returnHome(_ y: Double) {
        guard direction == .sending else { return }
        direction = .local
        previous = nil
        link?.send(.release)
        cursorHidden = false
        if let frame = bounds() {
            warp(CGPoint(x: exitLeft ? frame.minX + 12 : frame.maxX - 12,
                         y: frame.minY + frame.height * min(0.99, max(0, y))))
        }
        if mode == peer { switchVideo(home) }
        changed()
    }

    private func finishReceiving() {
        releaseInput()
        cursorHidden = mode == .split
        direction = .local
        previous = nil
        changed()
    }

    private func sendBack(_ y: Double) {
        finishReceiving()
        link?.send(.back(y))
    }

    func receive(_ packet: Packet) {
        if case let .layout(raw, reversed) = packet, let layout = Mode(rawValue: raw) {
            self.reversed = reversed
            mode = layout
            layoutReceived(layout)
            return
        }
        if case let .back(y) = packet { returnHome(y); return }
        if case .release = packet {
            if direction == .receiving { finishReceiving() }
            return
        }
        guard let frame = bounds() else { stop("Connect the Dell to receive input."); return }
        if case let .take(y, left) = packet {
            // HDMI wins simultaneous crossings. The other tap must stop forwarding first.
            if direction == .sending && host { return }
            guard direction != .receiving else { return }
            cursorHidden = false
            returnAtRight = left
            point = CGPoint(x: left ? frame.maxX - 8 : frame.minX + 8, y: frame.minY + frame.height * min(0.99, max(0,y)))
            previous = point
            warp(point)
            direction = .receiving; changed(); return
        }
        guard direction == .receiving else { return }
        var event: CGEvent?
        switch packet {
        case let .move(dx, dy):
            let x = point.x + CGFloat(dx)
            if buttons.isEmpty, keys.isEmpty, flags.isEmpty,
               Self.crossed(CGPoint(x: x, y: point.y), from: point, dx: dx, frame: frame, left: !returnAtRight) {
                sendBack((point.y - frame.minY) / frame.height); return
            }
            point.x = min(frame.maxX-1, max(frame.minX, x))
            point.y = min(frame.maxY-1, max(frame.minY, point.y + CGFloat(dy)))
            let b = buttons.min() ?? 0
            let kind: CGEventType = buttons.isEmpty ? .mouseMoved : [.leftMouseDragged,.rightMouseDragged,.otherMouseDragged][b]
            event = CGEvent(mouseEventSource: nil, mouseType: kind, mouseCursorPosition: point, mouseButton: CGMouseButton(rawValue: UInt32(b))!)
        case let .button(b, down) where (0...2).contains(b):
            if down { buttons.insert(b) } else { buttons.remove(b) }
            let kind: CGEventType = down ? [.leftMouseDown,.rightMouseDown,.otherMouseDown][b] : [.leftMouseUp,.rightMouseUp,.otherMouseUp][b]
            event = CGEvent(mouseEventSource: nil, mouseType: kind, mouseCursorPosition: point, mouseButton: CGMouseButton(rawValue: UInt32(b))!)
        case let .scroll(y,x):
            event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(clamping:y), wheel2: Int32(clamping:x), wheel3: 0)
            event?.location = point
        case let .key(k, down, repeatKey) where k < 128:
            if down { keys.insert(k) } else { keys.remove(k) }
            event = CGEvent(keyboardEventSource: nil, virtualKey: k, keyDown: down)
            event?.setIntegerValueField(.keyboardEventAutorepeat, value: repeatKey ? 1 : 0)
        case let .modifier(k, raw) where (54...63).contains(k):
            flags = CGEventFlags(rawValue: raw).intersection([.maskCommand,.maskShift,.maskControl,.maskAlternate,.maskSecondaryFn])
            event = CGEvent(keyboardEventSource: nil, virtualKey: k, keyDown: !flags.isEmpty)
            event?.type = .flagsChanged
        default: return
        }
        event?.flags = flags
        post(event)
    }

    private func post(_ event: CGEvent?) {
        guard let event else { return }
        event.setIntegerValueField(.eventSourceUserData, value: Self.injected)
        inject(event)
    }

    private func releaseInput() {
        for key in keys { post(CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: false)) }
        for b in buttons {
            post(CGEvent(mouseEventSource: nil, mouseType: [.leftMouseUp,.rightMouseUp,.otherMouseUp][b], mouseCursorPosition: point,
                    mouseButton: CGMouseButton(rawValue: UInt32(b))!))
        }
        if !flags.isEmpty {
            let clear = CGEvent(keyboardEventSource: nil, virtualKey: 56, keyDown: false)
            clear?.type = .flagsChanged; clear?.flags = []; post(clear)
        }
        keys.removeAll(); buttons.removeAll(); flags = []
    }
}
