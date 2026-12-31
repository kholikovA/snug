import AppKit
import Combine
import ServiceManagement

/// An app that can put an icon in the menu bar.
struct BarApp: Identifiable, Equatable {
    let bundleID: String
    let name: String
    let icon: NSImage
    var id: String { bundleID }
    static func == (a: BarApp, b: BarApp) -> Bool { a.bundleID == b.bundleID && a.name == b.name }
}

/// Where an app's icon lives.
enum Placement: String, CaseIterable, Identifiable {
    case shown, hidden, off
    var id: String { rawValue }
    var title: String {
        switch self {
        case .shown: return "Always shown"
        case .hidden: return "Behind the arrow"
        case .off: return "Never shown"
        }
    }
}

/// Owns the arrow in the menu bar and switches other apps' icons off and on.
///
/// Snug hides an icon the way System Settings > Menu Bar does: by turning off the app's
/// "Allow in the Menu Bar" switch (see AllowList). Nothing is pushed off the bar, so macOS shows
/// no « button, and Snug never needs to read the screen or move the pointer.
final class BarController: NSObject, ObservableObject {
    @Published private(set) var apps: [BarApp] = []
    @Published private(set) var hidden: Set<String> = []
    @Published private(set) var off: Set<String> = []
    /// False until the user lets Snug use macOS's menu bar list. Nothing is hidden without it.
    @Published private(set) var hasAccess = false
    @Published private(set) var collapsed = false
    @Published private(set) var notice: String?

    /// True while the settings window is in front: icons stay shown unless the arrow is clicked.
    var holdOpen = false {
        didSet { setCollapsed(!holdOpen) }
    }

    var onOpenSettings: (() -> Void)?

    private var arrow: NSStatusItem!
    private var autoHideTimer: Timer?
    private var accessTimer: Timer?
    private var applyToken = 0

    private let defaults = UserDefaults.standard
    private let work = DispatchQueue(label: "snug.menubar", qos: .userInitiated)

    enum Key {
        static let autoHide = "autoHide"
        static let autoHideSeconds = "autoHideSeconds"
        static let hidden = "hiddenBundles"
        static let off = "offBundles"
        static let firstRunDone = "firstRunDone"
        static let arrowStyle = "arrowStyle"
    }

    // MARK: - Setup

    func start() {
        defaults.register(defaults: [Key.autoHide: true, Key.autoHideSeconds: 10])
        migrate()
        hidden = Set(defaults.stringArray(forKey: Key.hidden) ?? [])
        off = Set(defaults.stringArray(forKey: Key.off) ?? [])
        hidden.subtract(off)

        arrow = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        arrow.autosaveName = "SnugArrow"
        if let button = arrow.button {
            button.target = self
            button.action = #selector(arrowClicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = "Snug: click to show or hide icons. Right-click for settings."
        }
        render()

        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(appLaunched(_:)),
                              name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        workspace.addObserver(self, selector: #selector(appQuit(_:)),
                              name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        workspace.addObserver(self, selector: #selector(barRebuilt), name: NSWorkspace.didWakeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(barRebuilt),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)

        AllowList.restoreBookmark()
        if AllowList.accessible {
            begin()
        } else {
            // macOS asks once whether Snug may use another app's data; the settings window has
            // a button for when that prompt was missed.
            AllowList.touch()
            watchForAccess()
        }
    }

    /// Earlier versions remembered single icons ("bundle.id#0"); now it is whole apps.
    private func migrate() {
        guard defaults.object(forKey: Key.hidden) == nil, let old = defaults.stringArray(forKey: "hiddenKeys") else { return }
        let bundles = old.compactMap { key -> String? in
            guard !key.hasPrefix("system:"), let hash = key.lastIndex(of: "#") else { return nil }
            let bundle = String(key[..<hash])
            return bundle.hasPrefix("com.apple.") ? nil : bundle
        }
        defaults.set(Array(Set(bundles)).sorted(), forKey: Key.hidden)
        defaults.removeObject(forKey: "hiddenKeys")
        defaults.removeObject(forKey: "knownKeys")
    }

    private func watchForAccess() {
        accessTimer?.invalidate()
        accessTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] timer in
            guard let self, AllowList.accessible else { return }
            timer.invalidate()
            self.begin()
        }
    }

    private func begin() {
        accessTimer?.invalidate()
        tlog("access ok")
        hasAccess = true
        notice = nil
        reload()
        // After a restart or a crash macOS may show icons that are marked off, so flip them once.
        setCollapsed(!holdOpen, reflip: true)
    }

    /// The button in the settings window: asks for the folder by name.
    func requestAccess() {
        if AllowList.requestAccess() { begin() } else { NSSound.beep() }
    }

    private func accessLost() {
        guard hasAccess else { return }
        tlog("access lost")
        hasAccess = false
        collapsed = false
        render()
        notice = "Snug can no longer change the menu bar settings. Allow access again to carry on."
        watchForAccess()
    }

    func prepareToQuit() {
        // Never leave icons switched off with no arrow to bring them back.
        if hasAccess { AllowList.set(allowed: true, bundles: hidden) }
    }

    // MARK: - The list

    /// Apps worth listing: running apps that macOS knows can use the menu bar, plus anything the
    /// user already placed. macOS's own icons are managed in System Settings, not here.
    func reload() {
        guard hasAccess else { apps = []; return }
        let own = Bundle.main.bundleIdentifier
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        var ids = running.intersection(AllowList.bundles())
        ids.formUnion(hidden)
        ids.formUnion(off)
        apps = ids.filter { $0 != own && !$0.hasPrefix("com.apple.") }.compactMap { id -> BarApp? in
            let live = NSRunningApplication.runningApplications(withBundleIdentifier: id).first
            guard let url = live?.bundleURL ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
            let name = live?.localizedName ?? FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            return BarApp(bundleID: id, name: name, icon: NSWorkspace.shared.icon(forFile: url.path))
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func placement(of app: BarApp) -> Placement {
        if off.contains(app.bundleID) { return .off }
        return hidden.contains(app.bundleID) ? .hidden : .shown
    }

    func setPlacement(_ placement: Placement, for app: BarApp) {
        let id = app.bundleID
        hidden.remove(id)
        off.remove(id)
        switch placement {
        case .shown: break
        case .hidden: hidden.insert(id)
        case .off: off.insert(id)
        }
        defaults.set(Array(hidden).sorted(), forKey: Key.hidden)
        defaults.set(Array(off).sorted(), forKey: Key.off)
        tlog("\(id) -> \(placement.rawValue)")
        guard hasAccess else { return }
        // Switch it on first: an app that just left both lists would otherwise stay off for good.
        if placement != .off { work.async { AllowList.set(allowed: true, bundles: [id]) } }
        apply()
    }

    // MARK: - Show / hide

    func toggle() {
        setCollapsed(!collapsed)
    }

    func setCollapsed(_ value: Bool, reflip: Bool = false) {
        autoHideTimer?.invalidate()
        autoHideTimer = nil
        collapsed = value && hasAccess
        render()
        guard hasAccess else { return }
        apply(reflip: reflip)

        if !collapsed && !holdOpen && defaults.bool(forKey: Key.autoHide) {
            let seconds = max(3, defaults.double(forKey: Key.autoHideSeconds))
            autoHideTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
                guard let self else { return }
                // Don't snap shut while the pointer is still up in the menu bar.
                self.setCollapsed(!self.pointerIsInMenuBar)
            }
        }
    }

    /// Writes the current choice to macOS: "never" apps off, "behind the arrow" apps off while
    /// collapsed and on while expanded.
    /// `reflip`: macOS only takes an icon off when it sees the switch go from on to off, and it can
    /// put icons back by itself after sleep, login or an app starting. That can't be seen from
    /// outside, so at those moments the switch is turned on and off once more.
    private func apply(reflip: Bool = false) {
        applyToken += 1
        let token = applyToken
        let hide = collapsed
        let behindArrow = hidden
        let never = off
        work.async { [weak self] in
            if reflip {
                let flip = hide ? behindArrow.union(never) : never
                if !flip.isEmpty {
                    AllowList.set(allowed: true, bundles: flip)
                    usleep(500_000)
                    guard DispatchQueue.main.sync(execute: { self?.applyToken == token }) else { return }
                }
            }
            let ok = AllowList.set(allowed: false, bundles: never)
                && AllowList.set(allowed: !hide, bundles: behindArrow)
            tlog("\(hide ? "hide" : "show")\(reflip ? " (reflip)" : "") \(behindArrow.sorted()) never=\(never.sorted()) ok=\(ok)")
            if !ok { DispatchQueue.main.async { self?.accessLost() } }
        }
    }

    /// Called when a setting that affects the timer changed.
    func settingsChanged() {
        setCollapsed(collapsed)
    }

    private var pointerIsInMenuBar: Bool {
        let p = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(p) }) else { return false }
        return p.y > screen.visibleFrame.maxY
    }

    // MARK: - Arrow look

    /// A look for the arrow: one symbol while icons are hidden, one while they are shown.
    struct ArrowStyle: Identifiable, Equatable {
        let id: String
        let name: String
        let hidden: String
        let shown: String
        var size: CGFloat = 13
    }

    static let arrowStyles: [ArrowStyle] = [
        ArrowStyle(id: "chevron", name: "Chevron", hidden: "chevron.left", shown: "chevron.right", size: 12),
        ArrowStyle(id: "slim", name: "Slim chevron", hidden: "chevron.compact.left", shown: "chevron.compact.right", size: 14),
        ArrowStyle(id: "dot", name: "Dot", hidden: "circle.fill", shown: "circle", size: 10),
        ArrowStyle(id: "dots", name: "Dots", hidden: "ellipsis", shown: "ellipsis.circle"),
        ArrowStyle(id: "triangle", name: "Triangle", hidden: "arrowtriangle.left.fill", shown: "arrowtriangle.right.fill", size: 10),
        ArrowStyle(id: "lines", name: "Lines", hidden: "line.3.horizontal", shown: "line.3.horizontal.decrease"),
        ArrowStyle(id: "eye", name: "Eye", hidden: "eye.slash", shown: "eye"),
        ArrowStyle(id: "tray", name: "Tray", hidden: "tray.full", shown: "tray"),
        ArrowStyle(id: "circle", name: "Circle chevron", hidden: "chevron.left.circle", shown: "chevron.right.circle"),
        ArrowStyle(id: "sparkle", name: "Sparkle", hidden: "sparkle", shown: "sparkles"),
    ]

    var arrowStyle: ArrowStyle {
        get {
            let id = defaults.string(forKey: Key.arrowStyle)
            return Self.arrowStyles.first { $0.id == id } ?? Self.arrowStyles[0]
        }
        set {
            defaults.set(newValue.id, forKey: Key.arrowStyle)
            objectWillChange.send()
            render()
        }
    }

    private func render() {
        let style = arrowStyle
        let name = collapsed ? style.hidden : style.shown
        let config = NSImage.SymbolConfiguration(pointSize: style.size, weight: .semibold)
        let image = NSImage(systemSymbolName: name, accessibilityDescription: collapsed ? "Show hidden icons" : "Hide icons")?
            .withSymbolConfiguration(config)
        image?.isTemplate = true
        arrow.button?.image = image
    }

    // MARK: - Events

    @objc private func arrowClicked() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.option) == true {
            let menu = NSMenu()
            let settings = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
            settings.target = self
            menu.addItem(settings)
            menu.addItem(.separator())
            menu.addItem(NSMenuItem(title: "Quit Snug", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
            arrow.menu = menu
            arrow.button?.performClick(nil)
            arrow.menu = nil
        } else if hasAccess {
            toggle()
        } else {
            // Nothing can be hidden yet, so the useful thing a click can do is open the setup.
            onOpenSettings?()
        }
    }

    @objc private func openSettings() {
        onOpenSettings?()
    }

    @objc private func appLaunched(_ note: Notification) {
        guard hasAccess,
              let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              let bundleID = app.bundleIdentifier else { return }
        let placed = hidden.contains(bundleID) || off.contains(bundleID)
        // Give the app a moment to put its icon up, then list it and, if needed, switch it off again.
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            guard let self, self.hasAccess else { return }
            self.reload()
            if placed && (self.collapsed || self.off.contains(bundleID)) { self.apply(reflip: true) }
        }
    }

    @objc private func appQuit(_ note: Notification) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.reload() }
    }

    /// Waking up or a changed screen makes macOS rebuild the bar, which can bring icons back.
    @objc private func barRebuilt() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, self.hasAccess else { return }
            self.apply(reflip: true)
        }
    }

    // MARK: - Open at login

    var opensAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                NSSound.beep()
            }
            objectWillChange.send()
        }
    }

    // MARK: - Uninstall

    /// Puts back every icon Snug switched off, forgets its settings, and moves the app to the Trash.
    func uninstall() {
        if hasAccess { AllowList.set(allowed: true, bundles: hidden.union(off)) }
        tlog("uninstall")
        try? SMAppService.mainApp.unregister()
        if let domain = Bundle.main.bundleIdentifier { defaults.removePersistentDomain(forName: domain) }
        hidden = []
        off = []
        hasAccess = false     // so quitting does not write anything again
        NSWorkspace.shared.recycle([Bundle.main.bundleURL]) { _, _ in
            NSApp.terminate(nil)
        }
    }
}
