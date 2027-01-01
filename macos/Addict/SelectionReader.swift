import AddictBridge
import AppKit
import ApplicationServices
import os

nonisolated enum AXSelection {
    case text(String)
    case empty
    case unsupported

    init(_ value: CFTypeRef?) {
        guard let text = value as? String else {
            self = .unsupported
            return
        }
        self = text.isEmpty ? .empty : .text(text)
    }
}

nonisolated protocol AXSelectionProbe {
    func focusedSelection() -> AXSelection
    func webAreaSelection() -> AXSelection
}

// Each read owns its probe on the serial AX queue. Both steps use the same focus.
nonisolated final class SystemAXSelectionProbe: AXSelectionProbe {
    private static let log = Logger(subsystem: "app.addict", category: "Selection")
    private let ax: SelectionAXAccess
    private var focused: AXUIElement?

    init(deadline: ContinuousClock.Instant) {
        ax = SelectionAXAccess(deadline: deadline)
    }

    func focusedSelection() -> AXSelection {
        focused = ax.systemElement(kAXFocusedUIElementAttribute)
        guard let focused, ax.setTimeout(on: focused) else { return .unsupported }
        var value: CFTypeRef?
        switch AXUIElementCopyAttributeValue(focused, kAXSelectedTextAttribute as CFString, &value) {
        case .success:
            return AXSelection(value)
        case .noValue:
            // Some editors omit selected text at the caret but expose its range.
            guard let range = ax.attribute(kAXSelectedTextRangeAttribute, of: focused),
                  CFGetTypeID(range) == AXValueGetTypeID() else { return .unsupported }
            var selection = CFRange()
            guard AXValueGetValue(range as! AXValue, .cfRange, &selection),
                  selection.location >= 0, selection.length == 0 else { return .unsupported }
            return .empty
        default:
            return .unsupported
        }
    }

    func webAreaSelection() -> AXSelection {
        var element = focused
        for _ in 0..<30 {
            guard let current = element, ContinuousClock.now < ax.deadline else { break }
            if ax.attribute(kAXRoleAttribute, of: current) as? String == "AXWebArea" {
                guard let range = ax.attribute("AXSelectedTextMarkerRange", of: current),
                      ax.setTimeout(on: current) else { return .unsupported }
                var value: CFTypeRef?
                let result = AXUIElementCopyParameterizedAttributeValue(
                    current, "AXStringForTextMarkerRange" as CFString, range, &value
                )
                return result == .success ? AXSelection(value) : .unsupported
            }
            element = ax.element(ax.attribute(kAXParentAttribute, of: current))
        }
        return .unsupported
    }

    static func enableManualAccessibility(pid: pid_t) {
        let application = AXUIElementCreateApplication(pid)
        let timeout = AXUIElementSetMessagingTimeout(application, SelectionAXAccess.messagingTimeout)
        let result = timeout == .success
            ? AXUIElementSetAttributeValue(application, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            : timeout
        if result != .success {
            log.debug("AXManualAccessibility failed for pid \(pid): \(result.rawValue)")
        }
    }
}

nonisolated struct SelectionAXAccess {
    static let messagingTimeout: Float = 0.3
    let deadline: ContinuousClock.Instant

    func systemElement(_ name: String) -> AXUIElement? {
        let system = AXUIElementCreateSystemWide()
        // A timeout set on the system-wide element affects the entire process.
        defer { _ = AXUIElementSetMessagingTimeout(system, 0) }
        return element(attribute(name, of: system))
    }

    func attribute(_ name: String, of element: AXUIElement) -> CFTypeRef? {
        guard setTimeout(on: element) else { return nil }
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    func setTimeout(on element: AXUIElement) -> Bool {
        let remaining = ContinuousClock.now.duration(to: deadline).components
        let seconds = Float(remaining.seconds) + Float(remaining.attoseconds) / 1e18
        guard seconds > 0 else { return false }
        return AXUIElementSetMessagingTimeout(element, min(Self.messagingTimeout, seconds)) == .success
    }

    func element(_ value: CFTypeRef?) -> AXUIElement? {
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }
}

nonisolated struct FrontApp {
    let bundleID: String
    let name: String

    @MainActor static var current: FrontApp? {
        guard let app = NSWorkspace.shared.frontmostApplication, let bundleID = app.bundleIdentifier,
              app.processIdentifier != getpid() else { return nil }
        return FrontApp(bundleID: bundleID, name: app.localizedName ?? bundleID)
    }
}

@MainActor
final class SelectionReader {
    private let queue = DispatchQueue(label: "io.github.doqhu.Addict.Selection", qos: .userInitiated)
    private let makeProbe: @Sendable (ContinuousClock.Instant) -> any AXSelectionProbe
    private let makeCopier: @Sendable (ContinuousClock.Instant) -> any SelectionCopier
    private let makePasteboard: @Sendable () -> NSPasteboard
    private let accessibilityTrusted: @Sendable () -> Bool
    private let trustedForApp: @Sendable (String) -> Bool
    private let frontApp: () -> FrontApp?
    private let enableManualAccessibility: @Sendable (pid_t) -> Void
    private let dispatch: (LookupEvent) -> Void
    private let outstanding = OSAllocatedUnfairLock(initialState: Set<UInt64>())

    init(makeProbe: @escaping @Sendable (ContinuousClock.Instant) -> any AXSelectionProbe = {
             SystemAXSelectionProbe(deadline: $0)
         },
         accessibilityTrusted: @escaping @Sendable () -> Bool,
         trustedForApp: @escaping @Sendable (String) -> Bool = { _ in true },
         frontApp: @escaping () -> FrontApp? = { .current },
         enableManualAccessibility: @escaping @Sendable (pid_t) -> Void = SystemAXSelectionProbe.enableManualAccessibility,
         makeCopier: @escaping @Sendable (ContinuousClock.Instant) -> any SelectionCopier = {
             SystemSelectionCopier(deadline: $0)
         },
         makePasteboard: @escaping @Sendable () -> NSPasteboard = { .general },
         dispatch: @escaping (LookupEvent) -> Void) {
        self.makeProbe = makeProbe
        self.makeCopier = makeCopier
        self.makePasteboard = makePasteboard
        self.accessibilityTrusted = accessibilityTrusted
        self.trustedForApp = trustedForApp
        self.frontApp = frontApp
        self.enableManualAccessibility = enableManualAccessibility
        self.dispatch = dispatch
    }

    nonisolated deinit {}

    /// `onNoPermission` gets the front app if Addict may read in other apps and only not in this one.
    func read(id: UInt64, mode: ReadMode = .selection, onNoPermission: @escaping @MainActor (FrontApp?) -> Void = { _ in }) {
        guard outstanding.withLock({ $0.insert(id).inserted }) else { return }
        let deadline = ContinuousClock.now.advanced(by: .milliseconds(900))
        let front = frontApp()
        queue.async { [makeProbe, makeCopier, makePasteboard, accessibilityTrusted, trustedForApp, outstanding] in
            let isPending = { outstanding.withLock { $0.contains(id) } }
            guard isPending() else { return }
            if mode == .clipboardOnly {
                let text = makePasteboard().string(forType: .string)
                DispatchQueue.main.async {
                    self.finish(id, with: .success(text: SelectionText(selection: nil, clipboard: text)))
                }
                return
            }
            guard accessibilityTrusted() else {
                DispatchQueue.main.async {
                    self.finish(id, with: .failed(failure: .noPermission)) { onNoPermission(nil) }
                }
                return
            }
            let probe = makeProbe(deadline)
            let selection: AXSelection = switch probe.focusedSelection() {
            case .unsupported: probe.webAreaSelection()
            case .empty:
                // A caret on the focused element can coexist with a page selection.
                switch probe.webAreaSelection() {
                case let .text(text): .text(text)
                case .empty, .unsupported: .empty
                }
            case let .text(text): .text(text)
            }
            guard isPending() else { return }
            let result: SelectionResult = switch selection {
            case let .text(text):
                .success(text: SelectionText(selection: text, clipboard: nil))
            case .empty:
                .success(text: SelectionText(selection: nil, clipboard: makePasteboard().string(forType: .string)))
            case .unsupported:
                Self.copySelection(using: makeCopier(deadline), on: makePasteboard(),
                                   deadline: deadline, isPending: isPending)
            }
            // Only a failed read asks whether this app is allowed: the answer of macOS is advisory, and with
            // "Ask First" the reading itself is what makes macOS ask the user.
            if result == .failed(failure: .copyUnverified) || result == .failed(failure: .unavailable),
               let front, !trustedForApp(front.bundleID) {
                DispatchQueue.main.async {
                    self.finish(id, with: .failed(failure: .noPermission)) { onNoPermission(front) }
                }
                return
            }
            DispatchQueue.main.async { self.finish(id, with: result) }
        }
    }

    private nonisolated static func copySelection(
        using copier: any SelectionCopier, on pasteboard: NSPasteboard,
        deadline: ContinuousClock.Instant, isPending: () -> Bool
    ) -> SelectionResult {
        guard let saved = SavedPasteboard(pasteboard, deadline: deadline) else {
            return .failed(failure: .copyUnverified)
        }
        guard let pid = copier.frontPID() else { return .failed(failure: .unavailable) }
        guard isPending() else { return .failed(failure: .cancelled) }
        guard saved.changeCount == pasteboard.changeCount else { return .failed(failure: .copyUnverified) }
        defer { saved.restoreIfChanged(on: pasteboard) }

        // Leave time after menu verification for the keystroke, and after the
        // keystroke for one final AX focus check and pasteboard restoration.
        let menuDeadline = deadline.advanced(by: menuCopyDeadlineOffset)
        let keyDeadline = deadline.advanced(by: .milliseconds(-50))
        if ContinuousClock.now < menuDeadline {
            let menuGeneration = pasteboard.changeCount
            let text = copier.pressMenuCopy(pid: pid)
                ? saved.freshText(on: pasteboard, since: menuGeneration, deadline: menuDeadline)
                : nil
            guard copier.frontPID() == pid else { return .failed(failure: .wrongApp) }
            if let text { return .success(text: SelectionText(selection: text, clipboard: nil)) }
        }

        guard isPending() else { return .failed(failure: .cancelled) }
        guard ContinuousClock.now < keyDeadline else { return .failed(failure: .copyUnverified) }
        let keyGeneration = pasteboard.changeCount
        copier.postCommandC()
        let text = saved.freshText(on: pasteboard, since: keyGeneration, deadline: keyDeadline)
        guard copier.frontPID() == pid else { return .failed(failure: .wrongApp) }
        guard let text else { return .failed(failure: .copyUnverified) }
        return .success(text: SelectionText(selection: text, clipboard: nil))
    }

    func cancel(id: UInt64) {
        finish(id, with: .failed(failure: .cancelled))
    }

    func appActivated(pid: pid_t, bundleID: String?) {
        guard SelectionQuirks.forApp(bundleID: bundleID).manualAccessibility else { return }
        queue.async { [accessibilityTrusted, enableManualAccessibility] in
            if accessibilityTrusted() { enableManualAccessibility(pid) }
        }
    }

    private func finish(_ id: UInt64, with result: SelectionResult, beforeDispatch: @MainActor () -> Void = {}) {
        guard outstanding.withLock({ $0.remove(id) != nil }) else { return }
        beforeDispatch()
        dispatch(.selectionRead(id: id, result: result))
    }
}
