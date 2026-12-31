import AppKit
import SwiftUI
import ServiceManagement

// Snug keeps the menu bar quiet: icons the user switched off wait behind an arrow.

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let bar = BarController()
    private var window: NSWindow?
    private var signalSource: DispatchSourceSignal?
    private var termSource: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let i = CommandLine.arguments.firstIndex(of: "--dump"), i + 1 < CommandLine.arguments.count {
            AllowList.restoreBookmark(); AllowList.dump(to: CommandLine.arguments[i + 1]); exit(0)
        }
        buildMainMenu()
        bar.onOpenSettings = { [weak self] in self?.showSettings() }
        bar.start()

        let defaults = UserDefaults.standard
        let firstRun = !defaults.bool(forKey: BarController.Key.firstRunDone)
        if firstRun {
            defaults.set(true, forKey: BarController.Key.firstRunDone)
            try? SMAppService.mainApp.register()
        }
        if firstRun || !bar.hasAccess || CommandLine.arguments.contains("--settings") {
            showSettings()
        }

        // `kill -USR1 <pid>` toggles, for scripts and shortcuts.
        signal(SIGUSR1, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
        source.setEventHandler { [weak self] in self?.bar.toggle() }
        source.resume()
        signalSource = source

        // A plain `kill` must go through the normal quit, which switches hidden icons back on.
        signal(SIGTERM, SIG_IGN)
        let term = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        term.setEventHandler { NSApp.terminate(nil) }
        term.resume()
        termSource = term
    }

    /// Opening Snug again while it runs brings up the settings window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        bar.prepareToQuit()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    // MARK: - Settings window

    private func showSettings() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 480),
                             styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.title = "Snug"
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.isMovableByWindowBackground = true
            w.isReleasedWhenClosed = false
            w.delegate = self
            let hosting = NSHostingView(rootView: SettingsView(bar: bar))
            hosting.sizingOptions = []
            w.contentView = hosting
            w.setContentSize(NSSize(width: 700, height: 480))
            w.center()
            window = w
        }
        NSApp.setActivationPolicy(.regular)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        if !bar.holdOpen { bar.holdOpen = true }
        bar.reload()
        syncHold()
    }

    /// Icons stay shown exactly while the settings window is open and Snug is the front app.
    /// Worked out from the real state a moment after each change, because the notifications
    /// themselves arrive in odd orders when the window first opens.
    private func syncHold() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self else { return }
            let want = self.window?.isVisible == true && NSApp.isActive
            if self.bar.holdOpen != want { self.bar.holdOpen = want }
        }
    }

    func windowDidBecomeKey(_ notification: Notification) { syncHold() }
    func applicationDidBecomeActive(_ notification: Notification) { syncHold() }
    func applicationDidResignActive(_ notification: Notification) { syncHold() }

    func windowWillClose(_ notification: Notification) {
        if bar.holdOpen { bar.holdOpen = false }
        NSApp.setActivationPolicy(.accessory)
    }

    private func buildMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(title: "Hide Snug", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"))
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: "Quit Snug", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appItem.submenu = appMenu
        main.addItem(appItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(NSMenuItem(title: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        windowMenu.addItem(NSMenuItem(title: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"))
        windowItem.submenu = windowMenu
        main.addItem(windowItem)
        NSApp.mainMenu = main
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
