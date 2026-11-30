import AddictBridge
import AppKit
import Darwin

@MainActor
enum SingleInstance {
    static let reopenNotification = Notification.Name("io.github.doqhu.Addict.reopen")

    struct Launch {
        let pid: pid_t
        let date: Date?

        func started(before other: Launch) -> Bool {
            if let date, let otherDate = other.date, date != otherDate { return date < otherDate }
            return pid < other.pid
        }
    }

    static func yieldToResident(replacedPID: pid_t?) -> Bool {
        yieldToResident(current: launch(of: .current), replacedPID: replacedPID, runningLaunches: runningLaunches,
                        reopen: reopen, waitForTermination: waitForTermination, exit: { exit(0) })
    }

    private static func runningLaunches() -> [Launch] {
        guard let bundleID = Bundle.main.bundleIdentifier else { return [] }
        return NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { !$0.isTerminated && $0.processIdentifier > 0 }
            .map { launch(of: $0) }
    }

    private static func launch(of app: NSRunningApplication) -> Launch {
        let pid = app.processIdentifier
        // LaunchServices can omit the date when the executable was run directly.
        return Launch(pid: pid, date: app.launchDate ?? processStartDate(pid))
    }

    private static func processStartDate(_ pid: pid_t) -> Date? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout.size(ofValue: info))
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return Date(timeIntervalSince1970: Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1_000_000)
    }

    private static func reopen(_ pid: pid_t) {
        DistributedNotificationCenter.default().postNotificationName(
            reopenNotification, object: String(pid), userInfo: nil, deliverImmediately: true
        )
        NSRunningApplication(processIdentifier: pid)?.activate()
    }

    private static func waitForTermination(_ pid: pid_t, until deadline: TimeInterval) -> Bool {
        guard let resident = NSRunningApplication(processIdentifier: pid) else { return true }
        while !resident.isTerminated {
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            guard remaining > 0 else { return false }
            // NSRunningApplication refreshes its state as the main run loop turns.
            RunLoop.main.run(until: Date(timeIntervalSinceNow: min(remaining, 0.02)))
        }
        return true
    }

    @discardableResult
    static func yieldToResident(current: Launch, replacedPID: pid_t?, runningLaunches: () -> [Launch],
                                reopen: (pid_t) -> Void, waitForTermination: (pid_t, TimeInterval) -> Bool,
                                exit: () -> Void) -> Bool {
        let deadline = ProcessInfo.processInfo.systemUptime + TimeInterval(shellQuitLimitMs()) / 1_000 + 0.1
        var terminated: Set<pid_t> = []
        while let resident = runningLaunches().first(where: {
            $0.pid != current.pid && $0.pid != replacedPID && !terminated.contains($0.pid) && $0.started(before: current)
        }) {
            reopen(resident.pid)
            guard waitForTermination(resident.pid, deadline) else {
                exit()
                return true
            }
            // Another launch could also have been waiting for the retiring resident.
            terminated.insert(resident.pid)
        }
        return false
    }
}
