import AppKit
import SwiftUI
import ScreenCaptureKit

@MainActor
final class PickerWindowController {
    private var window: NSWindow?
    private let onPick: (SCWindow) -> Void

    init(onPick: @escaping (SCWindow) -> Void) {
        self.onPick = onPick
    }

    func show() {
        if let w = window {
            w.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let view = PickerView { [weak self] window in
            self?.onPick(window)
            self?.close()
        }
        let host = NSHostingController(rootView: view)
        let w = NSWindow(contentViewController: host)
        w.title = "Pick a Window"
        w.styleMask = [.titled, .closable, .resizable]
        w.setContentSize(NSSize(width: 460, height: 540))
        w.center()
        w.isReleasedWhenClosed = false
        window = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    func close() {
        window?.close()
    }
}

private struct PickerView: View {
    let onPick: (SCWindow) -> Void
    @State private var groups: [(app: String, bundleID: String, windows: [SCWindow])] = []
    @State private var loading = true
    @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Pick a window to mirror")
                    .font(.headline)
                Spacer()
                Button("Refresh") { Task { await reload() } }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            Divider()
            if loading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error = error {
                VStack(spacing: 8) {
                    Text("Failed to load windows").font(.title3)
                    Text(error).font(.caption).foregroundColor(.secondary)
                    Button("Retry") { Task { await reload() } }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(groups, id: \.bundleID) { group in
                        Section(header: Text(group.app)) {
                            ForEach(group.windows, id: \.windowID) { w in
                                Button(action: { onPick(w) }) {
                                    HStack {
                                        if let icon = appIcon(for: group.bundleID) {
                                            Image(nsImage: icon).resizable().frame(width: 18, height: 18)
                                        }
                                        Text(w.title ?? "(untitled)")
                                            .lineLimit(1)
                                        Spacer()
                                        Text(sizeString(w.frame.size))
                                            .font(.caption2)
                                            .foregroundColor(.secondary)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
        .frame(minWidth: 420, minHeight: 480)
        .task { await reload() }
    }

    private func reload() async {
        loading = true
        error = nil
        do {
            let windows = try await WindowResolver.allShareableWindows()
            var byApp: [String: (app: String, bundleID: String, windows: [SCWindow])] = [:]
            for w in windows {
                guard let app = w.owningApplication else { continue }
                let key = app.bundleIdentifier
                var entry = byApp[key] ?? (app: app.applicationName, bundleID: key, windows: [])
                entry.windows.append(w)
                byApp[key] = entry
            }
            groups = byApp.values.sorted { $0.app < $1.app }
            loading = false
        } catch {
            self.error = String(describing: error)
            loading = false
        }
    }

    private func appIcon(for bundleID: String) -> NSImage? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }

    private func sizeString(_ s: CGSize) -> String {
        "\(Int(s.width))×\(Int(s.height))"
    }
}
