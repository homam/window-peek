import AppKit
import ScreenCaptureKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, CaptureEngineDelegate, PreviewInteractionDelegate, NSMenuDelegate {
    private let panel = OverlayPanel()
    private let engine = CaptureEngine()
    private var pickerController: PickerWindowController!
    private var statusItem: StatusItemController!
    private var currentSelection: WindowSelection?
    private var rebindTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        engine.delegate = self
        panel.previewView.interactionDelegate = self
        panel.previewView.menu = buildContextMenu()

        pickerController = PickerWindowController { [weak self] window in
            Task { await self?.startCapture(of: window) }
        }
        statusItem = StatusItemController(
            statusProvider: { [weak self] in self?.statusLine() ?? "WindowPeek" },
            onPick: { [weak self] in self?.openPicker() },
            onTogglePanel: { [weak self] in self?.togglePanel() },
            onClearSelection: { [weak self] in self?.clearSelection() },
            onQuit: { NSApp.terminate(nil) }
        )

        // Restore last selection or wait for user to pick — never auto-prompt.
        if let saved = WindowSelection.load() {
            currentSelection = saved
            Task { await reconnect(saved) }
        }

        registerHotkeys()

        // Allow notifications even while we're capturing.
        NotificationPrefManager.enableNotificationsDuringMirroring()
    }

    private func registerHotkeys() {
        // ⌃⌥P — toggle preview
        HotkeyManager.shared.register(
            keyCode: HotkeyCodes.p,
            modifiers: HotkeyModifiers.control | HotkeyModifiers.option
        ) { [weak self] in
            self?.togglePanel()
        }
        // ⌃⌥W — capture frontmost window
        HotkeyManager.shared.register(
            keyCode: HotkeyCodes.w,
            modifiers: HotkeyModifiers.control | HotkeyModifiers.option
        ) { [weak self] in
            self?.captureFrontmostWindow()
        }
    }

    private func captureFrontmostWindow() {
        Task { @MainActor in
            guard let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return }
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                let candidates = content.windows.filter {
                    $0.owningApplication?.processID == frontPID
                        && !($0.title?.isEmpty ?? true)
                        && $0.frame.width > 100 && $0.frame.height > 100
                }
                // Prefer the largest visible window of the frontmost app.
                guard let win = candidates.max(by: { ($0.frame.width * $0.frame.height) < ($1.frame.width * $1.frame.height) }) else { return }
                await self.startCapture(of: win)
            } catch {
                NSLog("WindowPeek: captureFrontmost failed: \(error)")
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Synchronously stop the stream so the notification daemon stops seeing us as recording.
        let semaphore = DispatchSemaphore(value: 0)
        Task { @MainActor in
            await engine.stop()
            semaphore.signal()
        }
        _ = semaphore.wait(timeout: .now() + 1.0)
        // Restore the user's original notification-during-mirroring setting.
        NotificationPrefManager.restoreNotificationsDuringMirroring()
    }

    // MARK: - Status

    private func statusLine() -> String {
        guard let s = currentSelection else { return "No window selected" }
        let state = engine.currentWindow != nil ? "Mirroring" : "Paused"
        return "\(state): \(s.appName) — \(s.titlePrefix.prefix(40))"
    }

    // MARK: - Picker / selection

    @objc private func openPicker() { pickerController.show() }

    @objc private func clearSelection() {
        currentSelection = nil
        WindowSelection.clear()
        Task { await engine.stop() }
        panel.previewView.setPlaceholder()
        panel.orderOut(nil)
        statusItem.refresh()
    }

    @objc private func togglePanel() {
        if panel.isVisible {
            panel.orderOut(nil)
            // Stop the capture stream so macOS no longer flags us as "recording the screen"
            // (which suppresses notifications).
            Task { await engine.stop() }
            statusItem.refresh()
        } else {
            panel.orderFrontRegardless()
            if let s = currentSelection {
                Task { await reconnect(s) }
            }
        }
    }

    @objc private func togglePauseCapture() {
        if engine.currentWindow != nil {
            Task { await engine.stop() }
            panel.previewView.setPlaceholder()
            statusItem.refresh()
        } else if let s = currentSelection {
            Task { await reconnect(s) }
        }
    }

    @objc private func quitApp() { NSApp.terminate(nil) }

    private func buildContextMenu() -> NSMenu {
        let menu = NSMenu()
        menu.delegate = self
        let pick = NSMenuItem(title: "Pick Window…", action: #selector(openPicker), keyEquivalent: "")
        pick.target = self
        menu.addItem(pick)
        let clear = NSMenuItem(title: "Clear Selection", action: #selector(clearSelection), keyEquivalent: "")
        clear.target = self
        menu.addItem(clear)
        menu.addItem(.separator())
        let pause = NSMenuItem(title: "Pause Capture", action: #selector(togglePauseCapture), keyEquivalent: "")
        pause.target = self
        pause.identifier = NSUserInterfaceItemIdentifier("pauseCapture")
        menu.addItem(pause)
        let hide = NSMenuItem(title: "Hide Preview", action: #selector(togglePanel), keyEquivalent: "")
        hide.target = self
        menu.addItem(hide)

        let fpsItem = NSMenuItem(title: "Frame Rate", action: nil, keyEquivalent: "")
        fpsItem.identifier = NSUserInterfaceItemIdentifier("frameRate")
        let fpsSub = NSMenu()
        fpsSub.delegate = self
        fpsSub.identifier = NSUserInterfaceItemIdentifier("frameRateSub")
        for fps in FrameRateStore.options {
            let it = NSMenuItem(title: FrameRateStore.label(for: fps), action: #selector(setFrameRate(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = fps
            fpsSub.addItem(it)
        }
        fpsItem.submenu = fpsSub
        menu.addItem(fpsItem)

        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit WindowPeek", action: #selector(quitApp), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        return menu
    }

    @objc private func setFrameRate(_ sender: NSMenuItem) {
        guard let fps = sender.representedObject as? Double else { return }
        FrameRateStore.save(fps)
        // Restart capture with new FPS if currently running
        if let s = currentSelection, engine.currentWindow != nil {
            Task { await reconnect(s) }
        }
    }

    // MARK: - Capture lifecycle

    private func startCapture(of window: SCWindow) async {
        guard let selection = window.asSelection else { return }
        currentSelection = selection
        selection.save()
        panel.setSourceAspect(window.frame.size)
        do {
            try await engine.start(window: window, fps: FrameRateStore.load())
            panel.orderFrontRegardless()
            statusItem.refresh()
        } catch {
            NSLog("WindowPeek: failed to start capture: \(error)")
            statusItem.refresh()
        }
    }

    private func reconnect(_ selection: WindowSelection) async {
        do {
            let window = try await WindowResolver.resolve(selection)
            panel.setSourceAspect(window.frame.size)
            try await engine.start(window: window, fps: FrameRateStore.load())
            panel.orderFrontRegardless()
        } catch {
            NSLog("WindowPeek: reconnect failed: \(error). Will retry every 3s.")
            scheduleRebind()
        }
        statusItem.refresh()
    }

    private func scheduleRebind() {
        rebindTimer?.invalidate()
        rebindTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] timer in
            Task { @MainActor [weak self] in
                guard let self = self, let s = self.currentSelection else {
                    timer.invalidate()
                    return
                }
                if self.engine.currentWindow != nil { timer.invalidate(); return }
                do {
                    let window = try await WindowResolver.resolve(s)
                    self.panel.setSourceAspect(window.frame.size)
                    try await self.engine.start(window: window, fps: FrameRateStore.load())
                    self.panel.orderFrontRegardless()
                    timer.invalidate()
                    self.rebindTimer = nil
                    self.statusItem.refresh()
                } catch {
                    // keep trying
                }
            }
        }
    }

    // MARK: - CaptureEngineDelegate

    func captureEngine(_ engine: CaptureEngine, didProduceSurface surface: IOSurface, size: CGSize) {
        panel.previewView.setSurface(surface)
    }

    func captureEngineDidStop(_ engine: CaptureEngine, error: Error?) {
        if let e = error { NSLog("WindowPeek: stream stopped: \(e)") }
        scheduleRebind()
    }

    // MARK: - PreviewInteractionDelegate

    func previewClicked() {
        guard let s = currentSelection,
              let pid = engine.currentWindow?.owningApplication?.processID else {
            // Fall back: just activate by bundleID
            if let s = currentSelection,
               let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: s.bundleID) {
                let cfg = NSWorkspace.OpenConfiguration()
                cfg.activates = true
                NSWorkspace.shared.openApplication(at: url, configuration: cfg)
            }
            return
        }
        WindowRaiser.raise(pid: pid, titlePrefix: s.titlePrefix)
    }

    private static let hoverBoostFPS: Double = 30

    func previewHoverChanged(_ hovered: Bool) {
        panel.setExpanded(hovered)
        let baseFPS = FrameRateStore.load()
        let target = hovered ? max(baseFPS, Self.hoverBoostFPS) : baseFPS
        Task { await engine.setFPS(target) }
    }

    func previewBeginResize(corner: ResizeCorner) {
        panel.beginResize(corner: corner)
    }

    func previewResizeDelta(dxScreen: CGFloat, dyScreen: CGFloat) {
        panel.applyResizeDelta(dx: dxScreen, dy: dyScreen)
    }

    func previewEndResize() {
        panel.endResize()
    }

    // MARK: - NSMenuDelegate

    nonisolated func menuNeedsUpdate(_ menu: NSMenu) {
        MainActor.assumeIsolated {
            if let item = menu.items.first(where: { $0.identifier?.rawValue == "pauseCapture" }) {
                item.title = engine.currentWindow != nil ? "Pause Capture" : "Resume Capture"
            }
            if menu.identifier?.rawValue == "frameRateSub" {
                let current = FrameRateStore.load()
                for it in menu.items {
                    if let fps = it.representedObject as? Double {
                        it.state = abs(fps - current) < 0.001 ? .on : .off
                    }
                }
            }
        }
    }
}
