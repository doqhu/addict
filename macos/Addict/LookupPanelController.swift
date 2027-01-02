import AddictBridge
import AppKit
import SwiftUI

@MainActor
private final class LookupPanel: NSPanel {
    var dismiss: (() -> Void)?
    var navigate: ((Bool) -> Bool)?
    var settings: (() -> Void)?
    var defaultAction: ((_ repeatEvent: Bool) -> Bool)?
    var swipeEnabled: () -> Bool = { NSEvent.isSwipeTrackingFromScrollEventsEnabled }
    var swipeInverted: (NSEvent) -> Bool = { $0.isDirectionInvertedFromDevice }

    private var swipeDistance: CGFloat = 0
    private var handledSwipe = false

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown {
            // The field editor ordinarily handles Esc itself.
            if event.keyCode == 53 {
                dismiss?()
                return
            }
            let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
            if modifiers.isEmpty, [36, 76].contains(event.keyCode), defaultAction?(event.isARepeat) == true {
                return
            }
            if modifiers == .command {
                switch Self.commandKey(event) {
                case "[", "]":
                    if !event.isARepeat { _ = navigate?(Self.commandKey(event) == "]") }
                    return
                case ",":
                    if !event.isARepeat { settings?() }
                    return
                default: break
                }
            }
        }
        if event.type == .swipe {
            swipe(with: event)
            return
        }
        if event.type == .otherMouseDown, [3, 4].contains(event.buttonNumber) {
            otherMouseDown(with: event)
            return
        }
        if event.type == .scrollWheel, trackHistorySwipe(event) { return }
        super.sendEvent(event)
    }

    /// The key of a ⌘ shortcut. Layouts such as Russian report their own letter
    /// for the bracket and comma keys, so those fall back to the key position.
    static func commandKey(_ event: NSEvent) -> String? {
        for text in [event.charactersIgnoringModifiers, event.characters] {
            if let text, ["[", "]", ","].contains(text) { return text }
        }
        guard let text = event.charactersIgnoringModifiers,
              !text.unicodeScalars.allSatisfy(\.isASCII) else { return nil }
        switch event.keyCode {
        case 0x21: return "["
        case 0x1E: return "]"
        case 0x2B: return ","
        default: return nil
        }
    }

    override func swipe(with event: NSEvent) {
        // A positive deltaX is a swipe to the right, which goes back as in Safari.
        if swipeEnabled(), event.deltaX != 0, navigate?(event.deltaX < 0) == true {
            return
        }
        super.swipe(with: event)
    }

    override func otherMouseDown(with event: NSEvent) {
        switch event.buttonNumber {
        case 3: _ = navigate?(false)
        case 4: _ = navigate?(true)
        default: super.otherMouseDown(with: event)
        }
    }

    private func trackHistorySwipe(_ event: NSEvent) -> Bool {
        guard swipeEnabled(), event.hasPreciseScrollingDeltas, event.momentumPhase.isEmpty,
              !event.phase.isEmpty else { return false }
        if event.phase.contains(.began) {
            swipeDistance = 0
            handledSwipe = false
        }
        if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
            // The scroll view saw the start of this gesture, so it also gets its end.
            swipeDistance = 0
            handledSwipe = false
            return false
        }
        if handledSwipe { return true }
        guard abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) else {
            swipeDistance = 0
            return false
        }
        swipeDistance += fingerMotion(event.scrollingDeltaX, event: event)
        if abs(swipeDistance) >= 40 {
            handledSwipe = navigate?(swipeDistance < 0) == true
        }
        return handledSwipe
    }

    /// Positive when the fingers move right, whatever the Natural scrolling
    /// setting. Fingers moving right go back, as in Safari.
    private func fingerMotion(_ delta: CGFloat, event: NSEvent) -> CGFloat {
        swipeInverted(event) ? delta : -delta
    }
}

@MainActor
final class LookupPanelController: NSObject, NSTextFieldDelegate, NSWindowDelegate {
    private let dispatch: (LookupEvent) -> Void
    private let panel = LookupPanel(
        contentRect: NSRect(x: 0, y: 0, width: 800, height: 680),
        styleMask: [.titled, .closable, .resizable, .nonactivatingPanel],
        backing: .buffered,
        defer: false
    )
    var window: NSPanel { panel }

    let field = NSTextField(string: "")
    private let back = LookupHeaderButton(joined: true)
    private let forward = LookupHeaderButton(joined: true)
    let language = NSSegmentedControl()
    private let capture = LookupHeaderButton()
    private let source = NSTextField(labelWithString: "")
    private let status = NSTextField(labelWithString: "")
    private let fieldFrame = LookupFieldFrame()
    private let meta = NSStackView()
    private let controls = NSStackView()
    private let result: NSHostingView<LookupResultView>
    private var renderState: LookupResultState?
    /// Closed by `hide()`. The result then keeps what it showed until the next `show()`, so that the layout of
    /// a new one does not hold up the reading of the selection.
    private var resting = false
    private var header: LookupHeaderState?
    private var readingOptions: [ReadingOption] = []
    private var fieldRevision: UInt64 = 0
    private var fieldPlaceholder: String?
    private var firstResponderObservation: NSKeyValueObservation?
    private var replacingField = false

    init(
        restart: @escaping () -> Void = {},
        openSettings: (() -> Void)? = nil,
        swipeEnabled: @escaping () -> Bool = { NSEvent.isSwipeTrackingFromScrollEventsEnabled },
        swipeInverted: @escaping (NSEvent) -> Bool = { $0.isDirectionInvertedFromDevice },
        dispatch: @escaping (LookupEvent) -> Void
    ) {
        self.dispatch = dispatch
        result = NSHostingView(rootView: LookupResultView(state: nil, dispatch: dispatch, restart: restart))
        super.init()
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentMinSize = NSSize(width: 360, height: 220)
        panel.titlebarAppearsTransparent = true
        panel.backgroundColor = LookupPalette.head
        panel.delegate = self
        panel.dismiss = { [weak self] in self?.dispatch(.dismissPressed) }
        panel.defaultAction = { [weak self] repeatEvent in
            guard let self, !fieldIsFirstResponder, renderState?.fatal == nil, let explainer,
                  explainer != .captureRestart else { return false }
            if !repeatEvent { result.rootView.performPermissionAction() }
            return true
        }
        panel.navigate = { [weak self] in self?.navigate(forward: $0) ?? false }
        panel.swipeEnabled = swipeEnabled
        panel.swipeInverted = swipeInverted
        panel.settings = { [weak self] in
            guard let self, renderState?.fatal == nil else { return }
            if let openSettings { openSettings() } else { dispatch(.settingsOpened) }
        }

        configureControls()
        configureContent()
        // The change arrives before AppKit attaches the field editor to the field,
        // so the check waits one turn of the main queue.
        firstResponderObservation = panel.observe(\.firstResponder) { [weak self] _, _ in
            DispatchQueue.main.async { self?.updateFieldFocus() }
        }
        panel.initialFirstResponder = field
        panel.center()
    }

    private func configureControls() {
        field.delegate = self
        field.target = self
        field.action = #selector(submitField)
        field.font = .systemFont(ofSize: 13)
        field.textColor = LookupPalette.fg
        field.isBezeled = false
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.translatesAutoresizingMaskIntoConstraints = false
        fieldFrame.addSubview(field)
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: fieldFrame.leadingAnchor, constant: 6),
            field.trailingAnchor.constraint(equalTo: fieldFrame.trailingAnchor, constant: -6),
            field.centerYAnchor.constraint(equalTo: fieldFrame.centerYAnchor),
            fieldFrame.widthAnchor.constraint(greaterThanOrEqualToConstant: 80),
            fieldFrame.heightAnchor.constraint(equalToConstant: LookupHeader.height),
        ])

        for (button, glyph, action) in [(back, "‹", #selector(goBack)), (forward, "›", #selector(goForward))] {
            button.target = self
            button.action = action
            button.updateTitle(glyph, enabled: false, size: 17)
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: 32).isActive = true
        }
        let history = LookupHistoryButtons()
        history.addArrangedSubview(back)
        history.addArrangedSubview(forward)
        history.spacing = 0
        // The cell holds target and action, so replace it before setting them.
        language.cell = LookupLanguageCell()
        language.target = self
        language.action = #selector(changeLanguage)
        language.trackingMode = .selectOne
        language.segmentStyle = .rounded
        language.segmentDistribution = .fillEqually
        // Its alignment insets make the frame taller than this; the cell draws the header's height.
        language.heightAnchor.constraint(equalToConstant: LookupHeader.height).isActive = true
        capture.target = self
        capture.action = #selector(capturePressed)
        for view in [history, fieldFrame, language, capture] {
            controls.addArrangedSubview(view)
            if view !== fieldFrame {
                view.setContentHuggingPriority(.defaultHigh, for: .horizontal)
                view.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
            }
        }
        controls.spacing = 8
    }

    private func configureContent() {
        meta.alignment = .firstBaseline
        meta.distribution = .equalSpacing
        meta.spacing = 8
        for label in [source, status] {
            label.font = .systemFont(ofSize: 11)
            label.textColor = LookupPalette.muted
            label.lineBreakMode = .byTruncatingTail
            meta.addArrangedSubview(label)
        }

        let content = LookupPanelBackground()
        let stack = NSStackView(views: [meta, controls, result])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.setCustomSpacing(12, after: controls)
        stack.translatesAutoresizingMaskIntoConstraints = false
        result.sizingOptions = []
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 10),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16),
            meta.widthAnchor.constraint(equalTo: stack.widthAnchor),
            controls.widthAnchor.constraint(equalTo: stack.widthAnchor),
            result.widthAnchor.constraint(equalTo: stack.widthAnchor),
            result.heightAnchor.constraint(greaterThanOrEqualToConstant: 0),
        ])
        panel.contentView = content
        let order: [NSView] = [back, forward, field, language, capture, result]
        for (view, next) in zip(order, order.dropFirst() + order.prefix(1)) {
            view.nextKeyView = next
        }
    }

    func apply(_ snapshot: LookupSnapshot, announceBanner: Bool = true) {
        if snapshot.fieldRevision > fieldRevision {
            fieldRevision = snapshot.fieldRevision
            replacingField = true
            let editor = field.currentEditor()
            field.stringValue = snapshot.fieldText
            editor?.string = snapshot.fieldText
            editor?.selectedRange = NSRange(location: snapshot.fieldText.utf16.count, length: 0)
            replacingField = false
        }
        if fieldPlaceholder != snapshot.fieldPlaceholder {
            fieldPlaceholder = snapshot.fieldPlaceholder
            field.placeholderAttributedString = NSAttributedString(
                string: snapshot.fieldPlaceholder, attributes: [.foregroundColor: LookupPalette.muted]
            )
            field.setAccessibilityLabel(snapshot.fieldPlaceholder)
            field.cell?.setAccessibilityLabel(snapshot.fieldPlaceholder)
        }
        if source.stringValue != snapshot.source { source.stringValue = snapshot.source }
        if status.stringValue != snapshot.status { status.stringValue = snapshot.status }
        applyHeader(snapshot)

        let state = LookupResultState(snapshot)
        if state != renderState {
            let previous = renderState
            renderState = state
            if !resting { result.rootView.state = state }
            if (previous?.fatal == nil) != (state.fatal == nil) {
                let isFatal = state.fatal != nil
                meta.isHidden = isFatal
                controls.isHidden = isFatal
                panel.initialFirstResponder = isFatal ? result : field
                if panel.isKeyWindow {
                    panel.makeFirstResponder(isFatal ? result : field)
                }
            }
            if announceBanner, panel.isVisible, explainer == nil, let banner = state.banner, previous?.banner != banner {
                announce(banner)
            }
        }
    }

    private func applyHeader(_ snapshot: LookupSnapshot) {
        // The switch may hold a click that the controller did not accept.
        let selected = snapshot.readingOptions.firstIndex { $0.language == snapshot.settings.reading } ?? -1
        let header = LookupHeaderState(snapshot)
        guard header != self.header || language.selectedSegment != selected else { return }
        self.header = header
        if panel.title != snapshot.panelLabels.title { panel.title = snapshot.panelLabels.title }
        back.updateTitle("‹", enabled: snapshot.canBack, size: 17)
        forward.updateTitle("›", enabled: snapshot.canForward, size: 17)
        back.toolTip = snapshot.backTooltip
        back.updateAccessibilityLabel(snapshot.backTooltip)
        forward.toolTip = snapshot.forwardTooltip
        forward.updateAccessibilityLabel(snapshot.forwardTooltip)
        capture.updateTitle(snapshot.panelLabels.capture, enabled: snapshot.captureSensitive)
        capture.updateAccessibilityLabel(snapshot.panelLabels.capture)
        applyReading(snapshot)
    }

    private func applyReading(_ snapshot: LookupSnapshot) {
        if readingOptions != snapshot.readingOptions {
            readingOptions = snapshot.readingOptions
            language.segmentCount = readingOptions.count
            for (index, option) in readingOptions.enumerated() {
                language.setLabel(option.label, forSegment: index)
                language.setToolTip(option.name, forSegment: index)
            }
        }
        let selected = readingOptions.firstIndex { $0.language == snapshot.settings.reading }
        if language.selectedSegment != (selected ?? -1) {
            language.selectedSegment = selected ?? -1
        }
        language.toolTip = snapshot.panelLabels.reading
        language.setAccessibilityLabel(snapshot.panelLabels.reading)
        language.cell?.setAccessibilityLabel(snapshot.panelLabels.reading)
        let selectedName = selected.map { readingOptions[$0].name }
        language.setAccessibilityValue(selectedName)
        language.cell?.setAccessibilityValue(selectedName)
    }

    private func announce(_ banner: PanelBanner) {
        announce([banner.text, banner.detail].compactMap { $0 }.joined(separator: " "))
    }

    private func announce(_ text: String) {
        NSAccessibility.post(element: panel, notification: .announcementRequested, userInfo: [
            .announcement: text,
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }

    var explainer: Explainer? { result.rootView.explainer }

    func setExplainer(
        _ explainer: Explainer?, readShortcut: String? = nil,
        perform: @escaping () -> Void = {}, lookUpCopiedText: @escaping () -> Void = {}
    ) {
        var view = result.rootView
        guard view.explainer != explainer || view.readShortcut != readShortcut else { return }
        let previous = view.explainer
        view.explainer = explainer
        view.readShortcut = readShortcut
        view.performPermissionAction = perform
        view.lookUpCopiedText = lookUpCopiedText
        result.rootView = view
        if explainer == .captureRestart, previous != .captureRestart, panel.isVisible, renderState?.fatal == nil {
            announce(Explainer.captureRestart.heading())
        }
    }

    func show(focusCapture: Bool = false) {
        let wasVisible = panel.isVisible
        let wasKey = panel.isKeyWindow
        if wasVisible {
            panel.orderFrontRegardless()
        } else {
            showFirstFrame(focusField: renderState?.fatal == nil && !(focusCapture && capture.isEnabled))
        }
        panel.makeKey()
        if renderState?.fatal != nil {
            panel.makeFirstResponder(result)
        } else if focusCapture && capture.isEnabled {
            panel.makeFirstResponder(capture)
        } else if !wasKey {
            panel.makeFirstResponder(field)
        }
        updateFieldFocus()
        if !wasVisible, renderState?.fatal == nil {
            if explainer == .captureRestart {
                announce(Explainer.captureRestart.heading())
            } else if explainer == nil, let banner = renderState?.banner {
                announce(banner)
            }
        }
    }

    /// Brings the closed panel to the screen with the field and the sentence. A hidden window puts its
    /// layout off until it is ordered in, so the card, the slow part of a new result, and the work of
    /// becoming key follow in the next frame.
    private func showFirstFrame(focusField: Bool) {
        resting = false
        var view = result.rootView
        // A panel that is opened again with the same text keeps its card, its open parts and its place.
        let shown = view.state
        if shown?.textNumber != renderState?.textNumber || shown?.articleId != renderState?.articleId {
            view.staleCard = shown
            view.showsCard = false
        } else {
            view.showsCard = true
        }
        view.state = renderState
        result.rootView = view
        if focusField {
            // `show()` focuses the field next. This frame already looks like it.
            field.currentEditor()?.selectAll(nil)
            fieldFrame.editing = true
        }
        panel.orderFrontRegardless()
        panel.displayIfNeeded()
        CATransaction.flush()
        if !view.showsCard {
            view.showsCard = true
            view.staleCard = nil
            result.rootView = view
        }
    }

    func hide() {
        panel.orderOut(nil)
        resting = true
        setExplainer(nil)
        dispatch(.panelClosed)
        // The next text needs the card out of sight, and now nobody waits for that.
        DispatchQueue.main.async { [weak self] in
            guard let self, resting else { return }
            result.rootView.showsCard = false
            panel.contentView?.layoutSubtreeIfNeeded()
        }
    }

    /// Hides the floating panel so a normal window (Settings, About, first run) or a macOS
    /// permission dialog is not covered by it. A fatal panel stays: it holds the only Restart.
    func hideIfVisible() {
        guard panel.isVisible, renderState?.fatal == nil else { return }
        hide()
    }

    /// Whether the field draws its focus ring and halo.
    var fieldShowsFocus: Bool { fieldFrame.editing }

    /// Whether the card with the answer and the article can be seen.
    var showsCard: Bool { result.rootView.showsCard }

    private var fieldIsFirstResponder: Bool {
        let responder = panel.firstResponder
        return responder === field || (responder as? NSText)?.delegate === field
    }

    /// The field has focus from the moment it is first responder, before any keystroke.
    private func updateFieldFocus() {
        fieldFrame.editing = panel.isKeyWindow && fieldIsFirstResponder
    }

    func windowDidBecomeKey(_ notification: Notification) { updateFieldFocus() }
    func windowDidResignKey(_ notification: Notification) { updateFieldFocus() }
    func controlTextDidBeginEditing(_ notification: Notification) { updateFieldFocus() }
    func controlTextDidEndEditing(_ notification: Notification) { updateFieldFocus() }

    func controlTextDidChange(_ notification: Notification) {
        guard !replacingField else { return }
        setExplainer(nil)
        dispatch(.fieldEdited(text: field.stringValue, replaced: false, source: nil))
    }

    @objc private func submitField() { dispatch(.fieldSubmitted) }
    @objc private func goBack() { navigate(forward: false) }
    @objc private func goForward() { navigate(forward: true) }
    @objc private func capturePressed() { dispatch(.capturePressed(activationToken: nil)) }

    @objc private func changeLanguage() {
        let index = language.selectedSegment
        guard readingOptions.indices.contains(index) else { return }
        dispatch(.readingChosen(language: readingOptions[index].language))
    }

    @discardableResult
    private func navigate(forward goingForward: Bool) -> Bool {
        guard renderState?.fatal == nil, (goingForward ? forward : back).isEnabled else { return false }
        dispatch(goingForward ? .forward : .back)
        return true
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        dispatch(.dismissPressed)
        return false
    }
}

/// What the buttons and the language switch show. Most snapshots leave it as it is, and setting every
/// tooltip and label again would take more than a millisecond of each Read.
private struct LookupHeaderState: Equatable {
    let labels: PanelLabels
    let canBack: Bool
    let canForward: Bool
    let backTooltip: String
    let forwardTooltip: String
    let captureSensitive: Bool
    let readingOptions: [ReadingOption]
    let reading: Language

    init(_ snapshot: LookupSnapshot) {
        labels = snapshot.panelLabels
        canBack = snapshot.canBack
        canForward = snapshot.canForward
        backTooltip = snapshot.backTooltip
        forwardTooltip = snapshot.forwardTooltip
        captureSensitive = snapshot.captureSensitive
        readingOptions = snapshot.readingOptions
        reading = snapshot.settings.reading
    }
}

/// The field, Back and Forward, the language switch and Capture: one height
/// and one radius, as GTK's 44-pixel controls with their 12-pixel corners,
/// scaled to the Mac's denser controls.
private enum LookupHeader {
    static let height: CGFloat = 32
    static let radius: CGFloat = 9
}

private final class LookupPanelBackground: NSView {
    override func draw(_ dirtyRect: NSRect) {
        LookupPalette.bg.setFill()
        bounds.fill()
        LookupPalette.line.setFill()
        NSRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1).fill()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

private final class LookupFieldFrame: NSView {
    var editing = false { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        // As GTK's focused field: the border in the accent, a solid ring, no halo.
        let inset: CGFloat = editing ? 1 : 0.5
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: inset, dy: inset),
                                 xRadius: LookupHeader.radius - inset, yRadius: LookupHeader.radius - inset)
        LookupPalette.surface.setFill()
        shape.fill()
        (editing ? LookupPalette.accent : LookupPalette.lineStrong).setStroke()
        shape.lineWidth = editing ? 2 : 1
        shape.stroke()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

private final class LookupHistoryButtons: NSStackView {
    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
                                 xRadius: LookupHeader.radius, yRadius: LookupHeader.radius)
        LookupPalette.surface.setFill()
        LookupPalette.lineStrong.setStroke()
        shape.fill()
        shape.stroke()
        if let first = arrangedSubviews.first {
            LookupPalette.lineStrong.setFill()
            NSRect(x: first.frame.maxX - 0.5, y: 1, width: 1, height: bounds.height - 2).fill()
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

private final class LookupHeaderButton: NSButton {
    private let joined: Bool

    init(joined: Bool = false) {
        self.joined = joined
        super.init(frame: .zero)
        setButtonType(.momentaryPushIn)
        isBordered = false
    }

    required init?(coder: NSCoder) { fatalError("Lookup buttons are built in code") }

    override var intrinsicContentSize: NSSize {
        NSSize(width: super.intrinsicContentSize.width + 20, height: LookupHeader.height)
    }

    func updateTitle(_ text: String, enabled: Bool, size: CGFloat = 13) {
        guard title != text || isEnabled != enabled else { return }
        isEnabled = enabled
        attributedTitle = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: size),
            .foregroundColor: enabled ? LookupPalette.fg : LookupPalette.lineStrong,
        ])
        needsDisplay = true
    }

    func updateAccessibilityLabel(_ label: String) {
        setAccessibilityLabel(label)
        cell?.setAccessibilityLabel(label)
    }

    override func draw(_ dirtyRect: NSRect) {
        if joined {
            if isHighlighted, let superview {
                NSGraphicsContext.saveGraphicsState()
                let pair = convert(superview.bounds, from: superview).insetBy(dx: 1, dy: 1)
                NSBezierPath(roundedRect: pair, xRadius: LookupHeader.radius - 1,
                             yRadius: LookupHeader.radius - 1).addClip()
                LookupPalette.accentSoft.setFill()
                bounds.insetBy(dx: 0.5, dy: 1).fill()
                NSGraphicsContext.restoreGraphicsState()
            }
        } else {
            let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
                                     xRadius: LookupHeader.radius, yRadius: LookupHeader.radius)
            (isHighlighted ? LookupPalette.chip : LookupPalette.surface).setFill()
            LookupPalette.lineStrong.setStroke()
            shape.fill()
            shape.stroke()
        }
        super.draw(dirtyRect)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

private final class LookupLanguageCell: NSSegmentedCell {
    // AppKit owns selection, hit testing and keyboard navigation. Only the
    // bezel and labels are drawn here because the system accent varies.
    // As GTK's language switch: three linked buttons in one bordered shape,
    // hairlines between them, the chosen one filled with the accent.
    override func draw(withFrame cellFrame: NSRect, in controlView: NSView) {
        guard segmentCount > 0 else { return }
        // The shape is the header's height, centred in a frame its alignment insets make
        // taller, so it lines up with the field and Capture beside it.
        let bounds = controlView.bounds
        let height = min(bounds.height, LookupHeader.height)
        let frame = NSRect(x: bounds.minX, y: bounds.midY - height / 2, width: bounds.width, height: height)
            .insetBy(dx: 0.5, dy: 0.5)
        let track = NSBezierPath(roundedRect: frame, xRadius: LookupHeader.radius, yRadius: LookupHeader.radius)
        LookupPalette.surface.setFill()
        track.fill()
        let width = frame.width / CGFloat(segmentCount)
        NSGraphicsContext.saveGraphicsState()
        track.addClip()
        for segment in 0..<segmentCount where isSelected(forSegment: segment) {
            LookupPalette.accent.setFill()
            NSRect(x: frame.minX + CGFloat(segment) * width, y: frame.minY,
                   width: width, height: frame.height).fill()
        }
        LookupPalette.lineStrong.setFill()
        for segment in 1..<max(segmentCount, 1) where !isSelected(forSegment: segment)
            && !isSelected(forSegment: segment - 1) {
            NSRect(x: frame.minX + CGFloat(segment) * width - 0.5, y: frame.minY,
                   width: 1, height: frame.height).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        LookupPalette.lineStrong.setStroke()
        track.lineWidth = 1
        track.stroke()
        for segment in 0..<segmentCount {
            drawSegment(segment, inFrame: NSRect(x: frame.minX + CGFloat(segment) * width, y: frame.minY,
                                                 width: width, height: frame.height), with: controlView)
        }
    }

    override func drawSegment(_ segment: Int, inFrame frame: NSRect, with controlView: NSView) {
        let label = label(forSegment: segment) ?? ""
        let color = isSelected(forSegment: segment) ? LookupPalette.onAccent : LookupPalette.muted
        let text = NSAttributedString(string: label, attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium),
            .foregroundColor: color,
        ])
        let size = text.size()
        text.draw(at: NSPoint(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2))
    }
}
