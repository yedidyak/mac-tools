import Testing
@testable import DiskSpaceBar

@Test func warningUsesConfigurableFreeSpaceThreshold() {
    let atThreshold = DiskSnapshot(totalBytes: 100, freeBytes: 5)
    let belowThreshold = DiskSnapshot(totalBytes: 1_000, freeBytes: 49)
    let aboveThreshold = DiskSnapshot(totalBytes: 100, freeBytes: 6)

    #expect(atThreshold.fractionFree == 0.05)
    #expect(atThreshold.shouldWarn(freeThresholdPercent: 5))
    #expect(belowThreshold.shouldWarn(freeThresholdPercent: 5))
    #expect(!aboveThreshold.shouldWarn(freeThresholdPercent: 5))
    #expect(aboveThreshold.shouldWarn(freeThresholdPercent: 10))
}

@Test func freeBytesAreClampedIntoTheVolumeRange() {
    let snapshot = DiskSnapshot(totalBytes: 100, freeBytes: 120)

    #expect(snapshot.usedBytes == 0)
    #expect(snapshot.fractionUsed == 0)
    #expect(snapshot.fractionFree == 1)
}

@Test func notificationFiresOnceUntilSpaceRecovers() {
    var state = LowSpaceWarningState()

    let firstLowReading = state.shouldNotify(isLow: true)
    let repeatedLowReading = state.shouldNotify(isLow: true)
    let recoveredReading = state.shouldNotify(isLow: false)
    let nextLowReading = state.shouldNotify(isLow: true)

    #expect(firstLowReading)
    #expect(!repeatedLowReading)
    #expect(!recoveredReading)
    #expect(nextLowReading)
}
