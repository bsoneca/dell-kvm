import Carbon
import SwiftUI

private func controller(_ command: String) throws -> String {
    let process = Process(), pipe = Pipe()
    process.executableURL = Bundle.main.resourceURL!.appendingPathComponent("kvm")
    process.arguments = [command]
    process.standardOutput = pipe
    process.standardError = pipe
    try process.run()
    let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        .trimmingCharacters(in: .whitespacesAndNewlines)
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
        throw NSError(domain: "Dell KVM", code: 1, userInfo: [NSLocalizedDescriptionKey: output.isEmpty ? "Check the Dell connection and refresh." : output])
    }
    return output
}

final class App: NSObject, NSApplicationDelegate {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    let popover = NSPopover()
    let sharing = Sharing()
    var current: Mode?
    var busy = false
    var restore: Mode?
    var message: String?
    var shortcuts = Set<Mode>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        item.button?.target = self
        item.button?.action = #selector(togglePanel)
        popover.behavior = .transient
        popover.animates = false
        sharing.changed = { [weak self] in self?.update() }
        sharing.switchVideo = { [weak self] mode in
            guard let self else { return }
            if self.busy { self.restore = mode }
            else { self.run(mode) }
        }
        sharing.layoutReceived = { [weak self] mode in
            self?.current = mode
            self?.update()
        }
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(endSession), name: name, object: nil)
        }
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(endSession), name: Notification.Name("com.apple.screenIsLocked"), object: nil)
        var events = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        let result = InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var key = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                    MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr,
                  key.signature == 0x444B564D else { return OSStatus(eventNotHandledErr) }
            if key.id == 0 {
                // A held shortcut can repeat presses, but has only one release.
                if GetEventKind(event) == kEventHotKeyReleased { app.toggleMac() }
            } else if GetEventKind(event) == kEventHotKeyPressed, let mode = Mode(rawValue: Int(key.id) - 1) {
                app.run(mode)
            }
            return noErr
        }, events.count, &events, nil, nil)
        if result == noErr {
            var toggle: EventHotKeyRef?
            sharing.toggleRegistered = RegisterEventHotKey(UInt32(kVK_Space), UInt32(controlKey | optionKey),
                EventHotKeyID(signature: 0x444B564D, id: 0), GetApplicationEventTarget(), 0, &toggle) == noErr
            for mode in Mode.allCases {
                let code = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3][mode.rawValue]
                let id = EventHotKeyID(signature: 0x444B564D, id: UInt32(mode.rawValue + 1))
                var ref: EventHotKeyRef?
                if RegisterEventHotKey(UInt32(code), UInt32(controlKey | optionKey), id, GetApplicationEventTarget(), 0, &ref) == noErr {
                    shortcuts.insert(mode)
                }
            }
        }
        run(nil)
    }

    @objc func endSession() { sharing.stop() }

    func applicationWillTerminate(_ notification: Notification) { sharing.stop() }

    @objc func togglePanel() {
        if popover.isShown { popover.performClose(nil); return }
        if !busy { run(nil) }
        show()
    }

    func show() {
        guard let button = item.button, !popover.isShown else { return }
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    func update() {
        let symbol = sharing.remote ? "keyboard.fill" : message != nil && !busy ? "exclamationmark.triangle" : "display"
        item.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Dell KVM")
        item.button?.toolTip = message ?? current?.title ?? "Dell KVM"
        let panel = Panel(sharing: sharing, current: current, busy: busy, message: message, shortcuts: shortcuts) { self.run($0) }
        let host = NSHostingController(rootView: panel)
        host.sizingOptions = []
        let size = host.sizeThatFits(in: NSSize(width: 296, height: 900))
        host.preferredContentSize = size
        popover.contentViewController = host
        popover.contentSize = size
    }

    func toggleMac() {
        guard !busy else { return }
        if sharing.phase == .paired && current != nil { sharing.toggleMac() }
        else { run(nil, toggleAfterRefresh: true) }
    }

    func run(_ target: Mode?, toggleAfterRefresh: Bool = false) {
        guard !busy else { return }
        busy = true
        sharing.busy = true
        message = target.map { "Switching to \($0.title)…" }
        update()
        DispatchQueue.global(qos: .userInitiated).async {
            var mode: Mode?, errorText: String?
            var reversed = false
            do {
                if let target { _ = try controller(target.command) }
                for attempt in 0..<(target == nil ? 1 : 3) {
                    if attempt > 0 { Thread.sleep(forTimeInterval: 1) }
                    do {
                        let status = try controller("status")
                        mode = Mode.read(status)
                        reversed = status.hasPrefix("main=25 ")
                        errorText = nil
                        if target == nil || mode == target { break }
                    } catch { errorText = error.localizedDescription }
                }
                if errorText == nil && target != nil && mode != target { errorText = "Switch not confirmed. Check the video cable and refresh." }
                if errorText == nil && mode == nil { errorText = "Other input or layout selected on the Dell." }
            } catch { errorText = error.localizedDescription }
            DispatchQueue.main.async { [mode, errorText, reversed] in
                self.busy = false
                self.sharing.busy = false
                self.current = mode
                self.message = errorText
                if let restore = self.restore {
                    self.restore = nil
                    self.run(restore)
                    return
                }
                self.sharing.videoChanged(mode, reversed: reversed, requested: target)
                if toggleAfterRefresh {
                    if mode == .split && self.sharing.phase != .paired {
                        self.message = "Connect Network KVM to switch control in split screen."
                    } else if mode != nil {
                        self.sharing.toggleMac()
                        return
                    }
                }
                self.update()
                if (target != nil || toggleAfterRefresh) && self.message != nil { self.show() }
            }
        }
    }
}

let application = NSApplication.shared
let app = App()
application.delegate = app
application.run()
