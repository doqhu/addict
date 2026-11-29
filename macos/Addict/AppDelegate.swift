import AddictBridge
import AppKit
import os

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: LookupController?
    private var statusItem: NSStatusItem?
    private lazy var panel = LookupPanelController(restart: { [weak self] in
        self?.handlers.restart()
    }) { [weak self] event in
        _ = self?.controller?.dispatch(event: event)
    }

    private lazy var handlers = EffectHandlers { [weak self] event in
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
                    handlers.perform(effect, panel: panel)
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

@MainActor
final class EffectHandlers {
    private let dispatch: (LookupEvent) -> Void
    private let storeKey: (String) -> KeyStoreResult
    private let openURL: (URL) -> Void
    private let playback: PlaybackAdapter
    private let log = Logger(subsystem: "app.addict", category: "PanelEffects")
    private var restarting = false

    init(storeKey: @escaping (String) -> KeyStoreResult = { _ in .failed(failure: .unavailable) },
         openURL: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) },
         dispatch: @escaping (LookupEvent) -> Void) {
        self.storeKey = storeKey
        self.dispatch = dispatch
        self.openURL = openURL
        playback = PlaybackAdapter(dispatch: dispatch)
    }

    nonisolated deinit {}

    func perform(_ effect: PanelEffect, panel: LookupPanelController) {
        switch effect {
        case .showPanel:
            panel.show()
        case let .presentCapture(_, retry):
            panel.show(focusCapture: retry)
        case .hidePanel:
            panel.hide()
        case let .openUrl(url):
            guard let target = URL(string: url), let scheme = target.scheme?.lowercased(),
                  scheme == "http" || scheme == "https", target.host?.isEmpty == false else {
                log.notice("Discarded a panel URL with an unsupported scheme or invalid address")
                return
            }
            openURL(target)
        case let .writeClipboard(text):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        case let .readSelection(id, _):
            dispatch(.selectionRead(id: id, result: .failed(failure: .unavailable)))
        case let .captureArea(id, _, _):
            dispatch(.areaCaptured(id: id, result: .failed(failure: .unavailable), captureMs: nil))
        case let .recognize(id, _, _, _):
            dispatch(.textRecognized(id: id, result: .failed(failure: .unavailable),
                                     timing: Timing(captureMs: nil, recognitionMs: nil, childPeakRssBytes: nil)))
        case let .chooseFile(id):
            dispatch(.fileChosen(id: id, result: .failed(failure: .unavailable)))
        case let .play(id, path):
            playback.play(id: id, path: path)
        case let .storeKey(id, key):
            let result = storeKey(key)
            if case .success = result { dispatch(.keyChanged(key: .loaded(key: key))) }
            dispatch(.keyStored(id: id, result: result))
        case let .setLoginItem(id, _):
            dispatch(.loginItemSet(id: id, result: .failed(failure: .unavailable), runnerMissing: false))
        case .readLoginItem:
            // The same fact startup reports, so Settings keeps the real state.
            dispatch(.loginItemRead(shown: Profile.loginItemShown(), runnerMissing: false))
        case .bindShortcuts:
            dispatch(.shortcutChanged(state: .failed(detail: "Shortcuts are unavailable.")))
        case .configureShortcuts:
            dispatch(.shortcutChanged(state: .configureAnswered(detail: "Shortcut configuration is unavailable.")))
        case .quit:
            NSApp.terminate(nil)
        case let .cancel(id):
            playback.cancel(id: id)
        case .recordCapture, .recordLookup, .recordOnline:
            break
        }
    }

    func restart() {
        guard !restarting else { return }
        restarting = true
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.activates = false
        if let fixture = ProcessInfo.processInfo.environment["ADDICT_FIXTURE_PROFILE"] {
            configuration.environment = ["ADDICT_FIXTURE_PROFILE": fixture]
        }
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) {
            [weak self] application, _ in
            let launched = application != nil
            DispatchQueue.main.async { [weak self] in
                if launched {
                    NSApp.terminate(nil)
                } else {
                    self?.restarting = false
                    self?.log.error("Could not restart Addict")
                }
            }
        }
    }
}
