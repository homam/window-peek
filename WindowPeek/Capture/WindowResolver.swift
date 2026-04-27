import Foundation
import ScreenCaptureKit

enum WindowResolverError: Error {
    case notFound
}

struct WindowResolver {
    static func allShareableWindows() async throws -> [SCWindow] {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        return content.windows
            .filter { ($0.title?.isEmpty == false) && $0.owningApplication != nil }
            .sorted { lhs, rhs in
                let l = lhs.owningApplication?.applicationName ?? ""
                let r = rhs.owningApplication?.applicationName ?? ""
                if l != r { return l < r }
                return (lhs.title ?? "") < (rhs.title ?? "")
            }
    }

    static func resolve(_ selection: WindowSelection) async throws -> SCWindow {
        let windows = try await allShareableWindows()
        // Try exact title match first
        if let exact = windows.first(where: {
            $0.owningApplication?.bundleIdentifier == selection.bundleID && $0.title == selection.titlePrefix
        }) {
            return exact
        }
        // Then prefix match
        if let prefix = windows.first(where: {
            $0.owningApplication?.bundleIdentifier == selection.bundleID
                && ($0.title?.hasPrefix(prefixCommonStem(selection.titlePrefix)) ?? false)
        }) {
            return prefix
        }
        // Then any window from the same app
        if let anyApp = windows.first(where: { $0.owningApplication?.bundleIdentifier == selection.bundleID }) {
            return anyApp
        }
        throw WindowResolverError.notFound
    }

    /// Trim trailing dynamic segments like " — 5 unread" or " (Editing)" by keeping the first 16 chars.
    private static func prefixCommonStem(_ s: String) -> String {
        let stem = s.split(whereSeparator: { "—-–|·:".contains($0) }).first.map(String.init) ?? s
        let trimmed = stem.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(trimmed.prefix(24))
    }
}

extension SCWindow {
    var asSelection: WindowSelection? {
        guard let app = owningApplication, let title = title else { return nil }
        return WindowSelection(
            bundleID: app.bundleIdentifier,
            appName: app.applicationName,
            titlePrefix: title,
            lastWindowID: windowID
        )
    }
}
