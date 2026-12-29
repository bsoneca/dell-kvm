import SwiftUI

enum Mode: Int, CaseIterable {
    case studio, macbook, split

    var command: String { String(describing: self) }
    var title: String { ["Mac Studio", "MacBook Pro", "Split Screen"][rawValue] }
    var detail: String { ["HDMI", "Thunderbolt", "Picture by picture"][rawValue] }
    var icon: String { ["macstudio", "laptopcomputer", "rectangle.split.2x1"][rawValue] }

    static func read(_ status: String) -> Mode? {
        let parts = status.split(separator: " ")
        if parts.contains("layout=36") && ((parts.contains("main=17") && parts.contains("secondary=25")) ||
            (parts.contains("main=25") && parts.contains("secondary=17"))) { return .split }
        guard parts.contains("layout=0") else { return nil }
        if parts.contains("main=17") { return .studio }
        if parts.contains("main=25") { return .macbook }
        return nil
    }
}

struct Panel: View {
    @ObservedObject var sharing: Sharing
    let current: Mode?
    let busy: Bool
    let message: String?
    let shortcuts: Set<Mode>
    let run: (Mode?) -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Dell U4025QW").font(.headline)
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                Button { run(nil) } label: { Image(systemName: "arrow.clockwise") }
                    .disabled(busy).help("Refresh monitor status").accessibilityLabel("Refresh")
            }.padding(.horizontal, 10).padding(.vertical, 9)
            if let message {
                Text(message).font(.callout).foregroundStyle(busy ? Color.secondary : Color.primary)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10).padding(.bottom, 8)
            }
            ForEach(Mode.allCases, id: \.self) { mode in
                Button { run(mode) } label: {
                    HStack(spacing: 11) {
                        Image(systemName: mode.icon).font(.system(size: 19)).frame(width: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(mode.title).fontWeight(.medium)
                            Text(mode.detail).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if current == mode {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor)
                        }
                        Text(shortcuts.contains(mode) ? "⌃⌥\(mode.rawValue + 1)" : "").font(.callout)
                            .foregroundStyle(.secondary).frame(width: 40, alignment: .trailing)
                    }.padding(10).contentShape(Rectangle())
                }.buttonStyle(RowStyle(selected: current == mode)).disabled(busy)
                    .accessibilityValue(current == mode ? "Selected" : "")
            }
            if current != nil && (current != .split || sharing.phase == .paired) {
                Button { sharing.toggleMac() } label: {
                    HStack(spacing: 11) {
                        Image(systemName: "arrow.left.arrow.right").frame(width: 28)
                        Text("Switch Macs")
                        Spacer()
                        if sharing.toggleRegistered { Text("⌃⌥Space").font(.callout).foregroundStyle(.secondary) }
                    }.padding(10).contentShape(Rectangle())
                }.buttonStyle(RowStyle(selected: false)).disabled(busy)
            }
            Divider().padding(.vertical, 7)
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Label("Network KVM", systemImage: "keyboard").fontWeight(.medium)
                    Spacer()
                    switch sharing.phase {
                    case .off:
                        Button("Set Up…") { sharing.phase = .setup; sharing.changed() }
                    case .paired:
                        Button("Disconnect") { sharing.stop() }
                    default:
                        Button("Cancel") { sharing.stop() }
                    }
                }.buttonStyle(.link)
                switch sharing.phase {
                case .off: EmptyView()
                case .setup:
                    if let issue = sharing.issue { Text(issue).foregroundStyle(.orange) }
                    Text("Pair only with a trusted Mac. Each Mac can control the other’s pointer and keyboard.").foregroundStyle(.secondary)
                    Picker("Pairing phrase", selection: Binding(get: { sharing.custom }, set: { custom in
                        sharing.custom = custom
                        sharing.code = ""; sharing.issue = nil; sharing.changed()
                    })) {
                        Text("Custom").tag(true)
                        Text("Generated").tag(false)
                    }.pickerStyle(.segmented).labelsHidden()
                    if sharing.custom {
                        Text("Use the same word or PIN on both Macs. Don’t reuse a password.").foregroundStyle(.secondary)
                        SecureField("Your word or PIN", text: $sharing.code).textFieldStyle(.roundedBorder)
                        HStack {
                            Button("Start on HDMI") { sharing.pair(host: true) }.buttonStyle(.borderedProminent)
                            Button("Join on Thunderbolt") { sharing.pair(host: false) }.buttonStyle(.bordered)
                        }.disabled(Link.normalizedCode(sharing.code, custom: true) == nil)
                    } else {
                        Button("Create phrase on HDMI") { sharing.pair(host: true) }.buttonStyle(.borderedProminent)
                        Text("On Thunderbolt, enter the nine words with spaces or hyphens.").foregroundStyle(.secondary)
                        HStack {
                            SecureField("Pairing phrase", text: $sharing.code).textFieldStyle(.roundedBorder)
                            Button("Join") { sharing.pair(host: false) }.buttonStyle(.bordered).disabled(sharing.code.isEmpty)
                        }
                    }
                case .waiting where sharing.custom:
                    Text("On the other Mac, enter the same word or PIN and choose Join on Thunderbolt within 3 minutes.").foregroundStyle(.secondary)
                case .waiting:
                    Text("Enter these words in order on the Thunderbolt Mac within 3 minutes. Keep them private.").foregroundStyle(.secondary)
                    let words = sharing.code.split(separator: " ")
                    Text(stride(from: 0, to: words.count, by: 3).map { words[$0...].prefix(3).joined(separator: "  ") }.joined(separator: "\n"))
                        .font(.system(size: 16, weight: .medium, design: .rounded)).lineSpacing(5).textSelection(.enabled)
                case .joining:
                    Text("Looking for the HDMI Mac…")
                case .verify, .confirmed:
                    Text(sharing.code).font(.title.monospacedDigit()).tracking(3)
                    if sharing.phase == .verify {
                        Text("Compare both screens. Cancel if the numbers differ.").foregroundStyle(.secondary)
                        Button("Numbers match") {
                            sharing.phase = .confirmed
                            sharing.link?.confirm()
                            sharing.changed()
                        }.buttonStyle(.borderedProminent)
                    } else {
                        Text("Waiting for confirmation on the other Mac…").foregroundStyle(.secondary)
                    }
                case .paired:
                    switch sharing.direction {
                    case .local:
                        Label("Connected · Two-way control", systemImage: "lock.fill").foregroundStyle(Color.accentColor)
                        Text("Cross the divider on the Dell. Hold Option to stay on this Mac. In full screen, go right from HDMI or left from Thunderbolt.").foregroundStyle(.secondary)
                    case .sending:
                        Label("Controlling \(sharing.peer.detail)", systemImage: "keyboard.fill").foregroundStyle(Color.accentColor)
                        Text("Cross back or press Esc to return to this Mac.").foregroundStyle(.secondary)
                    case .receiving:
                        Label("Controlled by \(sharing.peer.detail)", systemImage: "keyboard.fill").foregroundStyle(Color.accentColor)
                        Text("Press Esc to end remote control and stay paired.").foregroundStyle(.secondary)
                    }
                }
            }.font(.callout).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 10).padding(.vertical, 4)
            Divider().padding(.vertical, 7)
            HStack {
                Text("Dell KVM").foregroundStyle(.secondary)
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }.keyboardShortcut("q")
            }.font(.callout).padding(.horizontal, 10).padding(.vertical, 4)
        }.buttonStyle(.plain).padding(9).frame(width: 296)
            .background(Color(nsColor: .windowBackgroundColor))
    }
}

private struct RowStyle: ButtonStyle {
    let selected: Bool
    @State private var hover = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.background {
            RoundedRectangle(cornerRadius: 9).fill((selected ? Color.accentColor : Color.primary)
                .opacity(configuration.isPressed ? 0.22 : hover ? 0.16 : selected ? 0.11 : 0))
        }.onHover { hover = $0 }
    }
}
