import AddictBridge
@testable import Addict
import AppKit
import ApplicationServices
import CoreGraphics
import KeyboardShortcuts
import os
import Security
import ServiceManagement
import SwiftUI
import XCTest

final class FakeKeyStore: KeyStore {
    var key: String?
    var readFailure: KeyReadFailure = .missing
    var result: KeyStoreResult = .success

    func read() -> KeyRead {
        if let key { return .loaded(key: key) }
        return .failed(failure: readFailure)
    }

    func save(_ key: String) -> KeyStoreResult {
        if result == .success { self.key = key }
        return result
    }

    func delete() -> KeyStoreResult {
        if result == .success { key = nil }
        return result
    }
}

@MainActor
private final class FakeLoginItem: LoginItem {
    var on = false
    var reads = 0
    var failure: StartupFailure?

    func read() -> LoginItemShown {
        reads += 1
        return LoginItemShown(on: on, legacy: false)
    }

    func set(_ on: Bool) -> LoginItemResult {
        if let failure { return .failed(failure: failure) }
        self.on = on
        return .success(state: .done(on: on))
    }
}

@MainActor
private final class FakeDictionaryChooser {
    var title: String?
    var result: FileChoiceResult = .failed(failure: .cancelled)

    func choose(_ parent: NSWindow?, title: String, complete: (FileChoiceResult) -> Void) {
        self.title = title
        complete(result)
    }
}

@MainActor
final class FakePermissionProbe: PermissionProbe {
    private let accessibilityState = OSAllocatedUnfairLock(initialState: (trusted: false, samples: 0))
    private let refused = OSAllocatedUnfairLock(initialState: Set<String>())
    /// The apps in which the user did not allow Addict.
    var refusedApps: Set<String> {
        get { refused.withLock { $0 } }
        set { refused.withLock { $0 = newValue } }
    }
    var accessibility: Bool {
        get { accessibilityState.withLock { $0.trusted } }
        set { accessibilityState.withLock { $0.trusted = newValue } }
    }
    var screen = false
    var seeOtherWindowNames = false
    var accessibilitySamples: Int { accessibilityState.withLock { $0.samples } }
    var accessibilityRequests = 0
    var screenRequests = 0

    nonisolated func accessibilityTrusted() -> Bool {
        accessibilityState.withLock { state in
            state.samples += 1
            return state.trusted
        }
    }
    nonisolated func accessibilityTrusted(for bundleID: String) -> Bool { refused.withLock { !$0.contains(bundleID) } }
    func screenRecordingPreflight() -> Bool { screen }
    func requestAccessibility() { accessibilityRequests += 1 }
    func requestScreenRecording() { screenRequests += 1 }
    func canSeeOtherWindowNames() -> Bool { seeOtherWindowNames }
}

nonisolated private struct FakeAXSelectionProbe: AXSelectionProbe {
    let focused: () -> AXSelection
    let webArea: () -> AXSelection

    init(focused: @escaping () -> AXSelection, webArea: @escaping () -> AXSelection = {
        XCTFail("Web-area fallback was unexpected")
        return .unsupported
    }) {
        self.focused = focused
        self.webArea = webArea
    }

    func focusedSelection() -> AXSelection {
        XCTAssertFalse(Thread.isMainThread)
        return focused()
    }

    func webAreaSelection() -> AXSelection {
        XCTAssertFalse(Thread.isMainThread)
        return webArea()
    }
}

nonisolated private final class NamedSelectionPasteboard: Sendable {
    private let name = UUID().uuidString
    private let acquisitions = OSAllocatedUnfairLock(initialState: 0)
    var pasteboard: NSPasteboard { NSPasteboard(name: NSPasteboard.Name(name)) }
    var reads: Int { acquisitions.withLock { $0 } }

    func acquire() -> NSPasteboard {
        XCTAssertFalse(Thread.isMainThread)
        acquisitions.withLock { $0 += 1 }
        return pasteboard
    }
}

private final class UnreadablePasteboardData: NSObject, NSPasteboardItemDataProvider {
    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem,
                    provideDataForType type: NSPasteboard.PasteboardType) {}
}

@MainActor
private final class FixturePasteEditor: NSTextView, NSWindowDelegate {
    let pasteboard = NSPasteboard.withUniqueName()

    func windowWillReturnFieldEditor(_ sender: NSWindow, to client: Any?) -> Any? {
        isFieldEditor = true
        return self
    }

    override func paste(_ sender: Any?) {
        // Use AppKit's text insertion without accessing the user's clipboard.
        _ = readSelection(from: pasteboard)
    }

    override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        // AppKit enables Paste from the general pasteboard, which is empty on a
        // fresh hosted runner; a disabled item swallows ⌘V without sending paste:.
        if menuItem.action == #selector(paste(_:)) {
            return pasteboard.availableType(from: readablePasteboardTypes) != nil
        }
        return super.validateMenuItem(menuItem)
    }
}

nonisolated private final class FakeSelectionCopier: SelectionCopier, Sendable {
    enum Call: Equatable, Sendable {
        case menu(pid_t)
        case commandC
    }

    private let clipboard: NamedSelectionPasteboard
    private let pid: OSAllocatedUnfairLock<pid_t?>
    private let menuCopy: (@Sendable (NSPasteboard) -> Void)?
    private let commandC: @Sendable (NSPasteboard) -> Void
    private let switchAfter: Call?
    private let copyCalls = OSAllocatedUnfairLock(initialState: [Call]())
    var calls: [Call] { copyCalls.withLock { $0 } }

    init(clipboard: NamedSelectionPasteboard, pid: pid_t? = 123,
         menuCopy: (@Sendable (NSPasteboard) -> Void)? = nil,
         commandC: @escaping @Sendable (NSPasteboard) -> Void = { _ in },
         switchAfter: Call? = nil) {
        self.clipboard = clipboard
        self.pid = OSAllocatedUnfairLock(initialState: pid)
        self.menuCopy = menuCopy
        self.commandC = commandC
        self.switchAfter = switchAfter
    }

    func frontPID() -> pid_t? {
        XCTAssertFalse(Thread.isMainThread)
        return pid.withLock { $0 }
    }

    func pressMenuCopy(pid: pid_t) -> Bool {
        XCTAssertFalse(Thread.isMainThread)
        let call = Call.menu(pid)
        copyCalls.withLock { $0.append(call) }
        guard let menuCopy else { return false }
        menuCopy(clipboard.pasteboard)
        if switchAfter == call { self.pid.withLock { $0 = 456 } }
        return true
    }

    func postCommandC() {
        XCTAssertFalse(Thread.isMainThread)
        copyCalls.withLock { $0.append(.commandC) }
        commandC(clipboard.pasteboard)
        if switchAfter == .commandC { pid.withLock { $0 = 456 } }
    }
}

nonisolated private final class FixtureImage: ForeignImage {
    let token: UInt64

    init(token: UInt64) { self.token = token }

    func identity() -> UInt64 { token }
}

final class LookupBridgeTests: XCTestCase {
    @MainActor
    func testMainMenuProvidesStandardEditKeyEquivalents() throws {
        let previousMenu = NSApp.mainMenu
        defer { NSApp.mainMenu = previousMenu }
        NSApp.mainMenu = nil
        let delegate = AppDelegate(dispatch: { _ in true })
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))

        let menu = try XCTUnwrap(NSApp.mainMenu)
        XCTAssertEqual(menu.items.map(\.title), ["Addict", "Edit"])
        let appMenu = try XCTUnwrap(menu.item(withTitle: "Addict")?.submenu)
        let quit = try XCTUnwrap(appMenu.item(withTitle: "Quit Addict"))
        XCTAssertTrue(quit.target === delegate)
        XCTAssertEqual(quit.keyEquivalent, "q")
        XCTAssertEqual(quit.keyEquivalentModifierMask, [.command])

        let edit = try XCTUnwrap(menu.item(withTitle: "Edit")?.submenu)
        // AppKit appends system commands such as Dictation and Emoji & Symbols.
        let items = Array(edit.items.filter { !$0.isSeparatorItem }.prefix(6))
        XCTAssertEqual(items.map(\.title), ["Undo", "Redo", "Cut", "Copy", "Paste", "Select All"])
        XCTAssertEqual(items.map { $0.action.map(NSStringFromSelector) },
                       ["undo:", "redo:", "cut:", "copy:", "paste:", "selectAll:"])
        XCTAssertEqual(items.map(\.keyEquivalent), ["z", "z", "x", "c", "v", "a"])
        XCTAssertEqual(items.map(\.keyEquivalentModifierMask),
                       [.command, [.command, .shift], .command, .command, .command, .command])
        XCTAssertTrue(items.allSatisfy { $0.target == nil })
    }

    @MainActor
    func testCommandVPastesIntoTheLookupField() throws {
        let previousMenu = NSApp.mainMenu
        defer { NSApp.mainMenu = previousMenu }
        NSApp.mainMenu = nil
        let delegate = AppDelegate(dispatch: { _ in true })
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))

        let panel = LookupPanelController { _ in }
        let editor = FixturePasteEditor()
        panel.window.delegate = editor
        panel.show()
        defer {
            panel.window.orderOut(nil)
            editor.pasteboard.releaseGlobally()
        }
        panel.field.selectText(nil)
        XCTAssertTrue(panel.field.currentEditor() === editor)
        XCTAssertTrue(editor.pasteboard.setString("banco", forType: .string))

        let menu = try XCTUnwrap(NSApp.mainMenu)
        let event = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
            windowNumber: panel.window.windowNumber, context: nil, characters: "v",
            charactersIgnoringModifiers: "v", isARepeat: false, keyCode: 9
        ))
        if panel.window.isKeyWindow {
            NSApp.sendEvent(event)
        } else {
            // Hosted runs can edit the field without owning the system key window.
            let paste = try XCTUnwrap(menu.item(withTitle: "Edit")?.submenu?.item(withTitle: "Paste"))
            paste.target = panel.window.firstResponder
            XCTAssertTrue(menu.performKeyEquivalent(with: event))
        }
        XCTAssertEqual(editor.string, "banco")
    }

    @MainActor
    func testStatusMenuAndSystemReopen() throws {
        var reopens = 0
        let delegate = AppDelegate(dispatch: { event in
            if case .reopened = event { reopens += 1 }
            return true
        })
        let menu = delegate.makeStatusMenu()
        XCTAssertEqual(menu.items.map(\.title),
                       ["Show", "Settings…", "Check for Updates…", "About Addict", "Quit Addict", "Update available…"])
        XCTAssertEqual(menu.items.map(\.isHidden), [false, false, false, false, false, true])
        // The updater is not started in a hosted test, so Sparkle cannot check.
        XCTAssertEqual(menu.items.map(\.isEnabled), [true, true, false, true, true, false])
        XCTAssertFalse(menu.autoenablesItems)
        XCTAssertEqual(menu.items[2].action, menu.items[5].action)
        let show = menu.items[0]
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(show.action), to: show.target, from: show))
        XCTAssertFalse(delegate.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false))
        XCTAssertEqual(reopens, 2)
    }

    @MainActor
    func testAboutWindowReusesItsWindowAndShowsTheBridgeCredits() async throws {
        let info = aboutInfo()
        let about = AboutWindow()
        about.show()
        defer { about.tearDown() }
        let window = try XCTUnwrap(about.window)
        about.show()
        XCTAssertTrue(about.window === window)
        XCTAssertTrue(window.isVisible)
        XCTAssertEqual(window.title, info.windowTitle)

        let app = AXUIElementCreateApplication(getpid())
        var windows: CFTypeRef?
        XCTAssertEqual(AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &windows), .success)
        window.contentView?.layoutSubtreeIfNeeded()
        for label in [info.aboutLabel, info.creditsLabel, info.name, info.summary, info.versionLabel,
                      info.version, info.licenseLabel, info.license, info.sourceLabel, info.repositoryText] {
            XCTAssertNotNil(swiftUIElement(in: window, label: label), "Missing About text: \(label)")
        }
        let creditsTab = try XCTUnwrap(accessibilityElement(in: window) {
            $0.accessibilityLabel?() == info.creditsLabel && $0.accessibilityPerformPress != nil
        })
        // The segmented control can report false even when the selected page changes.
        _ = creditsTab.accessibilityPerformPress?()
        try await waitFor { self.swiftUIElement(in: window, label: info.sections.last?.title ?? "") != nil }
        for section in info.sections {
            XCTAssertNotNil(swiftUIElement(in: window, label: section.title))
            for row in section.rows {
                XCTAssertNotNil(swiftUIElement(in: window, label: row.name), "Missing credit row: \(row.name)")
                XCTAssertNotNil(swiftUIElement(in: window, label: row.credit), "Missing credit for \(row.name)")
                XCTAssertNotNil(swiftUIElement(in: window, label: row.license), "Missing license for \(row.name)")
            }
        }

        let escape = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53
        ))
        window.sendEvent(escape)
        XCTAssertFalse(window.isVisible)
        about.show()
        XCTAssertTrue(about.window === window)
        XCTAssertTrue(window.isVisible)
    }

    @MainActor
    func testQuitFinishesOnTheControllerEffectDuringTheModalRunLoop() async throws {
        let snapshot = try await fixtureSnapshot()
        var requests = 0
        var replies = 0
        var delivered = false
        var repliedAfterDelivery = false
        let delegate = AppDelegate(dispatch: { event in
            if case .quitRequested = event { requests += 1 }
            return true
        }, quitLimit: 0.2, replyToTermination: { _ in
            repliedAfterDelivery = delivered
            replies += 1
        })
        XCTAssertEqual(delegate.applicationShouldTerminate(NSApp), .terminateLater)
        XCTAssertEqual(delegate.applicationShouldTerminate(NSApp), .terminateLater)
        XCTAssertEqual(requests, 1)

        let renderer = MainQueueRenderer { snapshot, effects, _ in
            delivered = true
            delegate.apply(snapshot, effects: effects)
        }
        renderer.render(snapshot: snapshot, effects: [.quit])
        driveModalRunLoop { replies == 1 }
        XCTAssertTrue(delivered)
        XCTAssertTrue(repliedAfterDelivery)
        XCTAssertEqual(replies, 1)
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(replies, 1)
        XCTAssertEqual(delegate.applicationShouldTerminate(NSApp), .terminateNow)
        XCTAssertEqual(requests, 1)
    }

    @MainActor
    func testQuitFinishesAtTheDeadlineWithoutAControllerEffect() async throws {
        let snapshot = try await fixtureSnapshot()
        var requests = 0
        var replies = 0
        let delegate = AppDelegate(dispatch: { event in
            if case .quitRequested = event { requests += 1 }
            return true
        }, quitLimit: 0.02, replyToTermination: { _ in replies += 1 })
        XCTAssertEqual(delegate.applicationShouldTerminate(NSApp), .terminateLater)
        XCTAssertEqual(replies, 0)
        driveModalRunLoop { replies == 1 }
        XCTAssertEqual(replies, 1)
        delegate.apply(snapshot, effects: [.quit])
        XCTAssertEqual(replies, 1)
        XCTAssertEqual(requests, 1)
    }

    @MainActor
    func testFatalStateTerminatesImmediatelyWithoutATimerReply() async throws {
        let snapshot = try await fixtureSnapshot()
        let fatal = Fatal(heading: "Addict encountered an error", text: "Restart Addict to continue.",
                          restart: "Restart")
        var requests = 0
        var replies = 0
        let delegate = AppDelegate(dispatch: { event in
            if case .quitRequested = event { requests += 1 }
            // Accept the request so the fatal state controls the termination decision.
            return true
        }, quitLimit: 0.02, replyToTermination: { _ in replies += 1 })

        let existingWindows = Set(NSApp.windows.map(ObjectIdentifier.init))
        delegate.apply(snapshot.withPanelState(fatal: fatal), effects: [])
        let fatalWindows = NSApp.windows.filter { !existingWindows.contains(ObjectIdentifier($0)) }
        defer { fatalWindows.forEach { $0.orderOut(nil) } }

        XCTAssertEqual(delegate.applicationShouldTerminate(NSApp), .terminateNow)
        XCTAssertEqual(requests, 1)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(replies, 0)
        XCTAssertEqual(delegate.applicationShouldTerminate(NSApp), .terminateNow)
        XCTAssertEqual(requests, 1)
    }

    @MainActor
    func testRestartInProgressTerminatesImmediatelyWithoutATimerReply() async throws {
        var replacementPID: String?
        let handlers = EffectHandlers(relaunch: { _, configuration, _ in
            // Leave the relaunch in progress by withholding its completion.
            replacementPID = configuration.environment["ADDICT_REPLACES_PID"]
        }) { _ in }
        var requests = 0
        var replies = 0
        let delegate = AppDelegate(dispatch: { event in
            if case .quitRequested = event { requests += 1 }
            return true
        }, quitLimit: 0.02, replyToTermination: { _ in replies += 1 }, handlers: handlers)

        handlers.restart()
        XCTAssertTrue(handlers.restarting)
        XCTAssertEqual(replacementPID, String(getpid()))
        XCTAssertEqual(delegate.applicationShouldTerminate(NSApp), .terminateNow)
        XCTAssertEqual(requests, 1)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(replies, 0)
        XCTAssertEqual(delegate.applicationShouldTerminate(NSApp), .terminateNow)
        XCTAssertEqual(requests, 1)
    }

    @MainActor
    func testSecondLaunchExitsAfterSignalingTheResidentAndIgnoresTheReplacementPID() {
        let launchDate = Date(timeIntervalSince1970: 1)
        let older = SingleInstance.Launch(pid: 30, date: launchDate)
        let later = SingleInstance.Launch(pid: 10, date: launchDate.addingTimeInterval(1))
        let simultaneous = SingleInstance.Launch(pid: 20, date: launchDate)
        var signaled: [pid_t] = []
        var waited: [pid_t] = []
        var exits = 0

        func yields(_ current: SingleInstance.Launch, among launches: [SingleInstance.Launch],
                    replacing replacedPID: pid_t? = nil, terminating: pid_t? = nil) -> Bool {
            SingleInstance.yieldToResident(
                current: current, replacedPID: replacedPID, runningLaunches: { launches },
                reopen: { signaled.append($0) }, waitForTermination: { pid, _ in
                    XCTAssertEqual(signaled.last, pid)
                    waited.append(pid)
                    return pid == terminating
                }, exit: { exits += 1 }
            )
        }

        XCTAssertTrue(yields(later, among: [later, older]))
        XCTAssertFalse(yields(later, among: [later, older], replacing: older.pid))
        XCTAssertFalse(yields(later, among: [later, older], terminating: older.pid))
        XCTAssertFalse(yields(older, among: [older, later]))
        XCTAssertTrue(yields(older, among: [older, simultaneous]))
        XCTAssertFalse(yields(simultaneous, among: [simultaneous, older]))
        XCTAssertTrue(yields(later, among: [later, older, simultaneous], terminating: older.pid))
        XCTAssertEqual(signaled, [30, 30, 20, 30, 20])
        XCTAssertEqual(waited, signaled)
        XCTAssertEqual(exits, 3)
    }

    @MainActor
    func testTypedLookupThroughTheProductionBridge() async throws {
        XCTAssertTrue(Thread.isMainThread)
        XCTAssertTrue(NSApplication.shared.isRunning)
        XCTAssertEqual(ProcessInfo.processInfo.environment["ADDICT_HOSTED_TEST"], "1")

        let files = FileManager.default
        let temporary = files.temporaryDirectory.appending(path: UUID().uuidString)
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(
            forResource: "FixtureProfile", withExtension: nil
        ))
        try files.copyItem(at: fixture, to: temporary)
        defer { try? files.removeItem(at: temporary) }

        let panel = LookupPanelController { _ in }
        // Simulate text already entered locally when older snapshots reach AppKit.
        panel.field.stringValue = "bank"
        var snapshots: [LookupSnapshot] = []
        var panelEffects: [String] = []
        var effectFields: [String] = []
        var acceptingRenders = true
        let renderer = MainQueueRenderer { snapshot, effects, callbackOnMain in
            guard acceptingRenders else { return }
            XCTAssertFalse(callbackOnMain, "The Rust renderer must run off the main thread")
            XCTAssertTrue(Thread.isMainThread, "AppKit must run on the main thread")
            XCTAssertEqual(snapshot.revision, (snapshots.last?.revision ?? 0) + 1)
            if let previous = snapshots.last {
                XCTAssertGreaterThanOrEqual(snapshot.fieldRevision, previous.fieldRevision)
            }
            panel.apply(snapshot)
            XCTAssertEqual(panel.field.stringValue, "bank", "Unchanged field revisions preserve typing")
            snapshots.append(snapshot)
            for effect in effects {
                switch effect {
                case .showPanel(readSequence: nil): panelEffects.append("show")
                case .hidePanel: panelEffects.append("hide")
                default: continue
                }
                effectFields.append(snapshot.fieldText)
            }
        }

        var controller: LookupController? = try startLookup(
            in: Profile.fixture(at: temporary), keyStore: FakeKeyStore(), renderer: renderer
        )
        defer {
            acceptingRenders = false
            controller = nil
        }

        let events: [LookupEvent] = [
            .reopened, .fieldEdited(text: "b", replaced: false, source: nil),
            .fieldEdited(text: "ban", replaced: false, source: nil), .fieldEdited(text: "bank", replaced: false, source: nil),
            .fieldSubmitted, .dismissPressed, .panelClosed, .reopened
        ]
        for event in events {
            XCTAssertEqual(controller?.dispatch(event: event), true)
        }

        let expectedEffects = ["show", "hide", "show"]
        let definition = "the ground alongside a river"
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(10))
        // Yield to NSApplication's main run loop so DispatchQueue.main drains on the real main thread.
        while clock.now < deadline {
            if panelEffects.count >= expectedEffects.count,
               snapshots.last?.downloads.indexes?.definitions == .open,
               snapshots.last?.article?.definitions.contains(definition) == true {
                break
            }
            try await Task.sleep(for: .milliseconds(20))
        }

        XCTAssertGreaterThanOrEqual(snapshots.count, 4)
        XCTAssertTrue(snapshots.contains { $0.fieldText == "ban" })
        XCTAssertEqual(snapshots.last?.fieldText, "bank")
        XCTAssertEqual(snapshots.last?.article?.headword, "bank")
        XCTAssertTrue(snapshots.last?.article?.definitions.contains(definition) == true)
        XCTAssertEqual(panelEffects, expectedEffects)
        XCTAssertEqual(effectFields, ["", "bank", "bank"])
        let article = try XCTUnwrap(snapshots.last?.article)
        XCTAssertEqual(article.contents.senses.map(\.definition), article.definitions)
        XCTAssertEqual(Set(article.definitions), [definition, "a financial institution"])
        let answered = try XCTUnwrap(snapshots.last)
        XCTAssertEqual(answered.articleId.text, answered.textNumber)
        XCTAssertEqual(answered.settings.reading, .en)
        XCTAssertEqual(answered.downloads.indexes?.definitions, .open)
        XCTAssertNil(answered.playback)
        XCTAssertNil(answered.fatal)
        XCTAssertEqual(controller?.dispatch(event: .senseChosen(article: answered.articleId, index: 1)), true)
        try await waitFor { snapshots.last?.choiceRevision == answered.choiceRevision + 1 }
        XCTAssertEqual(snapshots.last?.choice, .sense(index: 1))
    }

    @MainActor
    func testControllerBatchesKeepEffectsAndOpaqueImageThroughCancellation() async throws {
        let files = FileManager.default
        let temporary = files.temporaryDirectory.appending(path: UUID().uuidString)
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(
            forResource: "FixtureProfile", withExtension: nil
        ))
        try files.copyItem(at: fixture, to: temporary)
        defer { try? files.removeItem(at: temporary) }

        var controller: LookupController?
        defer { controller = nil }
        var revision: UInt64 = 0
        let firstRead = UInt64.max - 10
        let secondRead = firstRead + 1
        var reads: [UInt64] = []
        var readSequences: [UInt64] = []
        var cancelled: [UInt64] = []
        var pickers: [UInt64] = []
        var recognition: [UInt64] = []
        var terminal: [UInt64] = []
        var selectionResults: [SelectionResult] = []
        var sourceErrors: Set<String> = []
        weak var capturedImage: FixtureImage?
        let token = UInt64.max - 20
        let panel = LookupPanelController { _ in }
        let dispatch: (LookupEvent) -> Void = { event in
            switch event {
            case let .selectionRead(id, result):
                selectionResults.append(result)
                terminal.append(id)
            case let .areaCaptured(id, result, captureMs):
                guard case .failed(failure: .noPermission) = result else {
                    return XCTFail("Expected capture permission denial")
                }
                XCTAssertNil(captureMs)
                terminal.append(id)
            case let .textRecognized(id, result, timing):
                XCTAssertEqual(result, .failed(failure: .noImage))
                XCTAssertNil(timing.captureMs)
                XCTAssertNotNil(timing.recognitionMs)
                XCTAssertNil(timing.childPeakRssBytes)
                terminal.append(id)
            default:
                break
            }
            XCTAssertEqual(controller?.dispatch(event: event), true)
        }
        let readSuperseded = DispatchSemaphore(value: 0)
        let reader = SelectionReader(makeProbe: { _ in
            FakeAXSelectionProbe(focused: {
                if readSuperseded.wait(timeout: .now() + 2) != .success {
                    XCTFail("The first selection read was not superseded")
                } else {
                    readSuperseded.signal()
                }
                return .unsupported
            }, webArea: { .unsupported })
        }, accessibilityTrusted: { true }, dispatch: dispatch)
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "AccessibilityRequested")
        defaults.set(true, forKey: "ScreenRecordingRequested")
        let handlers = EffectHandlers(
            permissions: PermissionService(probe: FakePermissionProbe(), defaults: defaults),
            selectionReader: reader, dispatch: dispatch
        )

        let renderer = MainQueueRenderer { snapshot, effects, callbackOnMain in
            guard controller != nil else { return }
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertFalse(callbackOnMain)
            XCTAssertEqual(snapshot.revision, revision + 1)
            revision = snapshot.revision
            XCTAssertEqual(snapshot.permissions, Permissions(accessibility: .denied, screenRecording: .denied))
            XCTAssertEqual(snapshot.backTooltip, "Back (⌘[)")
            if let failure = snapshot.sourceFailure { sourceErrors.insert(failure) }
            for effect in effects {
                switch effect {
                case let .readSelection(id, sequence, mode):
                    XCTAssertEqual(mode, .selection)
                    reads.append(id)
                    readSequences.append(sequence)
                    XCTAssertEqual(sequence, snapshot.readSequence)
                case let .cancel(id):
                    cancelled.append(id)
                    handlers.perform(effect, panel: panel)
                    if id == reads.first { readSuperseded.signal() }
                    continue
                case let .captureArea(id, sequence, activationToken):
                    pickers.append(id)
                    XCTAssertEqual(sequence, secondRead)
                    if activationToken == "fixture-image" {
                        let image = FixtureImage(token: token)
                        capturedImage = image
                        XCTAssertEqual(controller?.dispatch(event: .pickerStarted(id: id)), true)
                        XCTAssertEqual(controller?.dispatch(event: .areaCaptured(
                            id: id, result: .success(image: image), captureMs: 41
                        )), true)
                        terminal.append(id)
                        continue
                    }
                    XCTAssertEqual(activationToken, "fixture-denied")
                case let .recognize(id, image, language, sequence):
                    recognition.append(id)
                    XCTAssertEqual(language, .en)
                    XCTAssertEqual(sequence, secondRead)
                    XCTAssertEqual(image.identity(), token)
                    XCTAssertTrue((image as? FixtureImage) === capturedImage)
                default:
                    break
                }
                handlers.perform(effect, panel: panel)
            }
        }

        let hint = InstallHint(engine: nil, data: nil)
        controller = try LookupController.start(
            profile: Profile.fixture(at: temporary),
            capabilities: PlatformCapabilities(
                name: "Fixture", keyLocationHint: "Fixture key store", keyStoreHint: nil, shortcutsHint: nil, hasCapture: true, readBeforeShow: true,
                ocrLanguages: [.en], installHints: InstallHints(en: hint, es: hint, ca: hint, ru: hint),
                backShortcut: "⌘[", forwardShortcut: "⌘]",
                firstRun: FirstRunWording(shortcutsBody: "", readFallback: "", captureFallback: "", permissionNote: nil, home: "")
            ),
            facts: StartupFacts(
                accessibility: .denied, screenRecording: .denied, key: .failed(failure: .missing),
                recording: false, release: "fixture-release", loginItem: nil, bindings: nil,
                interface: Interface(choice: .system, system: .en)
            ),
            renderer: renderer
        )

        // Keep the first probe open until the second press cancels it.
        XCTAssertEqual(controller?.dispatch(event: .readPressed(sequence: firstRead)), true)
        XCTAssertEqual(controller?.dispatch(event: .readPressed(sequence: secondRead)), true)
        try await waitFor { reads.count == 2 && sourceErrors.count == 1 }
        XCTAssertEqual(readSequences, [firstRead, secondRead])
        XCTAssertEqual(cancelled, Array(reads.prefix(1)))
        XCTAssertEqual(terminal, reads)
        XCTAssertEqual(selectionResults, [.failed(failure: .cancelled), .failed(failure: .unavailable)])

        XCTAssertEqual(controller?.dispatch(event: .capturePressed(activationToken: "fixture-denied")), true)
        try await waitFor { pickers.count == 1 && sourceErrors.count == 2 }
        XCTAssertEqual(controller?.dispatch(event: .capturePressed(activationToken: "fixture-image")), true)
        try await waitFor { recognition.count == 1 && sourceErrors.count == 3 && capturedImage == nil }
        XCTAssertEqual(pickers.count, 2)
        XCTAssertEqual(terminal, reads + pickers + recognition)
        XCTAssertEqual(Set(terminal).count, terminal.count)
    }

    @MainActor
    func testShellHandlersReturnOneResultAndPublishAStoredKeyFirst() async {
        let panel = LookupPanelController { _ in }
        let request = UInt64.max - 6
        let fixtureKey = "fixture-only"
        var events: [LookupEvent] = []
        let keyStore = FakeKeyStore()
        let loginItem = FakeLoginItem()
        loginItem.failure = .unavailable
        let handlers = EffectHandlers(keyStore: keyStore, loginItem: loginItem) { events.append($0) }
        for effect: PanelEffect in [
            .chooseFile(id: request), .play(id: request + 1, path: Data([0x61, 0xff])),
            .storeKey(id: request + 2, key: fixtureKey), .setLoginItem(id: request + 3, on: true),
            .cancel(id: request + 2), .readLoginItem
        ] {
            handlers.perform(effect, panel: panel)
        }
        XCTAssertEqual(events.count, 6)
        guard events.count == 6 else { return }
        guard case let .fileChosen(fileId, file) = events[0],
              case let .played(playId, playback) = events[1],
              case let .keyChanged(.loaded(key)) = events[2],
              case let .keyStored(keyId, keyResult) = events[3],
              case let .loginItemSet(loginId, login, runnerMissing) = events[4],
              case let .loginItemRead(shown, readRunnerMissing) = events[5] else {
            return XCTFail("Expected one matching response per effect, with key change before store completion")
        }
        XCTAssertEqual(fileId, request)
        XCTAssertEqual(file, .failed(failure: .unavailable))
        XCTAssertEqual(playId, request + 1)
        guard case .failed(failure: .failed) = playback else { return XCTFail("Expected playback failure") }
        XCTAssertEqual(key, fixtureKey)
        XCTAssertEqual(keyId, request + 2)
        XCTAssertEqual(keyResult, .success)
        XCTAssertEqual(loginId, request + 3)
        XCTAssertEqual(login, .failed(failure: .unavailable))
        XCTAssertFalse(runnerMissing)
        XCTAssertEqual(shown, LoginItemShown(on: false, legacy: false))
        XCTAssertFalse(readRunnerMissing)

        events.removeAll()
        handlers.perform(.removeKey(id: request), panel: panel)
        XCTAssertEqual(events.count, 2)
        guard events.count == 2, case .keyChanged(key: .failed(failure: .missing)) = events[0],
              case let .keyRemoved(id: removedID, result: .success) = events[1], removedID == request else {
            return XCTFail("Expected missing key before removal completion")
        }

        keyStore.result = .failed(failure: .unavailable)
        events.removeAll()
        handlers.perform(.storeKey(id: request, key: fixtureKey), panel: panel)
        XCTAssertEqual(events.count, 1)
        guard case let .keyStored(id, result)? = events.first else { return XCTFail("Expected key-store failure") }
        XCTAssertEqual(id, request)
        XCTAssertEqual(result, .failed(failure: .unavailable))
    }

    @MainActor
    func testPanelCommandCommaHidesPanelAndOpensLastSettingsTab() async throws {
        let snapshot = try await fixtureSnapshot(typing: "bank")
        var events: [LookupEvent] = []
        let handlers = EffectHandlers { events.append($0) }
        let panel = handlers.makePanel()
        defer {
            panel.hide()
            handlers.settings.tearDown()
        }
        handlers.settings.apply(snapshot)
        handlers.settings.show(.dictionaries)
        let window = try XCTUnwrap(handlers.settings.window)
        window.close()
        panel.apply(snapshot)
        panel.show()
        XCTAssertTrue(panel.window.isKeyWindow)
        events.removeAll()

        try sendKey(",", to: panel)

        XCTAssertEqual(handlers.settings.selectedTab, .dictionaries)
        XCTAssertTrue(window.isVisible)
        // The floating panel hides so it does not cover Settings, and reports it like any shell hide.
        XCTAssertFalse(panel.window.isVisible)
        XCTAssertEqual(events.count, 2)
        guard case .panelClosed? = events.first else { return XCTFail("Expected PanelClosed") }
        guard case .settingsOpened? = events.last else { return XCTFail("Expected SettingsOpened") }
    }

    @MainActor
    func testPanelAddDeepLKeyHidesPanelAndOpensDeepLSettingsTab() async throws {
        let snapshot = try await fixtureSnapshot(typing: "bank")
        let noKey = Answer(label: "", word: nil, sentence: nil, pills: [], missing: nil,
                           source: "", whole: nil, noKey: true)
        var events: [LookupEvent] = []
        let handlers = EffectHandlers { events.append($0) }
        let panel = handlers.makePanel()
        defer {
            panel.hide()
            handlers.settings.tearDown()
        }
        handlers.settings.apply(snapshot)
        handlers.settings.show(.general)
        let window = try XCTUnwrap(handlers.settings.window)
        window.close()
        panel.apply(snapshot.withPanelState(answer: noKey))
        panel.show()
        initializeHostedAccessibility(in: panel)
        events.removeAll()

        try pressSwiftUIControl(in: panel, label: snapshot.panelLabels.addKey)

        XCTAssertEqual(handlers.settings.selectedTab, .deepL)
        XCTAssertTrue(window.isVisible)
        // The floating panel hides so it does not cover Settings, and reports it like any shell hide.
        XCTAssertFalse(panel.window.isVisible)
        XCTAssertEqual(events.count, 2)
        guard case .panelClosed? = events.first else { return XCTFail("Expected PanelClosed") }
        guard case .settingsOpened? = events.last else { return XCTFail("Expected SettingsOpened") }
    }

    @MainActor
    func testMainAppLoginItemMapsServiceOutcomes() {
        var status: SMAppService.Status = .notRegistered
        var nextStatus: SMAppService.Status = .enabled
        var registerCalls = 0
        var unregisterCalls = 0
        var registrationError: NSError?
        let loginItem = MainAppLoginItem(status: { status }, register: {
            registerCalls += 1
            if let registrationError { throw registrationError }
            status = nextStatus
        }, unregister: {
            unregisterCalls += 1
            status = .notRegistered
        })

        XCTAssertEqual(loginItem.set(true), .success(state: .done(on: true)))
        XCTAssertEqual(registerCalls, 1)
        XCTAssertEqual(loginItem.set(false), .success(state: .done(on: false)))
        XCTAssertEqual(unregisterCalls, 1)

        nextStatus = .requiresApproval
        XCTAssertEqual(loginItem.set(true), .failed(failure: .refused))
        XCTAssertEqual(registerCalls, 2)

        status = .notRegistered
        let failure = NSError(domain: "LoginItemFixture", code: 7,
                              userInfo: [NSLocalizedDescriptionKey: "Registration failed in fixture"])
        registrationError = failure
        XCTAssertEqual(loginItem.set(true), .failed(failure: .failed(detail: failure.localizedDescription)))
        XCTAssertEqual(registerCalls, 3)
    }

    @MainActor
    func testKeychainSaveFailureUsesSystemMessageWithoutKey() throws {
        let key = "synthetic-save-failure-key:fx"
        let status = errSecAuthFailed
        let message = try XCTUnwrap(SecCopyErrorMessageString(status, nil) as String?)
        var addCalls = 0
        let store = KeychainStore(add: { item in
            addCalls += 1
            let data = (item as NSDictionary)[kSecValueData as String] as? Data
            XCTAssertTrue(data == Data(key.utf8))
            return status
        })

        guard case let .failed(failure: .failed(detail)) = store.save(key) else {
            return XCTFail("Expected a Keychain save failure")
        }
        XCTAssertEqual(addCalls, 1)
        XCTAssertFalse(detail.contains(key))
        XCTAssertTrue(detail == message)
    }

    @MainActor
    func testFirstRunWindowFollowsOfferAndPresentationCounter() async throws {
        let snapshot = try await fixtureSnapshot()
        let labels = snapshot.offerLabels
        let id: UInt64 = 17
        let index = AddictBridge.Published(
            name: "oewn", format: 1, size: 2_000_000, sha256: "",
            title: "Open English WordNet", sizeText: "2 MB", credit: "Fixture credit"
        )
        let running = QueueRow(
            index: index, state: .running(received: 1_000_000), statusText: "Installing…",
            percent: 50, reason: nil
        )
        let progress = OfferProgress(
            current: "Installing oewn…", bytes: "1 of 2 MB", counts: "1 to go",
            fraction: 0.5, step: "Installing 1 of 1"
        )
        let shortcut = FirstRunShortcut(
            action: .read, title: snapshot.settingsLabels.readShortcut,
            description: "Reads fixture text", binding: "⌃⌥A"
        )
        let captureShortcut = FirstRunShortcut(
            action: .capture, title: snapshot.settingsLabels.captureShortcut,
            description: "Reads text from an area you draw", binding: "⌃⌥⇧A"
        )
        let capabilities = Profile.capabilities
        XCTAssertTrue(capabilities.hasCapture)
        XCTAssertEqual(capabilities.ocrLanguages, [.en, .es, .ru, .ca])
        let wording = capabilities.firstRun
        let permissionNote = try XCTUnwrap(wording.permissionNote)
        XCTAssertEqual(permissionNote, Profile.permissionNote())
        XCTAssertEqual(Profile.permissionNote(on: .accessibility), "Addict asks for each permission from its explainer the first time you use Read or Capture: Accessibility for reading the selection, Screen Recording for reading an area. Addict reads only what you select or draw, on this Mac.")
        let total = "For My language: Russian · about 2 MB in all."
        let ready = "Addict lives in the menu bar."
        let recoveryEyebrow = "Fixture recovery eyebrow"
        var events: [LookupEvent] = []
        let firstRun = FirstRunWindow { events.append($0) }
        var presented = 0
        firstRun.willPresent = { presented += 1 }
        defer { firstRun.tearDown() }

        func apply(_ phase: OfferPhase?, step: String? = nil, present: UInt64 = 1,
                   recovery: Bool = false, listed: [AddictBridge.Published]? = nil,
                   queue: [QueueRow]? = nil, progress: OfferProgress? = nil) {
            let offer = phase.map {
                Offer(id: recovery ? id + 1 : id, recovery: recovery, myLanguage: .ru,
                      listed: listed ?? [index], phase: $0, queue: queue, progress: progress,
                      firstRun: recovery ? nil : FirstRun(
                        stepLine: step, totalLine: total, shortcutsBody: wording.shortcutsBody,
                        shortcuts: [shortcut, captureShortcut], howItWorks: [permissionNote], readyLine: ready
                      ), eyebrow: recovery ? recoveryEyebrow : labels.eyebrow)
            }
            firstRun.apply(snapshot.withPanelState(downloads: Downloads(
                indexes: snapshot.downloads.indexes, offer: offer, settingsBusy: false,
                settingsLine: "", import: snapshot.downloads.import, present: present
            )))
        }

        func expectText(_ label: String, in window: NSWindow) async throws {
            try await waitFor {
                window.contentView?.layoutSubtreeIfNeeded()
                return swiftUIElement(in: window, label: label) != nil
            }
        }

        func key(_ characters: String, code: UInt16, in window: NSWindow) throws {
            let event = try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
            ))
            window.sendEvent(event)
        }

        apply(.listing(step: .myLanguage), step: "Step 1 of 3")
        let window = try XCTUnwrap(firstRun.window)
        XCTAssertTrue(window.isVisible)
        XCTAssertEqual(window.title, labels.windowTitle)
        XCTAssertEqual(presented, 1)
        apply(.listing(step: .myLanguage), step: "Step 1 of 3")
        // Initialize SwiftUI's accessibility provider when this test runs by itself.
        let app = AXUIElementCreateApplication(getpid())
        var windows: CFTypeRef?
        XCTAssertEqual(AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &windows), .success)
        try await expectText("Step 1 of 3", in: window)
        XCTAssertEqual(events.count, 1)
        guard case .offerPresented(id) = events.first else { return XCTFail("Expected OfferPresented") }

        try key("\r", code: 36, in: window)
        try await waitFor { events.count == 2 }
        guard case .offerContinuePressed(id) = events.last else { return XCTFail("Expected Continue on Return") }

        apply(.listing(step: .shortcuts), step: "Step 2 of 3")
        try await expectText(shortcut.title, in: window)
        try await expectText(shortcut.binding, in: window)
        try await expectText(captureShortcut.title, in: window)
        try await expectText(captureShortcut.binding, in: window)
        try await expectText(labels.shortcutsHeading, in: window)
        try await expectText("They work in every app. Keep these or click one and press new keys.", in: window)
        XCTAssertEqual(Self.recorderCount(in: try XCTUnwrap(window.contentView)), 2)
        try pressSwiftUIControl(in: window, label: labels.back)
        guard case .offerBackPressed(id) = events.last else { return XCTFail("Expected Back") }
        try pressSwiftUIControl(in: window, label: labels.continueButton)
        guard case .offerContinuePressed(id) = events.last else { return XCTFail("Expected Continue") }

        apply(.listing(step: .confirm), step: "Step 3 of 3", listed: [])
        try await expectText(labels.title, in: window)
        let count = events.count
        try key("\r", code: 36, in: window)
        XCTAssertEqual(events.count, count)

        apply(.listing(step: .confirm), step: "Step 3 of 3")
        try await expectText(index.name, in: window)
        try await expectText(index.title, in: window)
        try await expectText(index.sizeText, in: window)
        try await expectText(total, in: window)
        try pressSwiftUIControl(in: window, label: labels.title)
        guard case .offerDownloadPressed(id) = events.last else { return XCTFail("Expected Download") }

        apply(.installing, step: "Step 3 of 3", queue: [running], progress: progress)
        for label in [labels.installingBody, progress.current, progress.bytes, progress.counts] {
            try await expectText(label, in: window)
        }
        try await expectText(running.statusText, in: window)
        try await expectText(labels.howItWorks, in: window)
        try await expectText(permissionNote, in: window)
        XCTAssertNil(swiftUIElement(in: window, label: labels.retry))
        try pressSwiftUIControl(in: window, label: labels.cancel, value: index.name)
        guard case .offerCancelPressed(id, .some("oewn")) = events.last else {
            return XCTFail("Expected source cancellation")
        }
        try pressSwiftUIControl(in: window, label: labels.cancelAll)
        guard case .offerCancelPressed(id, nil) = events.last else { return XCTFail("Expected Cancel all") }

        let beforeClose = events.count
        window.performClose(nil)
        XCTAssertFalse(window.isVisible)
        XCTAssertEqual(events.count, beforeClose)
        apply(.installing, step: "Step 3 of 3", queue: [running], progress: progress)
        XCTAssertFalse(window.isVisible)
        let failed = QueueRow(index: index, state: .failed(detail: "Fixture failure"),
                              statusText: "Failed", percent: 0, reason: "Fixture failure")
        apply(.ended(heading: "Download finished", text: "Fixture partial result", complete: false),
              present: 2, queue: [failed])
        XCTAssertTrue(window.isVisible)
        try await expectText("Fixture partial result", in: window)
        try await expectText(try XCTUnwrap(failed.reason), in: window)
        try key("\u{1b}", code: 53, in: window)
        XCTAssertFalse(window.isVisible)
        XCTAssertEqual(events.count, beforeClose)

        apply(.ended(heading: "Dictionaries are ready", text: "", complete: true), present: 3)
        XCTAssertTrue(window.isVisible)
        try await expectText(ready, in: window)
        try pressSwiftUIControl(in: window, label: labels.start)
        guard case .offerStartPressed(id) = events.last else { return XCTFail("Expected Start") }
        apply(nil, present: 3)
        XCTAssertNil(firstRun.window)

        apply(.listing(step: .myLanguage), step: "Step 1 of 3", present: 4)
        let second = try XCTUnwrap(firstRun.window)
        try await expectText(labels.notNow, in: second)
        try pressSwiftUIControl(in: second, label: labels.notNow)
        guard case .offerNotNowPressed(id) = events.last else { return XCTFail("Expected Not now") }
        let beforeRecovery = events.count
        apply(.listing(step: nil), present: 5, recovery: true)
        let recovery = try XCTUnwrap(firstRun.window)
        XCTAssertFalse(second.isVisible)
        XCTAssertEqual(recovery.title, labels.title)
        try await expectText(labels.recoveryHeading, in: recovery)
        for label in [labels.back, labels.continueButton, "Step 1 of 3"] {
            XCTAssertNil(swiftUIElement(in: recovery, label: label))
        }
        XCTAssertEqual(events.count, beforeRecovery)

        try pressSwiftUIControl(in: recovery, label: labels.download)
        let recoveryID = id + 1
        guard case .offerDownloadPressed(recoveryID) = events.last else {
            return XCTFail("Expected recovery Download")
        }
        apply(.installing, present: 5, recovery: true, queue: [running], progress: progress)
        for label in [try XCTUnwrap(progress.step), progress.current, labels.retry] {
            try await expectText(label, in: recovery)
        }
        XCTAssertNil(swiftUIElement(in: recovery, label: labels.howItWorks))
        let unnumberedProgress = OfferProgress(
            current: progress.current, bytes: progress.bytes, counts: progress.counts,
            fraction: progress.fraction, step: nil
        )
        apply(.installing, present: 5, recovery: true, queue: [running], progress: unnumberedProgress)
        try await expectText(recoveryEyebrow, in: recovery)
    }

    @MainActor
    func testFirstRunWindowUsesNoQuotedEngineLabelLiterals() async throws {
        let snapshot = try await fixtureSnapshot()
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Addict/FirstRunWindow.swift")
        let swift = try String(contentsOf: source, encoding: .utf8)
        for field in Mirror(reflecting: snapshot.offerLabels).children {
            let label = try XCTUnwrap(field.value as? String)
            XCTAssertFalse(swift.contains(String(reflecting: label)), "Quoted offer label: \(label)")
        }
    }

    @MainActor
    func testSettingsWindowUsesNoQuotedEngineLabelLiterals() async throws {
        let snapshot = try await fixtureSnapshot()
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Addict/SettingsWindow.swift")
        let swift = try String(contentsOf: source, encoding: .utf8)
        for field in Mirror(reflecting: snapshot.settingsLabels).children {
            let labels: [String]
            switch field.value {
            case let label as String: labels = [label]
            case let values as [String]: labels = values
            default: return XCTFail("Unhandled SettingsLabels field: \(field.label ?? "unknown")")
            }
            for label in labels {
                XCTAssertFalse(swift.contains(String(reflecting: label)), "Quoted Settings label: \(label)")
            }
        }
    }

    @MainActor
    func testSettingsWindowUsesSnapshotsAndRoundTripsPreferences() async throws {
        let profile = try fixtureProfile()
        defer { try? FileManager.default.removeItem(at: profile) }
        let path = Profile.fixture(at: profile)
        let keyStore = FakeKeyStore()
        let loginItem = FakeLoginItem()
        let importURL = profile.appending(path: "invalid dictionary.xml")
        try Data("invalid dictionary".utf8).write(to: importURL)
        let chooser = FakeDictionaryChooser()
        var latest: LookupSnapshot?
        var leakedKey = false
        let testKey = "synthetic-settings-key:fx"
        var controller: LookupController?
        let panel = LookupPanelController { _ in }
        let handlers = EffectHandlers(keyStore: keyStore, loginItem: loginItem, chooseFile: chooser.choose) { event in
            _ = controller?.dispatch(event: event)
        }
        let renderer = MainQueueRenderer { view, effects, _ in
            leakedKey = leakedKey || String(describing: view).contains(testKey)
            latest = view
            handlers.settings.apply(view)
            for effect in effects { handlers.perform(effect, panel: panel) }
        }
        controller = try startLookup(in: path, keyStore: keyStore, loginItem: loginItem,
                                     release: "fixture-release", renderer: renderer)
        defer {
            controller = nil
            handlers.settings.window?.close()
        }
        try await waitFor { latest?.settings.languagesRead == true }
        let labels = try XCTUnwrap(latest?.settingsLabels)
        XCTAssertEqual(latest?.settings.keyText, "There is no DeepL key.")

        handlers.settings.show()
        let window = try XCTUnwrap(handlers.settings.window)
        XCTAssertEqual(handlers.settings.selectedTab, .general)
        try await waitFor { loginItem.reads == 2 && latest?.settings.loginSensitive == true }
        window.contentView?.layoutSubtreeIfNeeded()
        var windows: CFTypeRef?
        XCTAssertEqual(AXUIElementCopyAttributeValue(
            AXUIElementCreateApplication(getpid()), kAXWindowsAttribute as CFString, &windows
        ), .success)
        XCTAssertNotNil(swiftUIElement(in: window, label: labels.atOnce))
        let atOnce = try XCTUnwrap(latest).settings.atOnce
        try pressSwiftUIControl(in: window, label: labels.atOnce)
        try await waitFor { latest?.settings.atOnce == !atOnce }

        _ = controller?.dispatch(event: .myLanguageChosen(language: .en))
        _ = controller?.dispatch(event: .englishChosen(english: .gb))
        try await waitFor { latest?.settings.myLanguage == .en && latest?.settings.english == .gb }

        _ = controller?.dispatch(event: .loginItemToggled(on: true))
        try await waitFor { loginItem.on && latest?.settings.loginConfirmed == true }
        _ = controller?.dispatch(event: .loginItemToggled(on: false))
        try await waitFor { !loginItem.on && latest?.settings.loginSensitive == true }
        loginItem.failure = .refused
        _ = controller?.dispatch(event: .loginItemToggled(on: true))
        try await waitFor { latest?.settings.loginLine.hasPrefix("Startup was not changed:") == true }
        window.close()
        loginItem.on = true  // External change in System Settings.
        handlers.settings.show()
        try await waitFor { loginItem.reads == 3 && latest?.settings.loginConfirmed == true }
        XCTAssertEqual(latest?.settings.loginLine, "")

        handlers.settings.show(.dictionaries)
        try pressSwiftUIControl(in: window, label: labels.importButton)
        try await waitFor { chooser.title != nil && latest?.settings.importBusy == false }
        XCTAssertEqual(chooser.title, labels.importTitle)
        XCTAssertEqual(latest?.settings.importText, "")

        chooser.result = .failed(failure: .notLocal)
        try pressSwiftUIControl(in: window, label: labels.importButton)
        try await waitFor { latest?.settings.importText.contains("local") == true }

        // An invalid source still exercises the real import worker and its result.
        chooser.result = .success(path: Data(importURL.path.utf8))
        try pressSwiftUIControl(in: window, label: labels.importButton)
        try await waitFor {
            guard let settings = latest?.settings else { return false }
            return !settings.importBusy && !settings.importText.isEmpty && !settings.importText.contains("document-portal")
        }

        let previousClear = try XCTUnwrap(latest).settings.keyEntryClears
        handlers.settings.show(.deepL)
        try await waitFor { (latest?.settings.keyEntryClears ?? 0) > previousClear }
        XCTAssertEqual(window.title, SettingsTab.deepL.rawValue)
        XCTAssertEqual(latest?.settings.keyPlace, "Saved in the Keychain.")
        XCTAssertNotNil(swiftUIElement(in: window, label: labels.keyNote))
        XCTAssertTrue(handlers.settings.keyEntry.isEmpty)
        handlers.settings.keyEntry = testKey
        try pressSwiftUIControl(in: window, label: labels.saveKey)
        try await waitFor { handlers.settings.keyEntry.isEmpty && latest?.settings.keyRemovable == true }
        XCTAssertEqual(latest?.settings.key, .free)
        XCTAssertTrue(keyStore.key == testKey)
        XCTAssertFalse(leakedKey)

        controller = nil
        latest = nil
        controller = try startLookup(in: path, keyStore: keyStore, loginItem: loginItem,
                                     release: "fixture-release", renderer: renderer)
        try await waitFor {
            latest?.settings.languagesRead == true && latest?.settings.key == .free
                && latest?.settings.myLanguage == .en && latest?.settings.english == .gb
                && latest?.settings.atOnce == !atOnce
        }
        XCTAssertTrue(handlers.settings.keyEntry.isEmpty)

        keyStore.result = .failed(failure: .failed(detail: "test refusal"))
        try pressSwiftUIControl(in: window, label: labels.removeKey)
        try await waitFor { latest?.settings.keyLine == "The key was not removed: test refusal." }
        XCTAssertEqual(latest?.settings.key, .free)
        keyStore.result = .success
        try pressSwiftUIControl(in: window, label: labels.removeKey)
        try await waitFor { latest?.settings.keyText == "There is no DeepL key." && latest?.settings.keyLine == "" }
        XCTAssertNil(keyStore.key)
        XCTAssertFalse(leakedKey)

        let escape = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53
        ))
        window.sendEvent(escape)
        XCTAssertFalse(window.isVisible)
        handlers.settings.show()
        XCTAssertEqual(handlers.settings.selectedTab, .deepL)
        controller = nil
        keyStore.readFailure = .unreadable
        controller = try startLookup(in: path, keyStore: keyStore, loginItem: loginItem,
                                     release: "fixture-release", renderer: renderer)
        try await waitFor { latest?.settings.keyText == "The DeepL key could not be read from the Keychain." }
    }

    @MainActor
    func testLiveKeychainRoundTrip() async throws {
        let store = KeychainStore(service: "io.github.doqhu.Addict.tests", account: UUID().uuidString)
        let interactionDenied = SecCopyErrorMessageString(errSecInteractionNotAllowed, nil) as String?
        let first = "synthetic-live-key:fx"
        let second = "synthetic-live-replacement"
        func requireSuccess(_ result: KeyStoreResult) throws {
            if case let .failed(failure: .failed(detail)) = result, detail == interactionDenied {
                throw XCTSkip("The login Keychain is locked in this session.")
            }
            XCTAssertEqual(result, .success)
        }
        try requireSuccess(store.save(first))
        defer { _ = store.delete() }
        guard case let .loaded(initial) = store.read() else { return XCTFail("Expected a stored fixture") }
        XCTAssertTrue(initial == first)
        try requireSuccess(store.save(second))
        guard case let .loaded(replacement) = store.read() else { return XCTFail("Expected a replacement fixture") }
        XCTAssertTrue(replacement == second)
        try requireSuccess(store.delete())
        try requireSuccess(store.delete())
        guard case .failed(failure: .missing) = store.read() else { return XCTFail("Expected a missing fixture") }
    }

    @MainActor
    func testShortcutDefaultsRebindingClearingAndConfigureEffect() throws {
        let profile = try fixtureProfile()
        defer { try? FileManager.default.removeItem(at: profile) }
        let permissions = PermissionSample.Status(accessibility: .denied, screenRecording: .notDetermined)
        let defaults = Bindings(clipboard: "⌃⌥A", screenshot: "⌃⌥⇧A")
        let rendered = expectation(description: "Settings snapshot")
        var latest: LookupSnapshot?
        let controller = try startLookup(
            in: Profile.fixture(at: profile), permissions: permissions, bindings: defaults,
            keyStore: FakeKeyStore(), renderer: MainQueueRenderer { snapshot, _, _ in
                guard latest == nil else { return }
                latest = snapshot
                rendered.fulfill()
            }
        )
        XCTAssertTrue(controller.dispatch(event: .reopened))
        wait(for: [rendered], timeout: 10)
        let snapshot = try XCTUnwrap(latest)
        // Exercise AppKit and the recorder teardown outside XCTest's async waiter.
        let initial = try autoreleasepool { try Self.checkShortcutRegistration(snapshot: snapshot) }
        XCTAssertEqual(snapshot.settings.bindings, initial)
        XCTAssertEqual(snapshot.permissions.accessibility, .denied)
        XCTAssertEqual(snapshot.permissions.screenRecording, .notDetermined)
    }

    @MainActor
    private static func checkShortcutRegistration(snapshot: LookupSnapshot) throws -> Bindings {
        let preferences = UserDefaults.standard
        let preferenceKeys = ["KeyboardShortcuts_read", "KeyboardShortcuts_capture"]
        let saved = preferenceKeys.map { preferences.object(forKey: $0) }
        let enabled = KeyboardShortcuts.isEnabled
        let probe = FakePermissionProbe()
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let panel = LookupPanelController { _ in }
        var changes: [ShortcutState] = []
        let handlers = EffectHandlers(permissions: PermissionService(probe: probe, defaults: defaults)) {
            if case let .shortcutChanged(state) = $0 { changes.append(state) }
        }
        defer {
            handlers.settings.tearDown()
            handlers.stopShortcuts()
            for (key, value) in zip(preferenceKeys, saved) { preferences.set(value, forKey: key) }
            KeyboardShortcuts.isEnabled = enabled
            defaults.removePersistentDomain(forName: suite)
        }
        KeyboardShortcuts.reset(.read, .capture)
        let initial = Bindings(clipboard: "⌃⌥A", screenshot: "⌃⌥⇧A")
        XCTAssertEqual(handlers.prepareShortcuts(for: panel), .bound(bindings: initial))
        XCTAssertTrue(KeyboardShortcuts.isEnabled(for: .read))
        XCTAssertTrue(KeyboardShortcuts.isEnabled(for: .capture))
        let permissions = handlers.observePermissions(for: panel)
        XCTAssertEqual(permissions.accessibility, .notDetermined)
        XCTAssertEqual(permissions.screenRecording, .notDetermined)
        let newRead = KeyboardShortcuts.Shortcut(.b, modifiers: [.control, .option])
        KeyboardShortcuts.setShortcut(newRead, for: .read)
        KeyboardShortcuts.setShortcut(newRead, for: .read)
        let rebound = Bindings(clipboard: newRead.description, screenshot: initial.screenshot)
        XCTAssertEqual(changes, [.changed(bindings: rebound)])
        XCTAssertEqual(KeyboardShortcuts.getShortcut(for: .read), newRead)
        KeyboardShortcuts.setShortcut(nil, for: .capture)
        let oneBinding = Bindings(clipboard: newRead.description, screenshot: nil)
        XCTAssertEqual(changes.last, .changed(bindings: oneBinding))
        XCTAssertFalse(KeyboardShortcuts.isEnabled(for: .capture))
        XCTAssertEqual(changes.count, 2)

        KeyboardShortcuts.isEnabled = false
        handlers.perform(.bindShortcuts, panel: panel)
        if case .failed = changes.last {} else { XCTFail("Expected registration failure") }
        KeyboardShortcuts.isEnabled = true
        handlers.perform(.bindShortcuts, panel: panel)
        XCTAssertEqual(changes.last, .bound(bindings: oneBinding))
        handlers.settings.apply(snapshot)
        handlers.perform(.configureShortcuts, panel: panel)
        XCTAssertEqual(handlers.settings.selectedTab, .shortcuts)
        let window = try XCTUnwrap(handlers.settings.window)
        XCTAssertEqual(window.title, "Shortcuts")
        XCTAssertTrue(window.isVisible)
        let content = try XCTUnwrap(window.contentView)
        content.layoutSubtreeIfNeeded()
        XCTAssertEqual(Self.recorderCount(in: content), 2)
        XCTAssertEqual(changes.last, .configureAnswered(detail: nil))
        XCTAssertEqual(probe.accessibilityRequests, 0)
        XCTAssertEqual(probe.screenRequests, 0)
        return initial
    }

    @MainActor
    func testPermissionExplainersRequestOnAllowAndFollowPermissionChanges() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let probe = FakePermissionProbe()
        let permissions = PermissionService(probe: probe, defaults: defaults)
        var events: [LookupEvent] = []
        var opened: [URL] = []
        let handlers = EffectHandlers(openURL: { opened.append($0) }, permissions: permissions) { events.append($0) }
        let panel = LookupPanelController { events.append($0) }
        defer { panel.hide() }
        panel.apply(try await fixtureSnapshot(typing: "bank"))
        _ = handlers.observePermissions(for: panel)
        initializeHostedAccessibility(in: panel)

        for (action, state) in [(PermissionAction.read, Explainer.readAsk), (.capture, .captureAsk)] {
            handlers.shortcutPressed(action, panel: panel)
            XCTAssertTrue(panel.window.isVisible)
            XCTAssertTrue(panel.window.styleMask.contains(.nonactivatingPanel))
            XCTAssertEqual(panel.explainer, state)
            try sendKey("\u{1b}", modifiers: [], keyCode: 53, to: panel)
            guard case .dismissPressed = events.last else { return XCTFail("Expected Esc to dismiss") }
            handlers.perform(.hidePanel, panel: panel)
            XCTAssertFalse(panel.window.isVisible)
            XCTAssertNil(panel.explainer)
            handlers.shortcutPressed(action, panel: panel)
            XCTAssertEqual(panel.explainer, state)
        }
        XCTAssertEqual(probe.accessibilityRequests, 0)
        XCTAssertEqual(probe.screenRequests, 0)
        XCTAssertFalse(events.contains { event in
            switch event {
            case .permissionChanged, .readPressed, .capturePressed: true
            default: false
            }
        }, "A blocked shortcut never reaches the controller")

        handlers.shortcutPressed(.read, panel: panel)
        XCTAssertTrue(panel.window.makeFirstResponder(panel.field))
        try sendKey("\r", modifiers: [], keyCode: 36, to: panel)
        guard case .fieldSubmitted = events.last else { return XCTFail("Expected Return to submit the lookup") }
        XCTAssertEqual(probe.accessibilityRequests, 0)
        XCTAssertEqual(panel.explainer, .readAsk)
        panel.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: panel.field))
        XCTAssertNil(panel.explainer)
        func panelCloses() -> Int {
            events.reduce(into: 0) { count, event in
                if case .panelClosed = event { count += 1 }
            }
        }
        // Handing over to macOS hides the panel: it would cover the system dialog and,
        // as the key window, take typing meant for macOS. The next press shows the next step.
        handlers.shortcutPressed(.read, panel: panel)
        try await waitFor { self.swiftUIElement(in: panel.window, label: Explainer.readAsk.button()) != nil }
        var closes = panelCloses()
        try pressSwiftUIControl(in: panel, label: Explainer.readAsk.button())
        try await waitFor { probe.accessibilityRequests == 1 }
        XCTAssertFalse(panel.window.isVisible)
        XCTAssertNil(panel.explainer)
        XCTAssertEqual(panelCloses(), closes + 1)
        XCTAssertEqual(PermissionService(probe: probe, defaults: defaults).sample().status.accessibility, .denied)
        handlers.shortcutPressed(.read, panel: panel)
        XCTAssertEqual(panel.explainer, .readSwitch)
        try await waitFor { self.swiftUIElement(in: panel.window, label: "Open System Settings") != nil }
        closes = panelCloses()
        try pressSwiftUIControl(in: panel, label: "Open System Settings")
        try await waitFor { opened.count == 1 }
        XCTAssertEqual(opened, [PermissionAction.read.settingsURL])
        XCTAssertFalse(panel.window.isVisible)
        XCTAssertNil(panel.explainer)
        XCTAssertEqual(panelCloses(), closes + 1)
        XCTAssertEqual(probe.accessibilityRequests, 1)

        func permissionEvents() -> [PermissionSample.Status] {
            events.compactMap {
                guard case let .permissionChanged(accessibility, screen) = $0 else { return nil }
                return .init(accessibility: accessibility, screenRecording: screen)
            }
        }
        let workspace = NSWorkspace.shared.notificationCenter
        let beforeActivation = probe.accessibilitySamples
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        try await waitFor { probe.accessibilitySamples > beforeActivation }
        XCTAssertEqual(permissionEvents(), [.init(accessibility: .denied, screenRecording: .notDetermined)])

        // A switch explainer the user reopened clears itself when access arrives.
        handlers.shortcutPressed(.read, panel: panel)
        XCTAssertEqual(panel.explainer, .readSwitch)
        probe.accessibility = true
        workspace.post(name: NSWorkspace.didActivateApplicationNotification, object: NSWorkspace.shared)
        try await waitFor { panel.explainer == nil }
        XCTAssertEqual(permissionEvents().last, .init(accessibility: .granted, screenRecording: .notDetermined))
        handlers.shortcutPressed(.capture, panel: panel)
        XCTAssertEqual(panel.explainer, .captureAsk)
        handlers.shortcutPressed(.read, panel: panel)
        XCTAssertNil(panel.explainer)
        handlers.shortcutPressed(.read, panel: panel)
        let sequences = events.compactMap { event -> UInt64? in
            if case let .readPressed(sequence) = event { return sequence }
            return nil
        }
        XCTAssertEqual(sequences, [1, 2])

        handlers.shortcutPressed(.capture, panel: panel)
        try await waitFor { self.swiftUIElement(in: panel.window, label: "Allow Screen Recording…") != nil }
        closes = panelCloses()
        try pressSwiftUIControl(in: panel, label: "Allow Screen Recording…")
        try await waitFor { probe.screenRequests == 1 }
        XCTAssertFalse(panel.window.isVisible)
        XCTAssertNil(panel.explainer)
        XCTAssertEqual(panelCloses(), closes + 1)
        XCTAssertEqual(PermissionService(probe: probe, defaults: defaults).sample().status.screenRecording, .denied)
        XCTAssertEqual(permissionEvents().last, .init(accessibility: .granted, screenRecording: .denied))
        handlers.shortcutPressed(.capture, panel: panel)
        XCTAssertEqual(panel.explainer, .captureSwitch)
        try await waitFor { self.swiftUIElement(in: panel.window, label: "Open System Settings") != nil }
        closes = panelCloses()
        try pressSwiftUIControl(in: panel, label: "Open System Settings")
        try await waitFor { opened.count == 2 }
        XCTAssertEqual(opened.last, PermissionAction.capture.settingsURL)
        XCTAssertFalse(panel.window.isVisible)
        XCTAssertNil(panel.explainer)
        XCTAssertEqual(panelCloses(), closes + 1)
        XCTAssertEqual(probe.screenRequests, 1)

        let beforeHeuristic = permissionEvents().count
        func wakes() -> Int {
            events.reduce(into: 0) { count, event in
                if case .woke = event { count += 1 }
            }
        }
        XCTAssertEqual(wakes(), 0)
        // A switch explainer the user reopened turns into the restart banner by itself.
        handlers.shortcutPressed(.capture, panel: panel)
        XCTAssertEqual(panel.explainer, .captureSwitch)
        probe.seeOtherWindowNames = true
        workspace.post(name: NSWorkspace.didWakeNotification, object: NSWorkspace.shared)
        try await waitFor { panel.explainer == .captureRestart }
        try await waitFor { self.swiftUIElement(in: panel.window, label: "Restart Addict") != nil }
        XCTAssertEqual(permissionEvents().count, beforeHeuristic)
        XCTAssertEqual(wakes(), 1)

        probe.screen = true
        workspace.post(name: NSWorkspace.didWakeNotification, object: NSWorkspace.shared)
        try await waitFor { panel.explainer == nil }
        XCTAssertEqual(permissionEvents().count, beforeHeuristic + 1)
        XCTAssertEqual(permissionEvents().last, .init(accessibility: .granted, screenRecording: .granted))
        XCTAssertEqual(wakes(), 2)
        XCTAssertFalse(events.contains { if case .capturePressed = $0 { true } else { false } })
        handlers.shortcutPressed(.capture, panel: panel)
        guard case .capturePressed(activationToken: nil) = events.last else {
            return XCTFail("Expected Capture to reach the controller")
        }
        XCTAssertEqual(probe.screenRequests, 1)
    }

    @MainActor
    func testPanelCaptureUsesTheSamePermissionGateAsTheShortcut() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let probe = FakePermissionProbe()
        var capturePresses = 0
        let handlers = EffectHandlers(permissions: PermissionService(probe: probe, defaults: defaults)) { event in
            if case .capturePressed = event { capturePresses += 1 }
        }
        let panel = handlers.makePanel()
        defer { panel.hide() }
        let snapshot = try await fixtureSnapshot()
        panel.apply(snapshot)
        panel.show()
        initializeHostedAccessibility(in: panel)

        try pressControl(in: panel, label: snapshot.panelLabels.capture)
        XCTAssertEqual(panel.explainer, .captureAsk)
        XCTAssertEqual(capturePresses, 0)
        XCTAssertEqual(probe.screenRequests, 0)

        defaults.set(true, forKey: "ScreenRecordingRequested")
        probe.screen = true
        try pressControl(in: panel, label: snapshot.panelLabels.capture)
        XCTAssertNil(panel.explainer)
        XCTAssertEqual(capturePresses, 1)

        probe.screen = false
        try pressControl(in: panel, label: snapshot.panelLabels.capture)
        XCTAssertEqual(panel.explainer, .captureSwitch)
        XCTAssertEqual(capturePresses, 1, "A revoked grant must not start a picker")
        XCTAssertEqual(probe.screenRequests, 0)
    }

    @MainActor
    func testCaptureRestartButtonRelaunchesAndRebindsOnFailure() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "ScreenRecordingRequested")
        let probe = FakePermissionProbe()
        probe.seeOtherWindowNames = true
        var replacementPIDs: [String?] = []
        var bindingReports: [ShortcutState] = []
        let handlers = EffectHandlers(permissions: PermissionService(probe: probe, defaults: defaults),
                                      relaunch: { url, configuration, complete in
            XCTAssertEqual(url, Bundle.main.bundleURL)
            XCTAssertTrue(configuration.createsNewApplicationInstance)
            replacementPIDs.append(configuration.environment["ADDICT_REPLACES_PID"])
            complete(nil, nil)
        }) { event in
            if case let .shortcutChanged(state) = event { bindingReports.append(state) }
        }
        let panel = handlers.makePanel()
        defer {
            panel.hide()
            handlers.stopShortcuts()
        }
        panel.apply(try await fixtureSnapshot())
        handlers.shortcutPressed(.capture, panel: panel)
        XCTAssertEqual(panel.explainer, .captureRestart)
        initializeHostedAccessibility(in: panel)
        try await waitFor { self.swiftUIElement(in: panel.window, label: "Restart Addict") != nil }
        try pressSwiftUIControl(in: panel, label: "Restart Addict")
        try await waitFor { bindingReports.count == 1 }
        XCTAssertEqual(replacementPIDs, [String(getpid())])
        XCTAssertFalse(handlers.restarting)
        XCTAssertEqual(probe.screenRequests, 0)
    }

    @MainActor
    func testPanelControlsDriveTheFixtureLookupAndHistory() async throws {
        let profile = try fixtureProfile()
        defer { try? FileManager.default.removeItem(at: profile) }
        var controller: LookupController?
        var snapshot: LookupSnapshot?
        var issued: [LookupEvent] = []
        var played: [UInt64] = []
        let panel = LookupPanelController { event in
            issued.append(event)
            XCTAssertEqual(controller?.dispatch(event: event), true)
        }
        let handlers = EffectHandlers { event in
            if case let .played(id, result) = event {
                XCTAssertEqual(result, .success)
                played.append(id)
            }
            XCTAssertEqual(controller?.dispatch(event: event), true)
        }
        controller = try startLookup(in: Profile.fixture(at: profile), keyStore: FakeKeyStore(), renderer: MainQueueRenderer { view, effects, _ in
            guard controller != nil else { return }
            snapshot = view
            panel.apply(view)
            for effect in effects { handlers.perform(effect, panel: panel) }
        })
        defer {
            panel.window.orderOut(nil)
            controller = nil
        }
        XCTAssertEqual(controller?.dispatch(event: .reopened), true)
        XCTAssertEqual(controller?.dispatch(event: .fieldEdited(text: "bank", replaced: true, source: nil)), true)
        XCTAssertEqual(controller?.dispatch(event: .fieldSubmitted), true)
        try await waitFor { snapshot?.answer?.word?.text == "берег" && panel.window.isVisible }
        let bank = try XCTUnwrap(snapshot)
        XCTAssertEqual(bank.answer?.pills, ["банк"])
        XCTAssertEqual(bank.readingOptions.map(\.label), ["EN", "ES", "CA"])
        XCTAssertTrue(bank.captureSensitive)
        XCTAssertFalse(bank.canBack)
        XCTAssertFalse(bank.canForward)
        try sendKey("[", to: panel)
        try sendKey("]", to: panel)
        XCTAssertTrue(issued.allSatisfy { event in
            switch event {
            case .back, .forward: false
            default: true
            }
        }, String(describing: issued))
        panel.window.contentView?.layoutSubtreeIfNeeded()
        let reading = try XCTUnwrap(accessibleElement(in: panel.window, label: bank.panelLabels.reading))
        XCTAssertEqual(reading.accessibilityValue() as? String, "English")
        for label in [bank.fieldPlaceholder, bank.backTooltip, bank.forwardTooltip,
                      bank.panelLabels.capture] {
            XCTAssertNotNil(accessibleElement(in: panel.window, label: label), "Missing AX label: \(label)")
        }
        let back = try XCTUnwrap(accessibleElement(in: panel.window, label: bank.backTooltip))
        XCTAssertFalse(back.isAccessibilityEnabled())

        let audio = try XCTUnwrap(bank.article?.contents.pronunciations.compactMap(\.audio).first)
        let play = LookupEvent.playPressed(article: bank.articleId, url: audio)
        XCTAssertEqual(controller?.dispatch(event: play), true)
        try await waitFor {
            guard case .ended? = snapshot?.playback?.state else { return false }
            return played.count == 1
        }
        XCTAssertEqual(played.first, snapshot?.playback?.id)
        let senses = try XCTUnwrap(bank.article?.contents.senses)
        let river = try XCTUnwrap(senses.first { $0.definition == "the ground alongside a river" })
        XCTAssertEqual(controller?.dispatch(event: .senseChosen(article: bank.articleId, index: river.number - 1)), true)
        try await waitFor { snapshot?.choice == .sense(index: river.number - 1) }
        let explained = try XCTUnwrap(snapshot)
        guard let selected = explained.article?.contents.senses.first(where: { $0.number == river.number }),
              case let .items(_, synonyms)? = selected.explained?.synonyms else {
            return XCTFail("Expected synonyms for the selected sense")
        }
        XCTAssertEqual(synonyms, ["shore"])
        XCTAssertEqual(controller?.dispatch(event: .synonymChosen(article: explained.articleId, word: synonyms[0])), true)
        try await waitFor { snapshot?.article?.headword == "shore" && snapshot?.canBack == true }
        XCTAssertEqual(panel.field.stringValue, "shore")

        try sendKey("[", to: panel)
        try await waitFor { snapshot?.article?.headword == "bank" && snapshot?.canForward == true }
        XCTAssertEqual(panel.field.stringValue, "bank")
        try pressControl(in: panel, label: bank.forwardTooltip)
        try await waitFor { snapshot?.article?.headword == "shore" && snapshot?.canForward == false }
        XCTAssertEqual(panel.field.stringValue, "shore")
        XCTAssertEqual(issued.filter { if case .back = $0 { true } else { false } }.count, 1)
        XCTAssertEqual(issued.filter { if case .forward = $0 { true } else { false } }.count, 1)

        let sentence = "café bank ó соло\u{301}"
        XCTAssertEqual(controller?.dispatch(event: .fieldEdited(text: sentence, replaced: false, source: nil)), true)
        try await waitFor { snapshot?.sentence == sentence && snapshot?.words.count == 4 }
        let contextual = try XCTUnwrap(snapshot)
        let parts = LookupSentenceLine.parts(of: contextual.sentence, ranges: contextual.words)
        let index = try XCTUnwrap(parts.first { $0.text == "bank" }?.index)
        XCTAssertEqual(index, 1)
        XCTAssertEqual(controller?.dispatch(event: .wordChosen(text: contextual.textNumber, index: index)), true)
        try await waitFor { snapshot?.chosen == index && snapshot?.article?.headword == "bank" }

        let open = try XCTUnwrap(snapshot)
        panel.window.makeFirstResponder(panel.field)
        let editor = try XCTUnwrap(panel.field.currentEditor())
        editor.string = "typing é🙂"
        let selection = NSRange(location: 7, length: 1)
        editor.selectedRange = selection
        XCTAssertGreaterThan(open.fieldRevision, bank.fieldRevision)
        panel.apply(bank)
        panel.apply(open)
        XCTAssertEqual(editor.string, "typing é🙂")
        XCTAssertEqual(editor.selectedRange, selection)
        XCTAssertEqual(controller?.dispatch(event: .synonymChosen(article: open.articleId, word: "ó🙂")), true)
        try await waitFor { snapshot?.fieldRevision == open.fieldRevision + 1 }
        XCTAssertEqual(panel.field.stringValue, "ó🙂")
        XCTAssertEqual(editor.string, "ó🙂")
        XCTAssertEqual(editor.selectedRange, NSRange(location: 3, length: 0))

        try sendKey(",", to: panel)
        guard case .settingsOpened? = issued.last else { return XCTFail("Expected SettingsOpened") }
        try sendKey("\u{1B}", modifiers: [], keyCode: 53, to: panel)
        try await waitFor { !panel.window.isVisible }
        XCTAssertEqual(played.count, 1)
    }

    @MainActor
    func testPanelLanguageSwitchSendsTheChosenReadingLanguage() async throws {
        let snapshot = try await fixtureSnapshot()
        var chosen: [Language] = []
        let panel = LookupPanelController { event in
            if case let .readingChosen(language) = event { chosen.append(language) }
        }
        panel.apply(snapshot)
        let options = snapshot.readingOptions
        let index = try XCTUnwrap(options.firstIndex { $0.language != snapshot.settings.reading })
        XCTAssertEqual(panel.language.segmentCount, options.count)
        XCTAssertNotNil(panel.language.action, "The custom cell keeps the switch's action")
        // A click selects the segment, then AppKit sends the control's own action.
        panel.language.selectedSegment = index
        XCTAssertTrue(panel.language.sendAction(panel.language.action, to: panel.language.target))
        XCTAssertEqual(chosen, [options[index].language])
    }

    @MainActor
    func testPanelSwipesAndSideButtonsRespectHistoryAvailability() async throws {
        let snapshot = try await fixtureSnapshot()
        var issued: [String] = []
        var inverted = false
        var enabledBySystem = true
        let panel = LookupPanelController(swipeEnabled: { enabledBySystem }, swipeInverted: { _ in inverted }) { event in
            switch event {
            case .back: issued.append("Back")
            case .forward: issued.append("Forward")
            default: issued.append(String(describing: event))
            }
        }
        panel.apply(snapshot)
        panel.show()
        defer { panel.window.orderOut(nil) }

        for (canBack, canForward) in [(true, false), (false, true)] {
            panel.apply(snapshot.withPanelState(canBack: canBack, canForward: canForward))
            for (direction, button, sign, enabled) in [
                // Fingers moving right go back: a negative raw delta without Natural scrolling.
                ("Back", 3, Int32(-1), canBack),
                ("Forward", 4, 1, canForward),
            ] {
                let expected = enabled ? [direction] : []
                for naturalScrolling in [false, true] {
                    inverted = naturalScrolling
                    issued.removeAll()
                    try sendHistorySwipe(sign: inverted ? -sign : sign, to: panel)
                    XCTAssertEqual(issued, expected,
                                   "\(direction), enabled: \(enabled), inverted deltas: \(inverted)")
                }

                issued.removeAll()
                try sendSideButton(button, to: panel)
                XCTAssertEqual(issued, expected, "Mouse button \(button), enabled: \(enabled)")
            }
        }
        panel.apply(snapshot.withPanelState(canBack: true, canForward: true))
        XCTAssertTrue(panel.fieldShowsFocus, "The focused field shows its ring before any keystroke")
        issued.removeAll()
        // The Russian layout reports х and ъ for the bracket keys.
        try sendKey("х", keyCode: 0x21, to: panel)
        try sendKey("ъ", keyCode: 0x1E, to: panel)
        XCTAssertEqual(issued, ["Back", "Forward"])
        issued.removeAll()
        enabledBySystem = false
        try sendHistorySwipe(sign: 1, to: panel)
        XCTAssertTrue(issued.isEmpty)
    }

    @MainActor
    func testPronunciationDisclosureUsesSharedLabelsAndPlayRemainsEnabled() async throws {
        var snapshot = try await fixtureSnapshot(typing: "bank")
        let article = try XCTUnwrap(snapshot.article)
        let audio = try XCTUnwrap(article.contents.pronunciations.compactMap(\.audio).first)
        let more = try XCTUnwrap(article.contents.pronunciationMore)
        XCTAssertEqual(more, "1 more")
        snapshot = snapshot.withPanelState(playback: Playback(id: 1, url: audio, state: .fetching))
        var played: [String] = []
        let panel = LookupPanelController { event in
            if case let .playPressed(_, url) = event { played.append(url) }
        }
        panel.apply(snapshot)
        panel.show()
        defer { panel.window.orderOut(nil) }
        initializeHostedAccessibility(in: panel)

        for status in [PlaybackState.fetching, .playing] {
            snapshot = snapshot.withPanelState(playback: Playback(id: 1, url: audio, state: status))
            panel.apply(snapshot)
            panel.window.contentView?.layoutSubtreeIfNeeded()
            let play = try XCTUnwrap(swiftUIElement(in: panel.window, label: snapshot.panelLabels.play))
            XCTAssertEqual(play.accessibilityRole?(), .button)
            XCTAssertEqual(play.isAccessibilityEnabled?(), true)
            XCTAssertEqual(play.accessibilityPerformPress?(), true)
        }
        XCTAssertEqual(played, [audio, audio])

        let transcription = try XCTUnwrap(article.contents.pronunciations.last?.transcription)
        XCTAssertNil(swiftUIElement(in: panel.window, label: transcription))
        let headword = try XCTUnwrap(article.headword)
        let heading = try XCTUnwrap(swiftUIElement(in: panel.window, label: headword))
        // As on Linux, the toggle is the last item of the headword line, and the whole chip is the button.
        let headingLine = try XCTUnwrap(heading.accessibilityFrame?())
        let toggle = try XCTUnwrap(swiftUIElement(in: panel.window, label: more)?.accessibilityFrame?())
        XCTAssertLessThan(toggle.minY, headingLine.maxY)
        XCTAssertGreaterThan(toggle.maxY, headingLine.minY)
        XCTAssertGreaterThan(toggle.minX, headingLine.maxX)
        try clickSwiftUIControl(in: panel.window, label: more)
        try await waitFor { self.swiftUIElement(in: panel.window, label: transcription) != nil }
        let expanded = try XCTUnwrap(swiftUIElement(in: panel.window, label: transcription))
        let headingFrame = try XCTUnwrap(heading.accessibilityFrame?())
        let expandedFrame = try XCTUnwrap(expanded.accessibilityFrame?())
        XCTAssertGreaterThan(headingFrame.width, 0)
        XCTAssertGreaterThan(expandedFrame.width, 0)
        XCTAssertEqual(expandedFrame.minX, headingFrame.minX, accuracy: 1)
        try clickSwiftUIControl(in: panel.window, label: snapshot.panelLabels.showLess)
        try await waitFor { self.swiftUIElement(in: panel.window, label: more) != nil }
        XCTAssertNil(swiftUIElement(in: panel.window, label: transcription))
    }

    @MainActor
    func testPronunciationChipKeepsItsWholeLabelBesideShortRows() async throws {
        let fixture = try await fixtureSnapshot(typing: "bank")
        let article = try XCTUnwrap(fixture.article)
        let headword = try XCTUnwrap(article.headword)
        // The rows beside which the chip truncated to "9 mo…" and "8…" on mac-intel.
        let cases: [(PronunciationText, String)] = [
            (PronunciationText(headword: "mar", transcription: "/ˈmar/", labels: [], audio: nil, commonsUrl: nil),
             "9 more"),
            (PronunciationText(headword: headword, transcription: "mɛn", labels: ["US"], audio: nil, commonsUrl: nil),
             "8 more"),
        ]
        let panel = LookupPanelController { _ in }
        defer { panel.window.orderOut(nil) }
        for (row, more) in cases {
            let contents = article.contents.with(pronunciations: Array(repeating: row, count: 9),
                                                 pronunciationMore: .some(more))
            panel.apply(fixture.withPanelState(article: article.with(contents: contents)))
            panel.show()
            initializeHostedAccessibility(in: panel)
            try await waitFor { self.swiftUIElement(in: panel.window, label: more) != nil }
            panel.window.contentView?.layoutSubtreeIfNeeded()
            let toggle = try XCTUnwrap(swiftUIElement(in: panel.window, label: more)?.accessibilityFrame?())
            let label = NSHostingView(rootView: Text(more).font(.system(size: 11))).fittingSize.width
            // Label, chevron and padding: a chip narrower than its label's text truncates it.
            XCTAssertGreaterThanOrEqual(toggle.width, label + 16, "The \(more) chip is \(toggle.width) wide")
        }
    }

    @MainActor
    func testBothSynonymListsPreviewAndKeepExpandedPillsAccessible() async throws {
        let fixture = try await fixtureSnapshot(typing: "bank")
        let article = try XCTUnwrap(fixture.article)
        let count = Int(fixture.panelLabels.synonymPreview)
        let senseWords = (0..<(count + 2)).map { "Sense synonym \($0)" }
        let groupWords = (0..<(count + 3)).map { "Group synonym \($0)" }
        var senses = article.contents.senses
        let first = senses[0]
        senses[0] = SenseText(
            number: first.number, pos: first.pos, definition: first.definition, count: first.count,
            explained: Explained(
                mark: "Selected sense", definition: nil,
                synonyms: .items(label: "Sense synonyms", items: senseWords), synonymMore: "2 more"
            )
        )
        let synonyms = SynonymTexts.groups(
            label: "Word synonyms", count: "1 group",
            groups: [SynonymGroup(headword: "bank", definition: "", metadata: nil,
                                  synonyms: groupWords, synonymMore: "3 more", pos: nil, summary: nil,
                                  count: "\(groupWords.count) synonyms")]
        )
        let snapshot = fixture.withPanelState(
            article: article.with(contents: article.contents.with(senses: senses, wordSynonyms: synonyms))
        )
        var chosen: [String] = []
        let panel = LookupPanelController { event in
            if case let .synonymChosen(_, word) = event { chosen.append(word) }
        }
        panel.apply(snapshot)
        panel.show()
        defer { panel.window.orderOut(nil) }
        initializeHostedAccessibility(in: panel)

        for (words, more) in [(senseWords, "2 more"), (groupWords, "3 more")] {
            if words == groupWords { try pressSwiftUIControl(in: panel, label: "Word synonyms, 1 group") }
            let hidden = words[count]
            let lastPreview = words[count - 1]
            try await waitFor { self.swiftUIElement(in: panel.window, label: lastPreview) != nil }
            XCTAssertNil(swiftUIElement(in: panel.window, label: hidden))
            // A click goes through hit testing, so the chip's label must take it. A click needs
            // the control on screen, and the group list can sit below the scrolled article.
            if words == senseWords {
                try clickSwiftUIControl(in: panel.window, label: more)
            } else {
                try pressSwiftUIControl(in: panel, label: more)
            }
            try await waitFor { self.swiftUIElement(in: panel.window, label: hidden) != nil }
            try pressSwiftUIControl(in: panel, label: hidden)
            try pressSwiftUIControl(in: panel, label: snapshot.panelLabels.showLess)
            try await waitFor { self.swiftUIElement(in: panel.window, label: hidden) == nil }
        }
        XCTAssertEqual(chosen, [senseWords[count], groupWords[count]])
    }

    @MainActor
    func testBannerAndSentenceStayOutsideArticleScrollAndGlossHasNoAction() async throws {
        let fixture = try await fixtureSnapshot(typing: "bank")
        let article = try XCTUnwrap(fixture.article)
        let glosses = GlossTexts.glosses(glosses: Glosses(
            label: "Fixture glosses", count: "1 gloss", hint: "Choose a gloss",
            groups: [GlossGroup(pos: nil, rows: [GlossRow(index: 0, number: 1, head: "Fixture gloss",
                                                       qualifier: nil, lookup: nil)])], forms: [], all: ["Fixture gloss"]
        ))
        let gloss = ChosenGloss(index: 0, definition: Block(label: "Online", line: "Gloss definition"),
                                noKey: false)
        let snapshot = fixture.withPanelState(
            article: article.with(contents: article.contents.with(glosses: glosses, gloss: gloss)),
            sentence: "café bank", words: [ByteRange(start: 0, end: 5), ByteRange(start: 6, end: 10)], chosen: 1,
            banner: PanelBanner(text: "Fixture warning", detail: nil, action: .retry(label: "Retry fixture")),
            definitionAction: DefinitionAction(label: "Translate this definition", enabled: true)
        )
        let panel = LookupPanelController { _ in }
        panel.apply(snapshot)
        panel.show()
        defer { panel.window.orderOut(nil) }
        initializeHostedAccessibility(in: panel)

        let scroll = try XCTUnwrap(accessibilityElement(in: panel.window) { $0.accessibilityRole?() == .scrollArea })
        XCTAssertNotNil(swiftUIElement(in: scroll, label: "Gloss definition"))
        for label in ["Fixture warning", "Retry fixture", "café"] {
            XCTAssertNotNil(swiftUIElement(in: panel.window, label: label))
            XCTAssertNil(swiftUIElement(in: scroll, label: label))
        }
        XCTAssertNil(swiftUIElement(in: panel.window, label: "Translate this definition"))
    }

    @MainActor
    func testFatalSnapshotExposesRestartAndHidesLookupControls() async throws {
        let snapshot = try await fixtureSnapshot()
        var restarts = 0
        let panel = LookupPanelController(restart: { restarts += 1 }) { _ in }
        panel.apply(snapshot)
        panel.show()
        defer { panel.window.orderOut(nil) }
        panel.window.contentView?.layoutSubtreeIfNeeded()

        let controlLabels = [snapshot.backTooltip, snapshot.forwardTooltip, snapshot.fieldPlaceholder,
                             snapshot.panelLabels.reading, snapshot.panelLabels.capture]
        for label in controlLabels {
            XCTAssertNotNil(accessibleElement(in: panel.window, label: label), "Missing lookup control: \(label)")
        }

        let fatal = Fatal(heading: "Addict encountered an error", text: "Restart Addict to continue.",
                          restart: "Restart")
        panel.apply(snapshot.withPanelState(fatal: fatal))
        panel.window.contentView?.layoutSubtreeIfNeeded()
        XCTAssertTrue(panel.field.isHiddenOrHasHiddenAncestor)
        XCTAssertEqual(restarts, 0)
        panel.hideIfVisible()
        XCTAssertTrue(panel.window.isVisible, "Settings and About leave the fatal Restart panel up")

        // An AX request to this process initializes the provider for SwiftUI's virtual elements.
        let app = AXUIElementCreateApplication(getpid())
        var windows: CFTypeRef?
        XCTAssertEqual(AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &windows), .success)

        for text in [fatal.heading, fatal.text] {
            XCTAssertNotNil(accessibilityElement(in: panel.window) {
                let value: Any? = $0.accessibilityValue?()
                return $0.accessibilityLabel?() == text || value as? String == text
            }, "Missing fatal text: \(text)")
        }
        for label in controlLabels {
            XCTAssertNil(accessibilityElement(in: panel.window) { $0.accessibilityLabel?() == label },
                         "Still exposes lookup control: \(label)")
        }
        let restart = try XCTUnwrap(accessibilityElement(in: panel.window) {
            $0.accessibilityLabel?() == fatal.restart
        })
        XCTAssertEqual(restart.accessibilityRole?(), .button)
        XCTAssertEqual(restart.accessibilityPerformPress?(), true)
        XCTAssertEqual(restarts, 1)
    }

    @MainActor
    func testSentenceByteRangesKeepTheirOriginalWordIndices() async {
        let sentence = "café ó со\u{301}ло"
        let ranges = [ByteRange(start: 0, end: 5), ByteRange(start: 6, end: 7),
                      ByteRange(start: 6, end: 8), ByteRange(start: 9, end: 13),
                      ByteRange(start: 9, end: 19), ByteRange(start: 21, end: .max)]
        let parts = LookupSentenceLine.parts(of: sentence, ranges: ranges)
        XCTAssertEqual(parts.map(\.text).joined(), sentence)
        XCTAssertEqual(parts.filter { $0.index != nil }, [
            .init(text: "café", index: 0), .init(text: "ó", index: 2), .init(text: "со\u{301}ло", index: 4),
        ])
    }

    @MainActor
    func testSelectionReaderUsesClipboardOnlyForConfirmedEmptiness() async throws {
        let clipboard = NamedSelectionPasteboard()
        defer { clipboard.pasteboard.releaseGlobally() }
        clipboard.pasteboard.clearContents()
        XCTAssertTrue(clipboard.pasteboard.setString("bank", forType: .string))
        let changeCount = clipboard.pasteboard.changeCount
        let cases: [(AXSelection, AXSelection?, SelectionResult, Int)] = [
            (.text("shore"), nil, .success(text: SelectionText(selection: "shore", clipboard: nil)), 0),
            (.unsupported, .text("shore"), .success(text: SelectionText(selection: "shore", clipboard: nil)), 0),
            (.empty, .text("shore"), .success(text: SelectionText(selection: "shore", clipboard: nil)), 0),
            (.empty, .unsupported, .success(text: SelectionText(selection: nil, clipboard: "bank")), 1),
            (.unsupported, .empty, .success(text: SelectionText(selection: nil, clipboard: "bank")), 1),
        ]
        for (index, test) in cases.enumerated() {
            let (focused, webArea, expected, reads) = test
            let id = UInt64(index)
            let priorReads = clipboard.reads
            var results: [SelectionResult] = []
            let reader = SelectionReader(makeProbe: { _ in
                FakeAXSelectionProbe(focused: { focused }, webArea: {
                    guard let webArea else {
                        XCTFail("Web-area fallback was unexpected")
                        return .unsupported
                    }
                    return webArea
                })
            }, accessibilityTrusted: {
                XCTAssertFalse(Thread.isMainThread)
                return true
            }, makeCopier: { _ in
                XCTFail("Copy fallback was unexpected")
                return FakeSelectionCopier(clipboard: clipboard)
            }, makePasteboard: clipboard.acquire) { event in
                guard case let .selectionRead(request, result) = event else {
                    return XCTFail("Expected SelectionRead")
                }
                XCTAssertEqual(request, id)
                results.append(result)
            }
            reader.read(id: id)
            try await waitFor { !results.isEmpty }
            XCTAssertEqual(results, [expected])
            XCTAssertEqual(clipboard.reads - priorReads, reads)
            XCTAssertEqual(clipboard.pasteboard.changeCount, changeCount)
            XCTAssertEqual(clipboard.pasteboard.string(forType: .string), "bank")
        }
    }

    @MainActor
    func testSelectionReaderVerifiesEachCopyAndRestoresEveryPasteboardItem() async throws {
        let clipboard = NamedSelectionPasteboard()
        let pasteboard = clipboard.pasteboard
        defer { pasteboard.releaseGlobally() }
        let png = try XCTUnwrap(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
        ))
        let html = Data("<b>bank</b>".utf8)
        let copyWord: @Sendable (NSPasteboard) -> Void = { board in
            board.clearContents()
            XCTAssertTrue(board.setString("shore", forType: .string))
        }
        let copyStale: @Sendable (NSPasteboard) -> Void = { board in
            board.clearContents()
            XCTAssertTrue(board.setString("bank", forType: .string))
        }
        let copyEmpty: @Sendable (NSPasteboard) -> Void = { board in
            board.clearContents()
            XCTAssertTrue(board.setString("", forType: .string))
        }
        let copyImage: @Sendable (NSPasteboard) -> Void = { board in
            board.clearContents()
            XCTAssertTrue(board.setData(png, forType: .png))
        }
        let success = SelectionResult.success(text: SelectionText(selection: "shore", clipboard: nil))
        let unverified = SelectionResult.failed(failure: .copyUnverified)
        let wrongApp = SelectionResult.failed(failure: .wrongApp)
        let menu = FakeSelectionCopier.Call.menu(123)
        let both: [FakeSelectionCopier.Call] = [menu, .commandC]
        let unreadableCase = "menu with an unreadable saved type"
        let unreadableType = NSPasteboard.PasteboardType("io.github.doqhu.Addict.tests.unreadable")
        let cases: [(String, FakeSelectionCopier, SelectionResult, [FakeSelectionCopier.Call], Bool)] = [
            ("menu", .init(clipboard: clipboard, menuCopy: copyWord), success, [menu], true),
            (unreadableCase, .init(clipboard: clipboard, menuCopy: copyWord), success, [menu], true),
            ("no enabled menu item", .init(clipboard: clipboard, commandC: copyWord), success, both, true),
            ("unchanged menu", .init(clipboard: clipboard, menuCopy: { _ in }, commandC: copyWord),
             success, both, true),
            ("wrong app after menu", .init(clipboard: clipboard, menuCopy: copyWord, switchAfter: menu),
             wrongApp, [menu], true),
            ("wrong app after keystroke", .init(clipboard: clipboard, commandC: copyWord, switchAfter: .commandC),
             wrongApp, both, true),
            ("unchanged twice", .init(clipboard: clipboard, menuCopy: { _ in }), unverified, both, false),
            ("stale twice", .init(clipboard: clipboard, menuCopy: copyStale, commandC: copyStale),
             unverified, both, true),
            ("empty string", .init(clipboard: clipboard, commandC: copyEmpty), unverified, both, true),
            ("no text", .init(clipboard: clipboard, menuCopy: copyImage), unverified, both, true),
            ("no focused application", .init(clipboard: clipboard, pid: nil), .failed(failure: .unavailable),
             [], false),
        ]
        for (index, test) in cases.enumerated() {
            let (label, copier, expected, calls, restored) = test
            let image = NSPasteboardItem()
            XCTAssertTrue(image.setData(png, forType: .png))
            let text = NSPasteboardItem()
            XCTAssertTrue(text.setString("bank", forType: .string))
            XCTAssertTrue(text.setData(html, forType: .html))
            if label == unreadableCase {
                XCTAssertTrue(text.setDataProvider(UnreadablePasteboardData(), forTypes: [unreadableType]))
            }
            pasteboard.clearContents()
            XCTAssertTrue(pasteboard.writeObjects([image, text]))
            if label == unreadableCase {
                let savedText = pasteboard.pasteboardItems?.last
                XCTAssertEqual(savedText?.types.contains(unreadableType), true)
                XCTAssertNil(savedText?.data(forType: unreadableType))
            }
            let generation = pasteboard.changeCount

            var results: [SelectionResult] = []
            let id = UInt64(index)
            let reader = SelectionReader(makeProbe: { _ in
                FakeAXSelectionProbe(focused: { .unsupported }, webArea: { .unsupported })
            }, accessibilityTrusted: { true }, makeCopier: { _ in copier },
               makePasteboard: clipboard.acquire) { event in
                guard case let .selectionRead(request, result) = event else {
                    return XCTFail("Expected SelectionRead")
                }
                XCTAssertEqual(request, id, label)
                results.append(result)
            }
            reader.read(id: id)
            try await waitFor { !results.isEmpty }
            XCTAssertEqual(results, [expected], label)
            XCTAssertEqual(copier.calls, calls, label)
            XCTAssertEqual(pasteboard.changeCount == generation, !restored, label)
            guard let items = pasteboard.pasteboardItems, items.count == 2 else {
                XCTFail("\(label): expected two restored items")
                continue
            }
            let imageTypes: Set<NSPasteboard.PasteboardType> = restored ? [.png, SavedPasteboard.transientType] : [.png]
            XCTAssertEqual(Set(items[0].types), imageTypes, label)
            XCTAssertEqual(items[0].data(forType: .png), png, label)
            XCTAssertEqual(items[0].data(forType: SavedPasteboard.transientType), restored ? Data() : nil, label)
            XCTAssertEqual(Set(items[1].types), [.string, .html], label)
            XCTAssertEqual(items[1].string(forType: .string), "bank", label)
            XCTAssertEqual(items[1].data(forType: .html), html, label)
        }
    }

    @MainActor
    func testSelectionReaderPollsForCopyAndRestoresAnEmptyPasteboardWithAMarker() async throws {
        let clipboard = NamedSelectionPasteboard()
        let pasteboard = clipboard.pasteboard
        pasteboard.clearContents()
        defer { pasteboard.releaseGlobally() }
        let copier = FakeSelectionCopier(clipboard: clipboard, commandC: { _ in
            DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(30)) {
                let board = clipboard.pasteboard
                board.clearContents()
                XCTAssertTrue(board.setString("shore", forType: .string))
            }
        })
        var result: SelectionResult?
        let reader = SelectionReader(makeProbe: { _ in
            FakeAXSelectionProbe(focused: { .unsupported }, webArea: { .unsupported })
        }, accessibilityTrusted: { true }, makeCopier: { _ in copier },
           makePasteboard: clipboard.acquire) { event in
            guard case let .selectionRead(id, outcome) = event else { return XCTFail("Expected SelectionRead") }
            XCTAssertEqual(id, 1)
            result = outcome
        }

        reader.read(id: 1)
        try await waitFor { result != nil }
        XCTAssertEqual(result, .success(text: SelectionText(selection: "shore", clipboard: nil)))
        let items = try XCTUnwrap(pasteboard.pasteboardItems)
        XCTAssertEqual(items.map(\.types), [[SavedPasteboard.transientType]])
        XCTAssertEqual(items.first?.data(forType: SavedPasteboard.transientType), Data())
    }

    @MainActor
    func testSelectionCancellationDuringCopyRestoresOnceAndDropsTheLateResult() async throws {
        let clipboard = NamedSelectionPasteboard()
        let pasteboard = clipboard.pasteboard
        pasteboard.clearContents()
        XCTAssertTrue(pasteboard.setString("bank", forType: .string))
        defer { pasteboard.releaseGlobally() }
        let copying = expectation(description: "Menu copy changed the pasteboard")
        let drained = expectation(description: "Selection queue drained")
        let resumeCopy = DispatchSemaphore(value: 0)
        let copier = FakeSelectionCopier(clipboard: clipboard, menuCopy: { board in
            board.clearContents()
            XCTAssertTrue(board.setString("shore", forType: .string))
            copying.fulfill()
            if resumeCopy.wait(timeout: .now() + 2) != .success {
                XCTFail("Timed out waiting for cancellation")
            }
        })
        var results: [SelectionResult] = []
        let reader = SelectionReader(makeProbe: { _ in
            FakeAXSelectionProbe(focused: { .unsupported }, webArea: { .unsupported })
        }, accessibilityTrusted: { true }, enableManualAccessibility: { _ in
            DispatchQueue.main.async { drained.fulfill() }
        }, makeCopier: { _ in copier }, makePasteboard: clipboard.acquire) { event in
            guard case let .selectionRead(id, result) = event else { return XCTFail("Expected SelectionRead") }
            XCTAssertEqual(id, 1)
            results.append(result)
        }

        reader.read(id: 1)
        await fulfillment(of: [copying], timeout: 2)
        let copiedGeneration = pasteboard.changeCount
        reader.cancel(id: 1)
        reader.cancel(id: 1)
        XCTAssertEqual(results, [.failed(failure: .cancelled)])
        XCTAssertEqual(pasteboard.string(forType: .string), "shore")
        resumeCopy.signal()
        reader.appActivated(pid: 123, bundleID: nil)
        await fulfillment(of: [drained], timeout: 2)
        XCTAssertEqual(results, [.failed(failure: .cancelled)])
        XCTAssertEqual(copier.calls, [.menu(123)])
        XCTAssertEqual(pasteboard.changeCount, copiedGeneration + 1)
        XCTAssertEqual(pasteboard.string(forType: .string), "bank")
        XCTAssertEqual(pasteboard.pasteboardItems?.first?.data(forType: SavedPasteboard.transientType), Data())
    }

    @MainActor
    func testUntrustedSelectionReadSkipsAXAndClipboard() async throws {
        let clipboard = NamedSelectionPasteboard()
        defer { clipboard.pasteboard.releaseGlobally() }
        let changeCount = clipboard.pasteboard.changeCount
        var results: [SelectionResult] = []
        let reader = SelectionReader(makeProbe: { _ in
            XCTFail("An untrusted read must skip the AX probe")
            return FakeAXSelectionProbe(focused: { .unsupported })
        }, accessibilityTrusted: { false }, makePasteboard: clipboard.acquire) { event in
            guard case let .selectionRead(id, result) = event else {
                return XCTFail("Expected SelectionRead")
            }
            XCTAssertEqual(id, 1)
            results.append(result)
        }
        reader.read(id: 1)
        try await waitFor { !results.isEmpty }
        XCTAssertEqual(results, [.failed(failure: .noPermission)])
        XCTAssertEqual(clipboard.reads, 0)
        XCTAssertEqual(clipboard.pasteboard.changeCount, changeCount)
    }

    @MainActor
    func testReadExplainerNamesThePageOfThisMacOS() throws {
        let old = [Explainer.readAsk, .readSwitch].map {
            [$0.heading(on: .accessibility), $0.explanation(readShortcut: "⌃⌥A", on: .accessibility) ?? "",
             $0.button(on: .accessibility)].joined(separator: "\n")
        }
        let new = [Explainer.readAsk, .readSwitch].map {
            [$0.heading(on: .protectionOverride), $0.explanation(readShortcut: "⌃⌥A", on: .protectionOverride) ?? "",
             $0.button(on: .protectionOverride)].joined(separator: "\n")
        }
        XCTAssertTrue(old[0].contains("Accessibility"))
        XCTAssertTrue(old[1].contains("switch"))
        XCTAssertTrue(new[0].contains("System & App Protection Override"))
        XCTAssertTrue(new[1].contains("Override System Protections"))
        XCTAssertTrue(new[1].contains("⌃⌥A"))
        for text in new + [Profile.permissionNote(on: .protectionOverride)] {
            XCTAssertFalse(text.contains("Accessibility"), text)
            XCTAssertFalse(text.contains("switch"), text)
        }
        XCTAssertTrue(Explainer.readSwitch.hasSwitch(on: .accessibility))
        XCTAssertFalse(Explainer.readSwitch.hasSwitch(on: .protectionOverride))
        XCTAssertTrue(Explainer.captureSwitch.hasSwitch(on: .protectionOverride))
        if #available(macOS 27.3, *) {
            XCTAssertEqual(SelectionPage.current, .protectionOverride)
        } else {
            XCTAssertEqual(SelectionPage.current, .accessibility)
        }
    }

    @MainActor
    func testDefaultSelectionReaderUsesInjectedPermissionProbe() async throws {
        let probe = FakePermissionProbe()
        var results: [SelectionResult] = []
        let handlers = EffectHandlers(permissions: PermissionService(probe: probe)) { event in
            guard case let .selectionRead(id, result) = event else { return XCTFail("Expected SelectionRead") }
            XCTAssertEqual(id, 1)
            results.append(result)
        }
        handlers.perform(.readSelection(id: 1, readSequence: 1, mode: .selection), panel: handlers.makePanel())
        try await waitFor { !results.isEmpty }
        XCTAssertEqual(results, [.failed(failure: .noPermission)])
        XCTAssertEqual(probe.accessibilitySamples, 1)
    }

    @MainActor
    func testOnlyAFailedReadAsksWhetherItsAppIsAllowed() async throws {
        let clipboard = NamedSelectionPasteboard()
        defer { clipboard.pasteboard.releaseGlobally() }
        let front = FrontApp(bundleID: "com.example.reader", name: "Reader")
        let copies: @Sendable (NSPasteboard) -> Void = {
            $0.clearContents()
            $0.setString("shore", forType: .string)
        }
        let shore = SelectionResult.success(text: SelectionText(selection: "shore", clipboard: nil))
        let cases: [(String, AXSelection, Bool, Bool, FrontApp?, SelectionResult, Bool)] = [
            // label, accessibility answer, ⌘C works, app allowed, front app, result, asked about the app
            ("selected text", .text("shore"), false, false, front, shore, false),
            ("copied text", .unsupported, true, false, front, shore, false),
            ("not allowed", .unsupported, false, false, front, .failed(failure: .noPermission), true),
            ("allowed", .unsupported, false, true, front, .failed(failure: .copyUnverified), true),
            ("unknown app", .unsupported, false, false, nil, .failed(failure: .copyUnverified), false),
        ]
        for (label, answer, copyWorks, allowed, app, expected, asks) in cases {
            clipboard.pasteboard.clearContents()
            let asked = OSAllocatedUnfairLock(initialState: [String]())
            let copier = FakeSelectionCopier(clipboard: clipboard, commandC: { if copyWorks { copies($0) } })
            var result: SelectionResult?
            var denied: [String?] = []
            let trustedForApp: @Sendable (String) -> Bool = { id in
                asked.withLock { $0.append(id) }
                return allowed
            }
            let reader = SelectionReader(makeProbe: { _ in
                FakeAXSelectionProbe(focused: { answer }, webArea: { .unsupported })
            }, accessibilityTrusted: { true }, trustedForApp: trustedForApp, frontApp: { app },
               makeCopier: { _ in copier }, makePasteboard: clipboard.acquire) { event in
                if case let .selectionRead(_, outcome) = event { result = outcome }
            }
            reader.read(id: 1) { denied.append($0?.name) }
            try await waitFor { result != nil }
            XCTAssertEqual(result, expected, label)
            XCTAssertEqual(asked.withLock { $0 }, asks ? [front.bundleID] : [], label)
            XCTAssertEqual(denied, expected == .failed(failure: .noPermission) ? ["Reader"] : [], label)
        }
    }

    @MainActor
    func testAReadInAnAppThatIsNotAllowedNamesThatApp() async throws {
        let profile = try fixtureProfile()
        defer { try? FileManager.default.removeItem(at: profile) }
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let clipboard = NamedSelectionPasteboard()
        defer { clipboard.pasteboard.releaseGlobally() }
        clipboard.pasteboard.clearContents()
        let copier = FakeSelectionCopier(clipboard: clipboard)
        let probe = FakePermissionProbe()
        probe.accessibility = true
        probe.refusedApps = ["com.example.reader"]
        let permissions = PermissionService(probe: probe, defaults: defaults)
        let panel = LookupPanelController { _ in }
        defer { panel.hide() }
        var controller: LookupController?
        var opened: [URL] = []
        let dispatch: (LookupEvent) -> Void = { XCTAssertEqual(controller?.dispatch(event: $0), true) }
        let answer = OSAllocatedUnfairLock(initialState: "")
        let reader = SelectionReader(makeProbe: { _ in
            FakeAXSelectionProbe(focused: {
                let text = answer.withLock { $0 }
                return text.isEmpty ? .unsupported : .text(text)
            }, webArea: { .unsupported })
        }, accessibilityTrusted: { true }, trustedForApp: { permissions.accessibilityTrusted(for: $0) },
           frontApp: { FrontApp(bundleID: "com.example.reader", name: "Reader") },
           makeCopier: { _ in copier }, makePasteboard: clipboard.acquire, dispatch: dispatch)
        let handlers = EffectHandlers(openURL: { opened.append($0) }, permissions: permissions,
                                      selectionReader: reader, dispatch: dispatch)
        controller = try startLookup(in: Profile.fixture(at: profile), keyStore: FakeKeyStore(),
                                     renderer: MainQueueRenderer { state, effects, _ in
            panel.apply(state)
            for effect in effects { handlers.perform(effect, panel: panel) }
        })
        defer { controller = nil }
        _ = handlers.observePermissions(for: panel)

        handlers.shortcutPressed(.read, panel: panel)
        try await waitFor { panel.explainer == .readApp(name: "Reader") && panel.window.isVisible }
        // Another app that comes to the front checks the permission again. Addict has one, but still not for this app.
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didActivateApplicationNotification, object: nil)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(panel.explainer, .readApp(name: "Reader"))
        initializeHostedAccessibility(in: panel)
        try await waitFor { self.swiftUIElement(in: panel.window, label: "Let Addict read in Reader") != nil }
        XCTAssertNotNil(swiftUIElement(in: panel.window, label: "Look up copied text"))
        XCTAssertNil(swiftUIElement(in: panel.window, label: "The Addict row with its switch turned on"))
        try pressSwiftUIControl(in: panel, label: "Open System Settings")
        XCTAssertEqual(opened, [PermissionAction.read.settingsURL])
        XCTAssertFalse(panel.window.isVisible)

        answer.withLock { $0 = "bank" }
        handlers.shortcutPressed(.read, panel: panel)
        try await waitFor { panel.window.isVisible && panel.field.stringValue == "bank" }
        XCTAssertNil(panel.explainer)
    }

    @MainActor
    func testReadExplainersLookUpCopiedTextAndKeepTheirDefaultButtons() async throws {
        let profile = try fixtureProfile()
        defer { try? FileManager.default.removeItem(at: profile) }
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let clipboard = NamedSelectionPasteboard()
        let pasteboard = clipboard.pasteboard
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        XCTAssertTrue(pasteboard.setString("bank", forType: .string))
        let changeCount = pasteboard.changeCount
        let probe = FakePermissionProbe()
        let panel = LookupPanelController { _ in }
        defer { panel.hide() }
        var snapshot: LookupSnapshot?
        var controller: LookupController?
        var results: [SelectionResult] = []
        var sequences: [UInt64] = []
        var settingsURLs: [URL] = []
        let reader = SelectionReader(makeProbe: { _ in
            XCTFail("Clipboard-only mode must skip the AX probe")
            return FakeAXSelectionProbe(focused: { .unsupported })
        }, accessibilityTrusted: {
            XCTFail("Clipboard-only mode must skip the trust check")
            return false
        }, makeCopier: { _ in
            XCTFail("Clipboard-only mode must skip the copier")
            return FakeSelectionCopier(clipboard: clipboard)
        }, makePasteboard: clipboard.acquire) { event in
            guard case let .selectionRead(_, result) = event else { return XCTFail("Expected SelectionRead") }
            results.append(result)
            XCTAssertEqual(controller?.dispatch(event: event), true)
        }
        let handlers = EffectHandlers(openURL: { settingsURLs.append($0) },
                                      permissions: PermissionService(probe: probe, defaults: defaults),
                                      selectionReader: reader) { event in
            switch event {
            case .readPressed: XCTFail("Read must stop at the explainer")
            case let .lookUpCopiedText(sequence):
                XCTAssertNil(panel.explainer)
                sequences.append(sequence)
            default: break
            }
            XCTAssertEqual(controller?.dispatch(event: event), true)
        }
        controller = try startLookup(in: Profile.fixture(at: profile), keyStore: FakeKeyStore(),
                                     renderer: MainQueueRenderer { state, effects, _ in
            snapshot = state
            panel.apply(state)
            for effect in effects {
                if case let .readSelection(_, _, mode) = effect { XCTAssertEqual(mode, .clipboardOnly) }
                handlers.perform(effect, panel: panel)
            }
        })
        defer { controller = nil }
        try await waitFor { snapshot != nil }
        XCTAssertEqual(panel.field.stringValue, "")
        handlers.shortcutPressed(.read, panel: panel)
        initializeHostedAccessibility(in: panel)
        let hint = "Until then, copy the text with ⌘C and look it up from the clipboard."
        let button = "Look up copied text"

        for (sequence, state, defaultButton) in [
            (UInt64(1), Explainer.readAsk, Explainer.readAsk.button()),
            (2, .readSwitch, "Open System Settings"),
        ] {
            XCTAssertEqual(panel.explainer, state)
            try await waitFor {
                self.swiftUIElement(in: panel.window, label: hint) != nil
                    && self.swiftUIElement(in: panel.window, label: button) != nil
                    && self.swiftUIElement(in: panel.window, label: defaultButton) != nil
            }
            XCTAssertEqual(clipboard.reads, Int(sequence - 1))
            if state == .readAsk {
                XCTAssertEqual(panel.field.stringValue, "")
                XCTAssertEqual(probe.accessibilityRequests, 0)
            }
            try pressSwiftUIControl(in: panel, label: button)
            try await waitFor { snapshot?.readSequence == sequence && snapshot?.article?.headword == "bank" }
            XCTAssertNil(panel.explainer)
            XCTAssertEqual(panel.field.stringValue, "bank")
            XCTAssertEqual(snapshot?.source, "clipboard")
            XCTAssertEqual(snapshot?.inputSource, .copied)
            XCTAssertNil(snapshot?.banner)
            XCTAssertEqual(sequences, Array(1...sequence))
            XCTAssertEqual(results, Array(repeating: .success(text: SelectionText(selection: nil, clipboard: "bank")),
                                          count: Int(sequence)))
            XCTAssertEqual(clipboard.reads, Int(sequence))
            XCTAssertEqual(pasteboard.changeCount, changeCount)

            handlers.shortcutPressed(.read, panel: panel)
            XCTAssertEqual(panel.explainer, state)
            XCTAssertTrue(panel.window.makeFirstResponder(nil))
            try sendKey("\r", modifiers: [], keyCode: 36, to: panel)
            XCTAssertEqual(sequences, Array(1...sequence))
            XCTAssertEqual(probe.accessibilityRequests, 1)
            // The default button hands over to macOS, which hides the panel.
            XCTAssertFalse(panel.window.isVisible)
            XCTAssertNil(panel.explainer)
            handlers.shortcutPressed(.read, panel: panel)
            XCTAssertEqual(panel.explainer, .readSwitch)
        }
        XCTAssertEqual(settingsURLs, [PermissionAction.read.settingsURL])
        handlers.shortcutPressed(.capture, panel: panel)
        XCTAssertEqual(panel.explainer, .captureAsk)
        XCTAssertNil(Explainer.captureAsk.copyHint)
        XCTAssertNil(Explainer.captureSwitch.copyHint)
    }

    @MainActor
    func testAReadThatLosesAccessibilityShowsTheSwitchExplainer() async throws {
        let profile = try fixtureProfile()
        defer { try? FileManager.default.removeItem(at: profile) }
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "AccessibilityRequested")
        let probe = FakePermissionProbe()
        probe.accessibility = true
        let panel = LookupPanelController { _ in }
        defer { panel.hide() }
        var controller: LookupController?
        var results: [SelectionResult] = []
        var snapshot: LookupSnapshot?
        let handlers = EffectHandlers(permissions: PermissionService(probe: probe, defaults: defaults)) { event in
            if case let .selectionRead(_, result) = event { results.append(result) }
            XCTAssertEqual(controller?.dispatch(event: event), true)
        }
        controller = try startLookup(in: Profile.fixture(at: profile), keyStore: FakeKeyStore(),
                                     renderer: MainQueueRenderer { state, effects, _ in
            snapshot = state
            panel.apply(state)
            for effect in effects {
                if case .readSelection = effect { probe.accessibility = false }
                handlers.perform(effect, panel: panel)
            }
        })
        defer { controller = nil }
        handlers.shortcutPressed(.read, panel: panel)
        try await waitFor {
            panel.explainer == .readSwitch && panel.window.isVisible && snapshot?.permissions.accessibility == .denied
        }
        XCTAssertEqual(results, [.failed(failure: .noPermission)])
        XCTAssertNotNil(snapshot?.sourceFailure)
        XCTAssertEqual(snapshot?.permissions.accessibility, .denied)
        XCTAssertEqual(panel.field.stringValue, "")
        XCTAssertEqual(probe.accessibilityRequests, 0)
        initializeHostedAccessibility(in: panel)
        try await waitFor { self.swiftUIElement(in: panel.window, label: "Look up copied text") != nil }
    }

    @MainActor
    func testCaptureDenialWithARevokedGrantShowsTheSwitchExplainer() async throws {
        try await checkCaptureDenial(preflightStillGranted: false)
    }

    @MainActor
    func testCaptureDenialWithPreflightStillGrantedShowsTheSwitchExplainer() async throws {
        try await checkCaptureDenial(preflightStillGranted: true)
    }

    @MainActor
    private func checkCaptureDenial(preflightStillGranted: Bool) async throws {
        let profile = try fixtureProfile()
        defer { try? FileManager.default.removeItem(at: profile) }
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "ScreenRecordingRequested")
        let probe = FakePermissionProbe()
        probe.screen = true
        let picker = FakePicker()
        let capturer = FakeCapturer()
        var select: (@MainActor (CaptureRegion?) -> Void)?
        var controller: LookupController?
        var areaResults: [LookupEvent] = []
        var requestID: UInt64?
        var presentedDenial: LookupSnapshot?
        var woke = false
        let dispatch: (LookupEvent) -> Void = { event in
            if case .areaCaptured = event { areaResults.append(event) }
            if case .woke = event { woke = true }
            XCTAssertEqual(controller?.dispatch(event: event), true)
        }
        let coordinator = CaptureCoordinator(screenRecordingPreflight: probe.screenRecordingPreflight, showPicker: {
            select = $0
            return picker
        }, capturer: capturer, recognizer: RoutingRecognizer(), dispatch: dispatch)
        let handlers = EffectHandlers(permissions: PermissionService(probe: probe, defaults: defaults),
                                      captureCoordinator: coordinator, dispatch: dispatch)
        let panel = handlers.makePanel()
        let initial = handlers.observePermissions(for: panel)
        controller = try startLookup(in: Profile.fixture(at: profile), permissions: initial, keyStore: FakeKeyStore(),
                                     renderer: MainQueueRenderer { snapshot, effects, _ in
            guard controller != nil else { return }
            let presentsDenial = handlers.presentsCaptureDenial(in: effects)
            panel.apply(snapshot, announceBanner: !presentsDenial)
            for effect in effects {
                if case let .captureArea(id, _, _) = effect { requestID = id }
                if case .presentCapture(_, retry: true) = effect {
                    XCTAssertNil(panel.explainer, "Present the denial with its controller effect")
                    XCTAssertTrue(presentsDenial, "The panel should skip announcing the hidden failure banner")
                    presentedDenial = snapshot
                }
                handlers.perform(effect, panel: panel)
            }
        })
        defer {
            panel.hide()
            controller = nil
        }

        panel.show()
        handlers.shortcutPressed(.capture, panel: panel)
        try await waitFor { select != nil }
        let region = CaptureRegion(displayID: 1, displayFrame: CGRect(x: 0, y: 0, width: 800, height: 600),
                                   scale: 2, rect: CGRect(x: 10, y: 10, width: 120, height: 48))
        select?(region)
        XCTAssertNotNil(capturer.region)
        probe.screen = preflightStillGranted
        let complete = try XCTUnwrap(capturer.complete)
        complete(.failed(failure: .noPermission))
        complete(.failed(failure: .noPermission))
        XCTAssertNil(panel.explainer)
        try await waitFor { panel.explainer == .captureSwitch && panel.window.isVisible }
        XCTAssertEqual(areaResults.count, 1)
        guard case let .areaCaptured(id, .failed(failure: .noPermission), .some)? = areaResults.first else {
            return XCTFail("Expected one capture permission denial with timing")
        }
        XCTAssertEqual(id, requestID)
        XCTAssertEqual(probe.screenRequests, 0)
        let snapshot = try XCTUnwrap(presentedDenial)
        XCTAssertEqual(snapshot.sourceFailure, "Screen capture permission was denied. Press Capture to try again.")
        let banner = try XCTUnwrap(snapshot.banner)
        initializeHostedAccessibility(in: panel)
        try await waitFor { self.swiftUIElement(in: panel.window, label: "Open System Settings") != nil }
        XCTAssertNil(swiftUIElement(in: panel.window, label: banner.text))

        if preflightStillGranted {
            NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: NSWorkspace.shared)
            try await waitFor { woke }
            XCTAssertEqual(panel.explainer, .captureSwitch)
            XCTAssertNil(swiftUIElement(in: panel.window, label: banner.text))
        }
    }

    @MainActor
    func testCancellingCaptureDenialBeforePresentationClearsIt() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let probe = FakePermissionProbe()
        var events: [LookupEvent] = []
        let handlers = EffectHandlers(permissions: PermissionService(probe: probe, defaults: defaults)) {
            events.append($0)
        }
        let panel = handlers.makePanel()
        defer { panel.hide() }

        handlers.perform(.captureArea(id: 1, readSequence: 4, activationToken: nil), panel: panel)
        XCTAssertEqual(events.count, 1)
        guard case .areaCaptured(id: 1, result: .failed(failure: .noPermission), captureMs: nil)? = events.first else {
            return XCTFail("Expected preflight denial before the capture is presented")
        }
        handlers.perform(.presentCapture(readSequence: 3, retry: true), panel: panel)
        XCTAssertNil(panel.explainer, "A different sequence must not present the denial")

        let present = PanelEffect.presentCapture(readSequence: 4, retry: true)
        let cancel = PanelEffect.cancel(id: 1)
        XCTAssertTrue(handlers.presentsCaptureDenial(in: [present]))
        XCTAssertFalse(handlers.presentsCaptureDenial(in: [cancel, present]))
        handlers.perform(cancel, panel: panel)
        handlers.perform(present, panel: panel)
        XCTAssertNil(panel.explainer)
        XCTAssertEqual(events.filter { if case .areaCaptured = $0 { true } else { false } }.count, 1)
        XCTAssertEqual(probe.screenRequests, 0)
    }

    @MainActor
    func testCancellingClipboardOnlyReadCompletesOnce() async throws {
        let clipboard = NamedSelectionPasteboard()
        let pasteboard = clipboard.pasteboard
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        XCTAssertTrue(pasteboard.setString("bank", forType: .string))
        let changeCount = pasteboard.changeCount
        let reading = expectation(description: "Clipboard read started")
        let resumeRead = DispatchSemaphore(value: 0)
        var results: [UInt64: [SelectionResult]] = [:]
        let reader = SelectionReader(accessibilityTrusted: {
            XCTFail("Clipboard-only mode must skip the trust check")
            return false
        }, makePasteboard: {
            let board = clipboard.acquire()
            if clipboard.reads == 1 {
                reading.fulfill()
                if resumeRead.wait(timeout: .now() + 5) != .success {
                    XCTFail("Timed out waiting for cancellation")
                }
            }
            return board
        }) { event in
            guard case let .selectionRead(id, result) = event else { return XCTFail("Expected SelectionRead") }
            results[id, default: []].append(result)
        }
        let handlers = EffectHandlers(selectionReader: reader) { _ in }
        let panel = handlers.makePanel()
        handlers.perform(.readSelection(id: 1, readSequence: 1, mode: .clipboardOnly), panel: panel)
        await fulfillment(of: [reading], timeout: 2)
        handlers.perform(.cancel(id: 1), panel: panel)
        handlers.perform(.cancel(id: 1), panel: panel)
        XCTAssertEqual(results, [1: [.failed(failure: .cancelled)]])
        resumeRead.signal()
        handlers.perform(.readSelection(id: 2, readSequence: 2, mode: .clipboardOnly), panel: panel)
        try await waitFor { results[2] != nil }
        XCTAssertEqual(results, [
            1: [.failed(failure: .cancelled)],
            2: [.success(text: SelectionText(selection: nil, clipboard: "bank"))],
        ])
        XCTAssertEqual(pasteboard.changeCount, changeCount)
    }

    @MainActor
    func testSelectionCancellationThroughEffectHandlersCompletesOnce() async throws {
        let clipboard = NamedSelectionPasteboard()
        defer { clipboard.pasteboard.releaseGlobally() }
        clipboard.pasteboard.clearContents()
        XCTAssertTrue(clipboard.pasteboard.setString("bank", forType: .string))
        let changeCount = clipboard.pasteboard.changeCount
        let probing = expectation(description: "Selection probe started")
        let drained = expectation(description: "Selection queue drained")
        let resumeProbe = DispatchSemaphore(value: 0)
        var results: [UInt64: [SelectionResult]] = [:]
        let reader = SelectionReader(makeProbe: { _ in
            FakeAXSelectionProbe(focused: {
                probing.fulfill()
                if resumeProbe.wait(timeout: .now() + 5) != .success {
                    XCTFail("Timed out waiting for cancellation")
                }
                return .empty
            }, webArea: { .unsupported })
        }, accessibilityTrusted: { true }, enableManualAccessibility: { pid in
            // This runs behind the cancelled probe on the serial AX queue.
            XCTAssertFalse(Thread.isMainThread)
            XCTAssertEqual(pid, 123)
            DispatchQueue.main.async { drained.fulfill() }
        }, makePasteboard: clipboard.acquire) { event in
            guard case let .selectionRead(id, result) = event else {
                return XCTFail("Expected SelectionRead")
            }
            results[id, default: []].append(result)
        }
        let handlers = EffectHandlers(selectionReader: reader) { _ in }
        let panel = handlers.makePanel()
        handlers.perform(.readSelection(id: 1, readSequence: 1, mode: .selection), panel: panel)
        await fulfillment(of: [probing], timeout: 2)
        handlers.perform(.cancel(id: 99), panel: panel)
        handlers.perform(.cancel(id: 1), panel: panel)
        handlers.perform(.cancel(id: 1), panel: panel)
        XCTAssertEqual(results, [1: [.failed(failure: .cancelled)]])
        resumeProbe.signal()
        // Drain the late completion before checking the final count and clipboard.
        reader.appActivated(pid: 123, bundleID: nil)
        await fulfillment(of: [drained], timeout: 2)
        XCTAssertEqual(results, [1: [.failed(failure: .cancelled)]])
        XCTAssertEqual(clipboard.reads, 0)
        XCTAssertEqual(clipboard.pasteboard.changeCount, changeCount)
        XCTAssertEqual(clipboard.pasteboard.string(forType: .string), "bank")
    }

    @MainActor
    func testReadEffectCompletesBeforeTheControllerShowsAndKeysThePanel() async throws {
        let profile = try fixtureProfile()
        defer { try? FileManager.default.removeItem(at: profile) }
        let clipboard = NamedSelectionPasteboard()
        defer { clipboard.pasteboard.releaseGlobally() }
        var controller: LookupController?
        var steps: [String] = []
        var headword: String?
        var request: UInt64?
        let panel = LookupPanelController { _ in }
        let reader = SelectionReader(makeProbe: { _ in
            FakeAXSelectionProbe(focused: { .text("bank") })
        }, accessibilityTrusted: { true }, makePasteboard: clipboard.acquire) { event in
            guard case let .selectionRead(id, result) = event else {
                return XCTFail("Expected SelectionRead")
            }
            XCTAssertEqual(id, request)
            XCTAssertEqual(result, .success(text: SelectionText(selection: "bank", clipboard: nil)))
            XCTAssertFalse(panel.window.isVisible)
            XCTAssertFalse(panel.window.isKeyWindow)
            steps.append("selectionRead")
            XCTAssertEqual(controller?.dispatch(event: event), true)
        }
        let handlers = EffectHandlers(selectionReader: reader) { _ in }
        let renderer = MainQueueRenderer { snapshot, effects, _ in
            guard controller != nil else { return }
            panel.apply(snapshot)
            headword = snapshot.article?.headword
            for effect in effects {
                switch effect {
                case let .readSelection(id, sequence, mode):
                    XCTAssertEqual(mode, .selection)
                    XCTAssertEqual(sequence, 1)
                    XCTAssertFalse(panel.window.isVisible)
                    XCTAssertFalse(panel.window.isKeyWindow)
                    request = id
                    steps.append("readSelection")
                case .showPanel(readSequence: 1):
                    XCTAssertFalse(panel.window.isKeyWindow)
                    steps.append("showPanel")
                default: break
                }
                handlers.perform(effect, panel: panel)
                if case .showPanel(readSequence: 1) = effect {
                    XCTAssertTrue(panel.window.isKeyWindow)
                    steps.append("panel key")
                }
            }
        }
        controller = try startLookup(in: Profile.fixture(at: profile), keyStore: FakeKeyStore(), renderer: renderer)
        defer {
            panel.window.orderOut(nil)
            controller = nil
        }
        XCTAssertEqual(controller?.dispatch(event: .readPressed(sequence: 1)), true)
        try await waitFor { headword == "bank" }
        XCTAssertEqual(steps, ["readSelection", "selectionRead", "showPanel", "panel key"])
        XCTAssertEqual(clipboard.reads, 0)
    }

    @MainActor
    func testAClosedPanelOpensWithTheTextOfTheLastRead() async throws {
        let profile = try fixtureProfile()
        defer { try? FileManager.default.removeItem(at: profile) }
        let clipboard = NamedSelectionPasteboard()
        defer { clipboard.pasteboard.releaseGlobally() }
        let sentences = ["The bank opens early.", "A heron stood on the far shore, waiting."]
        let selected = OSAllocatedUnfairLock(initialState: "")
        var controller: LookupController?
        let panel = LookupPanelController { event in
            XCTAssertEqual(controller?.dispatch(event: event), true)
        }
        let reader = SelectionReader(makeProbe: { _ in
            let text = selected.withLock { $0 }
            return FakeAXSelectionProbe(focused: { .text(text) })
        }, accessibilityTrusted: { true }, makePasteboard: clipboard.acquire) { event in
            XCTAssertEqual(controller?.dispatch(event: event), true)
        }
        let handlers = EffectHandlers(selectionReader: reader) { _ in }
        var opened: [String] = []
        controller = try startLookup(in: Profile.fixture(at: profile), keyStore: FakeKeyStore(),
                                     renderer: MainQueueRenderer { snapshot, effects, _ in
            guard controller != nil else { return }
            panel.apply(snapshot)
            for effect in effects {
                handlers.perform(effect, panel: panel)
                // Read at the moment show() ends, before any later snapshot.
                if case .showPanel = effect { opened.append(panel.field.stringValue) }
            }
        })
        defer {
            panel.window.orderOut(nil)
            controller = nil
        }
        for (index, sentence) in sentences.enumerated() {
            selected.withLock { $0 = sentence }
            XCTAssertEqual(controller?.dispatch(event: .readPressed(sequence: UInt64(index + 1))), true)
            try await waitFor { opened.count == index + 1 }
            XCTAssertEqual(opened.last, sentence)
            XCTAssertTrue(panel.window.isKeyWindow)
            XCTAssertTrue(panel.fieldShowsFocus)
            XCTAssertEqual(panel.field.currentEditor()?.selectedRange,
                           NSRange(location: 0, length: sentence.utf16.count), "The whole text is selected")
            XCTAssertTrue(panel.showsCard)
            initializeHostedAccessibility(in: panel)
            XCTAssertNotNil(accessibilityElement(in: panel.window) {
                $0.accessibilityLabel?() == (index == 0 ? "opens" : "heron")
            })
            XCTAssertNil(accessibilityElement(in: panel.window) {
                $0.accessibilityLabel?() == (index == 0 ? "heron" : "opens")
            })
            panel.hide()
            XCTAssertFalse(panel.window.isVisible)
        }
    }

    @MainActor
    func testAClosedPanelKeepsItsCardForTheSameTextOnly() async throws {
        let bank = try await fixtureSnapshot(typing: "bank")
        // Only the card has these, the second one after the reader opened the other pronunciations.
        let play = bank.panelLabels.play
        let pronunciations = try XCTUnwrap(bank.article?.contents.pronunciations)
        let transcription = try XCTUnwrap(pronunciations.last?.transcription)
        let more = try XCTUnwrap(bank.article?.contents.pronunciationMore)
        let panel = LookupPanelController { _ in }
        defer { panel.window.orderOut(nil) }
        panel.apply(bank)
        panel.show()
        initializeHostedAccessibility(in: panel)
        XCTAssertNotNil(swiftUIElement(in: panel.window, label: play))
        XCTAssertNil(swiftUIElement(in: panel.window, label: transcription))
        try clickSwiftUIControl(in: panel.window, label: more)
        try await waitFor { self.swiftUIElement(in: panel.window, label: transcription) != nil }

        // Closed and opened with the same text: what changed meanwhile is shown, and the card stays as it was.
        panel.hide()
        try await waitFor { !panel.showsCard }
        panel.apply(bank.withPanelState(banner: PanelBanner(text: "Fixture warning", detail: nil, action: nil)))
        panel.show()
        initializeHostedAccessibility(in: panel)
        XCTAssertNotNil(swiftUIElement(in: panel.window, label: "Fixture warning"))
        XCTAssertNotNil(swiftUIElement(in: panel.window, label: transcription))

        // A Read clears the text before it brings the next one. The old card must not come back.
        panel.hide()
        panel.apply(bank.withPanelState(article: .some(nil), answer: .some(nil), textNumber: bank.textNumber + 1))
        panel.show()
        initializeHostedAccessibility(in: panel)
        XCTAssertTrue(panel.showsCard)
        XCTAssertNil(swiftUIElement(in: panel.window, label: play))

        // The answer comes with a card in which nothing is open.
        panel.apply(bank)
        initializeHostedAccessibility(in: panel)
        XCTAssertNotNil(swiftUIElement(in: panel.window, label: play))
        XCTAssertNil(swiftUIElement(in: panel.window, label: transcription))
    }

    @MainActor
    func testALongArticleShowsItsFirstSensesAndThenTheRest() async throws {
        let bank = try await fixtureSnapshot(typing: "bank")
        let article = try XCTUnwrap(bank.article)
        let sense = try XCTUnwrap(article.contents.senses.first)
        let senses = (1...30).map { number in
            SenseText(number: number, pos: sense.pos, definition: "Meaning \(number)", count: sense.count, explained: nil)
        }
        let panel = LookupPanelController { _ in }
        defer { panel.window.orderOut(nil) }
        panel.apply(bank.withPanelState(article: article.with(contents: article.contents.with(senses: senses))))
        panel.show()
        initializeHostedAccessibility(in: panel)
        func row(_ sense: SenseText) -> AnyObject? {
            accessibilityElement(in: panel.window) { $0.accessibilityLabel?()?.contains(sense.definition + ",") == true
                || $0.accessibilityLabel?()?.hasSuffix(sense.definition) == true }
        }
        XCTAssertNotNil(row(senses[8]), "The senses that the panel can show are there at once")
        try await waitFor { row(senses[29]) != nil }
        XCTAssertTrue(senses.allSatisfy { row($0) != nil })
    }

    @MainActor
    func testSentenceWordsWrapAndKeepTheirAccessibilityAndActions() throws {
        let sentence = "Café, 2027: two banks"
        let ranges = [ByteRange(start: 0, end: 5), ByteRange(start: 13, end: 16), ByteRange(start: 17, end: 22)]
        let view = LookupSentenceView()
        // One window for both views below: sizes are rounded to the pixels of its screen.
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 400, height: 100), styleMask: .borderless,
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(view)
        var chosen: [UInt64] = []
        view.choose = { chosen.append($0) }
        view.show(LookupSentenceLine.parts(of: sentence, ranges: ranges), chosen: 2)

        let line = view.arrange(width: 1_000)
        XCTAssertEqual(Set(line.frames.map(\.minY)), [0])
        for (left, right) in zip(line.frames, line.frames.dropFirst()) { XCTAssertEqual(left.maxX, right.minX) }
        // The card below must not move, so the rows are as high as those of the SwiftUI buttons.
        let narrow = view.arrange(width: line.size.width / 2)
        for (width, size) in [(1_000, line.size), (line.size.width / 2, narrow.size)] {
            let buttons = NSHostingView(rootView: LookupSentenceLine(
                sentence: sentence, ranges: ranges, chosen: 2, takesTab: true) { _ in }
                .frame(width: width + 8, alignment: .leading).fixedSize())
            window.contentView?.addSubview(buttons)
            XCTAssertEqual(buttons.fittingSize.height, size.height)
        }
        XCTAssertGreaterThan(narrow.size.height, line.size.height)
        XCTAssertLessThanOrEqual(narrow.size.width, line.size.width / 2)

        view.frame = CGRect(origin: .zero, size: line.size)
        view.layoutSubtreeIfNeeded()
        let children = (view.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityProtocol }
        XCTAssertEqual(children.map { $0.accessibilityLabel() ?? $0.accessibilityValue() as? String },
                       ["Café", ", 2027: ", "two", "banks"])
        XCTAssertEqual(children.map { $0.accessibilityRole() }, [.button, .staticText, .button, .button])
        XCTAssertEqual(children.filter { $0.accessibilityRole() == .button }.map { $0.isAccessibilitySelected() },
                       [false, false, true])
        _ = children[2].accessibilityPerformPress()
        XCTAssertEqual(chosen, [1])

        // A word beside a text that wraps stands in the middle of that text, as in the SwiftUI buttons.
        view.show(LookupSentenceLine.parts(of: "I, as he said to them, go",
                                           ranges: [ByteRange(start: 0, end: 1), ByteRange(start: 23, end: 25)]),
                  chosen: nil)
        var mixedRows = 0
        for width in stride(from: CGFloat(40), to: 200, by: 2) {
            let frames = view.arrange(width: width).frames
            for (left, right) in zip(frames, frames.dropFirst()) where right.minX > 0 && left.height != right.height {
                mixedRows += 1
                XCTAssertEqual(left.midY, right.midY)
            }
        }
        XCTAssertGreaterThan(mixedRows, 0)

        // Another sentence uses the same buttons for its own words.
        view.show(LookupSentenceLine.parts(of: "one", ranges: [ByteRange(start: 0, end: 3)]), chosen: nil)
        let next = (view.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityProtocol }
        XCTAssertEqual(next.map { $0.accessibilityLabel() }, ["one"])
        XCTAssertFalse(next[0].isAccessibilitySelected())
        _ = next[0].accessibilityPerformPress()
        XCTAssertEqual(chosen, [1, 0])
    }

    @MainActor
    func testPlaybackReplacementCancellationAndBadFileEachCompleteOnce() async throws {
        let profile = try fixtureProfile()
        defer { try? FileManager.default.removeItem(at: profile) }
        let recordings = profile.appending(path: "cache/recordings")
        let recording = try XCTUnwrap(FileManager.default.contentsOfDirectory(
            at: recordings, includingPropertiesForKeys: nil
        ).first)
        let audio = Data(recording.path.utf8)
        var results: [UInt64: [PlaybackResult]] = [:]
        let panel = LookupPanelController { _ in }
        let handlers = EffectHandlers { event in
            if case let .played(id, result) = event { results[id, default: []].append(result) }
        }
        for effect: PanelEffect in [
            .play(id: 1, path: audio), .play(id: 1, path: audio), .play(id: 2, path: audio),
            .cancel(id: 1), .cancel(id: 2),
            .play(id: 3, path: Data(recordings.appending(path: "missing.wav").path.utf8)),
        ] {
            handlers.perform(effect, panel: panel)
        }
        try await waitFor { results[3] != nil }
        XCTAssertEqual(results[1], [.failed(failure: .cancelled)])
        XCTAssertEqual(results[2], [.failed(failure: .cancelled)])
        XCTAssertEqual(results[3]?.count, 1)
        guard case .failed(failure: .failed)? = results[3]?.first else {
            return XCTFail("An unreadable file must fail once")
        }
    }

    @MainActor
    func testPresentCaptureShowsThePanel() {
        let handlers = EffectHandlers { _ in }
        let panel = handlers.makePanel()
        defer { panel.hide() }

        XCTAssertFalse(panel.window.isVisible)
        handlers.perform(.presentCapture(readSequence: 1, retry: false), panel: panel)
        XCTAssertTrue(panel.window.isVisible)
    }

    @MainActor
    func testOnlyWebURLsAreOpened() async {
        let panel = LookupPanelController { _ in }
        var opened: [URL] = []
        let handlers = EffectHandlers(openURL: { opened.append($0) }) { _ in }
        for address in ["https://example.org/entry", "HTTP://example.org", "file:///tmp/entry",
                        "javascript:alert(1)", "https:/missing-host", "relative"] {
            handlers.perform(.openUrl(url: address), panel: panel)
        }
        XCTAssertEqual(opened.map(\.absoluteString), ["https://example.org/entry", "HTTP://example.org"])
    }

    @MainActor
    private static func recorderCount(in view: NSView) -> Int {
        let ownCount = view is KeyboardShortcuts.RecorderCocoa ? 1 : 0
        return view.subviews.reduce(ownCount) { $0 + recorderCount(in: $1) }
    }

    @MainActor
    private func fixtureProfile() throws -> URL {
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "FixtureProfile", withExtension: nil))
        let temporary = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.copyItem(at: fixture, to: temporary)
        return temporary
    }

    @MainActor
    private func fixtureSnapshot(typing word: String? = nil,
                                 permissions: PermissionSample.Status = .init(
                                     accessibility: .notDetermined, screenRecording: .notDetermined
                                 ),
                                 bindings: Bindings? = nil) async throws -> LookupSnapshot {
        let profile = try fixtureProfile()
        defer { try? FileManager.default.removeItem(at: profile) }
        var snapshot: LookupSnapshot?
        var controller: LookupController? = try startLookup(
            in: Profile.fixture(at: profile), permissions: permissions, bindings: bindings, keyStore: FakeKeyStore(),
            renderer: MainQueueRenderer { view, _, _ in snapshot = view }
        )
        defer { controller = nil }
        XCTAssertEqual(controller?.dispatch(event: .reopened), true)
        if let word {
            XCTAssertEqual(controller?.dispatch(event: .fieldEdited(text: word, replaced: true, source: nil)), true)
            XCTAssertEqual(controller?.dispatch(event: .fieldSubmitted), true)
            // The headword can arrive before the dictionary senses.
            try await waitFor {
                snapshot?.article?.headword == word && snapshot?.article?.contents.senses.isEmpty == false
            }
        } else {
            try await waitFor { snapshot != nil }
        }
        return try XCTUnwrap(snapshot)
    }

    @MainActor
    private func sendHistorySwipe(sign: Int32, to panel: LookupPanelController) throws {
        // Cross the history threshold, then keep moving in the same gesture.
        let segments: [(CGScrollPhase, Int32)] = [(.began, 20), (.changed, 25), (.changed, 60), (.ended, 0)]
        for (phase, delta) in segments {
            let event = try XCTUnwrap(CGEvent(
                scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                wheel1: 0, wheel2: sign * delta, wheel3: 0
            ))
            event.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase.rawValue))
            try sendPointerEvent(event, to: panel)
        }
    }

    @MainActor
    private func sendSideButton(_ button: Int, to panel: LookupPanelController) throws {
        for type in [CGEventType.otherMouseDown, .otherMouseUp] {
            let event = try XCTUnwrap(CGEvent(
                mouseEventSource: nil, mouseType: type, mouseCursorPosition: .zero, mouseButton: .center
            ))
            event.setIntegerValueField(.mouseEventButtonNumber, value: Int64(button))
            try sendPointerEvent(event, to: panel)
        }
    }

    @MainActor
    private func sendPointerEvent(_ event: CGEvent, to panel: LookupPanelController) throws {
        let window = panel.window
        let content = try XCTUnwrap(window.contentView)
        let center = NSPoint(x: content.bounds.midX, y: content.bounds.midY)
        let screenPoint = window.convertPoint(toScreen: content.convert(center, to: nil))
        let primaryScreen = try XCTUnwrap(NSScreen.screens.first)
        event.location = CGPoint(x: screenPoint.x, y: primaryScreen.frame.maxY - screenPoint.y)
        window.sendEvent(try XCTUnwrap(NSEvent(cgEvent: event)))
    }

    @MainActor
    private func sendKey(
        _ character: String, modifiers: NSEvent.ModifierFlags = .command,
        keyCode: UInt16 = 0, to panel: LookupPanelController
    ) throws {
        let event = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
            windowNumber: panel.window.windowNumber, context: nil, characters: character,
            charactersIgnoringModifiers: character, isARepeat: false, keyCode: keyCode
        ))
        panel.window.sendEvent(event)
    }

    @MainActor
    private func accessibleElement(in root: Any, label: String) -> NSAccessibilityProtocol? {
        accessibilityElement(in: root) { $0.accessibilityLabel?() == label } as? NSAccessibilityProtocol
    }

    @MainActor
    private func initializeHostedAccessibility(in panel: LookupPanelController) {
        panel.window.contentView?.layoutSubtreeIfNeeded()
        let app = AXUIElementCreateApplication(getpid())
        var windows: CFTypeRef?
        XCTAssertEqual(AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &windows), .success)
    }

    @MainActor
    private func swiftUIElement(in root: Any, label: String) -> AnyObject? {
        accessibilityElement(in: root) {
            let value: Any? = $0.accessibilityValue?()
            return $0.accessibilityLabel?() == label || value as? String == label
        }
    }

    @MainActor
    private func pressSwiftUIControl(in panel: LookupPanelController, label: String) throws {
        try pressSwiftUIControl(in: panel.window, label: label)
    }

    @MainActor
    private func pressSwiftUIControl(in window: NSWindow, label: String, value: String? = nil) throws {
        window.contentView?.layoutSubtreeIfNeeded()
        let control = try XCTUnwrap(accessibilityElement(in: window) {
            guard $0.accessibilityLabel?() == label, $0.accessibilityPerformPress != nil else { return false }
            guard let value else { return true }
            let accessibilityValue: Any? = $0.accessibilityValue?()
            return accessibilityValue as? String == value
        }, "Missing control: \(label)")
        XCTAssertEqual(control.accessibilityPerformPress?(), true, label)
    }

    /// Clicks the centre of a SwiftUI control with the mouse. Unlike an accessibility press,
    /// this goes through hit testing, so the control's label must be its hit target.
    @MainActor
    private func clickSwiftUIControl(in window: NSWindow, label: String) throws {
        window.contentView?.layoutSubtreeIfNeeded()
        let control = try XCTUnwrap(accessibilityElement(in: window) {
            $0.accessibilityLabel?() == label && $0.accessibilityPerformPress != nil
        }, "Missing control: \(label)")
        // NSAccessibility frames are in screen coordinates.
        let frame = try XCTUnwrap(control.accessibilityFrame?())
        let point = window.convertPoint(fromScreen: NSPoint(x: frame.midX, y: frame.midY))
        for (type, pressure) in [(NSEvent.EventType.leftMouseDown, Float(1)), (.leftMouseUp, 0)] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: pressure
            ))
            window.sendEvent(event)
        }
    }

    @MainActor
    private func accessibilityElement(in root: Any, matching predicate: (AnyObject) -> Bool) -> AnyObject? {
        // SwiftUI nodes expose the AX selectors without adopting the full NSAccessibility protocol.
        guard let object = root as? NSObject else { return nil }
        let element: AnyObject = object
        if predicate(element) { return element }
        for child in element.accessibilityChildren?() ?? [] {
            if let match = accessibilityElement(in: child, matching: predicate) { return match }
        }
        return nil
    }

    @MainActor
    private func pressControl(in panel: LookupPanelController, label: String) throws {
        panel.window.contentView?.layoutSubtreeIfNeeded()
        let control = try XCTUnwrap(accessibleElement(in: panel.window, label: label))
        _ = control.accessibilityPerformPress()
    }

    @MainActor
    private func waitFor(_ condition: () -> Bool) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(10))
        while !condition() && clock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(condition(), "Expected controller state before the deadline")
    }

    @MainActor
    private func driveModalRunLoop(until condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(0.5)
        while !condition(), Date() < deadline {
            RunLoop.main.run(mode: .modalPanel, before: min(Date().addingTimeInterval(0.02), deadline))
        }
    }
}

private extension LookupSnapshot {
    func withPanelState(
        canBack: Bool? = nil, canForward: Bool? = nil, fatal: Fatal? = nil, article: Article?? = nil,
        playback: Playback?? = nil, sentence: String? = nil, words: [ByteRange]? = nil, chosen: UInt64?? = nil,
        banner: PanelBanner?? = nil, definitionAction: DefinitionAction?? = nil, answer: Answer?? = nil,
        downloads: Downloads? = nil, textNumber: UInt64? = nil
    ) -> Self {
        Self(
            revision: revision, fieldText: fieldText, fieldRevision: fieldRevision,
            fieldPlaceholder: fieldPlaceholder, source: source, status: status,
            article: article ?? self.article, articleId: articleId, choice: choice, choiceRevision: choiceRevision,
            inputSource: inputSource, windowState: windowState, readSequence: readSequence,
            ocrFieldRevision: ocrFieldRevision, captureSensitive: captureSensitive,
            sourceFailure: sourceFailure, sourceCopy: sourceCopy, permissions: permissions,
            keyLocation: keyLocation, online: online, sentence: sentence ?? self.sentence,
            words: words ?? self.words, chosen: chosen ?? self.chosen,
            canBack: canBack ?? self.canBack, canForward: canForward ?? self.canForward,
            backTooltip: backTooltip, forwardTooltip: forwardTooltip, textNumber: textNumber ?? self.textNumber,
            readingSource: readingSource, input: input, context: context, lookingUp: lookingUp,
            answered: answered, settings: settings, settingsLabels: settingsLabels, offerLabels: offerLabels,
            downloads: downloads ?? self.downloads, playback: playback ?? self.playback,
            fatal: fatal ?? self.fatal, pressed: pressed, panelLabels: panelLabels,
            readingOptions: readingOptions, banner: banner ?? self.banner, answer: answer ?? self.answer,
            definitionAction: definitionAction ?? self.definitionAction, loneWordTip: loneWordTip
        )
    }
}

private extension Article {
    func with(contents: ArticleContents) -> Self {
        Self(headword: headword, message: message, definitionsLabel: definitionsLabel,
             definitions: definitions, contents: contents)
    }
}

private extension ArticleContents {
    func with(
        senses: [SenseText]? = nil, wordSynonyms: SynonymTexts?? = nil,
        glosses: GlossTexts?? = nil, gloss: ChosenGloss?? = nil,
        pronunciations: [PronunciationText]? = nil, pronunciationMore: String?? = nil
    ) -> Self {
        Self(line: line, analysis: analysis, elsewhere: elsewhere, sensesLabel: sensesLabel, hint: hint,
             senses: senses ?? self.senses, translations: translations,
             wordSynonyms: wordSynonyms ?? self.wordSynonyms, glosses: glosses ?? self.glosses,
             gloss: gloss ?? self.gloss, pronunciations: pronunciations ?? self.pronunciations,
             pronunciationMore: pronunciationMore ?? self.pronunciationMore)
    }
}
