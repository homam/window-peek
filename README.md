# WindowPeek

A floating, always-on-top live mirror of one specific window on macOS. Pin a chat, terminal, dashboard, or video into the corner of your screen; hover to expand it; click to bring the source window to the front.

Built with ScreenCaptureKit, AppKit `NSPanel`, and a status-bar item. macOS 13+ (uses the modern async ScreenCaptureKit API).

## Features

- **Single-window mirror** — captures one window via `SCContentFilter(desktopIndependentWindow:)`, follows the source even when occluded.
- **Aspect-ratio matching** — the preview matches the source window's aspect; resize via any of the four corners and the ratio stays locked.
- **Hover-to-expand** — pause the cursor on the preview for ~½ s and it animates open to ~2.5×; mouse out and it shrinks back.
- **Hover boosts FPS** — set the base rate as low as 1 frame / 10 s for ambient awareness; on hover, capture jumps to 30 fps live (`SCStream.updateConfiguration`, no stop/restart).
- **Click to raise** — clicking the preview activates the source app.
- **Move and resize** — drag to reposition, drag corners to resize. Position and size persist across launches.
- **Cross-Spaces / fullscreen** — overlay floats above all apps, follows you across Spaces, stays visible during fullscreen apps (`.canJoinAllSpaces`, `.fullScreenAuxiliary`).
- **Global hotkeys**
  - `⌃⌥P` — toggle preview (also stops the `SCStream` so notifications resume)
  - `⌃⌥W` — start mirroring whatever window is currently frontmost
- **Frame rate menu** — 30, 15, 5, 1, ½, ⅕, or ⅒ fps. Right-click the preview → Frame Rate.
- **Notifications during mirroring** — on launch, automatically flips macOS's "Allow notifications when mirroring or sharing the display" to *Allow* and restores it on quit. (See [Notifications](#notifications) for how this works.)

## Quick start

Requirements: macOS 13+, Xcode 15+, Homebrew (for `xcodegen`).

```bash
# 1. Install xcodegen (one-time)
brew install xcodegen

# 2. Create a stable code-signing identity (one-time)
./scripts/setup-codesign.sh

# 3. Generate the Xcode project
xcodegen generate

# 4. Build
xcodebuild -project WindowPeek.xcodeproj -scheme WindowPeek \
  -configuration Debug -destination 'platform=macOS' build

# 5. Launch
open ~/Library/Developer/Xcode/DerivedData/WindowPeek-*/Build/Products/Debug/WindowPeek.app
```

First launch:
1. macOS will prompt for **Screen Recording** permission. Grant it and relaunch.
2. The app appears as a status-bar item (two-rectangles icon) and opens the window picker.
3. Pick any window — a live preview pops into the bottom-right corner.

After that:
- Right-click the preview for the menu (or click the status-bar item).
- Cmd+Q via the menu, or `⌃⌥P` to hide.

## Why the cert setup?

macOS's TCC database (Privacy & Security) tracks Screen Recording grants by **signing identity**, not by file path. An ad-hoc-signed binary changes its `cdhash` on every rebuild, so TCC sees each rebuild as a brand-new app and re-asks for permission every time.

`scripts/setup-codesign.sh` creates a self-signed certificate (`WindowPeek Local Codesign`) once, stores it in `~/.windowpeek-codesign/`, and imports it into your login keychain. Subsequent rebuilds reuse the same certificate, so the cert subject in the signature stays stable, and TCC remembers your grant across rebuilds.

The cert is untrusted by the system (`CSSMERR_TP_NOT_TRUSTED`) but `codesign` accepts it anyway and produces signatures that satisfy the binary's Designated Requirement. Distribute outside your machine? You'll need a real Developer ID. For local use this is fine.

## Hotkeys

| Combo | Action |
|---|---|
| `⌃⌥P` | Toggle preview visibility (stops/starts the capture stream) |
| `⌃⌥W` | Capture the largest visible window of the frontmost app |

Hotkeys are registered globally via Carbon's `RegisterEventHotKey` (no third-party deps).

## Notifications

macOS suppresses notification banners while any `SCStream` is running — a privacy feature so notifications don't leak into screen recordings. The toggle is in **System Settings → Notifications → Allow notifications: When mirroring or sharing the display**, internally stored as `dndMirrored` inside `~/Library/Preferences/com.apple.ncprefs.plist`.

WindowPeek manages this for you:
- On launch, reads the current value, saves it as a backup, sets `dndMirrored = false`, and bounces `usernoted`.
- On `applicationWillTerminate`, restores the saved value (only if `dndMirrored` is still `false` — if you toggled it manually while WindowPeek was running, your manual change is preserved).
- Crash-safe: if WindowPeek is force-killed without running its terminate handler, the next launch detects the inconsistent state and recovers.

You'll still see the orange recording indicator in the menu bar — that part is unavoidable.

## Right-click menu

The preview's right-click menu has:

- **Pick Window…** — open the picker
- **Clear Selection** — stop capture, hide preview, forget the saved selection
- **Pause Capture** / **Resume Capture** — stop/start the stream without hiding the preview
- **Hide Preview** — same as `⌃⌥P`
- **Frame Rate ›** — 30 fps … 1 frame / 10 s, with a checkmark on the current choice
- **Quit WindowPeek**

## Architecture

Single-target macOS app. Three concerns, one file each:

- **Capture** — `WindowPeek/Capture/` — `SCStream` wrapper, `IOSurface`-based zero-copy frame delivery, live FPS update via `updateConfiguration`, and re-bind via bundle ID + title prefix when the source window goes away.
- **Overlay UI** — `WindowPeek/UI/` — borderless `NSPanel` floating across all Spaces, `CALayer`-backed preview view with hover dwell timer and corner-resize hit zones, SwiftUI window picker.
- **Targeting** — `WindowPeek/Models/`, `WindowPeek/Hotkeys/`, `WindowPeek/Permissions/`, `WindowPeek/Menu/` — selection persistence, Carbon hotkey registration, the `dndMirrored` flip, and the menu-bar status item.

For deeper detail (file map, key patterns, common modification scenarios), see [CLAUDE.md](CLAUDE.md).

## Development

```bash
# Regenerate Xcode project after editing project.yml
xcodegen generate

# Open in Xcode
open WindowPeek.xcodeproj

# Or build + run from CLI
xcodebuild -project WindowPeek.xcodeproj -scheme WindowPeek build
killall WindowPeek 2>/dev/null
open ~/Library/Developer/Xcode/DerivedData/WindowPeek-*/Build/Products/Debug/WindowPeek.app
```

The Xcode project is **not** checked in — `project.yml` is the source of truth and `xcodegen` regenerates it on demand.

## License

MIT
