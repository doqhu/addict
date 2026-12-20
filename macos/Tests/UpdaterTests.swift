import AddictBridge
@testable import Addict
import AppKit
import ApplicationServices
import Sparkle
import SwiftUI
import XCTest

@MainActor
final class FakeUpdaterDriver: UpdaterDriving {
    var canCheckForUpdates = false {
        didSet { canCheckChanged?() }
    }
    var automaticallyChecksForUpdates = true
    var lastUpdateCheckDate: Date?
    var canCheckChanged: (@MainActor () -> Void)?
    var starts = 0
    var clears = 0
    var checks = 0

    nonisolated deinit {}

    func clearFeedURLFromUserDefaults() { clears += 1 }
    func start() throws { starts += 1 }
    func checkForUpdates() { checks += 1 }
}

final class UpdaterTests: XCTestCase {
    /// The base64 of 32 bytes, shaped like the key generate_keys prints.
    private static let publicKey = Data(repeating: 7, count: 32).base64EncodedString()

    @MainActor
    private func makeUpdater(publicKey: String? = UpdaterTests.publicKey) -> (Updater, FakeUpdaterDriver) {
        let driver = FakeUpdaterDriver()
        return (Updater(publicKey: publicKey, makeDriver: { _ in driver }), driver)
    }

    @MainActor
    private func visibleWindows() -> [NSWindow] {
        NSApp.windows.filter(\.isVisible)
    }

    @MainActor
    func testStatusMenuShowsAScheduledUpdateAsADotAndALastItemWithoutAWindow() throws {
        let (updater, driver) = makeUpdater()
        let delegate = AppDelegate(dispatch: { _ in true }, updater: updater)
        delegate.installStatusItem()
        defer { delegate.removeStatusItem() }
        let menu = try XCTUnwrap(delegate.statusItem?.menu)
        let button = try XCTUnwrap(delegate.statusItem?.button)

        XCTAssertEqual(menu.items.map(\.title),
                       ["Show", "Settings…", "Check for Updates…", "About Addict", "Quit Addict", "Update available…"])
        XCTAssertEqual(menu.items.map(\.isHidden), [false, false, false, false, false, true])
        // Not started yet: Sparkle cannot check, so neither update command is enabled.
        XCTAssertEqual(menu.items.map(\.isEnabled), [true, true, false, true, true, false])
        XCTAssertEqual(button.accessibilityLabel(), "Addict")
        let plainIcon = button.image

        driver.canCheckForUpdates = true
        XCTAssertEqual(menu.items.map(\.isEnabled), [true, true, true, true, true, true])

        let windowsBefore = visibleWindows()
        // What standardUserDriverWillHandleShowingUpdate(false, …) does for a scheduled find.
        updater.scheduledUpdateFound()
        XCTAssertTrue(updater.updateAvailable)
        XCTAssertFalse(menu.items[5].isHidden)
        XCTAssertEqual(button.accessibilityLabel(), "Addict, update available")
        if let plainIcon {
            XCTAssertFalse(button.image === plainIcon)
            XCTAssertEqual(button.image?.isTemplate, true)
        }
        XCTAssertEqual(visibleWindows(), windowsBefore, "A scheduled find opens no window")
        XCTAssertEqual(driver.checks, 0)

        let available = menu.items[5]
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(available.action), to: available.target, from: available))
        XCTAssertEqual(driver.checks, 1)

        updater.standardUserDriverDidReceiveUserAttention(forUpdate: SUAppcastItem.empty())
        XCTAssertFalse(updater.updateAvailable)
        XCTAssertTrue(menu.items[5].isHidden)
        XCTAssertEqual(button.accessibilityLabel(), "Addict")
        XCTAssertTrue(button.image === plainIcon)

        // The session can also end without the user looking at it.
        updater.scheduledUpdateFound()
        XCTAssertFalse(menu.items[5].isHidden)
        updater.standardUserDriverWillFinishUpdateSession()
        XCTAssertTrue(menu.items[5].isHidden)

        let check = menu.items[2]
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(check.action), to: check.target, from: check))
        XCTAssertEqual(driver.checks, 2)
    }

    @MainActor
    func testScheduledFindsAreNeverShownBySparkle() {
        let (updater, _) = makeUpdater()
        XCTAssertTrue(updater.supportsGentleScheduledUpdateReminders)
        XCTAssertFalse(updater.standardUserDriverShouldHandleShowingScheduledUpdate(.empty(), andInImmediateFocus: true))
        XCTAssertFalse(updater.standardUserDriverShouldHandleShowingScheduledUpdate(.empty(), andInImmediateFocus: false))
    }

    @MainActor
    func testUpdaterStartsOnlyWithAnEdDSAPublicKey() {
        for key in [nil, "", "not base64", Data(repeating: 1, count: 31).base64EncodedString()] {
            let (updater, driver) = makeUpdater(publicKey: key)
            updater.start()
            XCTAssertEqual(driver.starts, 0, "key \(key ?? "nil")")
            XCTAssertEqual(driver.clears, 1, "a saved feed URL is removed in every build")
            XCTAssertFalse(updater.started)
            XCTAssertFalse(updater.canCheck)
        }
        let (updater, driver) = makeUpdater()
        driver.lastUpdateCheckDate = Date(timeIntervalSince1970: 1_000)
        updater.start()
        updater.start()
        XCTAssertEqual(driver.starts, 1)
        XCTAssertEqual(driver.clears, 1)
        XCTAssertTrue(updater.started)
        XCTAssertEqual(updater.lastChecked, Date(timeIntervalSince1970: 1_000))
    }

    func testAProductBuildIgnoresTheFeedVariable() {
        #if !ADDICT_TEST_FEED
        XCTAssertNil(Updater.testFeedURL(in: ["ADDICT_UPDATE_FEED": "file:///tmp/appcast.xml"]))
        // The delegate hands Sparkle the Info.plist feed, so neither the
        // variable nor a SUFeedURL in the user defaults can replace it.
        XCTAssertEqual(Updater.feedURL(in: ["ADDICT_UPDATE_FEED": "file:///tmp/appcast.xml"]),
                       "https://github.com/doqhu/addict/releases/latest/download/appcast.xml")
        #endif
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String,
                       "https://github.com/doqhu/addict/releases/latest/download/appcast.xml")
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "SURequireSignedFeed") as? Bool, true)
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "SUEnableAutomaticChecks") as? Bool, true)
    }

    @MainActor
    func testUpdatesIsTheFifthTabAndForwardsCheckNowAndTheToggle() async throws {
        XCTAssertEqual(SettingsTab.allCases, [.general, .shortcuts, .dictionaries, .deepL, .updates])
        XCTAssertEqual(SettingsTab.updates.rawValue, "Updates")
        let (updater, driver) = makeUpdater()
        let settings = SettingsWindow(updater: updater) { _ in }
        // No controller snapshot: the Updates tab still shows.
        settings.show(.updates)
        defer { settings.tearDown() }
        let window = try XCTUnwrap(settings.window)
        XCTAssertEqual(window.title, "Updates")
        XCTAssertEqual(settings.selectedTab, .updates)

        let version = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
        // SwiftUI builds the page's accessibility tree once a client asks for it.
        window.contentView?.layoutSubtreeIfNeeded()
        var windows: CFTypeRef?
        XCTAssertEqual(AXUIElementCopyAttributeValue(
            AXUIElementCreateApplication(getpid()), kAXWindowsAttribute as CFString, &windows
        ), .success)
        try await waitFor { self.element(in: window, label: "Check Now") != nil }
        XCTAssertNotNil(element(in: window, label: "Version \(version) · Not checked yet"))
        XCTAssertNotNil(element(in: window,
            label: "When a new version is out, a dot appears on the menu-bar icon. Nothing opens on its own."))

        driver.canCheckForUpdates = true
        try await Task.sleep(for: .milliseconds(100))
        try press(in: window, label: "Check Now")
        try await waitFor { driver.checks == 1 }

        XCTAssertTrue(updater.automaticallyChecks)
        try press(in: window, label: "Check for updates automatically")
        try await waitFor { !driver.automaticallyChecksForUpdates }
        XCTAssertFalse(updater.automaticallyChecks)
    }

    func testStatusLineNamesTodayYesterdayOrTheDate() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_GB")
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        func date(_ day: Int, _ hour: Int, _ minute: Int) throws -> Date {
            try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute)))
        }
        let now = try date(10, 15, 0)
        let line = { (checked: Date?) in
            Updater.statusLine(version: "0.6.0", lastChecked: checked, now: now, calendar: calendar)
        }
        XCTAssertEqual(line(try date(10, 14, 2)), "Version 0.6.0 · Last checked today at 14:02")
        XCTAssertEqual(line(try date(9, 9, 30)), "Version 0.6.0 · Last checked yesterday at 09:30")
        XCTAssertEqual(line(try date(1, 14, 2)), "Version 0.6.0 · Last checked 1 Dec 2026 at 14:02")
        XCTAssertEqual(line(nil), "Version 0.6.0 · Not checked yet")
        XCTAssertEqual(Updater.interfaceCalendar.locale?.language.languageCode, .english)
    }

    func testCreditsListSparkleWithItsLicence() throws {
        let software = try XCTUnwrap(aboutInfo().sections.last)
        XCTAssertEqual(software.title, "Software")
        let sparkle = try XCTUnwrap(software.rows.first { $0.name == "Sparkle" })
        XCTAssertTrue(sparkle.credit.contains("https://sparkle-project.org"))
        XCTAssertTrue(sparkle.license.contains("MIT"))
        let license = try XCTUnwrap(Bundle.main.url(forResource: "Sparkle-LICENSE", withExtension: "txt"))
        XCTAssertTrue(try String(contentsOf: license, encoding: .utf8).contains("Andy Matuschak"))
        let framework = try XCTUnwrap(Bundle(url: Bundle.main.privateFrameworksURL!
            .appending(path: "Sparkle.framework")))
        XCTAssertEqual(framework.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String, "2.10.1")
    }

    @MainActor
    private func waitFor(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !condition() && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(condition(), "Expected state before the deadline")
    }

    @MainActor
    private func element(in root: Any, label: String) -> AnyObject? {
        (root as? NSWindow)?.contentView?.layoutSubtreeIfNeeded()
        return find(in: root) {
            let value: Any? = $0.accessibilityValue?()
            return $0.accessibilityLabel?() == label || value as? String == label
        }
    }

    @MainActor
    private func press(in window: NSWindow, label: String) throws {
        window.contentView?.layoutSubtreeIfNeeded()
        let control = try XCTUnwrap(find(in: window) {
            $0.accessibilityLabel?() == label && $0.accessibilityPerformPress != nil
        }, "Missing control: \(label)")
        XCTAssertEqual(control.accessibilityPerformPress?(), true, label)
    }

    @MainActor
    private func find(in root: Any, matching predicate: (AnyObject) -> Bool) -> AnyObject? {
        guard let object = root as? NSObject else { return nil }
        let element: AnyObject = object
        if predicate(element) { return element }
        for child in element.accessibilityChildren?() ?? [] {
            if let match = find(in: child, matching: predicate) { return match }
        }
        return nil
    }

    /// The chosen language reaches the Swift texts; the other tests read
    /// English ones, so English comes back at the end.
    @MainActor
    func testTheInterfaceLanguageReachesTheSwiftTexts() throws {
        let config = FileManager.default.temporaryDirectory.appending(path: "addict-interface-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
        defer {
            _ = startInterface(config: nil, locales: ["en"])
            try? FileManager.default.removeItem(at: config)
        }
        let system = startInterface(config: config.path, locales: ["fr-FR", "es-ES"])
        XCTAssertEqual(system, Interface(choice: .system, system: .es))
        XCTAssertEqual(tr("Shortcuts"), "Atajos")

        try "ru\n".write(to: config.appending(path: "interface-language"), atomically: true, encoding: .utf8)
        let chosen = startInterface(config: config.path, locales: ["es-ES"])
        XCTAssertEqual(chosen, Interface(choice: .chosen(language: .ru), system: .es))
        XCTAssertEqual(interfaceCode(), "ru")
        XCTAssertEqual(SettingsTab.dictionaries.title, "Словари")
        XCTAssertEqual(tr("Version {version} · Not checked yet", ["version": "1.2"]).contains("1.2"), true)
        XCTAssertEqual(Updater.interfaceCalendar.locale?.language.languageCode, .russian)
    }
}
