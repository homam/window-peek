import AppKit

@MainActor
protocol PreviewInteractionDelegate: AnyObject {
    func previewClicked()
    func previewHoverChanged(_ hovered: Bool)
    func previewBeginResize(corner: ResizeCorner)
    func previewResizeDelta(dxScreen: CGFloat, dyScreen: CGFloat)
    func previewEndResize()
}

enum ResizeCorner {
    case bottomLeft, bottomRight, topLeft, topRight
}

final class PreviewLayerView: NSView {
    weak var interactionDelegate: PreviewInteractionDelegate?

    private let imageLayer = CALayer()
    private var trackingArea: NSTrackingArea?
    private var mouseDownLocation: NSPoint?
    private var mouseDownScreen: NSPoint?
    private var resizingCorner: ResizeCorner?
    private var hoverDebounce: DispatchWorkItem?
    private let cornerHitSize: CGFloat = 18

    override var isFlipped: Bool { false }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer = CALayer()
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.cornerRadius = 12
        layer?.masksToBounds = true
        layer?.borderColor = NSColor.white.withAlphaComponent(0.15).cgColor
        layer?.borderWidth = 1.0

        imageLayer.contentsGravity = .resizeAspectFill
        imageLayer.backgroundColor = NSColor.black.cgColor
        layer?.addSublayer(imageLayer)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.frame = bounds
        CATransaction.commit()
    }

    func setSurface(_ surface: IOSurface) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.contents = surface
        CATransaction.commit()
    }

    func setPlaceholder() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.contents = nil
        CATransaction.commit()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = trackingArea { removeTrackingArea(t) }
        let t = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(t)
        trackingArea = t
    }

    // MARK: - Hover (dwell-based: timer restarts on movement)

    private static let hoverDwell: TimeInterval = 0.55
    private static let hoverExitDelay: TimeInterval = 0.20

    override func mouseEntered(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        rescheduleHoverIn(at: p)
    }

    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        // Update cursor for corners
        if cornerAt(p) != nil {
            NSCursor.crosshair.set()
        } else {
            NSCursor.arrow.set()
        }
        // Restart the dwell timer on every movement so you have to actually pause.
        rescheduleHoverIn(at: p)
    }

    override func mouseExited(with event: NSEvent) {
        cancelPendingHover()
        scheduleHoverOut()
    }

    private func rescheduleHoverIn(at point: NSPoint) {
        // Don't schedule expand if cursor is in a corner (resize zone) or mouse is down.
        cancelPendingHover()
        guard cornerAt(point) == nil, mouseDownLocation == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.interactionDelegate?.previewHoverChanged(true)
        }
        hoverDebounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.hoverDwell, execute: work)
    }

    private func cancelPendingHover() {
        hoverDebounce?.cancel()
        hoverDebounce = nil
    }

    private func scheduleHoverOut() {
        let work = DispatchWorkItem { [weak self] in
            self?.interactionDelegate?.previewHoverChanged(false)
        }
        hoverDebounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.hoverExitDelay, execute: work)
    }

    // MARK: - Corner detection

    private func cornerAt(_ p: NSPoint) -> ResizeCorner? {
        let s = cornerHitSize
        let inLeft = p.x <= bounds.minX + s
        let inRight = p.x >= bounds.maxX - s
        let inBottom = p.y <= bounds.minY + s
        let inTop = p.y >= bounds.maxY - s
        if inLeft && inBottom { return .bottomLeft }
        if inRight && inBottom { return .bottomRight }
        if inLeft && inTop { return .topLeft }
        if inRight && inTop { return .topRight }
        return nil
    }

    // MARK: - Mouse / drag / resize

    override var mouseDownCanMoveWindow: Bool {
        // Don't let NSPanel auto-drag the window when we may be resizing.
        // We handle drag manually in mouseDown/mouseDragged for non-corner clicks.
        return false
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        mouseDownLocation = event.locationInWindow
        mouseDownScreen = NSEvent.mouseLocation
        cancelPendingHover()
        if let corner = cornerAt(p) {
            resizingCorner = corner
            interactionDelegate?.previewBeginResize(corner: corner)
        } else {
            resizingCorner = nil
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let downScreen = mouseDownScreen else { return }
        let now = NSEvent.mouseLocation
        let dx = now.x - downScreen.x
        let dy = now.y - downScreen.y
        if resizingCorner != nil {
            interactionDelegate?.previewResizeDelta(dxScreen: dx, dyScreen: dy)
        } else {
            // Move the window manually (we disabled mouseDownCanMoveWindow).
            guard let win = window else { return }
            let origin = win.frame.origin
            win.setFrameOrigin(NSPoint(x: origin.x + dx, y: origin.y + dy))
            mouseDownScreen = now
        }
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            mouseDownLocation = nil
            mouseDownScreen = nil
            resizingCorner = nil
        }
        if resizingCorner != nil {
            interactionDelegate?.previewEndResize()
            return
        }
        guard let start = mouseDownLocation else { return }
        let dx = event.locationInWindow.x - start.x
        let dy = event.locationInWindow.y - start.y
        let dist = (dx * dx + dy * dy).squareRoot()
        if dist < 4 {
            interactionDelegate?.previewClicked()
        }
    }
}
