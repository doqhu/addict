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
    private static var settingsWindow: NSWindow?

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
        return .failed(detail: "Could not register \(failed.joined(separator: ", ")).")
    }

    static func showSettings() {
        if settingsWindow == nil {
            let shortcutsWindow = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 400, height: 120),
                styleMask: [.titled, .closable], backing: .buffered, defer: false
            )
            shortcutsWindow.title = "Shortcuts"
            shortcutsWindow.isReleasedWhenClosed = false
            shortcutsWindow.contentView = NSHostingView(rootView: ShortcutRecorders().padding(20))
            shortcutsWindow.center()
            settingsWindow = shortcutsWindow
        }
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}

struct ShortcutRecorders: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            KeyboardShortcuts.Recorder("Selection or clipboard", name: .read)
                .shortcutValidation { validate($0, against: .capture) }
            KeyboardShortcuts.Recorder("Screen region (OCR)", name: .capture)
                .shortcutValidation { validate($0, against: .read) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func validate(_ shortcut: KeyboardShortcuts.Shortcut,
                          against other: KeyboardShortcuts.Name) -> KeyboardShortcuts.ValidationResult {
        shortcut == other.shortcut ? .disallow(reason: "This shortcut is already used by Addict.") : .allow
    }
}
