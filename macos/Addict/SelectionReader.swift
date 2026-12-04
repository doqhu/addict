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
    private static let messagingTimeout: Float = 0.3
    private static let log = Logger(subsystem: "app.addict", category: "Selection")
    private let deadline: ContinuousClock.Instant
    private var focused: AXUIElement?

    init(deadline: ContinuousClock.Instant) {
        self.deadline = deadline
    }

    func focusedSelection() -> AXSelection {
        focused = focusedElement()
        guard let focused, setTimeout(on: focused) else { return .unsupported }
        var value: CFTypeRef?
        switch AXUIElementCopyAttributeValue(focused, kAXSelectedTextAttribute as CFString, &value) {
        case .success:
            return AXSelection(value)
        case .noValue:
            // Some editors omit selected text at the caret but expose its range.
            guard let range = attribute(kAXSelectedTextRangeAttribute, of: focused),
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
            guard let current = element, ContinuousClock.now < deadline else { break }
            if attribute(kAXRoleAttribute, of: current) as? String == "AXWebArea" {
                guard let range = attribute("AXSelectedTextMarkerRange", of: current),
                      setTimeout(on: current) else { return .unsupported }
                var value: CFTypeRef?
                let result = AXUIElementCopyParameterizedAttributeValue(
                    current, "AXStringForTextMarkerRange" as CFString, range, &value
                )
                return result == .success ? AXSelection(value) : .unsupported
            }
            element = axElement(attribute(kAXParentAttribute, of: current))
        }
        return .unsupported
    }

    static func enableManualAccessibility(pid: pid_t) {
        let application = AXUIElementCreateApplication(pid)
        let timeout = AXUIElementSetMessagingTimeout(application, messagingTimeout)
        let result = timeout == .success
            ? AXUIElementSetAttributeValue(application, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            : timeout
        if result != .success {
            log.debug("AXManualAccessibility failed for pid \(pid): \(result.rawValue)")
        }
    }

    private func focusedElement() -> AXUIElement? {
        let system = AXUIElementCreateSystemWide()
        // A timeout set on the system-wide element affects the entire process.
        defer { _ = AXUIElementSetMessagingTimeout(system, 0) }
        return axElement(attribute(kAXFocusedUIElementAttribute, of: system))
    }

    private func attribute(_ name: String, of element: AXUIElement) -> CFTypeRef? {
        guard setTimeout(on: element) else { return nil }
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private func setTimeout(on element: AXUIElement) -> Bool {
        let remaining = ContinuousClock.now.duration(to: deadline).components
        let seconds = Float(remaining.seconds) + Float(remaining.attoseconds) / 1e18
        guard seconds > 0 else { return false }
        return AXUIElementSetMessagingTimeout(element, min(Self.messagingTimeout, seconds)) == .success
    }

    private func axElement(_ value: CFTypeRef?) -> AXUIElement? {
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }
}

@MainActor
protocol ClipboardReader {
    func readString() -> String?
}

struct SystemClipboardReader: ClipboardReader {
    func readString() -> String? {
        NSPasteboard.general.string(forType: .string)
    }
}

@MainActor
final class SelectionReader {
    private let queue = DispatchQueue(label: "io.github.doqhu.Addict.Selection", qos: .userInitiated)
    private let makeProbe: @Sendable (ContinuousClock.Instant) -> any AXSelectionProbe
    private let accessibilityTrusted: @Sendable () -> Bool
    private let enableManualAccessibility: @Sendable (pid_t) -> Void
    private let clipboard: any ClipboardReader
    private let dispatch: (LookupEvent) -> Void
    private var outstanding: Set<UInt64> = []

    init(makeProbe: @escaping @Sendable (ContinuousClock.Instant) -> any AXSelectionProbe = {
             SystemAXSelectionProbe(deadline: $0)
         },
         accessibilityTrusted: @escaping @Sendable () -> Bool,
         enableManualAccessibility: @escaping @Sendable (pid_t) -> Void = SystemAXSelectionProbe.enableManualAccessibility,
         clipboard: any ClipboardReader = SystemClipboardReader(),
         dispatch: @escaping (LookupEvent) -> Void) {
        self.makeProbe = makeProbe
        self.accessibilityTrusted = accessibilityTrusted
        self.enableManualAccessibility = enableManualAccessibility
        self.clipboard = clipboard
        self.dispatch = dispatch
    }

    nonisolated deinit {}

    func read(id: UInt64) {
        guard outstanding.insert(id).inserted else { return }
        queue.async { [makeProbe, accessibilityTrusted] in
            guard accessibilityTrusted() else {
                DispatchQueue.main.async { self.finish(id, with: .failed(failure: .noPermission)) }
                return
            }
            let probe = makeProbe(ContinuousClock.now.advanced(by: .milliseconds(800)))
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
            DispatchQueue.main.async { [self] in
                guard outstanding.contains(id) else { return }
                let result: SelectionResult = switch selection {
                case let .text(text): .success(text: SelectionText(selection: text, clipboard: nil))
                case .empty: .success(text: SelectionText(selection: nil, clipboard: clipboard.readString()))
                case .unsupported: .failed(failure: .unavailable)
                }
                finish(id, with: result)
            }
        }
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

    private func finish(_ id: UInt64, with result: SelectionResult) {
        guard outstanding.remove(id) != nil else { return }
        dispatch(.selectionRead(id: id, result: result))
    }
}
