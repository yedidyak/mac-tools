import Foundation

struct DiskSnapshot: Equatable {
    let totalBytes: Int64
    let freeBytes: Int64

    var usedBytes: Int64 {
        max(0, totalBytes - freeBytes)
    }

    var fractionUsed: Double {
        guard totalBytes > 0 else { return 0 }
        return Double(usedBytes) / Double(totalBytes)
    }

    var fractionFree: Double {
        guard totalBytes > 0 else { return 0 }
        return Double(max(0, min(freeBytes, totalBytes))) / Double(totalBytes)
    }

    func shouldWarn(freeThresholdPercent: Double) -> Bool {
        guard totalBytes > 0 else { return false }
        return fractionFree * 100 <= freeThresholdPercent
    }
}

struct LowSpaceWarningState {
    private var hasWarnedForCurrentLowSpace = false

    mutating func shouldNotify(isLow: Bool) -> Bool {
        guard isLow else {
            hasWarnedForCurrentLowSpace = false
            return false
        }

        guard !hasWarnedForCurrentLowSpace else { return false }
        hasWarnedForCurrentLowSpace = true
        return true
    }

    mutating func reset() {
        hasWarnedForCurrentLowSpace = false
    }
}

enum DiskSpace {
    static func systemVolumeSnapshot() throws -> DiskSnapshot {
        let root = URL(fileURLWithPath: "/", isDirectory: true)
        let keys: Set<URLResourceKey> = [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey
        ]
        let values = try root.resourceValues(forKeys: keys)

        guard let totalCapacity = values.volumeTotalCapacity, totalCapacity > 0 else {
            throw DiskSpaceError.capacityUnavailable
        }

        let fallbackCapacity = values.volumeAvailableCapacityForImportantUsage ?? 0
        let freeCapacity = values.volumeAvailableCapacity.map(Int64.init) ?? fallbackCapacity

        return DiskSnapshot(
            totalBytes: Int64(totalCapacity),
            freeBytes: max(0, min(freeCapacity, Int64(totalCapacity)))
        )
    }

    static func formattedBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    static func formattedPercent(_ fraction: Double) -> String {
        fraction.formatted(.percent.precision(.fractionLength(0)))
    }
}

enum DiskSpaceError: Error {
    case capacityUnavailable
}
