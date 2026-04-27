import Foundation

/// Toggles macOS's `dndMirrored` flag in `com.apple.ncprefs.plist`, which controls
/// "Allow notifications: When mirroring or sharing the display".
/// On launch we save the original value and force `false` (allow notifications).
/// On terminate we restore the saved value.
@MainActor
enum NotificationPrefManager {
    private static let domain = "com.apple.ncprefs"
    private static let backupKey = "WindowPeek.dndMirrored.backup.v1"

    private static var plistPath: String {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Preferences/com.apple.ncprefs.plist").path
    }

    // MARK: - Plist read/write

    private static func readInner() -> [String: Any]? {
        guard let parent = NSDictionary(contentsOfFile: plistPath) as? [String: Any],
              let data = parent["dnd_prefs"] as? Data,
              let inner = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]
        else { return nil }
        return inner
    }

    private static func writeInner(_ inner: [String: Any]) -> Bool {
        guard let data = try? PropertyListSerialization.data(fromPropertyList: inner, format: .binary, options: 0) else {
            return false
        }
        let hex = data.map { String(format: "%02x", $0) }.joined()
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        task.arguments = ["write", domain, "dnd_prefs", "-data", hex]
        do {
            try task.run()
            task.waitUntilExit()
            return task.terminationStatus == 0
        } catch {
            NSLog("WindowPeek: defaults write failed: \(error)")
            return false
        }
    }

    private static func bounceUsernoted() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        task.arguments = ["usernoted"]
        try? task.run()
        task.waitUntilExit()
    }

    // MARK: - Public API

    /// Save the user's current `dndMirrored` value (so we can restore it later)
    /// and force it to `false` so notifications fire while WindowPeek is running.
    /// Self-heals from a previous unclean exit by detecting a stale backup.
    static func enableNotificationsDuringMirroring() {
        guard let inner = readInner() else { return }
        let current = inner["dndMirrored"] as? Bool ?? true

        // Recover from a previous unclean exit:
        // If we have a saved backup AND current matches what we'd have set (false),
        // the saved backup is the *true* original from before the crash.
        let savedBackup = UserDefaults.standard.object(forKey: backupKey) as? Bool
        let trueOriginal: Bool
        if let saved = savedBackup, current == false {
            trueOriginal = saved
        } else {
            trueOriginal = current
        }
        UserDefaults.standard.set(trueOriginal, forKey: backupKey)

        // Only write if there's actually a change to make.
        if current == true {
            var modified = inner
            modified["dndMirrored"] = false
            if writeInner(modified) {
                bounceUsernoted()
                NSLog("WindowPeek: dndMirrored true→false (original was \(trueOriginal))")
            } else {
                NSLog("WindowPeek: failed to write dndMirrored=false")
            }
        }
    }

    /// Restore the saved original value. Skipped if the user manually changed it
    /// (i.e., current value is no longer the `false` that we set).
    static func restoreNotificationsDuringMirroring() {
        guard let original = UserDefaults.standard.object(forKey: backupKey) as? Bool else { return }
        defer { UserDefaults.standard.removeObject(forKey: backupKey) }

        guard let inner = readInner() else { return }
        let current = inner["dndMirrored"] as? Bool ?? true
        // Only restore if the value is still what we set (false). If user toggled it manually,
        // leave their choice alone.
        if current == false && original != false {
            var modified = inner
            modified["dndMirrored"] = original
            if writeInner(modified) {
                bounceUsernoted()
                NSLog("WindowPeek: restored dndMirrored to \(original)")
            }
        }
    }
}
