import Cocoa
import Carbon

// Exercise the real Bonjour and TLS stream without requesting input permissions.
@main struct NetworkTest {
    static func main() throws {
        try customPairing()
        let host = Link(), client = Link(), code = Link.newCode()
        let typed = code.uppercased().replacingOccurrences(of: " ", with: " - ")
        precondition(code.split(separator: " ").count == 9 && Link.normalizedCode(typed) == code)
        precondition(Link.normalizedCode(code + " apple") == nil)
        precondition(Link.normalizedCode("apple bunny candy chair cloud green happy lemon xyzzy") == nil)
        let packets: [Packet] = [.take(0.34, true), .move(13, -4), .button(0, true), .button(0, false),
            .modifier(56, 131072), .key(5, true, false), .key(5, false, false), .scroll(-2, 9), .release]
        var seen = [Packet]()
        var returned = false, disconnected = false
        var states = [Int: String]()
        func record(_ link: Link, _ event: String? = nil) {
            guard CommandLine.arguments.contains("--trace") else { return }
            let id = link === host ? 1 : 2
            let state = link.connected ? "active" : (states[id] == nil ? "waiting" : "closed")
            var row: [String: Any] = ["machine": "session", "key": id, "to": state, "at": 0]
            row["from"] = states[id]
            row["event"] = event
            print(String(decoding: try! JSONSerialization.data(withJSONObject: row), as: UTF8.self))
            states[id] = state
        }
        record(host); record(client)
        host.ready = {
            record(host, "pair")
            for packet in packets { host.send(packet) }
        }
        client.ready = { record(client, "pair") }
        client.received = { packet in
            record(client, "packet")
            seen.append(packet)
            if seen.count == packets.count { client.send(.back(0.65)) }
        }
        host.received = { packet in
            record(host, "packet")
            precondition(packet == .back(0.65))
            returned = true
        }
        host.failed = { _ in record(host, "disconnect"); disconnected = true }
        try host.start(code: code, host: true)
        try client.start(code: Link.normalizedCode(typed)!, host: false)
        let deadline = Date().addingTimeInterval(10)
        func wait(_ done: () -> Bool, line: UInt = #line) {
            while !done() && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            precondition(done(), "Timed out", line: line)
        }
        wait { returned }
        precondition(seen == packets)

        let hdmi = Sharing(), tb = Sharing()
        var posted = [CGEvent](), video = [Mode]()
        var hidden = 0, landing = CGPoint.zero
        for side in [hdmi, tb] {
            side.host = side === hdmi
            side.phase = .paired
            side.link = side.host ? host : client
            side.bounds = { CGRect(x: 0, y: 0, width: 2560, height: 2160) }
            side.warp = { landing = $0 }
            side.setHidden = { hidden += $0 ? 1 : -1 }
            side.inject = { posted.append($0) }
            side.switchVideo = { video.append($0) }
            side.link!.received = { [unowned side] packet in
                record(side.link!, "packet")
                side.receive(packet)
            }
        }
        func move(_ x: Int, _ dx: Int64, option: Bool = false) -> CGEvent {
            let event = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved,
                                mouseCursorPosition: CGPoint(x: x, y: 540), mouseButton: .left)!
            event.flags = option ? .maskAlternate : []
            event.setIntegerValueField(.mouseEventDeltaX, value: dx)
            return event
        }
        let escape = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_Escape), keyDown: true)!
        hdmi.videoChanged(.split, reversed: true, requested: .split)
        wait { tb.mode == .split && tb.reversed }
        // The laptop display starts at x=2560, directly beyond the divider.
        precondition(!tb.handle(move(2559, 8, option: true)))
        precondition(!tb.handle(move(2564, 5, option: true)))
        precondition(!tb.handle(move(2600, 36)))
        precondition(!tb.handle(move(2540, -60)))
        precondition(tb.handle(move(2567, 27)))
        wait { hdmi.direction == .receiving }
        precondition(landing == CGPoint(x: 8, y: 540) && hidden == 1)
        precondition(tb.handle(move(2568, 16)))
        precondition(tb.handle(CGEvent(keyboardEventSource: nil, virtualKey: 5, keyDown: true)!))
        wait { posted.count == 2 }
        precondition(posted[0].location.x == 24 && posted[1].type == .keyDown)
        precondition(hdmi.handle(escape))
        wait { !tb.remote }
        precondition(posted.last?.type == .keyUp && hidden == 0)
        precondition(hdmi.handle(move(0, -5)))
        wait { tb.direction == .receiving }
        precondition(landing.x == 2552 && !hdmi.handle(posted[0]))
        precondition(hdmi.handle(move(0, 9)))
        wait { !hdmi.remote && !tb.remote }
        precondition(hidden == 0 && video.isEmpty)

        tb.videoChanged(.macbook, reversed: true, requested: .macbook)
        precondition(tb.handle(move(0, -1)))
        precondition(video == [.studio] && !tb.remote)
        tb.videoChanged(.studio, reversed: false, requested: .studio)
        wait { hdmi.direction == .receiving }
        precondition(tb.handle(escape))
        wait { !hdmi.remote }
        precondition(video == [.studio, .macbook] && hidden == 0)
        hdmi.videoChanged(.split, reversed: false, requested: .split)
        wait { tb.mode == .split && !tb.reversed }
        precondition(hdmi.handle(move(2559, 6)) && tb.handle(move(0, -3)))
        wait { hdmi.direction == .sending && tb.direction == .receiving }
        precondition(hidden == 1 && landing.x == 8)
        precondition(hdmi.handle(escape))
        wait { !tb.remote }
        precondition(tb.handle(move(0, -4)))
        precondition(tb.handle(CGEvent(keyboardEventSource: nil, virtualKey: 7, keyDown: true)!))
        wait { posted.last?.type == .keyDown }
        host.failed = { reason in
            record(host, "disconnect")
            hdmi.stop(reason)
            disconnected = true
        }
        tb.stop()
        record(client, "disconnect")
        wait { disconnected }
        precondition(!host.connected && !hdmi.remote && !tb.remote && hidden == 0)
        precondition(posted.last?.type == .keyUp && posted.last?.getIntegerValueField(.keyboardEventKeycode) == 7)
        if !CommandLine.arguments.contains("--trace") { print("Two-way encrypted handoff and disconnect passed") }
    }

    static func customPairing() throws {
        precondition(Link.normalizedCode("  - ", custom: true) == nil)
        precondition(Link.normalizedCode("0042", custom: true) == "0042")
        precondition(Link.normalizedCode(" Ôla-MUNDO ", custom: true) == "ôla mundo")
        let a = Link(), b = Link()
        defer { a.stop(); b.stop() }
        var first = "", second = "", events = [Packet]()
        a.verify = { first = $0 }; b.verify = { second = $0 }
        b.received = { events.append($0) }
        try a.start(code: "sun", host: true, custom: true)
        try b.start(code: Link.normalizedCode(" SUN ", custom: true)!, host: false, custom: true)
        let end = Date().addingTimeInterval(10)
        while (first.isEmpty || second.isEmpty) && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        precondition(first.count == 6 && first == second)
        a.confirm()
        a.send(.move(3, 4))
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        precondition(!a.connected && !b.connected && events.isEmpty)
        b.confirm()
        while !a.connected && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        a.send(.move(8, -2))
        while events.isEmpty && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        precondition(a.connected && b.connected && events == [.move(8, -2)])
    }
}
