import SwiftUI

enum Pane: String, CaseIterable, Identifiable {
    case icons = "Icons"
    case general = "General"
    case about = "About"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .icons: return "menubar.rectangle"
        case .general: return "gearshape"
        case .about: return "info.circle"
        }
    }
}

struct SettingsView: View {
    @ObservedObject var bar: BarController
    @State private var pane: Pane = .icons

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            Group {
                switch pane {
                case .icons: IconsPane(bar: bar)
                case .general: GeneralPane(bar: bar)
                case .about: AboutPane()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(minWidth: 700, maxWidth: .infinity, minHeight: 480, maxHeight: .infinity)
        .ignoresSafeArea()
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 34, height: 34)
                Text("Tuck")
                    .font(.system(size: 17, weight: .semibold))
            }
            .padding(.top, 44)
            .padding(.bottom, 18)
            .padding(.horizontal, 8)

            ForEach(Pane.allCases) { item in
                Button {
                    pane = item
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: item.symbol)
                            .frame(width: 18)
                        Text(item.rawValue)
                        Spacer()
                    }
                    .font(.system(size: 13, weight: pane == item ? .medium : .regular))
                    .padding(.vertical, 7)
                    .padding(.horizontal, 9)
                    .contentShape(Rectangle())
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(pane == item ? Color.primary.opacity(0.10) : Color.clear)
                    )
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
        .padding(.horizontal, 12)
        .frame(width: 180)
        .frame(maxHeight: .infinity)
        .background(VisualEffect())
    }
}

/// Sidebar material.
struct VisualEffect: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

struct PaneHeader: View {
    let title: String
    let subtitle: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 20, weight: .semibold))
            Text(subtitle)
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) { content }
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(0.045))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.07))
            )
    }
}

// MARK: - Icons

struct IconsPane: View {
    @ObservedObject var bar: BarController

    private var shown: [BarItem] { bar.items.filter { !bar.isHidden($0) } }
    private var hidden: [BarItem] { bar.items.filter { bar.isHidden($0) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            PaneHeader(title: "Menu bar icons",
                       subtitle: "Switch off the icons you don't need to see all the time. They wait behind the arrow, one click away.")

            if !bar.trusted {
                permission
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if !bar.switchMode { switchOffer }
                        section("Always shown", items: shown, empty: "Nothing is pinned. Every icon is behind the arrow.")
                        section("Hidden", items: hidden, empty: "Nothing is hidden yet.")
                    }
                    .padding(.bottom, 4)
                }
                footer
            }
        }
        .padding(.horizontal, 26)
        .padding(.top, 40)
        .padding(.bottom, 18)
    }

    /// Shown until Tuck may use macOS's own menu bar switches.
    private var switchOffer: some View {
        Card {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Get rid of the « button")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Let Tuck hide icons with macOS's own menu bar switches. Nothing is pushed off the bar then, so macOS has no « to show.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button("Allow…") { bar.requestSwitchAccess() }
            }
            .padding(14)
        }
    }

    private var permission: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Label("Tuck needs permission to arrange your menu bar", systemImage: "hand.raised")
                    .font(.system(size: 13, weight: .semibold))
                Text("To see which icons are in the menu bar and move them for you, Tuck needs to be allowed to control your Mac. In the list that opens, switch Tuck on. If Tuck is not in the list, press + at the bottom, choose Tuck from Applications, then switch it on. This window updates by itself.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Open Privacy Settings") { bar.askForPermission() }
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func section(_ title: String, items: [BarItem], empty: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title.uppercased())
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 4)
            Card {
                if items.isEmpty {
                    Text(bar.items.isEmpty && bar.busy ? "Reading the menu bar…" : empty)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                } else {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { Divider().padding(.leading, 46) }
                        row(item)
                    }
                }
            }
        }
    }

    private func row(_ item: BarItem) -> some View {
        HStack(spacing: 11) {
            if let symbol = item.symbol {
                Image(systemName: symbol)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
            } else {
                Image(nsImage: NSRunningApplication(processIdentifier: item.pid)?.icon ?? NSImage(named: NSImage.applicationIconName)!)
                    .resizable()
                    .frame(width: 22, height: 22)
            }
            Text(label(for: item))
                .font(.system(size: 13))
            Spacer()
            Toggle("", isOn: Binding(
                get: { !bar.isHidden(item) },
                set: { bar.setHidden(!$0, for: item) }
            ))
            .toggleStyle(.switch)
            .controlSize(.small)
            .labelsHidden()
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 8)
    }

    /// Apps with more than one icon get numbered.
    private func label(for item: BarItem) -> String {
        let siblings = bar.items.filter { $0.bundleID == item.bundleID && !$0.isSystem }
        guard siblings.count > 1, let index = siblings.firstIndex(of: item) else { return item.name }
        return "\(item.name) (\(index + 1))"
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if bar.busy {
                ProgressView().controlSize(.small)
                Text("Arranging…").font(.system(size: 12)).foregroundStyle(.secondary)
            } else if let notice = bar.notice {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                Text(notice).font(.system(size: 12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(bar.switchMode ? "macOS's own icons are switched on and off in System Settings > Menu Bar." : "Control Center and the clock always stay visible.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Refresh") { bar.refresh() }
                .disabled(bar.busy)
        }
    }
}

// MARK: - General

struct GeneralPane: View {
    @ObservedObject var bar: BarController
    @AppStorage(BarController.Key.autoHide) private var autoHide = true
    @AppStorage(BarController.Key.autoHideSeconds) private var seconds = 10

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            PaneHeader(title: "General", subtitle: "How Tuck behaves day to day.")

            Card {
                settingRow("Hide again automatically", detail: "After you click the arrow, hidden icons go away on their own.") {
                    Toggle("", isOn: $autoHide).toggleStyle(.switch).controlSize(.small).labelsHidden()
                }
                Divider().padding(.leading, 14)
                settingRow("Hide after", detail: nil) {
                    Picker("", selection: $seconds) {
                        Text("5 seconds").tag(5)
                        Text("10 seconds").tag(10)
                        Text("30 seconds").tag(30)
                        Text("1 minute").tag(60)
                    }
                    .labelsHidden()
                    .frame(width: 130)
                    .disabled(!autoHide)
                }
            }

            VStack(alignment: .leading, spacing: 7) {
                Text("ARROW ICON")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 4)
                Card {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 8) {
                        ForEach(BarController.arrowStyles) { style in
                            styleTile(style)
                        }
                    }
                    .padding(10)
                }
            }

            Card {
                settingRow("Open at login", detail: "Start Tuck when you sign in to your Mac.") {
                    Toggle("", isOn: Binding(get: { bar.opensAtLogin }, set: { bar.opensAtLogin = $0 }))
                        .toggleStyle(.switch).controlSize(.small).labelsHidden()
                }
            }
            Spacer()
        }
        .padding(.horizontal, 26)
        .padding(.top, 40)
        .padding(.bottom, 18)
        .onChange(of: autoHide) { _ in bar.settingsChanged() }
        .onChange(of: seconds) { _ in bar.settingsChanged() }
    }

    /// One choice: the symbol for "hidden", the symbol for "shown", and its name.
    private func styleTile(_ style: BarController.ArrowStyle) -> some View {
        let selected = bar.arrowStyle == style
        return Button {
            bar.arrowStyle = style
        } label: {
            VStack(spacing: 6) {
                HStack(spacing: 9) {
                    Image(systemName: style.hidden)
                    Image(systemName: style.shown).foregroundStyle(.secondary)
                }
                .font(.system(size: 14, weight: .semibold))
                .frame(height: 20)
                Text(style.name)
                    .font(.system(size: 10.5))
                    .foregroundStyle(selected ? .primary : .secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selected ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor : Color.clear, lineWidth: 1.5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(style.name): left symbol while icons are hidden, right symbol while they are shown")
    }

    private func settingRow<Control: View>(_ title: String, detail: String?, @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13))
                if let detail {
                    Text(detail).font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
            }
            Spacer()
            control()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

// MARK: - About

struct AboutPane: View {
    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }

    var body: some View {
        VStack(spacing: 10) {
            Spacer()
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 112, height: 112)
            Text("Tuck").font(.system(size: 26, weight: .semibold))
            Text("Version \(version)")
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
            Text("A quiet menu bar. Click the arrow to see everything,\nright-click it to open these settings.")
                .font(.system(size: 12.5))
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .padding(.top, 6)
            Spacer()
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding(26)
    }
}
