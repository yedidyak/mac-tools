import Darwin
import Foundation

enum KernelPressure: Int, Comparable, Sendable {
    case normal = 1
    case warning = 2
    case critical = 4

    static func < (lhs: KernelPressure, rhs: KernelPressure) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    var label: String {
        switch self {
        case .normal: "Normal"
        case .warning: "Warning"
        case .critical: "Critical"
        }
    }
}

struct ProcessMemory: Equatable, Sendable {
    let pid: pid_t
    let name: String
    let uid: uid_t
    let bytes: UInt64
    /// Command-line arguments, read only for large java/node processes; empty otherwise.
    var arguments: String = ""
}

struct MemorySnapshot: Sendable {
    let date: Date
    let totalBytes: UInt64
    let usedBytes: UInt64
    let swapUsedBytes: UInt64
    /// macOS's own "memory free percentage" (kern.memorystatus_level), 0–100.
    let freePercent: Int
    let kernelPressure: KernelPressure
    /// Sorted by memory, largest first.
    let processes: [ProcessMemory]

    var fractionUsed: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1, Double(usedBytes) / Double(totalBytes))
    }
}

enum MemoryReader {
    static func snapshot(now: Date = Date()) -> MemorySnapshot {
        let swap = swapUsage()
        let pressure = int32Sysctl("kern.memorystatus_vm_pressure_level")
            .flatMap { KernelPressure(rawValue: Int($0)) } ?? .normal
        return MemorySnapshot(
            date: now,
            totalBytes: ProcessInfo.processInfo.physicalMemory,
            usedBytes: usedBytes(),
            swapUsedBytes: swap?.xsu_used ?? 0,
            freePercent: Int(int32Sysctl("kern.memorystatus_level") ?? 100),
            kernelPressure: pressure,
            processes: processes()
        )
    }

    // MARK: System-wide

    private static func int32Sysctl(_ name: String) -> Int32? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname(name, &value, &size, nil, 0) == 0 ? value : nil
    }

    private static func swapUsage() -> xsw_usage? {
        var value = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        return sysctlbyname("vm.swapusage", &value, &size, nil, 0) == 0 ? value : nil
    }

    /// Matches Activity Monitor's "Memory Used": app memory + wired + compressed.
    private static func usedBytes() -> UInt64 {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size
        )
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }

        var pageSize: vm_size_t = 0
        host_page_size(mach_host_self(), &pageSize)

        let internalPages = UInt64(stats.internal_page_count)
        let purgeable = UInt64(stats.purgeable_count)
        let app = internalPages > purgeable ? internalPages - purgeable : 0
        let pages = app + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)
        return pages * UInt64(pageSize)
    }

    // MARK: Processes

    private static func processes() -> [ProcessMemory] {
        let estimate = proc_listallpids(nil, 0)
        guard estimate > 0 else { return [] }

        var pids = [pid_t](repeating: 0, count: Int(estimate) + 64)
        let found = pids.withUnsafeMutableBufferPointer {
            proc_listallpids($0.baseAddress, Int32($0.count * MemoryLayout<pid_t>.size))
        }
        guard found > 0 else { return [] }

        // proc_pid_rusage only works for our own processes. /bin/ps is setuid root,
        // so it is the unprivileged way to see system daemons such as fseventsd.
        var residentFromPS: [pid_t: UInt64]?
        var result: [ProcessMemory] = []

        for pid in pids.prefix(Int(found)) where pid > 0 {
            let bytes: UInt64
            if let footprint = physicalFootprint(pid) {
                bytes = footprint
            } else {
                if residentFromPS == nil { residentFromPS = psResidentSizes() }
                guard let resident = residentFromPS?[pid] else { continue }
                bytes = resident
            }
            guard bytes > 0 else { continue }
            result.append(ProcessMemory(pid: pid, name: name(of: pid), uid: owner(of: pid), bytes: bytes))
        }

        result.sort { $0.bytes > $1.bytes }

        // Arguments tell Gradle/Kotlin daemons apart from other JVMs, and say which node process is which.
        for index in result.indices where result[index].bytes > 200 << 20 {
            if ["java", "node"].contains(result[index].name) {
                result[index].arguments = arguments(of: result[index].pid)
            }
        }
        return result
    }

    private static func physicalFootprint(_ pid: pid_t) -> UInt64? {
        var info = rusage_info_v2()
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V2, $0)
            }
        }
        return status == 0 ? info.ri_phys_footprint : nil
    }

    private static func psResidentSizes() -> [pid_t: UInt64] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-axo", "pid=,rss="]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return [:] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        var sizes: [pid_t: UInt64] = [:]
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            let fields = line.split(separator: " ", omittingEmptySubsequences: true)
            guard fields.count == 2, let pid = pid_t(fields[0]), let kilobytes = UInt64(fields[1]) else { continue }
            sizes[pid] = kilobytes * 1024
        }
        return sizes
    }

    private static func name(of pid: pid_t) -> String {
        var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        if proc_pidpath(pid, &path, UInt32(path.count)) > 0 {
            return URL(fileURLWithPath: decodeCString(path)).lastPathComponent
        }
        var short = [CChar](repeating: 0, count: 256)
        proc_name(pid, &short, UInt32(short.count))
        let value = decodeCString(short)
        return value.isEmpty ? "pid \(pid)" : value
    }

    private static func owner(of pid: pid_t) -> uid_t {
        var info = proc_bsdshortinfo()
        let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
        return proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size ? info.pbsi_uid : 0
    }

    private static func arguments(of pid: pid_t) -> String {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return "" }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return "" }

        let argc = buffer.withUnsafeBytes { $0.load(as: Int32.self) }
        var index = MemoryLayout<Int32>.size
        while index < size, buffer[index] != 0 { index += 1 }   // executable path
        while index < size, buffer[index] == 0 { index += 1 }   // padding

        var arguments: [String] = []
        var start = index
        while index < size, arguments.count < Int(argc) {
            if buffer[index] == 0 {
                arguments.append(String(decoding: buffer[start..<index], as: UTF8.self))
                start = index + 1
            }
            index += 1
        }
        return arguments.joined(separator: " ")
    }
}

enum MemoryFormat {
    static func bytes(_ value: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: value), countStyle: .memory)
    }

    /// Compact form for the menu bar, e.g. "3.1G".
    static func short(_ value: UInt64) -> String {
        let gigabytes = Double(value) / Double(1 << 30)
        if gigabytes >= 10 { return String(format: "%.0fG", gigabytes) }
        if gigabytes >= 1 { return String(format: "%.1fG", gigabytes) }
        return String(format: "%.0fM", Double(value) / Double(1 << 20))
    }

    static func percent(_ fraction: Double) -> String {
        fraction.formatted(.percent.precision(.fractionLength(0)))
    }
}

private func decodeCString(_ buffer: [CChar]) -> String {
    let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
    return String(decoding: bytes, as: UTF8.self)
}
