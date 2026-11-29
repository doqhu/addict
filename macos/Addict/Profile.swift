import AddictBridge
import ApplicationServices
import CoreGraphics
import Foundation
import ServiceManagement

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
}

@MainActor
func startLookup(in profile: ProfilePaths, renderer: LookupRenderer) throws -> LookupController {
    try LookupController.start(
        profile: profile,
        capabilities: PlatformCapabilities(
            hasCapture: false, readBeforeShow: true, backShortcut: "⌘[", forwardShortcut: "⌘]"
        ),
        facts: StartupFacts(
            accessibility: AXIsProcessTrusted() ? .granted : .notDetermined,
            screenRecording: CGPreflightScreenCaptureAccess() ? .granted : .notDetermined,
            startsAtLogin: SMAppService.mainApp.status == .enabled
        ),
        renderer: renderer
    )
}
