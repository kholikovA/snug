import AppKit
import ApplicationServices

/// One icon in the menu bar that belongs to another app.
struct BarItem: Identifiable, Equatable {
    let key: String        // bundle id + position among that app's icons; stable across launches
    let pid: pid_t
    let bundleID: String
    let name: String
    let x: CGFloat
    let width: CGFloat
    var symbol: String? = nil   // set for macOS's own icons, which have no app icon worth showing
    var isSystem: Bool { symbol != nil }
    var id: String { key }
}

/// What the menu bar looks like right now.
struct BarSnapshot {
    var items: [BarItem] = []          // other apps' icons, left to right
    var allStarts: [CGFloat] = []      // left edge of every icon, system ones included
    var arrowX: CGFloat?
    var arrowWidth: CGFloat = 0
    var dividerX: CGFloat?
    var spacerX: CGFloat?
}

/// What Tuck's own icons look like right after hiding.
enum OwnState {
    case good      // the arrow is on screen and nothing wide of ours sits to its right
    case bad       // the arrow was pushed off the bar, or a wide gap sits among the visible icons
    case unknown   // the bar couldn't be read
}

/// Reads icon positions through the Accessibility API and moves icons by replaying
/// the ⌘-drag a person would do. Everything here blocks, so call it off the main thread.
enum MenuBarScanner {
    // Tooltips double as name tags: they are how Tuck tells its own three icons apart.
    static let arrowHelp = "Tuck: click to show or hide icons. Right-click for settings."
    static let dividerHelp = "Icons to the left of this line are hidden."
    static let spacerHelp = "Tuck keeps this gap so hidden icons stay hidden."

    static var trusted: Bool { AXIsProcessTrusted() }

    static func requestTrust() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private static func frame(of element: AXUIElement) -> CGRect? {
        guard let p = attribute(element, kAXPositionAttribute), let s = attribute(element, kAXSizeAttribute) else { return nil }
        var point = CGPoint.zero
        var size = CGSize.zero
        AXValueGetValue(p as! AXValue, .cgPoint, &point)
        AXValueGetValue(s as! AXValue, .cgSize, &size)
        return CGRect(origin: point, size: size)
    }

    private struct Raw {
        let pid: pid_t
        let bundleID: String
        let name: String
        let frame: CGRect
        let title: String
        let help: String
        var ident = ""     // macOS's name for its own icons, e.g. com.apple.menuextra.battery
        var label = ""
    }

    /// Control Center and the clock are fixed in place by macOS.
    private static let fixed: Set<String> = ["com.apple.menuextra.controlcenter", "com.apple.menuextra.clock"]

    private static func systemLook(bundleID: String, ident: String) -> (name: String?, symbol: String) {
        switch ident {
        case "com.apple.menuextra.wifi": return ("Wi-Fi", "wifi")
        case "com.apple.menuextra.battery": return ("Battery", "battery.75")
        case "com.apple.menuextra.sound": return ("Sound", "speaker.wave.2")
        case "com.apple.menuextra.screen-mirroring": return ("Screen Mirroring", "rectangle.on.rectangle")
        case "com.apple.menuextra.bluetooth": return ("Bluetooth", "dot.radiowaves.left.and.right")
        case "com.apple.menuextra.focusmode": return ("Focus", "moon")
        default: break
        }
        switch bundleID {
        case "com.apple.TextInputMenuAgent": return ("Input Source", "keyboard")
        case "com.apple.campo", "com.apple.Spotlight": return ("Spotlight", "magnifyingglass")
        case "com.apple.systemuiserver": return (nil, "mic")
        default: return (nil, "menubar.rectangle")
        }
    }

    private static func rawItems(of app: NSRunningApplication) -> [Raw] {
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 1.5)
        guard let bar = attribute(element, "AXExtrasMenuBar"),
              let children = attribute(bar as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement] else { return [] }
        let screenWidth = CGDisplayBounds(CGMainDisplayID()).width
        return children.compactMap { child in
            guard let f = frame(of: child), f.minY < 40, f.minX >= 0, f.minX < screenWidth, f.width > 0 else { return nil }
            // macOS's own "show hidden items" button and its status pills are not icons anyone can move.
            if attribute(child, kAXSubroleAttribute) as? String == "AXLiveActivity" { return nil }
            if attribute(child, "AXIdentifier") as? String == "menu-bar-overflow-indicator" { return nil }
            var raw = Raw(pid: app.processIdentifier,
                          bundleID: app.bundleIdentifier ?? "pid.\(app.processIdentifier)",
                          name: app.localizedName ?? "Unknown",
                          frame: f,
                          title: attribute(child, kAXTitleAttribute) as? String ?? "",
                          help: attribute(child, kAXHelpAttribute) as? String ?? "")
            // macOS wraps each of its own icons in a plain group; the name is one level down.
            if raw.bundleID.hasPrefix("com.apple."), attribute(child, kAXSubroleAttribute) as? String == "AXHostingView",
               let inner = (attribute(child, kAXChildrenAttribute) as? [AXUIElement])?.first {
                raw.ident = attribute(inner, "AXIdentifier") as? String ?? ""
                raw.label = attribute(inner, kAXDescriptionAttribute) as? String ?? ""
            }
            return raw
        }
    }

    static func scan() -> BarSnapshot {
        let apps = NSWorkspace.shared.runningApplications
        var collected: [Raw] = []
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: apps.count) { index in
            let found = rawItems(of: apps[index])
            guard !found.isEmpty else { return }
            lock.lock(); collected.append(contentsOf: found); lock.unlock()
        }
        collected.sort { $0.frame.minX < $1.frame.minX }

        var snapshot = BarSnapshot()
        snapshot.allStarts = collected.map(\.frame.minX)
        let me = getpid()
        var countPerApp: [String: Int] = [:]
        for raw in collected {
            if raw.pid == me {
                if raw.help == spacerHelp {
                    snapshot.spacerX = raw.frame.minX
                } else if raw.help == dividerHelp {
                    snapshot.dividerX = raw.frame.minX
                } else if raw.frame.width < 100 {
                    snapshot.arrowX = raw.frame.minX
                    snapshot.arrowWidth = raw.frame.width
                }
                continue
            }
            let index = countPerApp[raw.bundleID, default: 0]
            countPerApp[raw.bundleID] = index + 1
            if raw.bundleID.hasPrefix("com.apple.") {
                if fixed.contains(raw.ident) { continue }
                let look = systemLook(bundleID: raw.bundleID, ident: raw.ident)
                let name = look.name ?? [raw.label, raw.title].first { !$0.isEmpty } ?? raw.name
                snapshot.items.append(BarItem(key: raw.ident.isEmpty ? "\(raw.bundleID)#\(index)" : "system:\(raw.ident)",
                                              pid: raw.pid, bundleID: raw.bundleID, name: name,
                                              x: raw.frame.minX, width: raw.frame.width, symbol: look.symbol))
                continue
            }
            snapshot.items.append(BarItem(key: "\(raw.bundleID)#\(index)", pid: raw.pid, bundleID: raw.bundleID,
                                          name: raw.name, x: raw.frame.minX, width: raw.frame.width))
        }
        return snapshot
    }

    /// Reads only Tuck's own icons. Cheap enough to run after every hide.
    static func ownState() -> OwnState {
        let element = AXUIElementCreateApplication(getpid())
        AXUIElementSetMessagingTimeout(element, 2)
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, "AXExtrasMenuBar" as CFString, &value)
        if error == .noValue { return .bad }           // none of our icons is on the bar
        guard error == .success, let bar = value,
              let children = attribute(bar as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement] else { return .unknown }
        let screenWidth = CGDisplayBounds(CGMainDisplayID()).width
        var arrowX: CGFloat?
        var wide: [CGFloat] = []
        for child in children {
            guard let f = frame(of: child), f.minX >= 0, f.minX < screenWidth, f.width > 0 else { continue }
            let help = attribute(child, kAXHelpAttribute) as? String ?? ""
            if help == arrowHelp { arrowX = f.minX } else if f.width > 100 { wide.append(f.minX) }
        }
        guard let arrowX else { return .bad }
        return wide.contains { $0 > arrowX } ? .bad : .good
    }

    /// False while a full-screen window covers the menu bar. Nothing may be dragged then:
    /// the pretend pointer would land on whatever is under it.
    static func menuBarVisible() -> Bool {
        let screen = CGDisplayBounds(CGMainDisplayID())
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return true }
        for window in windows {
            guard (window[kCGWindowLayer as String] as? Int) == 0,
                  let dict = window[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: dict) else { continue }
            if rect.minY < screen.minY + 8, rect.minX <= screen.minX + 1, rect.width >= screen.width - 1,
               rect.height >= screen.height - 8 { return false }
        }
        return true
    }

    /// Replays a ⌘-drag along the menu bar, then puts the pointer back where it was.
    /// Kept as short as the menu bar accepts (about a fifth of a second), and the real
    /// mouse is disconnected meanwhile so moving it can't spoil the drag.
    static func drag(fromX: CGFloat, toX: CGFloat) {
        let y: CGFloat = 14
        let original = CGEvent(source: nil)?.location
        let source = CGEventSource(stateID: .hidSystemState)
        func post(_ type: CGEventType, _ x: CGFloat) {
            guard let event = CGEvent(mouseEventSource: source, mouseType: type,
                                      mouseCursorPosition: CGPoint(x: x, y: y), mouseButton: .left) else { return }
            event.flags = .maskCommand
            event.post(tap: .cghidEventTap)
            usleep(12_000)
        }
        CGAssociateMouseAndMouseCursorPosition(0)
        post(.mouseMoved, fromX)
        usleep(40_000)
        post(.leftMouseDown, fromX)
        usleep(70_000)
        let steps = 12
        for step in 1...steps {
            post(.leftMouseDragged, fromX + (toX - fromX) * CGFloat(step) / CGFloat(steps))
        }
        usleep(60_000)
        post(.leftMouseUp, toX)
        usleep(30_000)
        if let original { CGWarpMouseCursorPosition(original) }
        CGAssociateMouseAndMouseCursorPosition(1)
    }
}
