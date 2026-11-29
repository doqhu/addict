import AddictBridge
import Dispatch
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
        DispatchQueue.main.async { [apply] in
            precondition(Thread.isMainThread)
            apply(snapshot, effects, callbackOnMain)
        }
    }
}
