import Darwin
import Foundation

struct Thresholds: Equatable, Sendable {
    var swapWarningBytes: UInt64
    var processWarningBytes: UInt64
    /// Warn when macOS's available-memory percentage falls to this value.
    var freeWarningPercent: Int

    static let `default` = Thresholds(
        swapWarningBytes: 6 << 30,
        processWarningBytes: 10 << 30,
        freeWarningPercent: 25
    )
}

enum AlertLevel: Int, Comparable, Sendable {
    case ok
    case elevated
    case critical

    static func < (lhs: AlertLevel, rhs: AlertLevel) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

enum WarningReason: Equatable, Sendable {
    case kernelPressure(KernelPressure)
    case lowFree(percent: Int)
    case highSwap(bytes: UInt64)
    case swapRising(bytes: UInt64, minutes: Int)
    case runaway(ProcessMemory)

    var text: String {
        switch self {
        case .kernelPressure(let level):
            "macOS reports memory pressure: \(level.label)"
        case .lowFree(let percent):
            "Only \(percent)% of memory is available"
        case .highSwap(let bytes):
            "Swap is at \(MemoryFormat.bytes(bytes))"
        case .swapRising(let bytes, let minutes):
            "Swap grew \(MemoryFormat.bytes(bytes)) in \(minutes) min"
        case .runaway(let process):
            "\(process.name) is using \(MemoryFormat.bytes(process.bytes))"
        }
    }
}

struct ProcessGroup: Equatable, Sendable {
    let name: String
    let processes: [ProcessMemory]

    var bytes: UInt64 { processes.reduce(0) { $0 + $1.bytes } }
    var largest: ProcessMemory? { processes.max { $0.bytes < $1.bytes } }

    var label: String {
        processes.count > 1 ? "\(name) ×\(processes.count)" : name
    }
}

enum FixAction: Equatable, Sendable {
    /// Ask a GUI app to quit normally, so it can prompt to save.
    case quitApp(bundleID: String)
    /// Send SIGTERM to processes the user owns.
    case terminate(pids: [pid_t])
    /// `killall <name>` through the macOS admin password prompt. Only used with names from a fixed list.
    case adminKillall(String)
    case shutdownSimulators
    case openActivityMonitor
}

struct Fix: Equatable, Sendable {
    let title: String
    let explanation: String
    let action: FixAction

    /// Anything that stops a process gets a confirmation; quitting an app normally does not.
    var needsConfirmation: Bool {
        switch action {
        case .terminate, .adminKillall, .shutdownSimulators: true
        case .quitApp, .openActivityMonitor: false
        }
    }
}

struct Assessment: Sendable {
    let level: AlertLevel
    let reasons: [WarningReason]
    let groups: [ProcessGroup]
    /// The process group a fix should target: a runaway process, or the biggest group.
    let culprit: ProcessGroup?
    let fix: Fix?
}

enum MemoryAssessor {
    static func assess(
        _ snapshot: MemorySnapshot,
        swapHistory: [(date: Date, bytes: UInt64)],
        thresholds: Thresholds,
        myUID: uid_t = getuid(),
        bundleID: (pid_t) -> String? = { _ in nil }
    ) -> Assessment {
        var reasons: [WarningReason] = []

        if snapshot.kernelPressure > .normal {
            reasons.append(.kernelPressure(snapshot.kernelPressure))
        }
        if snapshot.freePercent <= thresholds.freeWarningPercent {
            reasons.append(.lowFree(percent: snapshot.freePercent))
        }
        if snapshot.swapUsedBytes >= thresholds.swapWarningBytes {
            reasons.append(.highSwap(bytes: snapshot.swapUsedBytes))
        }
        let rise = swapRise(history: swapHistory, now: snapshot.date, current: snapshot.swapUsedBytes)
        if rise >= 2 << 30 {
            reasons.append(.swapRising(bytes: rise, minutes: 5))
        }
        let runaways = snapshot.processes.filter { $0.bytes >= thresholds.processWarningBytes }
        reasons += runaways.map { WarningReason.runaway($0) }

        // macOS "warning" (yellow in Activity Monitor) is an early warning; only its "critical" turns the bar red.
        let critical = snapshot.kernelPressure == .critical
            || snapshot.freePercent <= 10
            || snapshot.swapUsedBytes >= thresholds.swapWarningBytes * 2
        let level: AlertLevel = critical ? .critical : (reasons.isEmpty ? .ok : .elevated)

        let groups = group(snapshot.processes)
        let culprit: ProcessGroup?
        if let runaway = runaways.first {
            let name = groupName(for: runaway)
            culprit = groups.first { $0.name == name }
        } else {
            culprit = groups.first
        }

        let fix = culprit.map {
            FixAdvisor.fix(for: $0, allProcesses: snapshot.processes, myUID: myUID, bundleID: bundleID)
        }
        return Assessment(level: level, reasons: reasons, groups: groups, culprit: culprit, fix: fix)
    }

    /// How much swap grew over the last five minutes.
    static func swapRise(
        history: [(date: Date, bytes: UInt64)],
        now: Date,
        current: UInt64,
        window: TimeInterval = 300
    ) -> UInt64 {
        let recent = history.filter { now.timeIntervalSince($0.date) <= window }
        guard let lowest = recent.map(\.bytes).min(), current > lowest else { return 0 }
        return current - lowest
    }

    static func group(_ processes: [ProcessMemory]) -> [ProcessGroup] {
        var order: [String] = []
        var members: [String: [ProcessMemory]] = [:]
        for process in processes {
            let name = groupName(for: process)
            if members[name] == nil { order.append(name) }
            members[name, default: []].append(process)
        }
        return order
            .map { ProcessGroup(name: $0, processes: members[$0] ?? []) }
            .sorted { $0.bytes > $1.bytes }
    }

    static func groupName(for process: ProcessMemory) -> String {
        let name = process.name
        if name == "java" {
            if process.arguments.contains("KotlinCompileDaemon") { return "Kotlin daemon" }
            if process.arguments.contains("GradleDaemon") || process.arguments.contains("GradleWorkerMain") {
                return "Gradle daemon"
            }
            return "java"
        }
        if name.hasPrefix("Google Chrome") { return "Google Chrome" }
        if name.hasPrefix("qemu-system") { return "Android emulator" }
        if ["mds", "mds_stores", "mdworker", "mdworker_shared"].contains(name) { return "Spotlight" }
        if let range = name.range(of: " Helper") { return String(name[..<range.lowerBound]) }
        return name
    }
}

enum FixAdvisor {
    static func fix(
        for group: ProcessGroup,
        allProcesses: [ProcessMemory],
        myUID: uid_t,
        bundleID: (pid_t) -> String?
    ) -> Fix {
        let pids = group.processes.map(\.pid)

        switch group.name {
        case "fseventsd":
            return Fix(
                title: "Restart fseventsd",
                explanation: "macOS's file-change tracker has grown out of control, usually after a huge number of files were created or deleted. Restarting it frees the memory at once; macOS starts it again by itself. Asks for your password.",
                action: .adminKillall("fseventsd")
            )
        case "Spotlight":
            return Fix(
                title: "Restart Spotlight indexing",
                explanation: "Spotlight is indexing heavily. Restarting it frees the memory; it resumes on its own. Exclude build folders (DerivedData, ~/.gradle, ~/Dev) in Spotlight settings to stop it recurring. Asks for your password.",
                action: .adminKillall("mds_stores")
            )
        case "watchman":
            return Fix(
                title: "Restart watchman",
                explanation: "watchman starts again the next time a tool needs it. Metro and Jest re-crawl your projects once.",
                action: .terminate(pids: pids)
            )
        case "Gradle daemon", "Kotlin daemon":
            let daemons = allProcesses.filter {
                ["Gradle daemon", "Kotlin daemon"].contains(MemoryAssessor.groupName(for: $0)) && $0.uid == myUID
            }
            let total = daemons.reduce(UInt64(0)) { $0 + $1.bytes }
            return Fix(
                title: "Stop Gradle and Kotlin daemons",
                explanation: "Stops \(daemons.count) daemon(s) using \(MemoryFormat.bytes(total)). A build that is running now will fail; the next build starts fresh daemons.",
                action: .terminate(pids: daemons.map(\.pid))
            )
        case "Google Chrome":
            return Fix(
                title: "Quit Google Chrome",
                explanation: "Chrome can reopen your tabs next time. To keep this down, turn on Memory Saver in Chrome → Settings → Performance.",
                action: .quitApp(bundleID: "com.google.Chrome")
            )
        case "Android emulator":
            return Fix(
                title: "Quit the Android emulator",
                explanation: "Stops the running emulator. Unsaved emulator state is lost.",
                action: .terminate(pids: pids.filter { pid in group.processes.contains { $0.pid == pid && $0.uid == myUID } })
            )
        case "launchd_sim", "Simulator":
            return Fix(
                title: "Shut down iOS simulators",
                explanation: "Runs `xcrun simctl shutdown all`. Apps running in the simulators are stopped.",
                action: .shutdownSimulators
            )
        default:
            break
        }

        if let appID = pids.lazy.compactMap(bundleID).first {
            return Fix(
                title: "Quit \(group.name)",
                explanation: "\(group.name) is using \(MemoryFormat.bytes(group.bytes)). It quits normally and asks to save any unsaved work.",
                action: .quitApp(bundleID: appID)
            )
        }

        if let largest = group.largest, largest.uid == myUID {
            let detail = largest.arguments.isEmpty ? "" : "\n\n\(largest.arguments.prefix(160))"
            return Fix(
                title: "Stop \(largest.name) (pid \(largest.pid))",
                explanation: "This process is using \(MemoryFormat.bytes(largest.bytes)).\(detail)",
                action: .terminate(pids: [largest.pid])
            )
        }

        return Fix(
            title: "Open Activity Monitor",
            explanation: "\(group.name) is a system process using \(MemoryFormat.bytes(group.bytes)). Check it in Activity Monitor before stopping it.",
            action: .openActivityMonitor
        )
    }
}

/// Notifies once per rise in alert level, then waits until memory recovers.
/// A cooldown stops flapping around a threshold from notifying again and again.
struct AlertNotificationState {
    private var armedLevel: AlertLevel = .ok
    private var lastNotified: (level: AlertLevel, date: Date)?

    mutating func shouldNotify(level: AlertLevel, now: Date, cooldown: TimeInterval = 600) -> Bool {
        guard level > armedLevel else {
            armedLevel = level
            return false
        }
        armedLevel = level

        if let last = lastNotified, last.level >= level, now.timeIntervalSince(last.date) < cooldown {
            return false
        }
        lastNotified = (level, now)
        return true
    }
}

/// Decides when the opt-in automatic watchman restart should act.
/// Asks watchman to stop once, forces it if it is still over the limit a minute later,
/// and otherwise waits between restarts so a watchman that refills quickly isn't restarted in a loop.
struct WatchmanGuard {
    static let defaultLimitBytes: UInt64 = 15 << 30

    struct Restart: Equatable {
        let process: ProcessMemory
        let force: Bool
    }

    private var lastStop: (pid: pid_t, date: Date)?

    mutating func check(
        _ processes: [ProcessMemory],
        limitBytes: UInt64,
        myUID: uid_t,
        now: Date,
        grace: TimeInterval = 60,
        cooldown: TimeInterval = 600
    ) -> Restart? {
        guard let process = processes.first(where: {
            $0.name == "watchman" && $0.uid == myUID && $0.pid > 1 && $0.bytes >= limitBytes
        }) else { return nil }

        if let last = lastStop {
            let elapsed = now.timeIntervalSince(last.date)
            if last.pid == process.pid {
                return elapsed >= grace ? Restart(process: process, force: true) : nil
            }
            if elapsed < cooldown { return nil }
        }
        lastStop = (process.pid, now)
        return Restart(process: process, force: false)
    }
}
