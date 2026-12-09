import AppKit

@main
@MainActor
struct MemoryBarApp {
    static func main() {
        if CommandLine.arguments.contains("--dump") {
            dump()
            return
        }
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        application.run()
    }

    /// `MemoryBar --dump` prints what the menu would show, for checking from a terminal.
    private static func dump() {
        let snapshot = MemoryReader.snapshot()
        let assessment = MemoryAssessor.assess(
            snapshot,
            swapHistory: [],
            thresholds: .default,
            bundleID: { NSRunningApplication(processIdentifier: $0)?.bundleIdentifier }
        )
        print("Used \(MemoryFormat.bytes(snapshot.usedBytes)) of \(MemoryFormat.bytes(snapshot.totalBytes)) · swap \(MemoryFormat.bytes(snapshot.swapUsedBytes)) · pressure \(snapshot.kernelPressure.label) · \(snapshot.freePercent)% available")
        print("Level: \(assessment.level) · \(assessment.reasons.map(\.text))")
        print("Processes read: \(snapshot.processes.count)")
        for group in assessment.groups.prefix(8) {
            print("  \(group.label) — \(MemoryFormat.bytes(group.bytes))")
        }
        if let fix = assessment.fix { print("Fix for biggest: \(fix.title) [\(fix.action)]") }
    }
}
