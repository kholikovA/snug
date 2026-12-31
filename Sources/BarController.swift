import AppKit
import Combine
import ServiceManagement

/// Owns the arrow and the divider in the menu bar, and keeps other apps' icons on the
/// side of the divider the user chose. Icons left of the divider are hidden while collapsed.
final class BarController: NSObject, ObservableObject {
    @Published private(set) var items: [BarItem] = []
    @Published private(set) var hiddenKeys: Set<String> = []
    @Published private(set) var trusted = MenuBarScanner.trusted
    @Published private(set) var busy = false
    @Published private(set) var collapsed = false
    @Published private(set) var notice: String?
    /// True when Tuck hides icons with macOS's own "Allow in the Menu Bar" switches. Nothing is
    /// pushed off the bar in this mode, so macOS shows no « button, and nothing is ever dragged.
    @Published private(set) var switchMode = false

    /// True while the settings window is in front: icons stay visible unless the arrow is clicked.
    var holdOpen = false {
        didSet { if holdOpen { setCollapsed(false) } else { setCollapsed(true) } }
    }

    var onOpenSettings: (() -> Void)?

    private var arrow: NSStatusItem!
    private var divider: NSStatusItem!
    private var spacer: NSStatusItem!
    private var autoHideTimer: Timer?
    private var contextTimer: Timer?
    private var retryTimer: Timer?
    private var verifyToken = 0
    /// Hides in a row that left the arrow off the bar.
    private var failures = 0
    /// Hiding is known to break the bar right now, so icons stay shown until things change.
    private var collapseUnsafe = false
    /// The last arranging pass could not finish (full-screen window, or the bar could not be read).
    private var needsArrange = false
    private var lastAutoRetry = Date.distantPast
    private var startRetries = 0
    private var accessTimer: Timer?
    private var applyToken = 0
    private var trustTimer: Timer?
    private var applyTimer: Timer?
    private var knownKeys: Set<String> = []
    private var pendingRefresh = false

    private let defaults = UserDefaults.standard
    private let work = DispatchQueue(label: "tuck.menubar", qos: .userInitiated)
    private let slimLength: CGFloat = 10

    enum Key {
        static let autoHide = "autoHide"
        static let autoHideSeconds = "autoHideSeconds"
        static let hidden = "hiddenKeys"
        static let known = "knownKeys"
        static let firstRunDone = "firstRunDone"
        static let off = "offBundles"
        static let arrowStyle = "arrowStyle"
    }

    // MARK: - Setup

    func start() {
        defaults.register(defaults: [Key.autoHide: true, Key.autoHideSeconds: 10])
        hiddenKeys = Set(defaults.stringArray(forKey: Key.hidden) ?? [])
        knownKeys = Set(defaults.stringArray(forKey: Key.known) ?? [])

        // Created first, so it ends up on the right of the divider.
        arrow = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        arrow.autosaveName = "TuckArrow"
        divider = NSStatusBar.system.statusItem(withLength: slimLength)
        divider.autosaveName = "TuckDivider"

        // The spacer lives for as long as Tuck runs, so macOS remembers its place and Tuck can
        // check that place. A spacer made fresh on every hide lands wherever macOS likes: after a
        // restart that was the right-hand end, which pushed the arrow off the bar instead.
        spacer = NSStatusBar.system.statusItem(withLength: slimLength)
        spacer.autosaveName = "TuckSpacer"

        if let button = arrow.button {
            button.target = self
            button.action = #selector(arrowClicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = MenuBarScanner.arrowHelp
        }
        if let button = divider.button {
            button.appearsDisabled = true
            button.toolTip = MenuBarScanner.dividerHelp
        }
        if let button = spacer.button {
            button.appearsDisabled = true
            button.toolTip = MenuBarScanner.spacerHelp
        }
        render()

        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(appLaunched(_:)),
                              name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        // Anything that can change how much room the bar has gets the hide re-checked.
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification,
                     NSWorkspace.didWakeNotification] {
            workspace.addObserver(self, selector: #selector(contextChanged(_:)), name: name, object: nil)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(contextChanged(_:)),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        AllowList.restoreBookmark()
        if AllowList.accessible {
            enterSwitchMode()
            if !trusted { watchForTrust() }
            return
        }
        // Not allowed yet: macOS asks once, and Tuck carries on the old way until the answer is yes.
        AllowList.touch()
        accessTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] timer in
            guard let self, AllowList.accessible else { return }
            timer.invalidate()
            self.enterSwitchMode()
        }
        if trusted {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in self?.refresh() }
        } else {
            watchForTrust()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                guard let self, !self.holdOpen else { return }
                self.setCollapsed(true)
            }
        }
    }

    func prepareToQuit() {
        divider.length = slimLength
        spacer.length = slimLength
        // Never leave icons switched off with no arrow to bring them back.
        if switchMode { AllowList.set(allowed: true, bundles: hiddenBundles) }
    }

    // MARK: - Switch mode

    /// Apps whose icons the user wants hidden. macOS's own icons are not on this list.
    private var hiddenBundles: Set<String> {
        Set(hiddenKeys.compactMap { key -> String? in
            guard !key.hasPrefix("system:"), let hash = key.lastIndex(of: "#") else { return nil }
            let bundle = String(key[..<hash])
            return bundle.hasPrefix("com.apple.") ? nil : bundle
        }).subtracting(offBundles)
    }

    /// Apps whose icon stays off for good: never shown, not even when the arrow is clicked.
    private var offBundles: Set<String> {
        Set(defaults.stringArray(forKey: Key.off) ?? [])
    }

    private func enterSwitchMode() {
        accessTimer?.invalidate()
        tlog("switch mode on")
        switchMode = true
        collapseUnsafe = false
        needsArrange = false
        notice = nil
        // The divider and spacer only exist to make the bar overflow; they are not needed any more.
        divider.length = slimLength
        spacer.length = slimLength
        divider.isVisible = false
        spacer.isVisible = false
        // Icons Tuck knows and the user wants always shown must be on, whatever happened before.
        let shown = Set(knownKeys.compactMap { key -> String? in
            guard !key.hasPrefix("system:"), !key.hasPrefix("com.apple."), let hash = key.lastIndex(of: "#") else { return nil }
            return String(key[..<hash])
        }).subtracting(hiddenBundles).subtracting(offBundles)
        work.async {
            let ok = AllowList.set(allowed: true, bundles: shown)
            tlog("always shown \(shown.sorted()) ok=\(ok)")
        }
        setCollapsed(!holdOpen)
        if holdOpen { refresh() }
    }

    /// Asked for from the settings window when macOS's own prompt was missed or declined.
    func requestSwitchAccess() {
        if AllowList.requestAccess() { enterSwitchMode() } else { NSSound.beep() }
    }

    /// Switches the hidden apps' icons off (collapsed) or back on (expanded).
    /// `reflip`: macOS only takes an icon off when it sees the switch go from on to off, and it can
    /// put icons back by itself after sleep, login or an app starting. There is no way to see that
    /// from outside (a switched-off icon still reports a position), so at those moments the switch
    /// is turned on and off once more.
    private func applySwitch(reflip: Bool = false) {
        applyToken += 1
        let token = applyToken
        let bundles = hiddenBundles
        let hide = collapsed
        let off = offBundles
        work.async { [weak self] in
            if reflip && !off.isEmpty {
                AllowList.set(allowed: true, bundles: off)
                usleep(300_000)
            }
            AllowList.set(allowed: false, bundles: off)
            if hide && reflip {
                AllowList.set(allowed: true, bundles: bundles)
                usleep(500_000)
                guard DispatchQueue.main.sync(execute: { self?.applyToken == token }) else { return }
            }
            let ok = AllowList.set(allowed: !hide, bundles: bundles)
            tlog("\(hide ? "hide" : "show")\(reflip ? " (reflip)" : "") \(bundles.sorted()) ok=\(ok)")
            if !ok {
                DispatchQueue.main.async {
                    self?.notice = "Tuck lost access to the menu bar settings. Press Allow to give it back."
                    self?.switchAccessLost()
                }
            }
        }
    }

    private func switchAccessLost() {
        guard switchMode else { return }
        tlog("switch mode off: access lost")
        switchMode = false
        divider.isVisible = true
        spacer.isVisible = true
        setCollapsed(false)
    }

    private func watchForTrust() {
        trustTimer?.invalidate()
        trustTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] timer in
            guard let self, MenuBarScanner.trusted else { return }
            timer.invalidate()
            self.trusted = true
            self.refresh()
        }
    }

    func askForPermission() {
        MenuBarScanner.requestTrust()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Show / hide

    /// Newer macOS drops any single icon wider than half the screen instead of letting it push
    /// its neighbours away. So the divider stays just under that limit, and a second wide spacer
    /// (kept to the left of the divider) makes sure the hidden icons can never fit.
    private var modernBar: Bool {
        ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26
    }

    private var wideLength: CGFloat {
        guard modernBar else { return 10_000 }
        let width = NSScreen.screens.map(\.frame.width).min() ?? 1440
        return max(300, width / 2 - 30)
    }

    func toggle() {
        setCollapsed(!collapsed)
    }

    func setCollapsed(_ value: Bool) {
        autoHideTimer?.invalidate()
        autoHideTimer = nil
        let value = value && !busy

        if switchMode {
            collapsed = value
            render()
            applySwitch()
            if !value && !holdOpen && defaults.bool(forKey: Key.autoHide) {
                let seconds = max(3, defaults.double(forKey: Key.autoHideSeconds))
                autoHideTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
                    guard let self else { return }
                    self.setCollapsed(!self.pointerIsInMenuBar)
                }
            }
            return
        }

        collapsed = value
        divider.length = value ? wideLength : slimLength
        spacer.length = value && modernBar ? wideLength : slimLength
        render()
        verifyToken += 1
        if value { verifyCollapse(after: 1.2) }

        if !value && !holdOpen && !busy && !collapseUnsafe && defaults.bool(forKey: Key.autoHide) {
            let seconds = max(3, defaults.double(forKey: Key.autoHideSeconds))
            autoHideTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
                guard let self else { return }
                // Don't snap shut while the pointer is still up in the menu bar.
                self.setCollapsed(!self.pointerIsInMenuBar)
            }
        }
    }

    // MARK: - Safety net

    /// Hiding works by making the bar overflow, and macOS decides what overflows. So after every
    /// hide Tuck looks at the result: the arrow must still be on the bar. If it is not, the hide
    /// is undone at once, the layout is repaired, and only then is hiding tried again.
    private func verifyCollapse(after delay: TimeInterval, retry: Bool = true) {
        let token = verifyToken
        work.asyncAfter(deadline: .now() + delay) { [weak self] in
            let state = MenuBarScanner.ownState()
            DispatchQueue.main.async {
                guard let self, token == self.verifyToken, self.collapsed, !self.busy else { return }
                self.log("verify: \(state)")
                switch state {
                case .good:
                    self.failures = 0
                    self.collapseUnsafe = false
                case .unknown:
                    if retry { self.verifyCollapse(after: 2, retry: false) }
                case .bad:
                    self.failures += 1
                    if self.failures <= 1 && self.trusted {
                        self.refresh()
                    } else {
                        self.collapseUnsafe = true
                        self.setCollapsed(false)
                        if self.notice == nil {
                            self.notice = "Hiding would push the arrow off the menu bar right now, so every icon stays shown. Tuck tries again when you switch apps."
                        }
                    }
                }
            }
        }
    }

    /// The front app, the space, the screen or sleep changed.
    @objc private func contextChanged(_ note: Notification) {
        if switchMode {
            // Only waking up or a changed screen can bring switched-off icons back.
            let rebuilds = note.name == NSWorkspace.didWakeNotification
                || note.name == NSApplication.didChangeScreenParametersNotification
            if rebuilds && collapsed {
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                    guard let self, self.switchMode, self.collapsed else { return }
                    self.applySwitch(reflip: true)
                }
            }
            return
        }
        contextTimer?.invalidate()
        contextTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: false) { [weak self] _ in
            guard let self, !self.busy else { return }
            if self.switchMode { return }
            if self.collapseUnsafe || self.needsArrange {
                // Repairing shows every icon for a moment, so don't do it on every app switch.
                guard !self.holdOpen, Date().timeIntervalSince(self.lastAutoRetry) > 20 else { return }
                self.lastAutoRetry = Date()
                self.failures = 0
                self.collapseUnsafe = false
                if self.trusted { self.refresh() } else { self.setCollapsed(true) }
            } else if self.collapsed {
                self.setCollapsed(true)     // screen width may have changed; also re-checks the result
            }
        }
    }

    private func log(_ text: String) {
        if ProcessInfo.processInfo.environment["TUCK_DEBUG"] != nil { print(text); fflush(stdout) }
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

    // MARK: - Clicks

    @objc private func arrowClicked() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.option) == true {
            let menu = NSMenu()
            let settings = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
            settings.target = self
            menu.addItem(settings)
            menu.addItem(.separator())
            menu.addItem(NSMenuItem(title: "Quit Tuck", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
            arrow.menu = menu
            arrow.button?.performClick(nil)
            arrow.menu = nil
        } else {
            toggle()
        }
    }

    @objc private func openSettings() {
        onOpenSettings?()
    }

    @objc private func appLaunched(_ note: Notification) {
        guard trusted,
              let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              let bundleID = app.bundleIdentifier else { return }
        // A freshly launched app puts its icon at the far left, which is the hidden side.
        // Only step in when the user asked for that app's icon to stay visible.
        if switchMode {
            // A hidden app that just started may show its icon until the switch is flipped again.
            guard hiddenBundles.contains(bundleID) else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
                guard let self, self.switchMode, self.collapsed else { return }
                self.applySwitch(reflip: true)
            }
            return
        }
        let wantsVisible = knownKeys.contains { $0.hasPrefix(bundleID + "#") && !hiddenKeys.contains($0) }
        guard wantsVisible else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in self?.refresh() }
    }

    // MARK: - Arranging icons

    func isHidden(_ item: BarItem) -> Bool {
        hiddenKeys.contains(item.key)
    }

    func setHidden(_ hidden: Bool, for item: BarItem) {
        if hidden { hiddenKeys.insert(item.key) } else { hiddenKeys.remove(item.key) }
        knownKeys.insert(item.key)
        save()
        if switchMode {
            // An icon the user wants shown must be switched back on now: once it is off the
            // hidden list, nothing else would ever turn it on again.
            if !hidden, !offBundles.contains(item.bundleID) {
                let bundle = item.bundleID
                work.async {
                    let ok = AllowList.set(allowed: true, bundles: [bundle])
                    tlog("always show \(bundle) ok=\(ok)")
                }
            } else if collapsed {
                applySwitch()
            }
            return
        }
        // Wait a moment so several switches flipped in a row are handled in one pass.
        applyTimer?.invalidate()
        applyTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: false) { [weak self] _ in self?.refresh() }
    }

    private func save() {
        defaults.set(Array(hiddenKeys).sorted(), forKey: Key.hidden)
        defaults.set(Array(knownKeys).sorted(), forKey: Key.known)
    }

    /// Shows everything, reads the bar, moves any icon that is on the wrong side of the
    /// divider, then hides again. Safe to call often; calls made while one is running are merged.
    func refresh() {
        guard trusted else { return }
        guard !busy else { pendingRefresh = true; return }
        if switchMode { refreshList(); return }
        setCollapsed(false)
        autoHideTimer?.invalidate()
        busy = true
        notice = nil

        let wanted = hiddenKeys
        let known = knownKeys
        work.async { [weak self] in
            let result = Self.arrange(hidden: wanted, known: known)
            DispatchQueue.main.async {
                guard let self else { return }
                self.items = result.snapshot.items
                // Keep choices made while the pass was running.
                let changedMeanwhile = self.hiddenKeys != wanted
                if !changedMeanwhile { self.hiddenKeys = result.hidden }
                self.knownKeys.formUnion(result.known)
                self.save()
                self.notice = result.notice
                self.busy = false
                self.needsArrange = result.blocked || result.unreadable
                if self.pendingRefresh || changedMeanwhile {
                    self.pendingRefresh = false
                    self.refresh()
                } else if result.unreadable || (result.blocked && result.unsafe) {
                    // Hiding on top of a layout Tuck could not check or repair is how the arrow gets lost.
                    self.collapseUnsafe = true
                    self.setCollapsed(false)
                    if result.unreadable && self.startRetries < 8 {
                        // Right after login the bar is still filling up; look again shortly.
                        self.startRetries += 1
                        self.retryTimer?.invalidate()
                        self.retryTimer = Timer.scheduledTimer(withTimeInterval: 6, repeats: false) { [weak self] _ in
                            guard let self, self.needsArrange else { return }
                            self.collapseUnsafe = false
                            self.refresh()
                        }
                    }
                } else {
                    self.startRetries = 0
                    self.setCollapsed(!self.holdOpen)
                }
            }
        }
    }

    /// Switch mode: show everything for a moment, read which icons exist, hide again.
    private func refreshList() {
        setCollapsed(false)
        autoHideTimer?.invalidate()
        busy = true
        notice = nil
        work.async { [weak self] in
            var snapshot = BarSnapshot()
            for attempt in 0..<3 {
                usleep(attempt == 0 ? 1_300_000 : 700_000)
                snapshot = MenuBarScanner.scan()
                if !snapshot.items.isEmpty { break }
            }
            DispatchQueue.main.async {
                guard let self else { return }
                let off = self.offBundles
                self.items = snapshot.items.filter { !$0.isSystem && !off.contains($0.bundleID) }
                self.knownKeys.formUnion(self.items.map(\.key))
                self.save()
                self.busy = false
                if self.pendingRefresh {
                    self.pendingRefresh = false
                    self.refresh()
                } else {
                    self.setCollapsed(!self.holdOpen)
                }
            }
        }
    }

    private struct ArrangeResult {
        var snapshot: BarSnapshot
        var hidden: Set<String>
        var known: Set<String>
        var notice: String?
        var unreadable = false   // Tuck's own arrow or divider could not be found
        var blocked = false      // a full-screen window covers the bar, so nothing was dragged
        var unsafe = false       // hiding in this layout would hide the wrong things
    }

    private static func settledScan() -> BarSnapshot {
        var snapshot = BarSnapshot()
        for attempt in 0..<4 {
            usleep(attempt == 0 ? 900_000 : 500_000)
            snapshot = MenuBarScanner.scan()
            if snapshot.dividerX != nil && snapshot.arrowX != nil { break }
        }
        return snapshot
    }

    private static func arrange(hidden wanted: Set<String>, known: Set<String>) -> ArrangeResult {
        var hidden = wanted
        var known = known
        var snapshot = settledScan()
        let debug = ProcessInfo.processInfo.environment["TUCK_DEBUG"] != nil
        func log(_ text: String) { if debug { print(text); fflush(stdout) } }

        guard snapshot.dividerX != nil, snapshot.arrowX != nil else {
            log("unreadable: divider=\(String(describing: snapshot.dividerX)) arrow=\(String(describing: snapshot.arrowX))")
            return ArrangeResult(snapshot: snapshot, hidden: hidden, known: known,
                                 notice: "The menu bar is too full to rearrange right now. Switch to an app with fewer menus and press Refresh.",
                                 unreadable: true, unsafe: true)
        }

        // Nothing is dragged while a full-screen window covers the bar.
        var blocked = false
        func move(from: CGFloat, to: CGFloat) -> Bool {
            guard MenuBarScanner.menuBarVisible() else { blocked = true; return false }
            MenuBarScanner.drag(fromX: from, toX: to)
            snapshot = settledScan()
            return true
        }
        /// Tuck's own three icons must read, left to right: spacer, divider, arrow.
        func frameworkWrong() -> Bool {
            guard let d = snapshot.dividerX, let a = snapshot.arrowX else { return true }
            if d > a { return true }
            if let s = snapshot.spacerX, s > d { return true }
            return false
        }

        for _ in 0..<4 where frameworkWrong() && !blocked {
            guard let d = snapshot.dividerX, let a = snapshot.arrowX else { break }
            if d > a {
                log("divider \(d) is right of arrow \(a)")
                _ = move(from: d + 5, to: a + 2)
            } else if let s = snapshot.spacerX, s > d {
                log("spacer \(s) is right of divider \(d)")
                _ = move(from: s + 5, to: d + 2)
            }
        }
        if frameworkWrong() {
            return ArrangeResult(snapshot: snapshot, hidden: hidden, known: known,
                                 notice: blocked ? "A full-screen window is covering the menu bar. Tuck finishes arranging when it is back."
                                                 : "Couldn't put Tuck's divider back in place. Press Refresh to try again.",
                                 unreadable: snapshot.dividerX == nil || snapshot.arrowX == nil, blocked: blocked, unsafe: true)
        }

        // Icons seen for the first time keep the side they are already on.
        if let d = snapshot.dividerX {
            for item in snapshot.items where !known.contains(item.key) {
                known.insert(item.key)
                // macOS's own icons start out shown, wherever they happen to sit.
                if item.x < d && !item.isSystem { hidden.insert(item.key) }
            }
        }

        log("start divider=\(String(describing: snapshot.dividerX)) arrow=\(String(describing: snapshot.arrowX)) spacer=\(String(describing: snapshot.spacerX)) items=\(snapshot.items.map { "\($0.name)@\(Int($0.x))" }) hidden=\(hidden.sorted())")
        var tries: [String: Int] = [:]
        for _ in 0..<(snapshot.items.count * 2 + 8) {
            guard !blocked, let d = snapshot.dividerX, let a = snapshot.arrowX else { break }
            let movable = snapshot.items.filter { tries[$0.key, default: 0] < 3 }
            let rightOfArrow = (snapshot.allStarts.filter { $0 > a }.min() ?? a + snapshot.arrowWidth + 4) + 2
            if let item = movable.first(where: { hidden.contains($0.key) && $0.x > d }) {
                tries[item.key, default: 0] += 1
                log("hide \(item.name) from \(item.x) to \(d + 2)")
                _ = move(from: item.x + min(item.width / 2, 12), to: d + 2)
            } else if let item = movable.last(where: { !hidden.contains($0.key) && $0.x < d }) {
                tries[item.key, default: 0] += 1
                log("show \(item.name) from \(item.x) to \(rightOfArrow)")
                _ = move(from: item.x + min(item.width / 2, 12), to: rightOfArrow)
            } else {
                break
            }
            log("now divider=\(String(describing: snapshot.dividerX)) arrow=\(String(describing: snapshot.arrowX)) items=\(snapshot.items.map { "\($0.name)@\(Int($0.x))" })")
        }

        var stuck = false
        let systemHidden = false
        if let d = snapshot.dividerX {
            stuck = snapshot.items.contains { hidden.contains($0.key) != ($0.x < d) }
        }
        let notice: String?
        if blocked && (stuck || systemHidden) {
            notice = "A full-screen window is covering the menu bar. Tuck finishes arranging when it is back."
        } else if stuck || systemHidden {
            notice = "Some icons wouldn't move. Press Refresh to try again."
        } else {
            notice = nil
        }
        return ArrangeResult(snapshot: snapshot, hidden: hidden, known: known, notice: notice,
                             unreadable: frameworkWrong() && (snapshot.dividerX == nil || snapshot.arrowX == nil),
                             blocked: blocked && (stuck || systemHidden), unsafe: frameworkWrong())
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
}
