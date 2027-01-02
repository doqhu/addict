import AddictBridge
import ApplicationServices
import CoreGraphics
import Foundation

enum PermissionAction {
    case read
    case capture

    var settingsURL: URL {
        switch self {
        case .read:
            URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        case .capture:
            URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!
        }
    }
}

/// The page of System Settings that lets Addict read a selection. Since 27.3 macOS keeps its Accessibility page
/// for assistive apps and has another one for the rest. The link in `PermissionAction` opens the right one on both.
enum SelectionPage {
    case accessibility
    case protectionOverride

    static var current: SelectionPage {
        if #available(macOS 27.3, *) { .protectionOverride } else { .accessibility }
    }
}

@MainActor
protocol PermissionProbe: Sendable {
    nonisolated func accessibilityTrusted() -> Bool
    nonisolated func accessibilityTrusted(for bundleID: String) -> Bool
    func screenRecordingPreflight() -> Bool
    func requestAccessibility()
    func requestScreenRecording()
    func canSeeOtherWindowNames() -> Bool
}

struct SystemPermissionProbe: PermissionProbe {
    nonisolated func accessibilityTrusted() -> Bool { AXIsProcessTrusted() }

    /// Since 27.3 the user can allow Addict in some apps only, and `AXIsProcessTrusted` is true for that too.
    /// Without an answer from macOS the app counts as allowed.
    nonisolated func accessibilityTrusted(for bundleID: String) -> Bool {
        // Releases are built with an older SDK, which does not have this name.
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "kAXTrustedCheckOptionTargetBundleIdentifier"),
              let option = symbol.assumingMemoryBound(to: CFString?.self).pointee else { return true }
        return AXIsProcessTrustedWithOptions([option as String: bundleID] as CFDictionary)
    }

    func screenRecordingPreflight() -> Bool { CGPreflightScreenCaptureAccess() }

    func requestAccessibility() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    func requestScreenRecording() {
        _ = CGRequestScreenCaptureAccess()
    }

    func canSeeOtherWindowNames() -> Bool {
        let windows = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] ?? []
        return windows.contains { window in
            guard let owner = window[kCGWindowOwnerPID as String] as? Int32, owner != getpid(),
                  let ownerName = window[kCGWindowOwnerName as String] as? String,
                  ownerName != "Window Server", ownerName != "Dock",
                  window[kCGWindowLayer as String] as? Int == 0 else {
                return false
            }
            return window[kCGWindowName as String] is String
        }
    }
}

struct PermissionSample {
    struct Status: Equatable {
        let accessibility: Permission
        let screenRecording: Permission
    }

    let status: Status
    let screenRestartNeeded: Bool

    func explainer(for action: PermissionAction) -> Explainer? {
        switch action {
        case .read:
            switch status.accessibility {
            case .granted: nil
            case .notDetermined: .readAsk
            case .denied: .readSwitch
            }
        case .capture:
            switch status.screenRecording {
            case .granted: nil
            case .notDetermined: .captureAsk
            case .denied: screenRestartNeeded ? .captureRestart : .captureSwitch
            }
        }
    }
}

final class PermissionService {
    private let probe: any PermissionProbe
    private let defaults: UserDefaults

    init(probe: any PermissionProbe = SystemPermissionProbe(), defaults: UserDefaults = .standard) {
        self.probe = probe
        self.defaults = defaults
    }

    nonisolated deinit {}

    nonisolated func accessibilityTrusted() -> Bool {
        probe.accessibilityTrusted()
    }

    nonisolated func accessibilityTrusted(for bundleID: String) -> Bool {
        probe.accessibilityTrusted(for: bundleID)
    }

    func screenRecordingPreflight() -> Bool {
        probe.screenRecordingPreflight()
    }

    func sample() -> PermissionSample {
        let accessibility = status(for: .read, granted: accessibilityTrusted())
        let screenRecording = status(for: .capture, granted: screenRecordingPreflight())
        return PermissionSample(
            status: .init(accessibility: accessibility, screenRecording: screenRecording),
            screenRestartNeeded: screenRecording == .denied && probe.canSeeOtherWindowNames()
        )
    }

    func request(_ action: PermissionAction) {
        let key = requestedKey(for: action)
        guard !defaults.bool(forKey: key) else { return }
        // Record the request before macOS can deliver an activation notification.
        defaults.set(true, forKey: key)
        switch action {
        case .read: probe.requestAccessibility()
        case .capture: probe.requestScreenRecording()
        }
    }

    private func status(for action: PermissionAction, granted: Bool) -> Permission {
        if granted { return .granted }
        return defaults.bool(forKey: requestedKey(for: action)) ? .denied : .notDetermined
    }

    private func requestedKey(for action: PermissionAction) -> String {
        switch action {
        case .read: "AccessibilityRequested"
        case .capture: "ScreenRecordingRequested"
        }
    }
}
