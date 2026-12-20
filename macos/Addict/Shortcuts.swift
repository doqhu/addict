import AddictBridge
import AppKit
import KeyboardShortcuts
import SwiftUI

extension KeyboardShortcuts.Name {
    static let read = Self("read", initial: .init(.a, modifiers: [.control, .option]))
    static let capture = Self("capture", initial: .init(.a, modifiers: [.control, .option, .shift]))

    var displayString: String? { shortcut?.description }
}

@MainActor
final class Shortcuts: NSObject {
    private let onChange: (ShortcutState) -> Void
    private var onRead: (() -> Void)?
    private var onCapture: (() -> Void)?
    private var active = false
    private var lastRead: KeyboardShortcuts.Shortcut?
    private var lastCapture: KeyboardShortcuts.Shortcut?

    init(onChange: @escaping (ShortcutState) -> Void) {
        self.onChange = onChange
        super.init()
        // KeyboardShortcuts 3.1.0 posts this after both recorder and setShortcut writes.
        NotificationCenter.default.addObserver(self, selector: #selector(bindingChanged),
            name: Notification.Name("KeyboardShortcuts_shortcutByNameDidChange"), object: nil)
    }

    nonisolated deinit {}

    static var bindings: Bindings {
        Bindings(clipboard: KeyboardShortcuts.Name.read.displayString,
                 screenshot: KeyboardShortcuts.Name.capture.displayString)
    }

    func register(onRead: @escaping () -> Void, onCapture: @escaping () -> Void) -> ShortcutState {
        self.onRead = onRead
        self.onCapture = onCapture
        return rebind()
    }

    func rebind() -> ShortcutState {
        stop()
        active = true
        KeyboardShortcuts.onKeyUp(for: .read) { [weak self] in self?.onRead?() }
        KeyboardShortcuts.onKeyUp(for: .capture) { [weak self] in self?.onCapture?() }
        lastRead = KeyboardShortcuts.Name.read.shortcut
        lastCapture = KeyboardShortcuts.Name.capture.shortcut
        return registrationFailure() ?? .bound(bindings: Self.bindings)
    }

    func stop() {
        guard active else { return }
        active = false
        KeyboardShortcuts.removeHandler(for: .read)
        KeyboardShortcuts.removeHandler(for: .capture)
    }

    @objc private func bindingChanged() {
        guard active else { return }
        let read = KeyboardShortcuts.Name.read.shortcut
        let capture = KeyboardShortcuts.Name.capture.shortcut
        guard read != lastRead || capture != lastCapture else { return }
        lastRead = read
        lastCapture = capture
        onChange(registrationFailure() ?? .changed(bindings: Self.bindings))
    }

    private func registrationFailure() -> ShortcutState? {
        let names: [KeyboardShortcuts.Name] = [.read, .capture]
        let failed = names.compactMap { name in
            KeyboardShortcuts.isEnabled(for: name) ? nil : name.displayString
        }
        guard !failed.isEmpty else { return nil }
        return .failed(detail: tr("Could not register {shortcuts}.", ["shortcuts": failed.joined(separator: ", ")]))
    }
}

struct ShortcutRecorders: View {
    let labels: SettingsLabels

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingsRow(labels.readShortcut) {
                recorder(.read, title: labels.readShortcut)
            }
            SettingsRow(labels.captureShortcut) {
                recorder(.capture, title: labels.captureShortcut)
            }
        }
    }

    func recorder(_ action: ShortcutAction, title: String) -> some View {
        let name: KeyboardShortcuts.Name = action == .read ? .read : .capture
        let other: KeyboardShortcuts.Name = action == .read ? .capture : .read
        return KeyboardShortcuts.Recorder(for: name)
            .shortcutValidation { validate($0, against: other) }
            .accessibilityLabel(Text(title))
    }

    private func validate(_ shortcut: KeyboardShortcuts.Shortcut,
                          against other: KeyboardShortcuts.Name) -> KeyboardShortcuts.ValidationResult {
        shortcut == other.shortcut ? .disallow(reason: labels.shortcutConflict) : .allow
    }
}
