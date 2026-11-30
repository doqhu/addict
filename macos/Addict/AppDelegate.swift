import AddictBridge
import AppKit
import os

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: LookupController?
    private var statusItem: NSStatusItem?
    private let keyStore = KeychainStore()
    private let loginItem = MainAppLoginItem()
    private lazy var panel = handlers.makePanel()

    private lazy var handlers = EffectHandlers(keyStore: keyStore, loginItem: loginItem) { [weak self] event in
        _ = self?.controller?.dispatch(event: event)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // The hosted test owns its own controller and temporary profile.
        guard ProcessInfo.processInfo.environment["ADDICT_HOSTED_TEST"] != "1" else { return }

        do {
            let profile = try Profile.resolve()
            let shortcutState = handlers.prepareShortcuts(for: panel)
            let permissions = handlers.observePermissions(for: panel)
            let bindings: Bindings?
            if case let .bound(value) = shortcutState { bindings = value } else { bindings = nil }
            controller = try startLookup(in: profile, permissions: permissions, bindings: bindings,
                                         keyStore: keyStore, loginItem: loginItem, renderer: MainQueueRenderer {
                [weak self] snapshot, effects, _ in
                guard let self else { return }
                panel.apply(snapshot)
                handlers.settings.apply(snapshot)
                handlers.firstRun.apply(snapshot)
                for effect in effects {
                    handlers.perform(effect, panel: panel)
                }
            })
            _ = controller?.dispatch(event: .shortcutChanged(state: shortcutState))
        } catch {
            handlers.stopShortcuts()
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
        let settings = NSMenuItem(title: "Settings…", action: #selector(showSettings), keyEquivalent: "")
        settings.target = self
        menu.addItem(settings)
        item.menu = menu
        statusItem = item
    }

    @objc private func showPanel() {
        _ = controller?.dispatch(event: .reopened)
    }

    @objc private func showSettings() {
        handlers.settings.show()
    }

    func applicationWillTerminate(_ notification: Notification) {
        handlers.settings.tearDown()
        handlers.firstRun.tearDown()
        handlers.stopShortcuts()
        controller = nil
    }
}

@MainActor
final class EffectHandlers: NSObject {
    private let dispatch: (LookupEvent) -> Void
    private let keyStore: any KeyStore
    private let loginItem: any LoginItem
    private let chooseFile: @MainActor (NSWindow?, String, @escaping (FileChoiceResult) -> Void) -> Void
    private(set) lazy var settings = SettingsWindow(dispatch: dispatch)
    private(set) lazy var firstRun = FirstRunWindow(dispatch: dispatch)
    private let openURL: (URL) -> Void
    private let playback: PlaybackAdapter
    private let permissions: PermissionService
    private lazy var shortcuts = Shortcuts { [weak self] state in
        self?.dispatch(.shortcutChanged(state: state))
        if let self, let panel = permissionPanel, let explainer = panel.explainer {
            updateExplainer(explainer, panel: panel)
        }
    }
    private weak var permissionPanel: LookupPanelController?
    private var lastPermissionStatus: PermissionSample.Status?
    private var readSequence: UInt64 = 0
    private let log = Logger(subsystem: "app.addict", category: "PanelEffects")
    private var restarting = false

    init(keyStore: any KeyStore = KeychainStore(),
         loginItem: any LoginItem = MainAppLoginItem(),
         chooseFile: @escaping @MainActor (NSWindow?, String, @escaping (FileChoiceResult) -> Void) -> Void = EffectHandlers.openDictionary,
         openURL: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) },
         permissions: PermissionService = PermissionService(),
         dispatch: @escaping (LookupEvent) -> Void) {
        self.keyStore = keyStore
        self.loginItem = loginItem
        self.chooseFile = chooseFile
        self.dispatch = dispatch
        self.openURL = openURL
        self.permissions = permissions
        playback = PlaybackAdapter(dispatch: dispatch)
        super.init()
    }

    nonisolated deinit {}

    func makePanel() -> LookupPanelController {
        LookupPanelController(restart: { [weak self] in
            self?.restart()
        }, openSettings: { [weak self] in
            self?.settings.show()
        }) { [weak self] event in
            guard let self else { return }
            if case .settingsOpened = event {
                settings.show(.deepL)
            } else {
                dispatch(event)
            }
        }
    }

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
            guard let title = settings.importTitle else {
                dispatch(.fileChosen(id: id, result: .failed(failure: .unavailable)))
                return
            }
            chooseFile(settings.window, title) { [dispatch] result in
                dispatch(.fileChosen(id: id, result: result))
            }
        case let .play(id, path):
            playback.play(id: id, path: path)
        case let .storeKey(id, key):
            let result = keyStore.save(key)
            if case .success = result { dispatch(.keyChanged(key: .loaded(key: key))) }
            dispatch(.keyStored(id: id, result: result))
        case let .removeKey(id):
            let result = keyStore.delete()
            if case .success = result { dispatch(.keyChanged(key: .failed(failure: .missing))) }
            dispatch(.keyRemoved(id: id, result: result))
        case let .setLoginItem(id, on):
            dispatch(.loginItemSet(id: id, result: loginItem.set(on), runnerMissing: false))
        case .readLoginItem:
            // The same fact startup reports, so Settings keeps the real state.
            dispatch(.loginItemRead(shown: loginItem.read(), runnerMissing: false))
        case .bindShortcuts:
            dispatch(.shortcutChanged(state: shortcuts.rebind()))
        case .configureShortcuts:
            settings.show(.shortcuts)
            dispatch(.shortcutChanged(state: .configureAnswered(detail: nil)))
        case .quit:
            NSApp.terminate(nil)
        case let .cancel(id):
            playback.cancel(id: id)
        case .recordCapture, .recordLookup, .recordOnline:
            break
        }
    }

    func prepareShortcuts(for panel: LookupPanelController) -> ShortcutState {
        shortcuts.register(onRead: { [weak self, weak panel] in
            if let panel { self?.shortcutPressed(.read, panel: panel) }
        }, onCapture: { [weak self, weak panel] in
            if let panel { self?.shortcutPressed(.capture, panel: panel) }
        })
    }

    private static func openDictionary(
        parent: NSWindow?, title: String, complete: @escaping (FileChoiceResult) -> Void
    ) {
        let chooser = NSOpenPanel()
        chooser.title = title
        chooser.canChooseDirectories = false
        chooser.allowsMultipleSelection = false
        let finish: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK else { return complete(.failed(failure: .cancelled)) }
            guard let url = chooser.url, url.isFileURL else { return complete(.failed(failure: .notLocal)) }
            complete(.success(path: Data(url.path.utf8)))
        }
        if let parent, parent.isVisible {
            chooser.beginSheetModal(for: parent, completionHandler: finish)
        } else {
            chooser.begin(completionHandler: finish)
        }
    }
    func stopShortcuts() { shortcuts.stop() }

    func observePermissions(for panel: LookupPanelController) -> PermissionSample.Status {
        let initial = permissions.sample().status
        lastPermissionStatus = initial
        permissionPanel = panel
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.didActivateApplicationNotification] {
            workspace.addObserver(self, selector: #selector(permissionContextChanged), name: name, object: nil)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(permissionContextChanged),
            name: NSApplication.didBecomeActiveNotification, object: NSApp)
        return initial
    }

    @objc private nonisolated func permissionContextChanged() {
        DispatchQueue.main.async { [weak self] in
            guard let self, let panel = permissionPanel else { return }
            _ = recheckPermissions(panel: panel)
        }
    }

    func shortcutPressed(_ action: PermissionAction, panel: LookupPanelController) {
        let sample = recheckPermissions(panel: panel)
        if let explainer = sample.explainer(for: action) {
            updateExplainer(explainer, panel: panel)
            panel.show()
            return
        }
        panel.setExplainer(nil)
        switch action {
        case .read:
            readSequence += 1
            dispatch(.readPressed(sequence: readSequence))
        case .capture:
            dispatch(.capturePressed(activationToken: nil))
        }
    }

    @discardableResult
    private func recheckPermissions(panel: LookupPanelController) -> PermissionSample {
        let sample = permissions.sample()
        if lastPermissionStatus != sample.status {
            lastPermissionStatus = sample.status
            dispatch(.permissionChanged(accessibility: sample.status.accessibility,
                                        screenRecording: sample.status.screenRecording))
        }
        if let current = panel.explainer {
            updateExplainer(sample.explainer(for: current.action), panel: panel)
        }
        return sample
    }

    private func updateExplainer(_ explainer: Explainer?, panel: LookupPanelController) {
        panel.setExplainer(explainer, readShortcut: Shortcuts.bindings.clipboard) { [weak self, weak panel] in
            guard let self, let panel, let explainer, panel.explainer == explainer else { return }
            switch explainer {
            case .readAsk, .captureAsk:
                // The user may have granted access elsewhere before activating the button.
                if recheckPermissions(panel: panel).explainer(for: explainer.action) == explainer {
                    permissions.request(explainer.action)
                    recheckPermissions(panel: panel)
                }
            case .readSwitch, .captureSwitch:
                openURL(explainer.action.settingsURL)
            case .captureRestart:
                restart()
            }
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
        // Release global keys before the replacement instance registers them.
        stopShortcuts()
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) {
            [weak self] application, _ in
            let launched = application != nil
            DispatchQueue.main.async { [weak self] in
                if launched {
                    NSApp.terminate(nil)
                } else {
                    guard let self else { return }
                    self.restarting = false
                    self.dispatch(.shortcutChanged(state: self.shortcuts.rebind()))
                    self.log.error("Could not restart Addict")
                }
            }
        }
    }
}
