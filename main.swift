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
    var current: Mode?
    var busy = false
    var message: String?
    var shortcuts = Set<Mode>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        item.button?.target = self
        item.button?.action = #selector(togglePanel)
        popover.behavior = .transient
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let result = InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var key = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                    MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr,
                  key.signature == 0x444B564D, let mode = Mode(rawValue: Int(key.id) - 1) else { return OSStatus(eventNotHandledErr) }
            app.run(mode)
            return noErr
        }, 1, &event, nil, nil)
        if result == noErr {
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
        let symbol = message != nil && !busy ? "exclamationmark.triangle" : "display"
        item.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Dell KVM")
        item.button?.toolTip = message ?? current?.title ?? "Dell KVM"
        let panel = Panel(current: current, busy: busy, message: message, shortcuts: shortcuts, run: run)
        if let host = popover.contentViewController as? NSHostingController<Panel> {
            host.rootView = panel
        } else {
            popover.contentViewController = NSHostingController(rootView: panel)
        }
        popover.contentSize = popover.contentViewController!.view.fittingSize
    }

    func run(_ target: Mode?) {
        guard !busy else { return }
        busy = true
        message = target.map { "Switching to \($0.title)…" }
        update()
        DispatchQueue.global(qos: .userInitiated).async {
            var mode: Mode?, errorText: String?
            do {
                if let target { _ = try controller(target.command) }
                for _ in 0..<(target == nil ? 1 : 3) {
                    if target != nil { Thread.sleep(forTimeInterval: 1) }
                    do {
                        mode = Mode.read(try controller("status"))
                        errorText = nil
                        if target == nil || mode == target { break }
                    } catch { errorText = error.localizedDescription }
                }
                if errorText == nil && target != nil && mode != target { errorText = "Switch not confirmed. Check the video cable and refresh." }
                if errorText == nil && mode == nil { errorText = "Other input or layout selected on the Dell." }
            } catch { errorText = error.localizedDescription }
            DispatchQueue.main.async { [mode, errorText] in
                self.busy = false
                self.current = mode
                self.message = errorText
                self.update()
                if target != nil && errorText != nil { self.show() }
            }
        }
    }
}

let application = NSApplication.shared
let app = App()
application.delegate = app
application.run()
