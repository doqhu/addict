import AddictBridge
import CoreFoundation
import Foundation

nonisolated final class MainQueueRenderer: LookupRenderer {
    private let apply: @MainActor @Sendable (LookupSnapshot, [PanelEffect], Bool) -> Void

    init(apply: @escaping @MainActor @Sendable (LookupSnapshot, [PanelEffect], Bool) -> Void) {
        self.apply = apply
    }

    func render(snapshot: LookupSnapshot, effects: [PanelEffect]) {
        let callbackOnMain = Thread.isMainThread
        // Deliver every batch together. An older snapshot may still carry effects
        // that must run before the effects paired with the next snapshot.
        // AppKit waits in modal-panel mode after applicationShouldTerminate returns .terminateLater.
        let modes = [RunLoop.Mode.common.rawValue, RunLoop.Mode.modalPanel.rawValue] as CFArray
        CFRunLoopPerformBlock(CFRunLoopGetMain(), modes) { [apply] in
            precondition(Thread.isMainThread)
            MainActor.assumeIsolated { apply(snapshot, effects, callbackOnMain) }
        }
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }
}
