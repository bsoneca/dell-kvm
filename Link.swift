import CryptoKit
import Foundation
import Network

// One ordered stream per session. No input history or pairing secrets on disk.
enum Packet: Codable, Equatable {
    case ping, confirm, take(Double, Bool), back(Double), layout(Int, Bool)
    case move(Int, Int), button(Int, Bool), scroll(Int, Int)
    case key(UInt16, Bool, Bool), modifier(UInt16, UInt64), release
}

final class Link {
    static let service = "_dellkvm._tcp"
    // Nine independent choices from 2,848 short words retain over 100 bits of entropy.
    static let words: [String] = {
        guard let url = Bundle.main.url(forResource: "PairingWords", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        let list = text.split(whereSeparator: \.isNewline).map(String.init)
        return list.count == 2848 && Set(list).count == list.count ? list : []
    }()

    static func newCode() -> String {
        guard !words.isEmpty else { return "" }
        return (0..<9).map { _ in words.randomElement()! }.joined(separator: " ")
    }

    static func normalizedCode(_ input: String, custom: Bool = false) -> String? {
        let parts = input.lowercased().precomposedStringWithCanonicalMapping.split { $0.isWhitespace || $0 == "-" }.map(String.init)
        guard !parts.isEmpty, custom || (parts.count == 9 && parts.allSatisfy(words.contains)) else { return nil }
        return parts.joined(separator: " ")
    }

    private var listener: NWListener?
    private var peer: NWConnection?
    private var timer: Timer?
    private var lastSeen = ProcessInfo.processInfo.systemUptime
    private var buffer = Data()
    private var pending = 0
    private var confirmedHere = false, confirmedThere = false
    private var verifyingSince: TimeInterval?
    var verify: (String) -> Void = { _ in }
    private(set) var connected = false
    var ready: () -> Void = {}
    var received: (Packet) -> Void = { _ in }
    var failed: (String) -> Void = { _ in }

    func start(code: String, host: Bool, custom: Bool = false) throws {
        // A one-way peer must never silently accept a two-way pairing.
        let identity = Data("Dell KVM 2".utf8)
        let key = custom ? Data(SHA256.hash(data: Data(code.utf8))) : Data(code.utf8)
        // Don't advertise a digest of a short PIN. Custom pairing uses ephemeral TLS keys
        // and both people must confirm the same channel before input is enabled.
        let name = custom ? "Dell-Custom" : "Dell-2-" + SHA256.hash(data: key).prefix(8).map { String(format: "%02x", $0) }.joined()
        let suite = custom ? TLS_ECDHE_PSK_WITH_CHACHA20_POLY1305_SHA256 : TLS_PSK_WITH_AES_128_GCM_SHA256
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        sec_protocol_options_add_pre_shared_key(options,
            key.withUnsafeBytes { DispatchData(bytes: $0) } as dispatch_data_t,
            identity.withUnsafeBytes { DispatchData(bytes: $0) } as dispatch_data_t)
        sec_protocol_options_set_max_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_append_tls_ciphersuite(options, tls_ciphersuite_t(rawValue: UInt16(suite))!)
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let parameters = NWParameters(tls: tls, tcp: tcp)
        parameters.prohibitedInterfaceTypes = [.cellular]
        if host {
            let server = try NWListener(using: parameters)
            listener = server
            server.service = .init(name: name, type: Self.service)
            server.newConnectionHandler = { [weak self] connection in
                guard let self, self.listener != nil, self.peer == nil else { connection.cancel(); return }
                self.attach(connection, suite: suite)
            }
            server.stateUpdateHandler = { [weak self] state in
                if case .failed = state { self?.abort("Cannot share. Check Local Network access.") }
            }
            server.start(queue: .main)
        } else {
            let endpoint = NWEndpoint.service(name: name, type: Self.service, domain: "local.", interface: nil)
            attach(NWConnection(to: endpoint, using: parameters), suite: suite)
        }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self else { return }
            let elapsed = ProcessInfo.processInfo.systemUptime - self.lastSeen
            if let start = self.verifyingSince {
                if ProcessInfo.processInfo.systemUptime - start > 60 { self.abort("Confirmation timed out. Pair again.") }
            } else if elapsed > (self.connected ? 4 : host ? 180 : 20) {
                self.abort(self.connected ? "Connection lost. Pair again." : "Pairing timed out. Check the phrase and local network.")
            } else if self.connected { self.send(.ping) }
        }
    }

    private func attach(_ connection: NWConnection, suite: SSLCipherSuite) {
        peer = connection
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self, let connection, self.peer === connection else { return }
            switch state {
            case .ready:
                guard let tls = connection.metadata(definition: NWProtocolTLS.definition) as? NWProtocolTLS.Metadata,
                      sec_protocol_metadata_get_negotiated_tls_ciphersuite(tls.securityProtocolMetadata).rawValue == suite
                else { self.abort("Pairing could not be verified."); return }
                self.listener?.cancel()
                self.listener = nil
                self.read(connection)
                if suite == TLS_ECDHE_PSK_WITH_CHACHA20_POLY1305_SHA256 {
                    let label = "EXPORTER-Dell-KVM-confirmation"
                    guard let bytes = sec_protocol_metadata_create_secret(tls.securityProtocolMetadata, label.utf8.count, label, 4)
                    else { self.abort("Cannot verify this connection. Pair again."); return }
                    let value = (bytes as DispatchData).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
                    self.verifyingSince = ProcessInfo.processInfo.systemUptime
                    self.verify(String(format: "%06u", value % 1_000_000))
                } else { self.activate() }
            case .failed, .cancelled: self.abort("Connection closed. Pair again.")
            default: break
            }
        }
        connection.start(queue: .main)
    }

    func confirm() {
        guard verifyingSince != nil, !confirmedHere else { return }
        confirmedHere = true
        send(.confirm)
        if confirmedThere { activate() }
    }

    private func activate() {
        verifyingSince = nil
        connected = true
        lastSeen = ProcessInfo.processInfo.systemUptime
        ready()
    }

    private func read(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self, weak connection] data, _, end, error in
            guard let self, let connection, self.peer === connection else { return }
            if let data { self.buffer.append(data) }
            while let newline = self.buffer.firstIndex(of: 10) {
                let line = self.buffer[..<newline]
                guard line.count <= 512, let packet = try? JSONDecoder().decode(Packet.self, from: line) else {
                    self.abort("Invalid input message."); return
                }
                self.buffer.removeSubrange(...newline)
                self.lastSeen = ProcessInfo.processInfo.systemUptime
                if !self.connected {
                    guard packet == .confirm, self.verifyingSince != nil, !self.confirmedThere else {
                        self.abort("Unexpected input before confirmation."); return
                    }
                    self.confirmedThere = true
                    if self.confirmedHere { self.activate() }
                } else if packet != .ping && packet != .confirm { self.received(packet) }
                if self.peer !== connection { return }
            }
            if end || error != nil || self.buffer.count > 512 { self.abort("Connection closed. Pair again.") }
            else { self.read(connection) }
        }
    }

    func send(_ packet: Packet) {
        guard connected || (verifyingSince != nil && packet == .confirm), let peer, var data = try? JSONEncoder().encode(packet) else { return }
        guard pending < 512 else { abort("Network too slow. Pair again."); return }
        data.append(10)
        pending += 1
        peer.send(content: data, completion: .contentProcessed { [weak self] error in
            guard let self, self.peer != nil else { return }
            self.pending -= 1
            if error != nil { self.abort("Connection lost. Pair again.") }
        })
    }

    private func abort(_ reason: String) {
        stop()
        failed(reason)
    }

    func stop() {
        connected = false
        verifyingSince = nil
        timer?.invalidate()
        listener?.cancel()
        listener = nil
        peer?.cancel()
        peer = nil
    }
}
