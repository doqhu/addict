import AppKit

@MainActor
protocol CapturePicking: AnyObject {
    func close()
}

@MainActor
final class CaptureOverlay: NSPanel, CapturePicking {
    private let select: (CGRect?) -> Void

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    static func show(select: @escaping @MainActor (CaptureRegion?) -> Void) -> (any CapturePicking)? {
        let pointer = NSEvent.mouseLocation
        // `contains` excludes a frame's top and right edges, where the pointer can rest.
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(pointer, $0.frame, false) })
                ?? NSScreen.screens.first(where: { $0.frame.insetBy(dx: -1, dy: -1).contains(pointer) }),
              let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return nil
        }
        let frame = screen.frame
        let scale = screen.backingScaleFactor
        let overlay = CaptureOverlay(frame: frame) { rect in
            select(rect.map {
                CaptureRegion(displayID: number.uint32Value, displayFrame: frame, scale: scale, rect: $0)
            })
        }
        overlay.orderFrontRegardless()
        overlay.makeKey()
        return overlay
    }

    init(frame: CGRect, select: @escaping (CGRect?) -> Void) {
        self.select = select
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        contentView = RectanglePicker { [weak self] rect in
            guard let self else { return }
            select(rect.map { convertToScreen($0) })
        }
        setFrame(frame, display: false)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.keyCode == 53 {
            select(nil)
            return
        }
        super.sendEvent(event)
    }
}

private final class RectanglePicker: NSView {
    private let select: (CGRect?) -> Void
    private var start: CGPoint?
    private var selection = CGRect.zero

    init(select: @escaping (CGRect?) -> Void) {
        self.select = select
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { nil }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        start = convert(event.locationInWindow, from: nil)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        let point = convert(event.locationInWindow, from: nil)
        selection = CGRect(x: min(start.x, point.x), y: min(start.y, point.y),
                           width: abs(point.x - start.x), height: abs(point.y - start.y)).intersection(bounds)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        mouseDragged(with: event)
        select(selection.isEmpty ? nil : convert(selection, to: nil))
    }

    override func draw(_ dirtyRect: NSRect) {
        let dim = NSBezierPath(rect: bounds)
        dim.windingRule = .evenOdd
        if !selection.isEmpty { dim.appendRect(selection) }
        NSColor.black.withAlphaComponent(0.20).setFill()
        dim.fill()
        if !selection.isEmpty {
            NSColor.white.setStroke()
            NSBezierPath.stroke(selection)
        }
    }
}
