import AddictBridge
import AppKit
import SwiftUI

@MainActor
private final class LookupPanel: NSPanel {
    var dismiss: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        // The field editor ordinarily handles Esc itself.
        if event.type == .keyDown, event.keyCode == 53 {
            dismiss?()
            return
        }
        super.sendEvent(event)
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
    let field = NSTextField(string: "")
    private let source = NSTextField(labelWithString: "")
    private let status = NSTextField(labelWithString: "")
    private let result = NSHostingView(rootView: LookupResultView(article: nil))
    private var fieldRevision: UInt64 = 0

    init(dispatch: @escaping (LookupEvent) -> Void) {
        self.dispatch = dispatch
        super.init()
        panel.title = "Addict"
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentMinSize = NSSize(width: 320, height: 220)
        panel.delegate = self
        panel.dismiss = { [weak self] in self?.dispatch(.dismissPressed) }

        field.delegate = self
        field.target = self
        field.action = #selector(submitField)
        field.font = .systemFont(ofSize: 13)
        field.setAccessibilityLabel("Look up a word")

        let meta = NSStackView(views: [source, status])
        meta.distribution = .equalSpacing
        meta.spacing = 8
        for label in [source, status] {
            label.font = .systemFont(ofSize: 11)
            label.textColor = .secondaryLabelColor
        }

        let content = NSView()
        let background = NSHostingView(rootView: Rectangle().fill(LookupPalette.background))
        for view in [background, meta, field, result] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            background.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            background.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            background.topAnchor.constraint(equalTo: content.topAnchor),
            background.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            meta.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            meta.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            meta.topAnchor.constraint(equalTo: content.topAnchor, constant: 10),
            field.leadingAnchor.constraint(equalTo: meta.leadingAnchor),
            field.trailingAnchor.constraint(equalTo: meta.trailingAnchor),
            field.topAnchor.constraint(equalTo: meta.bottomAnchor, constant: 8),
            result.leadingAnchor.constraint(equalTo: meta.leadingAnchor),
            result.trailingAnchor.constraint(equalTo: meta.trailingAnchor),
            result.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 12),
            result.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16),
        ])
        panel.contentView = content
        panel.initialFirstResponder = field
        panel.center()
    }

    func apply(_ snapshot: LookupSnapshot) {
        if snapshot.fieldRevision > fieldRevision {
            fieldRevision = snapshot.fieldRevision
            if let editor = field.currentEditor() {
                editor.string = snapshot.fieldText
            }
            field.stringValue = snapshot.fieldText
        }
        field.placeholderString = snapshot.fieldPlaceholder
        source.stringValue = snapshot.source
        status.stringValue = snapshot.status
        result.rootView = LookupResultView(article: snapshot.article)
    }

    func perform(_ effect: PanelEffect) {
        switch effect {
        case .showPanel:
            panel.orderFrontRegardless()
            panel.makeKey()
            panel.makeFirstResponder(field)
        case .hidePanel:
            panel.orderOut(nil)
            dispatch(.panelClosed)
        }
    }

    func controlTextDidChange(_ notification: Notification) {
        dispatch(.fieldEdited(text: field.stringValue, replaced: false))
    }

    @objc private func submitField() {
        dispatch(.fieldSubmitted)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        dispatch(.dismissPressed)
        return false
    }
}
