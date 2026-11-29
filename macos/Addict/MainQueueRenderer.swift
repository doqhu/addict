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
        // The controller calls us serially. A single FIFO submission preserves both
        // revision order and the pairing between a snapshot and its effects.
        DispatchQueue.main.async { [apply] in
            precondition(Thread.isMainThread)
            apply(snapshot, effects, callbackOnMain)
        }
    }
}
