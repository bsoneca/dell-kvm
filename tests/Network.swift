import Foundation

// Exercise the real Bonjour and TLS stream without requesting input permissions.
@main struct NetworkTest {
    static func main() throws {
        let host = Link(), client = Link(), code = Link.newCode()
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
            client.stop()
            record(client, "disconnect")
        }
        host.failed = { _ in record(host, "disconnect"); disconnected = true }
        try host.start(code: code, host: true)
        try client.start(code: code, host: false)
        let deadline = Date().addingTimeInterval(10)
        while !disconnected && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        precondition(returned && disconnected && !host.connected && seen == packets)
        if !CommandLine.arguments.contains("--trace") { print("Encrypted input round trip and disconnect passed") }
    }
}
