import func AddictBridge.interfaceCode
import Combine
import Foundation
import os
import Sparkle

/// What `Updater` needs from Sparkle. Tests drive `Updater` through a fake.
@MainActor
protocol UpdaterDriving: AnyObject {
    var canCheckForUpdates: Bool { get }
    var automaticallyChecksForUpdates: Bool { get set }
    var lastUpdateCheckDate: Date? { get }
    /// Called on the main actor whenever `canCheckForUpdates` changes.
    var canCheckChanged: (@MainActor () -> Void)? { get set }
    func clearFeedURLFromUserDefaults()
    func start() throws
    func checkForUpdates()
}

/// Sparkle's standard updater with gentle reminders: a scheduled check that
/// finds an update never opens a window. It sets `updateAvailable`, which the
/// status item shows as a dot and an "Update available…" item, and Sparkle's
/// window opens only when the user picks a menu item or Check Now.
@MainActor
final class Updater: NSObject, ObservableObject {
    @Published private(set) var updateAvailable = false
    @Published private(set) var canCheck = false
    @Published private(set) var lastChecked: Date?
    private(set) var started = false
    private var driver: (any UpdaterDriving)!
    private let publicKey: String?
    private let log = Logger(subsystem: "app.addict", category: "Updater")

    var automaticallyChecks: Bool {
        get { driver.automaticallyChecksForUpdates }
        set {
            objectWillChange.send()
            driver.automaticallyChecksForUpdates = newValue
        }
    }

    /// `makeDriver` receives the updater, which is Sparkle's delegate.
    init(publicKey: String? = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String,
         makeDriver: ((Updater) -> any UpdaterDriving)? = nil) {
        self.publicKey = publicKey
        super.init()
        let driver = makeDriver?(self) ?? SparkleDriver(delegate: self)
        driver.canCheckChanged = { [weak self] in self?.refresh() }
        self.driver = driver
        refresh()
    }

    // SwiftUI may release the model while draining an AppKit autorelease pool.
    nonisolated deinit {}

    /// Starts scheduled checks. The feed comes from Info.plist only, so a
    /// feed URL an older build or the user saved in the defaults is removed
    /// first. Without a valid EdDSA public key (a development build before
    /// the key is pasted) the updater stays off: no alert, and both update
    /// commands stay disabled.
    func start() {
        guard !started else { return }
        driver.clearFeedURLFromUserDefaults()
        guard Self.isPublicKey(publicKey) else {
            log.notice("SUPublicEDKey is not an EdDSA public key; the updater is not started")
            return
        }
        do {
            try driver.start()
            started = true
        } catch {
            log.error("Sparkle did not start: \(error.localizedDescription, privacy: .public)")
        }
        refresh()
    }

    /// Check for Updates…, Update available… and Check Now. When a gentle
    /// reminder is pending, Sparkle shows that update.
    func checkForUpdates() {
        driver.checkForUpdates()
    }

    /// A scheduled check found an update that Addict shows itself.
    func scheduledUpdateFound() {
        updateAvailable = true
    }

    /// The user looked at the update, or its session ended.
    func updateAttended() {
        updateAvailable = false
    }

    func refresh() {
        canCheck = driver.canCheckForUpdates
        lastChecked = driver.lastUpdateCheckDate
    }

    /// True when `text` is the base64 of a 32-byte Ed25519 public key.
    nonisolated static func isPublicKey(_ text: String?) -> Bool {
        guard let text, let key = Data(base64Encoded: text) else { return false }
        return key.count == 32
    }

    /// The feed of a test build; a product build has none and reads the
    /// feed from Info.plist only. The build condition ADDICT_TEST_FEED is
    /// never set by scripts/release-macos.sh, which checks that the binary
    /// does not hold the variable's name.
    nonisolated static func testFeedURL(in environment: [String: String]) -> String? {
        #if ADDICT_TEST_FEED
        return environment["ADDICT_UPDATE_FEED"]
        #else
        return nil
        #endif
    }

    /// The feed Sparkle reads: the test feed of a test build, otherwise
    /// always the bundle's Info.plist `SUFeedURL`. Returning it from the
    /// delegate keeps Sparkle from reading `SUFeedURL` from the user
    /// defaults (a `defaults write` or a `-SUFeedURL` argument).
    nonisolated static func feedURL(in environment: [String: String], bundle: Bundle = .main) -> String? {
        testFeedURL(in: environment) ?? bundle.object(forInfoDictionaryKey: "SUFeedURL") as? String
    }

    /// The Updates tab's line: "Version 0.6.0 · Last checked today at 14:02".
    nonisolated static func statusLine(version: String, lastChecked: Date?, now: Date, calendar: Calendar) -> String {
        guard let lastChecked else { return tr("Version {version} · Not checked yet", ["version": version]) }
        let time = DateFormatter()
        time.calendar = calendar
        time.locale = calendar.locale
        time.timeZone = calendar.timeZone
        time.dateStyle = .none
        time.timeStyle = .short
        var values = ["version": version, "time": time.string(from: lastChecked)]
        if calendar.isDate(lastChecked, inSameDayAs: now) {
            return tr("Version {version} · Last checked today at {time}", values)
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(lastChecked, inSameDayAs: yesterday) {
            return tr("Version {version} · Last checked yesterday at {time}", values)
        }
        let date = DateFormatter()
        date.calendar = calendar
        date.locale = calendar.locale
        date.timeZone = calendar.timeZone
        date.dateStyle = .medium
        date.timeStyle = .none
        values["date"] = date.string(from: lastChecked)
        return tr("Version {version} · Last checked {date} at {time}", values)
    }

    /// The user's calendar with names in the language of the interface, while
    /// the region keeps its clock and date order.
    nonisolated static var interfaceCalendar: Calendar {
        var calendar = Calendar.current
        calendar.locale = Locale(languageCode: Locale.LanguageCode(interfaceCode()), languageRegion: Locale.current.region)
        return calendar
    }
}

extension Updater: SPUUpdaterDelegate {
    func feedURLString(for updater: SPUUpdater) -> String? {
        Self.feedURL(in: ProcessInfo.processInfo.environment)
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
        refresh()
    }
}

extension Updater: @preconcurrency SPUStandardUserDriverDelegate {
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool
    ) -> Bool {
        // Never a window on a scheduled check, even right after launch.
        false
    }

    func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState
    ) {
        if !handleShowingUpdate { scheduledUpdateFound() }
    }

    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        updateAttended()
    }

    func standardUserDriverWillFinishUpdateSession() {
        updateAttended()
        refresh()
    }
}

/// The real driver: Sparkle's standard controller, created without starting.
@MainActor
private final class SparkleDriver: NSObject, UpdaterDriving {
    private let controller: SPUStandardUpdaterController
    private var observation: NSKeyValueObservation?
    var canCheckChanged: (@MainActor () -> Void)?

    init(delegate: Updater) {
        controller = SPUStandardUpdaterController(
            startingUpdater: false, updaterDelegate: delegate, userDriverDelegate: delegate
        )
        super.init()
        observation = controller.updater.observe(\.canCheckForUpdates, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async { [weak self] in self?.canCheckChanged?() }
        }
    }

    nonisolated deinit {}

    var canCheckForUpdates: Bool { controller.updater.canCheckForUpdates }
    var automaticallyChecksForUpdates: Bool {
        get { controller.updater.automaticallyChecksForUpdates }
        set { controller.updater.automaticallyChecksForUpdates = newValue }
    }
    var lastUpdateCheckDate: Date? { controller.updater.lastUpdateCheckDate }

    func clearFeedURLFromUserDefaults() {
        _ = controller.updater.clearFeedURLFromUserDefaults()
    }

    func start() throws {
        try controller.updater.start()
    }

    func checkForUpdates() {
        controller.checkForUpdates(nil)
    }
}
