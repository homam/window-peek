import AppKit

final class OverlayPanel: NSPanel {
    static let defaultBaseWidth: CGFloat = 320
    static let minWidth: CGFloat = 160
    static let maxWidth: CGFloat = 1600
    static let expandMultiplier: CGFloat = 2.5
    static let cornerInset: CGFloat = 16

    let previewView = PreviewLayerView()
    private var sourceAspect: CGFloat = 16.0 / 9.0
    private var baseWidth: CGFloat
    private var isExpanded = false

    private var resizeStartFrame: NSRect = .zero
    private var resizeStartWidth: CGFloat = 0
    private var resizeCorner: ResizeCorner?

    init() {
        self.baseWidth = PanelFrameStore.loadWidth() ?? Self.defaultBaseWidth
        let initialSize = NSSize(width: baseWidth, height: baseWidth / sourceAspect)
        super.init(
            contentRect: NSRect(origin: .zero, size: initialSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .floating
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isMovableByWindowBackground = false
        becomesKeyOnlyIfNeeded = true
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        worksWhenModal = true

        contentView = previewView
        previewView.frame = NSRect(origin: .zero, size: initialSize)
        positionInBottomRight()
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func setSourceAspect(_ size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        let newAspect = size.width / size.height
        guard abs(newAspect - sourceAspect) > 0.01 else { return }
        sourceAspect = newAspect
        applySize(width: isExpanded ? baseWidth * Self.expandMultiplier : baseWidth, animated: true)
    }

    private func positionInBottomRight() {
        guard let screen = NSScreen.main else { return }
        let visible = screen.visibleFrame
        let size = NSSize(width: baseWidth, height: baseWidth / sourceAspect)
        if let saved = PanelFrameStore.loadOrigin(),
           visible.intersects(NSRect(origin: saved, size: size)) {
            setFrame(NSRect(origin: saved, size: size), display: true)
            return
        }
        let origin = NSPoint(
            x: visible.maxX - size.width - Self.cornerInset,
            y: visible.minY + Self.cornerInset
        )
        setFrame(NSRect(origin: origin, size: size), display: true)
    }

    func setExpanded(_ expanded: Bool, animated: Bool = true) {
        guard expanded != isExpanded else { return }
        isExpanded = expanded
        let targetWidth = expanded ? baseWidth * Self.expandMultiplier : baseWidth
        applySize(width: targetWidth, animated: animated)
    }

    private func applySize(width: CGFloat, animated: Bool) {
        let w = max(Self.minWidth, min(Self.maxWidth, width))
        let h = w / sourceAspect
        let target = NSSize(width: w, height: h)

        // Anchor: keep the corner closest to a screen edge fixed.
        let current = frame
        let screen = NSScreen.main?.visibleFrame ?? current
        let anchorRight = abs(current.maxX - screen.maxX) < abs(current.minX - screen.minX)
        let anchorTop = abs(current.maxY - screen.maxY) < abs(current.minY - screen.minY)

        var newOrigin = current.origin
        if anchorRight { newOrigin.x = current.maxX - target.width }
        if anchorTop { newOrigin.y = current.maxY - target.height }

        let newFrame = NSRect(origin: newOrigin, size: target)
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                ctx.allowsImplicitAnimation = true
                animator().setFrame(newFrame, display: true)
            }
        } else {
            setFrame(newFrame, display: true)
        }
    }

    // MARK: - Corner resize

    func beginResize(corner: ResizeCorner) {
        resizeCorner = corner
        resizeStartFrame = frame
        resizeStartWidth = isExpanded ? frame.width : baseWidth
    }

    func applyResizeDelta(dx: CGFloat, dy: CGFloat) {
        guard let corner = resizeCorner else { return }
        // Compute width change based on which corner is being dragged.
        // Screen coords: x grows right, y grows up.
        var widthDelta: CGFloat = 0
        switch corner {
        case .bottomRight: widthDelta = dx               // drag right = larger
        case .topRight:    widthDelta = max(dx, dy)      // drag up-right = larger
        case .bottomLeft:  widthDelta = -dx              // drag left = larger
        case .topLeft:     widthDelta = max(-dx, dy)
        }

        let proposedW = resizeStartWidth + widthDelta
        let w = max(Self.minWidth, min(Self.maxWidth, proposedW))
        let h = w / sourceAspect

        // Anchor the corner OPPOSITE the one being dragged.
        let s = resizeStartFrame
        var origin = s.origin
        switch corner {
        case .bottomRight:
            // Anchor: top-left. Keep maxY fixed.
            origin = NSPoint(x: s.minX, y: s.maxY - h)
        case .topRight:
            // Anchor: bottom-left.
            origin = NSPoint(x: s.minX, y: s.minY)
        case .bottomLeft:
            // Anchor: top-right. Keep maxY and maxX fixed.
            origin = NSPoint(x: s.maxX - w, y: s.maxY - h)
        case .topLeft:
            // Anchor: bottom-right. Keep minY and maxX fixed.
            origin = NSPoint(x: s.maxX - w, y: s.minY)
        }
        setFrame(NSRect(origin: origin, size: NSSize(width: w, height: h)), display: true)
    }

    func endResize() {
        resizeCorner = nil
        let newWidth = frame.width
        baseWidth = isExpanded ? newWidth / Self.expandMultiplier : newWidth
        baseWidth = max(Self.minWidth, min(Self.maxWidth, baseWidth))
        PanelFrameStore.saveWidth(baseWidth)
        PanelFrameStore.saveOrigin(frame.origin)
    }

    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        PanelFrameStore.saveOrigin(frame.origin)
    }
}
