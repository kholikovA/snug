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
    @State private var pane: Pane = Pane(rawValue: UserDefaults.standard.string(forKey: "openPane") ?? "") ?? .icons

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            Group {
                switch pane {
                case .icons: IconsPane(bar: bar)
                case .general: GeneralPane(bar: bar)
                case .about: AboutPane(bar: bar)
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
                Text("Snug")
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

    private func apps(_ placement: Placement) -> [BarApp] {
        bar.apps.filter { bar.placement(of: $0) == placement }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            PaneHeader(title: "Menu bar icons",
                       subtitle: "Choose where each app's icon lives. Icons behind the arrow are one click away; icons set to never are gone until you change your mind.")

            if !bar.hasAccess {
                setup
                Spacer()
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        section(.shown, empty: "No app is always shown.")
                        section(.hidden, empty: "Nothing is behind the arrow yet.")
                        if !apps(.off).isEmpty { section(.off, empty: "") }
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

    /// First run: the one permission Snug needs, and what it is for.
    private var setup: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                Label("One permission to start", systemImage: "hand.raised")
                    .font(.system(size: 13, weight: .semibold))
                Text("Snug hides icons with macOS's own menu bar switches, the same ones as in System Settings > Menu Bar. macOS protects that list, so Snug needs your OK once.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 6) {
                    step(1, "Press Allow access.")
                    step(2, "If macOS asks whether Snug may access data from other apps, click Allow.")
                    step(3, "A folder window opens on \u{201C}Preferences\u{201D}. Click Allow without selecting anything.")
                }
                Text("Snug does not read your screen, move your pointer or go online. Uninstalling puts every icon back.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let notice = bar.notice {
                    Label(notice, systemImage: "exclamationmark.triangle")
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button("Allow access…") { bar.requestAccess() }
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(number)")
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 18, height: 18)
                .background(Circle().fill(Color.primary.opacity(0.10)))
            Text(text)
                .font(.system(size: 12.5))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func section(_ placement: Placement, empty: String) -> some View {
        let items = apps(placement)
        VStack(alignment: .leading, spacing: 7) {
            Text(placement.title.uppercased())
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 4)
            Card {
                if items.isEmpty {
                    Text(empty)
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

    private func row(_ item: BarApp) -> some View {
        HStack(spacing: 11) {
            Image(nsImage: item.icon)
                .resizable()
                .frame(width: 22, height: 22)
            Text(item.name)
                .font(.system(size: 13))
            Spacer()
            Picker("", selection: Binding(
                get: { bar.placement(of: item) },
                set: { bar.setPlacement($0, for: item) }
            )) {
                ForEach(Placement.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .frame(width: 160)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 7)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Text("Listed: running apps that can use the menu bar. Wi-Fi, battery and macOS's other icons are set in System Settings > Menu Bar.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("Refresh") { bar.reload() }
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
            PaneHeader(title: "General", subtitle: "How Snug behaves day to day.")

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
                Text("To move the arrow, hold ⌘ and drag it along the menu bar. Icons behind it come back where macOS last had them.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 4)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Card {
                settingRow("Open at login", detail: "Start Snug when you sign in to your Mac.") {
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
    @ObservedObject var bar: BarController
    @State private var confirmUninstall = false
    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }

    var body: some View {
        VStack(spacing: 10) {
            Spacer()
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 112, height: 112)
            Text("Snug").font(.system(size: 26, weight: .semibold))
            Text("Version \(version)")
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
            Text("A quiet menu bar. Click the arrow to see everything,\nright-click it to open these settings.")
                .font(.system(size: 12.5))
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .padding(.top, 6)
            Spacer()
            Button("Uninstall Snug…") { confirmUninstall = true }
                .controlSize(.small)
            Text("Puts every icon back, forgets Snug's settings and moves it to the Trash.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Spacer()
        }
        .alert("Uninstall Snug?", isPresented: $confirmUninstall) {
            Button("Uninstall", role: .destructive) { bar.uninstall() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Every icon Snug switched off comes back, its settings are forgotten and the app moves to the Trash.")
        }
        .frame(maxWidth: .infinity)
        .padding(26)
    }
}
