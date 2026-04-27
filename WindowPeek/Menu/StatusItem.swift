import AppKit

@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let onPick: () -> Void
    private let onTogglePanel: () -> Void
    private let onClearSelection: () -> Void
    private let onQuit: () -> Void
    private let statusProvider: () -> String

    init(
        statusProvider: @escaping () -> String,
        onPick: @escaping () -> Void,
        onTogglePanel: @escaping () -> Void,
        onClearSelection: @escaping () -> Void,
        onQuit: @escaping () -> Void
    ) {
        self.statusProvider = statusProvider
        self.onPick = onPick
        self.onTogglePanel = onTogglePanel
        self.onClearSelection = onClearSelection
        self.onQuit = onQuit
        super.init()

        if let button = item.button {
            let symbols = [
                "rectangle.on.rectangle.fill",
                "rectangle.on.rectangle",
                "macwindow.on.rectangle",
                "viewfinder.rectangular",
            ]
            var image: NSImage?
            for name in symbols {
                if let img = NSImage(systemSymbolName: name, accessibilityDescription: "WindowPeek") {
                    image = img
                    break
                }
            }
            image?.isTemplate = true
            if let image = image {
                button.image = image
            } else {
                button.title = "WP"
            }
            button.toolTip = "WindowPeek"
        }

        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        rebuildMenu()
    }

    func refresh() { rebuildMenu() }

    private func rebuildMenu() {
        guard let menu = item.menu else { return }
        menu.removeAllItems()

        let status = NSMenuItem(title: statusProvider(), action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        menu.addItem(.separator())

        addAction(menu, title: "Pick Window…", action: #selector(pick), keyEquivalent: "p")
        addAction(menu, title: "Toggle Preview", action: #selector(toggle), keyEquivalent: "t")
        addAction(menu, title: "Clear Selection", action: #selector(clear), keyEquivalent: "")
        menu.addItem(.separator())
        addAction(menu, title: "Quit WindowPeek", action: #selector(quit), keyEquivalent: "q")
    }

    private func addAction(_ menu: NSMenu, title: String, action: Selector, keyEquivalent: String) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
        item.target = self
        menu.addItem(item)
    }

    func menuWillOpen(_ menu: NSMenu) { rebuildMenu() }

    @objc private func pick() { onPick() }
    @objc private func toggle() { onTogglePanel() }
    @objc private func clear() { onClearSelection() }
    @objc private func quit() { onQuit() }
}
