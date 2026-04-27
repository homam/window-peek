import Foundation

struct WindowSelection: Codable, Equatable {
    let bundleID: String
    let appName: String
    let titlePrefix: String
    let lastWindowID: UInt32

    static let storageKey = "WindowPeek.selection.v1"

    static func load() -> WindowSelection? {
        guard let data = UserDefaults.standard.data(forKey: storageKey) else { return nil }
        return try? JSONDecoder().decode(WindowSelection.self, from: data)
    }

    func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        UserDefaults.standard.set(data, forKey: Self.storageKey)
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: storageKey)
    }
}

struct PanelFrameStore {
    static let key = "WindowPeek.panelOrigin.v1"
    static let widthKey = "WindowPeek.panelWidth.v1"

    static func loadOrigin() -> CGPoint? {
        guard let dict = UserDefaults.standard.dictionary(forKey: key),
              let x = dict["x"] as? CGFloat,
              let y = dict["y"] as? CGFloat else { return nil }
        return CGPoint(x: x, y: y)
    }

    static func saveOrigin(_ p: CGPoint) {
        UserDefaults.standard.set(["x": p.x, "y": p.y], forKey: key)
    }

    static func loadWidth() -> CGFloat? {
        let v = UserDefaults.standard.double(forKey: widthKey)
        return v > 0 ? CGFloat(v) : nil
    }

    static func saveWidth(_ w: CGFloat) {
        UserDefaults.standard.set(Double(w), forKey: widthKey)
    }
}

struct FrameRateStore {
    static let key = "WindowPeek.fps.v1"
    static let defaultFPS: Double = 30.0
    static let options: [Double] = [30, 15, 5, 1, 0.5, 0.2, 0.1]

    static func load() -> Double {
        let v = UserDefaults.standard.double(forKey: key)
        return v > 0 ? v : defaultFPS
    }

    static func save(_ fps: Double) {
        UserDefaults.standard.set(fps, forKey: key)
    }

    static func label(for fps: Double) -> String {
        if fps >= 1 {
            return "\(Int(fps)) fps"
        }
        let seconds = 1.0 / fps
        if abs(seconds - seconds.rounded()) < 0.05 {
            return "1 frame / \(Int(seconds.rounded())) s"
        }
        return String(format: "1 frame / %.1f s", seconds)
    }
}
