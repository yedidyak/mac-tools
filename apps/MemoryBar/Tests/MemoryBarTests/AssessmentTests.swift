import Foundation
import Testing
@testable import MemoryBar

private let gb: UInt64 = 1 << 30
private let me: uid_t = 501
private let now = Date(timeIntervalSince1970: 1_000_000)

private func snapshot(
    swap: UInt64 = 0,
    free: Int = 70,
    pressure: KernelPressure = .normal,
    processes: [ProcessMemory] = []
) -> MemorySnapshot {
    MemorySnapshot(
        date: now,
        totalBytes: 36 * gb,
        usedBytes: 20 * gb,
        swapUsedBytes: swap,
        freePercent: free,
        kernelPressure: pressure,
        processes: processes.sorted { $0.bytes > $1.bytes }
    )
}

private func assess(_ snapshot: MemorySnapshot, history: [(date: Date, bytes: UInt64)] = []) -> Assessment {
    MemoryAssessor.assess(snapshot, swapHistory: history, thresholds: .default, myUID: me)
}

@Test func healthyMachineHasNoWarnings() {
    let result = assess(snapshot(processes: [ProcessMemory(pid: 10, name: "watchman", uid: me, bytes: 3 * gb)]))

    #expect(result.level == .ok)
    #expect(result.reasons.isEmpty)
    #expect(result.culprit?.name == "watchman")
}

@Test func runawaySystemDaemonWarnsEarlyWithAdminRestart() {
    // The 2026-11-09 crash: fseventsd at 32 GB while macOS still reported normal pressure.
    let result = assess(snapshot(processes: [
        ProcessMemory(pid: 343, name: "fseventsd", uid: 0, bytes: 31 * gb),
        ProcessMemory(pid: 900, name: "Google Chrome Helper (Renderer)", uid: me, bytes: 11 * gb)
    ]))

    #expect(result.level == .elevated)
    #expect(result.culprit?.name == "fseventsd")
    #expect(result.fix?.action == .adminKillall("fseventsd"))
    #expect(result.fix?.needsConfirmation == true)
}

@Test func kernelPressureOrVeryLowMemoryIsCritical() {
    #expect(assess(snapshot(pressure: .warning)).level == .elevated)
    #expect(assess(snapshot(pressure: .critical)).level == .critical)
    #expect(assess(snapshot(free: 8)).level == .critical)
    #expect(assess(snapshot(swap: 12 * gb)).level == .critical)
    #expect(assess(snapshot(swap: 7 * gb)).level == .elevated)
    #expect(assess(snapshot(free: 20)).level == .elevated)
}

@Test func fastSwapGrowthWarnsBeforeTheSwapThreshold() {
    let history: [(date: Date, bytes: UInt64)] = [
        (now.addingTimeInterval(-400), 0),          // outside the 5-minute window
        (now.addingTimeInterval(-240), 1 * gb),
        (now.addingTimeInterval(-60), 3 * gb / 2)
    ]
    let result = assess(snapshot(swap: 7 * gb / 2), history: history)

    #expect(result.level == .elevated)
    #expect(result.reasons == [.swapRising(bytes: 5 * gb / 2, minutes: 5)])
}

@Test func gradleFixStopsEveryGradleAndKotlinDaemonButNotOtherJVMs() {
    let processes = [
        ProcessMemory(pid: 1, name: "java", uid: me, bytes: 9 * gb, arguments: "-Xmx8g org.gradle.launcher.daemon.bootstrap.GradleDaemon 8.13"),
        ProcessMemory(pid: 2, name: "java", uid: me, bytes: 4 * gb, arguments: "org.jetbrains.kotlin.daemon.KotlinCompileDaemon"),
        ProcessMemory(pid: 3, name: "java", uid: me, bytes: 2 * gb, arguments: "-jar some-ide-server.jar")
    ]
    let result = assess(snapshot(processes: processes))

    #expect(result.groups.map(\.name) == ["Gradle daemon", "Kotlin daemon", "java"])
    #expect(result.fix?.action == .terminate(pids: [1, 2]))
}

@Test func helpersGroupUnderTheirApp() {
    let names = ["Google Chrome Helper (Renderer)", "Google Chrome", "Claude Helper (Renderer)", "Slack Helper", "mds_stores", "qemu-system-aarch64"]
    let groups = names.map { MemoryAssessor.groupName(for: ProcessMemory(pid: 1, name: $0, uid: me, bytes: 1)) }

    #expect(groups == ["Google Chrome", "Google Chrome", "Claude", "Slack", "Spotlight", "Android emulator"])
}

@Test func unknownProcessesGetAppQuitUserStopOrActivityMonitor() {
    let app = ProcessGroup(name: "Figma", processes: [ProcessMemory(pid: 40, name: "Figma", uid: me, bytes: 3 * gb)])
    let mine = ProcessGroup(name: "node", processes: [
        ProcessMemory(pid: 50, name: "node", uid: me, bytes: 1 * gb),
        ProcessMemory(pid: 51, name: "node", uid: me, bytes: 4 * gb)
    ])
    let system = ProcessGroup(name: "logd", processes: [ProcessMemory(pid: 60, name: "logd", uid: 0, bytes: 2 * gb)])

    #expect(FixAdvisor.fix(for: app, allProcesses: [], myUID: me, bundleID: { $0 == 40 ? "com.figma.Desktop" : nil }).action == .quitApp(bundleID: "com.figma.Desktop"))
    #expect(FixAdvisor.fix(for: mine, allProcesses: [], myUID: me, bundleID: { _ in nil }).action == .terminate(pids: [51]))
    #expect(FixAdvisor.fix(for: system, allProcesses: [], myUID: me, bundleID: { _ in nil }).action == .openActivityMonitor)
}

@Test func notifiesOnEachEscalationAndRearmsAfterRecovery() {
    var state = AlertNotificationState()
    let steps: [(AlertLevel, TimeInterval)] = [
        (.ok, 0), (.elevated, 0), (.elevated, 10), (.critical, 20), (.ok, 30),
        (.elevated, 40),   // flapping back within the cooldown stays quiet
        (.ok, 50),
        (.elevated, 1_000) // a new episode after the cooldown notifies again
    ]
    let notified = steps.map { state.shouldNotify(level: $0.0, now: now.addingTimeInterval($0.1)) }

    #expect(notified == [false, true, false, true, false, false, false, true])
}

private func watchman(_ pid: pid_t, _ gigabytes: UInt64, uid: uid_t = me) -> ProcessMemory {
    ProcessMemory(pid: pid, name: "watchman", uid: uid, bytes: gigabytes * gb)
}

@Test func watchmanGuardOnlyActsOnMyWatchmanAtTheLimit() {
    var state = WatchmanGuard()
    func check(_ process: ProcessMemory) -> WatchmanGuard.Restart? {
        state.check([process], limitBytes: 15 * gb, myUID: me, now: now)
    }

    #expect(check(watchman(10, 14)) == nil)
    #expect(check(watchman(10, 20, uid: 0)) == nil)
    #expect(check(ProcessMemory(pid: 11, name: "node", uid: me, bytes: 20 * gb)) == nil)
    #expect(check(watchman(10, 15)) == .init(process: watchman(10, 15), force: false))
}

@Test func watchmanGuardForcesAStuckProcessAndDoesNotLoop() {
    var state = WatchmanGuard()
    func check(_ pid: pid_t, after seconds: TimeInterval) -> Bool? {
        state.check([watchman(pid, 16)], limitBytes: 15 * gb, myUID: me, now: now.addingTimeInterval(seconds))?.force
    }

    #expect(check(10, after: 0) == false)
    #expect(check(10, after: 10) == nil)     // still shutting down
    #expect(check(10, after: 60) == true)    // ignored the request
    #expect(check(20, after: 120) == nil)    // new watchman, within the cooldown
    #expect(check(20, after: 600) == false)
}
