import AddictBridge
import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: LookupController?
    private var statusItem: NSStatusItem?
    private lazy var panel = LookupPanelController { [weak self] event in
        _ = self?.controller?.dispatch(event: event)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // The hosted test owns its own controller and temporary profile.
        guard ProcessInfo.processInfo.environment["ADDICT_HOSTED_TEST"] != "1" else { return }

        do {
            controller = try startLookup(in: Profile.resolve(), renderer: MainQueueRenderer {
                [weak self] snapshot, effects, _ in
                guard let self else { return }
                panel.apply(snapshot)
                for effect in effects {
                    panel.perform(effect)
                }
            })
        } catch {
            let alert = NSAlert(error: error)
            alert.runModal()
            NSApp.terminate(nil)
            return
        }

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let iconURL = Bundle.main.url(forResource: "64", withExtension: "png"),
           let icon = NSImage(contentsOf: iconURL) {
            icon.size = NSSize(width: 16, height: 16)
            icon.isTemplate = true
            item.button?.image = icon
        } else {
            item.button?.title = "Addict"
        }
        item.button?.setAccessibilityLabel("Addict")
        let menu = NSMenu()
        let show = NSMenuItem(title: "Show", action: #selector(showPanel), keyEquivalent: "")
        show.target = self
        menu.addItem(show)
        item.menu = menu
        statusItem = item
    }

    @objc private func showPanel() {
        _ = controller?.dispatch(event: .reopened)
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller = nil
    }
}
