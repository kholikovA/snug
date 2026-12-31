import AppKit

/// Appends to ~/Library/Logs/Snug.log, so there is something to read when the bar misbehaves.
func tlog(_ text: String) {
    let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Snug.log")
    let stamp = ISO8601DateFormatter().string(from: Date())
    guard let data = "\(stamp) \(text)\n".data(using: .utf8) else { return }
    if let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int, size > 300_000 {
        try? FileManager.default.removeItem(at: url)
    }
    if let handle = try? FileHandle(forWritingTo: url) {
        handle.seekToEndOfFile(); handle.write(data); try? handle.close()
    } else {
        try? data.write(to: url)
    }
}

/// macOS's own "Allow in the Menu Bar" list (System Settings > Menu Bar), kept by Control Center.
/// Switching an app off here takes its icon off the bar without overflowing it, so macOS shows
/// no « button. Only `isAllowed` of the chosen apps is ever changed; every other entry and field
/// is written back exactly as it was read.
enum AllowList {
    static let folder = NSHomeDirectory() + "/Library/Group Containers/group.com.apple.controlcenter/Library/Preferences"
    private static let domain = (folder + "/group.com.apple.controlcenter") as CFString
    private static let key = "trackedApplications" as CFString

    /// The list as alternating key, value entries. Nil when Snug has no access or the format is unknown.
    private static func read() -> [Any]? {
        guard CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) else { return nil }
        guard let raw = CFPreferencesCopyValue(key, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) else {
            // No value at all: either no access (no keys visible) or a list that doesn't exist yet.
            guard let keys = CFPreferencesCopyKeyList(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost),
                  CFArrayGetCount(keys) > 0 else { return nil }
            return []
        }
        guard let data = raw as? Data,
              let entries = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [Any],
              entries.count.isMultiple(of: 2) else { return nil }
        return entries
    }

    static var accessible: Bool { read() != nil }

    /// Every app macOS has on the list: the apps that have put an icon in the menu bar at some point.
    static func bundles() -> Set<String> {
        guard let entries = read() else { return [] }
        return Set(stride(from: 0, to: entries.count, by: 2).compactMap { bundleID(of: entries[$0]) })
    }

    private static func bundleID(of entryKey: Any) -> String? {
        ((entryKey as? [String: Any])?["bundle"] as? [String: Any])?["_0"] as? String
    }

    /// Bundle IDs currently switched off in the list.
    static func disallowed() -> Set<String> {
        guard let entries = read() else { return [] }
        var result: Set<String> = []
        for index in stride(from: 0, to: entries.count, by: 2) {
            if let id = bundleID(of: entries[index]),
               (entries[index + 1] as? [String: Any])?["isAllowed"] as? Bool == false { result.insert(id) }
        }
        return result
    }

    /// Switches the given apps on or off. Returns false when the list could not be read or saved.
    @discardableResult
    static func set(allowed: Bool, bundles: Set<String>) -> Bool {
        guard !bundles.isEmpty else { return true }
        guard var entries = read() else { return false }
        var changed = false
        var seen: Set<String> = []
        for index in stride(from: 0, to: entries.count, by: 2) {
            guard let id = bundleID(of: entries[index]), bundles.contains(id),
                  var value = entries[index + 1] as? [String: Any] else { continue }
            seen.insert(id)
            if value["isAllowed"] as? Bool != allowed {
                value["isAllowed"] = allowed
                entries[index + 1] = value
                changed = true
            }
        }
        // An app macOS has not listed yet is allowed by default; it only needs an entry to be switched off.
        if !allowed {
            for id in bundles.subtracting(seen).sorted() {
                let entryKey: [String: Any] = ["bundle": ["_0": id]]
                let value: [String: Any] = ["isAllowed": false, "location": entryKey, "menuItemLocations": [entryKey]]
                entries.insert(contentsOf: [entryKey, value] as [Any], at: 0)
                changed = true
            }
        }
        guard changed else { return true }
        guard let data = try? PropertyListSerialization.data(fromPropertyList: entries, format: .binary, options: 0) else { return false }
        CFPreferencesSetValue(key, data as CFData, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        guard CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) else { return false }
        return CFPreferencesCopyValue(key, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? Data == data
    }

    /// Touching the folder makes macOS ask once whether Snug may use another app's data.
    static func touch() {
        let fd = open(folder, O_RDONLY)
        if fd >= 0 { close(fd) }
    }

    /// Asks for the folder by name in an Open panel, which grants access to just that folder.
    @discardableResult
    static func requestAccess() -> Bool {
        touch()
        if accessible { return true }
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.directoryURL = URL(fileURLWithPath: folder, isDirectory: true)
        panel.prompt = "Allow"
        panel.title = "Allow access to menu bar settings"
        panel.message = "Click Allow to choose this “Preferences” folder. Snug only switches menu bar icons on and off in it."
        guard panel.runModal() == .OK, let picked = panel.url, picked.standardizedFileURL.path == folder else { return false }
        if let bookmark = try? picked.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(bookmark, forKey: "allowListBookmark")
        }
        _ = picked.startAccessingSecurityScopedResource()
        return accessible
    }

    static func restoreBookmark() {
        guard let data = UserDefaults.standard.data(forKey: "allowListBookmark") else { return }
        var stale = false
        if let url = try? URL(resolvingBookmarkData: data, options: .withSecurityScope, bookmarkDataIsStale: &stale) {
            _ = url.startAccessingSecurityScopedResource()
        }
    }
}

extension AllowList {
    /// Debug aid: `--dump <file>` writes what macOS keeps in this preferences domain.
    static func dump(to path: String) {
        _ = CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        var out = ""
        let keys = (CFPreferencesCopyKeyList(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String]) ?? []
        for k in keys.sorted() {
            let v = CFPreferencesCopyValue(k as CFString, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            if let d = v as? Data {
                if let p = try? PropertyListSerialization.propertyList(from: d, format: nil) { out += "\(k) = PLIST \(p)\n" }
                else if let s = String(data: d, encoding: .utf8) { out += "\(k) = TEXT \(s)\n" }
                else { out += "\(k) = DATA \(d.count) bytes\n" }
            } else { out += "\(k) = \(String(describing: v))\n" }
        }
        try? out.write(toFile: path, atomically: true, encoding: .utf8)
    }
}
