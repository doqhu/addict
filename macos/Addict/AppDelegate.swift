import AddictBridge
import AppKit
import Combine
import os

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private enum QuitState { case running, waiting, finished }

    private var controller: LookupController?
    private(set) var statusItem: NSStatusItem?
    private var statusIcon: NSImage?
    let updater: Updater
    private var updateItems: [NSMenuItem] = []
    private var updateObservers: Set<AnyCancellable> = []
    private let keyStore = KeychainStore()
    private let loginItem = MainAppLoginItem()
    private lazy var panel = handlers.makePanel()
    private lazy var about = AboutWindow()
    private var quitState = QuitState.running
    private var quitTimer: Timer?
    private var fatal = false
    private let dispatchOverride: ((LookupEvent) -> Bool)?
    private let quitLimit: TimeInterval
    private let replyToTermination: (NSApplication) -> Void

    private lazy var handlers = EffectHandlers(keyStore: keyStore, loginItem: loginItem, updater: updater, quit: { [weak self] in
        self?.finishQuit(NSApp)
    }) { [weak self] event in
        self?.dispatch(event)
    }

    override convenience init() {
        self.init(dispatch: nil)
    }

    init(dispatch: ((LookupEvent) -> Bool)?, quitLimit: TimeInterval = TimeInterval(shellQuitLimitMs()) / 1_000,
         replyToTermination: @escaping (NSApplication) -> Void = { $0.reply(toApplicationShouldTerminate: true) },
         handlers: EffectHandlers? = nil, updater: Updater? = nil) {
        dispatchOverride = dispatch
        self.quitLimit = quitLimit
        self.replyToTermination = replyToTermination
        self.updater = updater ?? handlers?.updater ?? Updater()
        super.init()
        if let handlers { self.handlers = handlers }
    }

    @discardableResult
    private func dispatch(_ event: LookupEvent) -> Bool {
        dispatchOverride?(event) ?? controller?.dispatch(event: event) ?? false
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Each time the field gets the focus, AppKit looks for the field before it, to see whether this one asks
        // for a password. That makes SwiftUI lay out the result just before the entry of the dictionary comes,
        // which then shows about 5 ms later. There is no API to turn this off. macOS 15 reads the first name and
        // macOS 27 the second; a system that knows neither ignores them.
        UserDefaults.standard.register(defaults: [
            "NSAutoFillHeuristicControllerEnabled": false, "NSAutoFillHeuristicsEnabled": false,
        ])
        let environment = ProcessInfo.processInfo.environment
        let hosted = environment["ADDICT_HOSTED_TEST"] == "1"
        // Before the first text; a hosted test stays in English.
        let interface = hosted ? Interface(choice: .system, system: .en)
            : startInterface(config: try? Profile.resolve().config, locales: Locale.preferredLanguages)
        // The menu is hidden in this agent app, but AppKit uses its key equivalents.
        NSApp.mainMenu = makeMainMenu()
        // The hosted test owns its own controller and temporary profile.
        guard !hosted else { return }
        let replacedPID = environment["ADDICT_REPLACES_PID"].flatMap(pid_t.init)
        guard !SingleInstance.yieldToResident(replacedPID: replacedPID) else { return }
        let pid = ProcessInfo.processInfo.processIdentifier
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(residentReopened), name: SingleInstance.reopenNotification, object: String(pid),
            suspensionBehavior: .deliverImmediately
        )

        do {
            let profile = try Profile.resolve()
            let shortcutState = handlers.prepareShortcuts(for: panel)
            let permissions = handlers.observePermissions(for: panel)
            handlers.firstRun.willPresent = { [weak self] in self?.panel.hideIfVisible() }
            let bindings: Bindings?
            if case let .bound(value) = shortcutState { bindings = value } else { bindings = nil }
            controller = try startLookup(in: profile, permissions: permissions, bindings: bindings,
                                         keyStore: keyStore, loginItem: loginItem, interface: interface,
                                         renderer: MainQueueRenderer {
                [weak self] snapshot, effects, _ in self?.apply(snapshot, effects: effects)
            })
            dispatch(.shortcutChanged(state: shortcutState))
            #if ADDICT_FAULT_INJECTION
            if environment["ADDICT_FIXTURE_FATAL"] == "1", let controller {
                _ = injectControllerPanic(controller: controller)
            }
            #endif
        } catch {
            handlers.stopShortcuts()
            let alert = NSAlert(error: error)
            alert.runModal()
            NSApp.terminate(nil)
            return
        }

        installStatusItem()
        // After the status item exists, so a scheduled find has somewhere to show.
        updater.start()
    }

    func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let iconURL = Bundle.main.url(forResource: "64", withExtension: "png"),
           let icon = NSImage(contentsOf: iconURL) {
            icon.size = NSSize(width: 16, height: 16)
            icon.isTemplate = true
            statusIcon = icon
        } else {
            item.button?.title = "Addict"
        }
        statusItem = item
        item.menu = makeStatusMenu()
    }

    func removeStatusItem() {
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
        statusItem = nil
    }

    func apply(_ snapshot: LookupSnapshot, effects: [PanelEffect]) {
        fatal = snapshot.fatal != nil
        // The matching effect installs the explainer after the snapshot is applied.
        panel.apply(snapshot, announceBanner: fatal || !handlers.presentsCaptureDenial(in: effects))
        if fatal {
            if quitState == .waiting { finishQuit(NSApp) }
            else { panel.show() }
            return
        }
        handlers.settings.apply(snapshot)
        handlers.firstRun.apply(snapshot)
        for effect in effects {
            handlers.perform(effect, panel: panel)
        }
    }

    func makeStatusMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let items: [(String, Selector, String)] = [
            (tr("Show"), #selector(showPanel), ""),
            (tr("Settings…"), #selector(showSettings), ""),
            (tr("Check for Updates…"), #selector(checkForUpdates), ""),
            (tr("About Addict"), #selector(showAbout), ""),
            (tr("Quit Addict"), #selector(quit), "q"),
            // Last, and shown only while a scheduled check's update waits (AD-14).
            (tr("Update available…"), #selector(checkForUpdates), ""),
        ]
        for (title, action, key) in items {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = self
            menu.addItem(item)
        }
        updateItems = [menu.items[2], menu.items[5]]
        updateObservers = []
        updater.$canCheck.sink { [weak self] canCheck in
            self?.updateItems.forEach { $0.isEnabled = canCheck }
        }.store(in: &updateObservers)
        updater.$updateAvailable.sink { [weak self] available in
            self?.showUpdateAvailable(available)
        }.store(in: &updateObservers)
        return menu
    }

    private func showUpdateAvailable(_ available: Bool) {
        updateItems.last?.isHidden = !available
        guard let button = statusItem?.button else { return }
        if let statusIcon {
            button.image = available ? Self.dotted(statusIcon) : statusIcon
        }
        button.setAccessibilityLabel(available ? tr("Addict, update available") : "Addict")
    }

    /// The template icon with a small dot in its top-right corner; macOS
    /// tints both like any menu-bar icon.
    static func dotted(_ icon: NSImage) -> NSImage {
        let image = NSImage(size: icon.size, flipped: false) { rect in
            icon.draw(in: rect)
            let diameter = (rect.width * 0.375).rounded()
            let dot = NSRect(x: rect.maxX - diameter, y: rect.maxY - diameter, width: diameter, height: diameter)
            // A clear ring keeps the dot apart from the mark under it.
            NSGraphicsContext.current?.compositingOperation = .clear
            NSBezierPath(ovalIn: dot.insetBy(dx: -1.5, dy: -1.5)).fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            NSColor.black.setFill()
            NSBezierPath(ovalIn: dot).fill()
            return true
        }
        image.isTemplate = true
        return image
    }

    private func makeMainMenu() -> NSMenu {
        let menu = NSMenu()
        let app = NSMenu(title: "Addict")
        app.addItem(withTitle: tr("About Addict"), action: #selector(showAbout), keyEquivalent: "").target = self
        app.addItem(.separator())
        app.addItem(withTitle: tr("Quit Addict"), action: #selector(quit), keyEquivalent: "q").target = self
        menu.addItem(withTitle: "Addict", action: nil, keyEquivalent: "").submenu = app

        let edit = NSMenu(title: tr("Edit"))
        edit.addItem(withTitle: tr("Undo"), action: NSSelectorFromString("undo:"), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: tr("Redo"), action: NSSelectorFromString("redo:"), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: tr("Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: tr("Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: tr("Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: tr("Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        menu.addItem(withTitle: tr("Edit"), action: nil, keyEquivalent: "").submenu = edit
        return menu
    }

    @objc private func showPanel() {
        dispatch(.reopened)
        if fatal { panel.show() }
    }

    @objc private func showSettings() {
        panel.hideIfVisible()
        handlers.settings.show()
    }

    @objc private func showAbout() {
        panel.hideIfVisible()
        about.show()
    }

    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func checkForUpdates() {
        panel.hideIfVisible()
        updater.checkForUpdates()
    }

    @objc private nonisolated func residentReopened() {
        DispatchQueue.main.async { [weak self] in self?.showPanel() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPanel()
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        switch quitState {
        case .waiting: return .terminateLater
        case .finished: return .terminateNow
        case .running: break
        }
        let accepted = dispatch(.quitRequested)
        guard accepted, !fatal, !handlers.restarting else {
            quitState = .finished
            return .terminateNow
        }

        quitState = .waiting
        let timer = Timer(timeInterval: quitLimit, repeats: false) { [weak self, weak sender] _ in
            MainActor.assumeIsolated {
                if let sender { self?.finishQuit(sender) }
            }
        }
        quitTimer = timer
        RunLoop.main.add(timer, forMode: .common)
        RunLoop.main.add(timer, forMode: .modalPanel)
        return .terminateLater
    }

    private func finishQuit(_ application: NSApplication) {
        guard quitState == .waiting else { return }
        quitState = .finished
        quitTimer?.invalidate()
        quitTimer = nil
        replyToTermination(application)
    }

    func applicationWillTerminate(_ notification: Notification) {
        quitTimer?.invalidate()
        DistributedNotificationCenter.default().removeObserver(self)
        about.tearDown()
        handlers.settings.tearDown()
        handlers.firstRun.tearDown()
        handlers.stopShortcuts()
        if let retiringController = controller.map(Unmanaged.passRetained) {
            controller = nil
            // Dropping the bridge joins the Rust worker. A stalled worker must not hold up AppKit's exit.
            DispatchQueue.global().async { retiringController.release() }
        }
    }
}

@MainActor
final class EffectHandlers: NSObject {
    typealias Relaunch = @MainActor (
        URL, NSWorkspace.OpenConfiguration, @escaping @Sendable (NSRunningApplication?, Error?) -> Void
    ) -> Void

    private let dispatch: (LookupEvent) -> Void
    private let keyStore: any KeyStore
    private let loginItem: any LoginItem
    private let chooseFile: @MainActor (NSWindow?, String, @escaping (FileChoiceResult) -> Void) -> Void
    let updater: Updater
    private(set) lazy var settings = SettingsWindow(updater: updater, dispatch: dispatch)
    private(set) lazy var firstRun = FirstRunWindow(dispatch: dispatch)
    private let openURL: (URL) -> Void
    private let relaunch: Relaunch
    private let playback: PlaybackAdapter
    private let selectionReader: SelectionReader
    private let captureCoordinator: CaptureCoordinator
    private let permissions: PermissionService
    private let quit: () -> Void
    private lazy var shortcuts = Shortcuts { [weak self] state in
        self?.dispatch(.shortcutChanged(state: state))
        if let self, let panel = permissionPanel, let explainer = panel.explainer {
            updateExplainer(explainer, panel: panel)
        }
    }
    private weak var permissionPanel: LookupPanelController?
    private var lastPermissionStatus: PermissionSample.Status?
    private var readSequence: UInt64 = 0
    private var deniedRead: (id: UInt64, sequence: UInt64, app: FrontApp?)?
    private var deniedCapture: (id: UInt64, sequence: UInt64)?
    private let log = Logger(subsystem: "app.addict", category: "PanelEffects")
    private(set) var restarting = false

    init(keyStore: any KeyStore = KeychainStore(),
         loginItem: any LoginItem = MainAppLoginItem(),
         chooseFile: @escaping @MainActor (NSWindow?, String, @escaping (FileChoiceResult) -> Void) -> Void = EffectHandlers.openDictionary,
         openURL: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) },
         permissions: PermissionService = PermissionService(),
         selectionReader: SelectionReader? = nil,
         capturer: any AreaCapturing = ScreenCapturer(),
         recognizer: any TextRecognizing = RoutingRecognizer(),
         captureCoordinator: CaptureCoordinator? = nil,
         updater: Updater? = nil,
         quit: @escaping () -> Void = { NSApp.terminate(nil) },
         relaunch: @escaping Relaunch = { url, configuration, completion in
             NSWorkspace.shared.openApplication(at: url, configuration: configuration, completionHandler: completion)
         },
         dispatch: @escaping (LookupEvent) -> Void) {
        self.keyStore = keyStore
        self.loginItem = loginItem
        self.chooseFile = chooseFile
        self.dispatch = dispatch
        self.openURL = openURL
        self.relaunch = relaunch
        self.permissions = permissions
        self.updater = updater ?? Updater()
        self.quit = quit
        playback = PlaybackAdapter(dispatch: dispatch)
        self.selectionReader = selectionReader ?? SelectionReader(
            accessibilityTrusted: { permissions.accessibilityTrusted() },
            trustedForApp: { permissions.accessibilityTrusted(for: $0) },
            makeCopier: { SystemSelectionCopier(deadline: $0) },
            dispatch: dispatch
        )
        self.captureCoordinator = captureCoordinator ?? CaptureCoordinator(
            screenRecordingPreflight: { permissions.screenRecordingPreflight() },
            capturer: capturer, recognizer: recognizer, dispatch: dispatch
        )
        super.init()
    }

    nonisolated deinit {}

    func makePanel() -> LookupPanelController {
        // Settings opened from the panel hides it: the floating panel would cover the window.
        weak var made: LookupPanelController?
        let panel = LookupPanelController(restart: { [weak self] in
            self?.restart()
        }, openSettings: { [weak self] in
            made?.hideIfVisible()
            self?.settings.show()
        }) { [weak self] event in
            guard let self else { return }
            if case .settingsOpened = event {
                made?.hideIfVisible()
                settings.show(.deepL)
            } else if case .capturePressed = event {
                if let made { shortcutPressed(.capture, panel: made) }
            } else {
                dispatch(event)
            }
        }
        made = panel
        return panel
    }

    func presentsCaptureDenial(in effects: [PanelEffect]) -> Bool {
        guard let deniedCapture else { return false }
        for effect in effects {
            switch effect {
            case .cancel(id: deniedCapture.id): return false
            case .presentCapture(readSequence: deniedCapture.sequence, retry: _): return true
            default: continue
            }
        }
        return false
    }

    func perform(_ effect: PanelEffect, panel: LookupPanelController) {
        switch effect {
        case let .showPanel(sequence):
            // Present a denial only when the controller shows this read's result.
            if let deniedRead, sequence == deniedRead.sequence {
                self.deniedRead = nil
                let sample = recheckPermissions(panel: panel)
                let appOnly = deniedRead.app.map { Explainer.readApp(name: $0.name) }
                updateExplainer(sample.explainer(for: .read) ?? appOnly, panel: panel)
            }
            panel.show()
        case let .presentCapture(sequence, retry):
            if let deniedCapture, sequence == deniedCapture.sequence {
                self.deniedCapture = nil
                let sample = recheckPermissions(panel: panel)
                updateExplainer(sample.explainer(for: .capture) ?? .captureSwitch, panel: panel)
            }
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
        case let .readSelection(id, sequence, mode):
            selectionReader.read(id: id, mode: mode) { [weak self] app in
                self?.deniedRead = (id, sequence, app)
            }
        case let .captureArea(id, sequence, _):
            captureCoordinator.captureArea(id: id) { [weak self] id in
                self?.deniedCapture = (id, sequence)
            }
        case let .recognize(id, image, language, _):
            captureCoordinator.recognize(id: id, image: image, language: language)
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
        case .restart:
            restart()
        case .quit:
            quit()
        case let .cancel(id):
            if deniedRead?.id == id { deniedRead = nil }
            if deniedCapture?.id == id { deniedCapture = nil }
            playback.cancel(id: id)
            selectionReader.cancel(id: id)
            captureCoordinator.cancel(id: id)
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
        workspace.addObserver(self, selector: #selector(woke), name: NSWorkspace.didWakeNotification, object: nil)
        workspace.addObserver(self, selector: #selector(permissionContextChanged),
                              name: NSWorkspace.didActivateApplicationNotification, object: nil)
        workspace.addObserver(self, selector: #selector(frontAppActivated(_:)),
                              name: NSWorkspace.didActivateApplicationNotification, object: nil)
        if let app = NSWorkspace.shared.frontmostApplication {
            selectionReader.appActivated(pid: app.processIdentifier, bundleID: app.bundleIdentifier)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(permissionContextChanged),
            name: NSApplication.didBecomeActiveNotification, object: NSApp)
        return initial
    }

    @objc private nonisolated func woke() {
        DispatchQueue.main.async { [weak self] in
            guard let self, let panel = permissionPanel else { return }
            recheckPermissions(panel: panel)
            dispatch(.woke)
        }
    }

    @objc private nonisolated func permissionContextChanged() {
        DispatchQueue.main.async { [weak self] in
            guard let self, let panel = permissionPanel else { return }
            _ = recheckPermissions(panel: panel)
        }
    }

    @objc private nonisolated func frontAppActivated(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
            return
        }
        let pid = app.processIdentifier
        let bundleID = app.bundleIdentifier
        DispatchQueue.main.async { [weak self] in
            self?.selectionReader.appActivated(pid: pid, bundleID: bundleID)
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
        let previous = lastPermissionStatus
        if previous != sample.status {
            lastPermissionStatus = sample.status
            dispatch(.permissionChanged(accessibility: sample.status.accessibility,
                                        screenRecording: sample.status.screenRecording))
        }
        // ScreenCaptureKit can refuse even when preflight continues to report a grant.
        let captureStillGranted = previous?.screenRecording == .granted && sample.status.screenRecording == .granted
        if let current = panel.explainer {
            switch current {
            case .captureSwitch where captureStillGranted: break
            // Addict has access, but not in this app. The next Read finds out whether that changed.
            case .readApp where sample.status.accessibility == .granted: break
            default: updateExplainer(sample.explainer(for: current.action), panel: panel)
            }
        }
        return sample
    }

    private func updateExplainer(_ explainer: Explainer?, panel: LookupPanelController) {
        panel.setExplainer(explainer, readShortcut: Shortcuts.bindings.clipboard) { [weak self, weak panel] in
            guard let self, let panel, let explainer, panel.explainer == explainer else { return }
            // Before handing over to macOS, hide the panel. The floating panel would cover the
            // system dialog, and as the key window it would take typing meant for macOS, such as
            // the password System Settings asks for. The next shortcut press shows the next step.
            switch explainer {
            case .readAsk, .captureAsk:
                // The user may have granted access elsewhere before activating the button.
                if recheckPermissions(panel: panel).explainer(for: explainer.action) == explainer {
                    panel.hideIfVisible()
                    permissions.request(explainer.action)
                    recheckPermissions(panel: panel)
                }
            case .readSwitch, .readApp, .captureSwitch:
                panel.hideIfVisible()
                openURL(explainer.action.settingsURL)
            case .captureRestart:
                restart()
            }
        } lookUpCopiedText: { [weak self, weak panel] in
            guard let self, let panel, let explainer, explainer.action == .read,
                  panel.explainer == explainer else { return }
            panel.setExplainer(nil)
            readSequence += 1
            dispatch(.lookUpCopiedText(sequence: readSequence))
        }
    }

    func restart() {
        guard !restarting else { return }
        restarting = true
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.activates = false
        let process = ProcessInfo.processInfo
        var environment = ["ADDICT_REPLACES_PID": String(process.processIdentifier)]
        environment["ADDICT_FIXTURE_PROFILE"] = process.environment["ADDICT_FIXTURE_PROFILE"]
        #if ADDICT_FAULT_INJECTION
        environment["ADDICT_FIXTURE_FATAL"] = "0"
        #endif
        configuration.environment = environment
        // Release global keys before the replacement instance registers them.
        stopShortcuts()
        relaunch(Bundle.main.bundleURL, configuration) {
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
