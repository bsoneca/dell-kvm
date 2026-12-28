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
