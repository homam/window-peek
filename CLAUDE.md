# WindowPeek — Agent Guide

## What This Project Does

A macOS-only floating window mirror. Captures one specific window with ScreenCaptureKit, displays it in an always-on-top borderless `NSPanel`, and provides hover-to-zoom and click-to-raise interactions. Lives in the status bar (`LSUIElement = YES`), no Dock icon.

Targets macOS 13+ (uses async ScreenCaptureKit API) and ARM64. Single Xcode target generated from `project.yml` via [xcodegen](https://github.com/yonaskolb/XcodeGen).

## Architecture Overview

`AppDelegate` is the central coordinator. It owns:
- An `OverlayPanel` (NSPanel subclass) hosting a `PreviewLayerView` (`CALayer`-backed view).
- A `CaptureEngine` (SCStream wrapper) that produces `IOSurface` frames.
- A `PickerWindowController` (SwiftUI window list of shareable windows).
- A `StatusItemController` (menu-bar item).
- Hotkey registrations via `HotkeyManager` (Carbon `RegisterEventHotKey`).

All capture-related state mutation happens on the main actor. Frame delivery from `SCStream` happens on a background dispatch queue and hops to main before reaching the UI.

## File Map

| File | Purpose |
|------|---------|
| `project.yml` | xcodegen project definition. Source of truth — `WindowPeek.xcodeproj` is generated and gitignored. |
| `WindowPeek/Info.plist` | LSUIElement, NSScreenCaptureUsageDescription, deployment target. |
| `WindowPeek/WindowPeek.entitlements` | `com.apple.security.app-sandbox = NO`. Sandbox blocks `SCStream` and AX, so we run unsandboxed. |
| `WindowPeek/WindowPeekApp.swift` | `@main` shell with `NSApplicationDelegateAdaptor`. |
| `WindowPeek/AppDelegate.swift` | Lifecycle, hotkeys, menus, capture orchestration, hover-FPS boost. |
| `WindowPeek/Models/WindowSelection.swift` | Codable selection (bundleID + title prefix), panel position/width store, FPS store. |
| `WindowPeek/Capture/CaptureEngine.swift` | `SCStream` wrapper. `start(window:fps:)`, live `setFPS(_:)` via `updateConfiguration`, `stop()`. Conforms to `SCStreamDelegate` + `SCStreamOutput`. |
| `WindowPeek/Capture/WindowResolver.swift` | `SCShareableContent` enumeration; resolves a saved `WindowSelection` back to an `SCWindow` by bundleID + title prefix. |
| `WindowPeek/UI/OverlayPanel.swift` | Borderless floating panel. Aspect-aware sizing, corner-resize math, save/restore origin and width. |
| `WindowPeek/UI/PreviewLayerView.swift` | `CALayer`-backed view. Hover dwell timer, corner hit-test for resize, click vs. drag detection, manual window-drag (we disable `mouseDownCanMoveWindow` to coexist with corner resize). |
| `WindowPeek/UI/PickerWindow.swift` | SwiftUI list of all shareable windows grouped by app. |
| `WindowPeek/Menu/StatusItem.swift` | Menu-bar `NSStatusItem` with SF symbol fallbacks. |
| `WindowPeek/Hotkeys/HotkeyManager.swift` | Singleton wrapping Carbon `RegisterEventHotKey`. Used for ⌃⌥P (toggle) and ⌃⌥W (capture frontmost). |
| `WindowPeek/Permissions/Permissions.swift` | Screen Recording preflight + (no-op) `WindowRaiser` that just calls `NSRunningApplication.activate`. No Accessibility API usage anywhere. |
| `WindowPeek/Permissions/NotificationPrefManager.swift` | Reads/writes `dndMirrored` inside `com.apple.ncprefs.plist`. Auto-flips on launch, restores on terminate, crash-safe via UserDefaults backup. |
| `scripts/setup-codesign.sh` | Idempotent self-signed cert creator. Run once per dev machine. |

## Key Patterns

### Capture lifecycle
- `engine.start(window:fps:)` constructs a fresh `SCStreamConfiguration` and a new `SCStream`, stashes both as state, and calls `startCapture()`.
- `engine.setFPS(_:)` calls `SCStream.updateConfiguration(_:)` on the existing stream — no stop/restart, no visual hiccup. Used for hover-boost.
- `engine.stop()` calls `stopCapture()`, nils out `stream`, `currentWindow`, and `currentConfig`.
- On stream error (`SCStreamDelegate.stream(_:didStopWithError:)`), `AppDelegate.captureEngineDidStop` schedules a 3 s timer that re-resolves the saved selection and restarts. This handles "user closed the window then reopened it."

### Hover dwell + corner resize coexistence
- The hover-zoom timer **restarts on every `mouseMoved`** (like a tooltip). It only fires when the cursor stops for 550 ms.
- The corner hit zone (≤ 18 px from any edge) cancels and refuses to schedule the hover-in timer — so approaching a corner to resize never accidentally pops the panel open.
- `mouseDown` cancels the hover-in timer outright.
- The view sets `mouseDownCanMoveWindow = false` and the panel sets `isMovableByWindowBackground = false`. Both are off because we need to distinguish corner-drag (resize) from middle-drag (move) from middle-click (raise) — done manually in `mouseDown` / `mouseDragged` / `mouseUp` in `PreviewLayerView`.

### Notification suppression workaround
- macOS Sequoia suppresses notification banners while *any* `SCStream` is running (privacy feature).
- The toggle is `dndMirrored` inside the binary plist `dnd_prefs` inside `com.apple.ncprefs.plist`.
- `NotificationPrefManager.enableNotificationsDuringMirroring()` reads the parent plist directly, decodes `dnd_prefs` as a binary plist, modifies `dndMirrored`, re-encodes, and writes the parent back via `defaults write -data <hex>` (so `cfprefsd` syncs cleanly). Then `killall usernoted` to make the change take effect immediately.
- Crash safety: backup is stored in `UserDefaults` (`WindowPeek.dndMirrored.backup.v1`). If the previous run died without restoring, the next launch detects "backup exists AND current value is the `false` we'd have set" and treats the saved backup as the true original.
- User edge case: if the user manually changes the setting *while WindowPeek is running*, on terminate we check whether the current value is still our `false` — if not, the user changed it and we don't overwrite their manual change.

### TCC and code signing
- Ad-hoc signing changes the `cdhash` on every build. TCC tracks Screen Recording grants by Designated Requirement, which embeds the signing certificate's leaf identity. So ad-hoc rebuilds = TCC re-prompts forever.
- `setup-codesign.sh` creates a self-signed cert (`WindowPeek Local Codesign`) and imports it. The cert is untrusted (`CSSMERR_TP_NOT_TRUSTED`) but `codesign` accepts it and produces stable signatures.
- After the cert exists, `project.yml` uses `CODE_SIGN_STYLE: Manual` + `CODE_SIGN_IDENTITY: "WindowPeek Local Codesign"`.

### Window resolution and rebind
- `WindowSelection` stores `bundleID + appName + titlePrefix + lastWindowID`.
- `WindowResolver.resolve` enumerates `SCShareableContent.windows`, prefers exact title match, then prefix match (after trimming dynamic suffixes like " — 5 unread"), then any window from the same app.
- `lastWindowID` is informational; we don't rely on it because `CGWindowID` rotates when a window is closed and reopened.

### Hotkeys
- `HotkeyManager.shared.register(keyCode:, modifiers:, handler:)` registers a Carbon hotkey and stashes the handler in a dict keyed by hotkey ID.
- The Carbon event handler is installed once on first registration and dispatches to the handler dict.
- Both registered hotkeys use `controlKey | optionKey` modifiers (Carbon constants from `kVK_*` and `*Key`).

## Build / Run

```bash
# First-time setup
brew install xcodegen
./scripts/setup-codesign.sh

# Iteration loop
xcodegen generate
xcodebuild -project WindowPeek.xcodeproj -scheme WindowPeek -configuration Debug \
  -destination 'platform=macOS' build
killall WindowPeek 2>/dev/null
open ~/Library/Developer/Xcode/DerivedData/WindowPeek-*/Build/Products/Debug/WindowPeek.app
```

To verify a stable signature after building:
```bash
codesign -dvvv ~/Library/Developer/Xcode/DerivedData/WindowPeek-*/Build/Products/Debug/WindowPeek.app 2>&1 | grep Authority
# → Authority=WindowPeek Local Codesign
```

## Common Tasks

### Adding a new menu item
1. In `AppDelegate.buildContextMenu()`, create an `NSMenuItem` with `target = self` and an `@objc` action selector.
2. Add the `@objc private func` handler.
3. If the item has dynamic state (title or checkmark), give it an `identifier` and update it inside `menuNeedsUpdate(_:)`.
4. To add to the status-bar menu instead, edit `StatusItemController.rebuildMenu()`.

### Changing FPS options
- Edit `FrameRateStore.options` in `Models/WindowSelection.swift`.
- The submenu in `AppDelegate.buildContextMenu()` iterates the array, so additions show up automatically.
- `FrameRateStore.label(for:)` formats sub-1-fps values; tweak there if you want a different display.

### Changing hover behavior
- `PreviewLayerView.hoverDwell` and `hoverExitDelay` constants control the timing.
- The corner hit zone is `cornerHitSize` (currently 18 px). Increasing it makes corner-resize easier but hover trickier.
- Hover-FPS boost lives in `AppDelegate.previewHoverChanged(_:)` — `hoverBoostFPS = 30` is the target.

### Targeting a different macOS version
- Bump `deploymentTarget` in `project.yml`. ScreenCaptureKit is 12.3+ but we use the async API which requires 13+.
- Re-run `xcodegen generate`.

### Modifying signing
- Edit `CODE_SIGN_IDENTITY` in `project.yml`. To use Apple Development cert instead of self-signed, sign in to Xcode with an Apple ID, then set `CODE_SIGN_STYLE: Automatic` and `DEVELOPMENT_TEAM` to your team ID.

## Known Caveats

- Setting `dndMirrored` requires writing to `~/Library/Preferences/com.apple.ncprefs.plist`. This works because we run unsandboxed. If you ever flip the sandbox entitlement on, this breaks.
- The orange recording indicator in the menu bar is unavoidable while any `SCStream` is running.
- `SCStream` errors when the source window is on a Space that's not currently visible (depending on macOS version). The 3 s rebind timer recovers when the window becomes visible again.
- The self-signed cert is per-machine. Cloning the repo on a new machine requires running `setup-codesign.sh` first.
