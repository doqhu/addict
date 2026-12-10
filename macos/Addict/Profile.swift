import AddictBridge
import Foundation

enum Profile {
    static func resolve() throws -> ProfilePaths {
        let files = FileManager.default
        if let path = ProcessInfo.processInfo.environment["ADDICT_FIXTURE_PROFILE"] {
            let root = URL(fileURLWithPath: path, isDirectory: true)
            guard path.hasPrefix("/"),
                  files.fileExists(atPath: root.appending(path: "data/oewn.index").path) else {
                throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: path])
            }
            return fixture(at: root)
        }
        let support = try files.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                    appropriateFor: nil, create: false).appending(path: "addict")
        let cache = try files.url(for: .cachesDirectory, in: .userDomainMask,
                                  appropriateFor: nil, create: false).appending(path: "addict")
        return ProfilePaths(config: support.appending(path: "config").path,
                            data: support.appending(path: "data").path, cache: cache.path)
    }

    static func fixture(at root: URL) -> ProfilePaths {
        ProfilePaths(config: root.appending(path: "config").path,
                     data: root.appending(path: "data").path,
                     cache: root.appending(path: "cache").path)
    }

    static var capabilities: PlatformCapabilities {
        let hint = InstallHint(engine: nil, data: nil)
        return PlatformCapabilities(
            name: "macOS", keyLocationHint: "There is no key file.",
            keyStoreHint: "Saved in the Keychain.",
            shortcutsHint: "Click a shortcut and press new keys. They work in every app.",
            hasCapture: true, readBeforeShow: true, ocrLanguages: [.en, .es, .ru, .ca],
            installHints: InstallHints(en: hint, es: hint, ca: hint, ru: hint), backShortcut: "⌘[", forwardShortcut: "⌘]",
            firstRun: FirstRunWording(
                shortcutsBody: "They work in every app. Keep these or click one and press new keys.",
                readFallback: "the Selection or clipboard shortcut",
                captureFallback: "the Screen region shortcut",
                permissionNote: "Addict asks for each permission from its explainer the first time you use Read or Capture: Accessibility for reading the selection, Screen Recording for reading an area. Addict reads only what you select or draw, on this Mac.",
                home: "Addict lives in the menu bar."
            )
        )
    }
}

@MainActor
func startLookup(in profile: ProfilePaths, permissions: PermissionSample.Status = PermissionService().sample().status,
                 bindings: Bindings? = nil, keyStore: any KeyStore,
                 loginItem: any LoginItem = MainAppLoginItem(),
                 release: String = dictionaryReleaseBaseUrl(), renderer: LookupRenderer) throws -> LookupController {
    try LookupController.start(
        profile: profile,
        capabilities: Profile.capabilities,
        facts: StartupFacts(
            accessibility: permissions.accessibility,
            screenRecording: permissions.screenRecording,
            key: keyStore.read(), recording: false,
            release: release,
            loginItem: loginItem.read(),
            bindings: bindings
        ),
        renderer: renderer
    )
}
