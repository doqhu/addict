import AddictBridge
import ServiceManagement

@MainActor
protocol LoginItem {
    func read() -> LoginItemShown
    func set(_ on: Bool) -> LoginItemResult
}

struct MainAppLoginItem: LoginItem {
    private let status: () -> SMAppService.Status
    private let register: () throws -> Void
    private let unregister: () throws -> Void

    init(status: @escaping () -> SMAppService.Status = { SMAppService.mainApp.status },
         register: @escaping () throws -> Void = { try SMAppService.mainApp.register() },
         unregister: @escaping () throws -> Void = { try SMAppService.mainApp.unregister() }) {
        self.status = status
        self.register = register
        self.unregister = unregister
    }

    func read() -> LoginItemShown {
        LoginItemShown(on: status() == .enabled, legacy: false)
    }

    func set(_ on: Bool) -> LoginItemResult {
        do {
            if on {
                if status() != .enabled { try register() }
            } else if status() != .notRegistered {
                try unregister()
            }
        } catch {
            if status() == .requiresApproval { return .failed(failure: .refused) }
            return .failed(failure: .failed(detail: error.localizedDescription))
        }
        if status() == .requiresApproval { return .failed(failure: .refused) }
        return .success(state: .done(on: status() == .enabled))
    }
}
