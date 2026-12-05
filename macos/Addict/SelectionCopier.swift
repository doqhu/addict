import AppKit
import ApplicationServices
import Carbon.HIToolbox

nonisolated protocol SelectionCopier {
    func frontPID() -> pid_t?
    func pressMenuCopy(pid: pid_t) -> Bool
    func postCommandC()
}

// Keep time for both the keyboard fallback and the final AX focus check.
nonisolated let menuCopyDeadlineOffset: Duration = .milliseconds(-150)

nonisolated final class SystemSelectionCopier: SelectionCopier {
    private let ax: SelectionAXAccess
    private var focusedApplication: AXUIElement?

    init(deadline: ContinuousClock.Instant) {
        ax = SelectionAXAccess(deadline: deadline)
    }

    func frontPID() -> pid_t? {
        focusedApplication = ax.systemElement(kAXFocusedApplicationAttribute)
        return pid(of: focusedApplication)
    }

    func pressMenuCopy(pid: pid_t) -> Bool {
        let menuAX = SelectionAXAccess(deadline: min(
            ax.deadline.advanced(by: menuCopyDeadlineOffset), .now.advanced(by: .milliseconds(250))
        ))
        guard let app = focusedApplication, self.pid(of: app) == pid,
              let menuBar = menuAX.element(menuAX.attribute(kAXMenuBarAttribute, of: app)) else { return false }
        for top in children(of: menuBar, using: menuAX) {
            for menu in children(of: top, using: menuAX) {
                for item in children(of: menu, using: menuAX) {
                    guard ContinuousClock.now < menuAX.deadline else { return false }
                    guard menuAX.attribute(kAXMenuItemCmdCharAttribute, of: item) as? String == "C",
                          menuAX.attribute(kAXMenuItemCmdModifiersAttribute, of: item) as? Int == 0,
                          menuAX.attribute(kAXEnabledAttribute, of: item) as? Bool == true else { continue }
                    guard self.pid(of: menuAX.systemElement(kAXFocusedApplicationAttribute)) == pid,
                          menuAX.setTimeout(on: item) else { return false }
                    return AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
                }
            }
        }
        return false
    }

    func postCommandC() {
        let source = CGEventSource(stateID: .combinedSessionState)
        let key = CGKeyCode(kVK_ANSI_C)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false) else { return }
        for event in [down, up] {
            event.flags = .maskCommand
            event.post(tap: .cgAnnotatedSessionEventTap)
        }
    }

    private func pid(of app: AXUIElement?) -> pid_t? {
        guard let app else { return nil }
        var pid: pid_t = 0
        return AXUIElementGetPid(app, &pid) == .success && pid > 0 ? pid : nil
    }

    private func children(of element: AXUIElement, using access: SelectionAXAccess) -> [AXUIElement] {
        access.attribute(kAXChildrenAttribute, of: element) as? [AXUIElement] ?? []
    }
}

nonisolated struct SavedPasteboard {
    static let transientType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
    let changeCount: Int
    private let text: String?
    private let items: [[(NSPasteboard.PasteboardType, Data)]]

    init?(_ pasteboard: NSPasteboard, deadline: ContinuousClock.Instant) {
        guard ContinuousClock.now < deadline else { return nil }
        changeCount = pasteboard.changeCount
        text = pasteboard.string(forType: .string)
        guard let pasteboardItems = pasteboard.pasteboardItems else { return nil }
        var savedItems: [[(NSPasteboard.PasteboardType, Data)]] = []
        for item in pasteboardItems {
            var types: [(NSPasteboard.PasteboardType, Data)] = []
            for type in item.types {
                guard ContinuousClock.now < deadline else { return nil }
                guard let data = item.data(forType: type) else { continue }
                types.append((type, data))
            }
            savedItems.append(types)
        }
        guard ContinuousClock.now < deadline, pasteboard.changeCount == changeCount else { return nil }
        items = savedItems
    }

    func freshText(on pasteboard: NSPasteboard, since generation: Int, deadline: ContinuousClock.Instant) -> String? {
        let stop = min(deadline, .now.advanced(by: .milliseconds(250)))
        var inspected = generation
        while ContinuousClock.now < stop {
            let current = pasteboard.changeCount
            if current != inspected {
                inspected = current
                if let copied = pasteboard.string(forType: .string), !copied.isEmpty, copied != text,
                   pasteboard.changeCount == current {
                    return copied
                }
            }
            let remaining = ContinuousClock.now.duration(to: stop).components
            let seconds = Double(remaining.seconds) + Double(remaining.attoseconds) / 1e18
            if seconds > 0 { Thread.sleep(forTimeInterval: min(0.01, seconds)) }
        }
        return nil
    }

    func restoreIfChanged(on pasteboard: NSPasteboard) {
        guard pasteboard.changeCount != changeCount else { return }
        let restored = (items.isEmpty ? [[]] : items).map { types in
            let item = NSPasteboardItem()
            for (type, data) in types { item.setData(data, forType: type) }
            return item
        }
        // Publish the marker with the restored items so clipboard managers see it on the first write.
        restored[0].setData(Data(), forType: Self.transientType)
        pasteboard.clearContents()
        pasteboard.writeObjects(restored)
    }
}
