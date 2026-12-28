import Cocoa
import Carbon

final class Sharing: ObservableObject {
    enum Phase { case off, setup, waiting, joining, paired }
    @Published var phase = Phase.off
    @Published var code = ""
    @Published var issue: String?
    @Published var remote = false
    var host = false
    var changed: () -> Void = {}
    var switchVideo: (Mode) -> Void = { _ in }
    var mode: Mode?
    var reversed = false
    var busy = false
    private var link: Link?
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var point = CGPoint.zero
    private var keys = Set<UInt16>()
    private var buttons = Set<Int>()
    private var flags = CGEventFlags()
    private var entry = 0.5
    private var pending = false
    private var bounds: CGRect? {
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
        if host && !CGPreflightListenEventAccess() {
            CGRequestListenEventAccess()
            issue = "Allow Input Monitoring, then reopen Dell KVM."
            changed(); return
        }
        self.host = host
        code = host ? Link.newCode() : code.uppercased().filter { !$0.isWhitespace && $0 != "-" }
        guard code.count == 20, code.allSatisfy(Link.alphabet.contains) else {
            issue = "Enter the 20 characters shown on the HDMI Mac."
            changed(); return
        }
        issue = nil
        phase = host ? .waiting : .joining
        let session = Link()
        link = session
        session.ready = { [weak self] in
            guard let self else { return }
            self.code = ""
            self.phase = .paired
            if host && !self.installTap() { self.stop("Allow Accessibility and Input Monitoring, then reopen the app."); return }
            self.changed()
        }
        session.failed = { [weak self, weak session] reason in
            if self?.link === session { self?.stop(reason) }
        }
        session.received = { [weak self] in self?.receive($0) }
        do { try session.start(code: code, host: host) }
        catch { stop(error.localizedDescription) }
        changed()
    }

    func stop(_ reason: String? = nil) {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil; source = nil
        link?.stop(); link = nil
        let restoreHDMI = host && (remote || pending) && mode != .split
        if host && remote { CGDisplayShowCursor(CGMainDisplayID()) }
        if !host { releaseInput() }
        pending = false; remote = false; code = ""; issue = reason
        phase = reason == nil ? .off : .setup
        if restoreHDMI { switchVideo(.studio) }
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

    private func handle(_ event: CGEvent) -> Bool {
        let dx = Int(event.getIntegerValueField(.mouseEventDeltaX))
        if !remote {
            guard event.type == .mouseMoved, !busy, !pending, let mode, mode != .macbook,
                  let frame = bounds, frame.contains(event.location),
                  event.flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift]).isEmpty else { return false }
            let left = mode == .split && reversed
            guard left ? dx < 0 && event.location.x <= frame.minX + 1 : dx > 0 && event.location.x >= frame.maxX - 2 else { return false }
            entry = (event.location.y - frame.minY) / frame.height
            if mode == .split { forward() }
            else { pending = true; switchVideo(.macbook) }
            return false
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
        guard host && phase == .paired else { return }
        let crossing = pending
        pending = false
        if newMode == .macbook && (crossing || requested == .macbook) && !remote { forward() }
        else if remote && (newMode == .studio || newMode == nil || requested == .split) { returnHome(0.5) }
    }

    private func forward() {
        guard let link, link.connected else { return }
        remote = true
        CGDisplayHideCursor(CGMainDisplayID())
        link.send(.take(entry, mode == .split && reversed))
        changed()
    }

    private func returnHome(_ y: Double) {
        guard host && remote else { return }
        remote = false
        link?.send(.release)
        CGDisplayShowCursor(CGMainDisplayID())
        if let frame = bounds {
            CGWarpMouseCursorPosition(CGPoint(x: mode == .split && reversed ? frame.minX + 12 : frame.maxX - 12,
                                              y: frame.minY + frame.height * min(0.99, max(0, y))))
        }
        if mode == .macbook { switchVideo(.studio) }
        changed()
    }

    private func receive(_ packet: Packet) {
        if host {
            if case let .back(y) = packet { returnHome(y) }
            return
        }
        if case .release = packet { releaseInput(); remote = false; changed(); return }
        guard let frame = bounds else { stop("Connect the Dell to receive input."); return }
        if case let .take(y, left) = packet {
            guard !remote else { return }
            reversed = left
            point = CGPoint(x: left ? frame.maxX - 8 : frame.minX + 8, y: frame.minY + frame.height * min(0.99, max(0,y)))
            CGWarpMouseCursorPosition(point)
            remote = true; changed(); return
        }
        guard remote else { return }
        var event: CGEvent?
        switch packet {
        case let .move(dx, dy):
            let x = point.x + CGFloat(dx)
            if buttons.isEmpty && keys.isEmpty && flags.isEmpty && (reversed ? x >= frame.maxX : x < frame.minX) {
                remote = false; link?.send(.back((point.y - frame.minY) / frame.height)); changed(); return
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
        event?.post(tap: .cghidEventTap)
    }

    private func releaseInput() {
        for key in keys { CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: false)?.post(tap: .cghidEventTap) }
        for b in buttons {
            CGEvent(mouseEventSource: nil, mouseType: [.leftMouseUp,.rightMouseUp,.otherMouseUp][b], mouseCursorPosition: point,
                    mouseButton: CGMouseButton(rawValue: UInt32(b))!)?.post(tap: .cghidEventTap)
        }
        if !flags.isEmpty {
            let clear = CGEvent(keyboardEventSource: nil, virtualKey: 56, keyDown: false)
            clear?.type = .flagsChanged; clear?.flags = []; clear?.post(tap: .cghidEventTap)
        }
        keys.removeAll(); buttons.removeAll(); flags = []
    }
}
