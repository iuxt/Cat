import Testing
@testable import CPU
@testable import Disk
@testable import Net

struct MonitorRateTests {
    @Test func cpuTotalsCountNiceTicksAndPreserveIdleCoreIndices() throws {
        // Each core supplies user, system, idle and nice counters. The last
        // user counter wraps around UInt32.max between the samples.
        let before: [Int32] = [0, 0, 0, 0, -1, 0, 0, 0]
        let after: [Int32] = [0, 0, 0, 0, 1, 1, 6, 1]
        let load = try #require(LoadReader.load(after, since: before))
        #expect(load.usagePerCore == [0, 0.4])
        #expect(load.userLoad == 0.3 && load.systemLoad == 0.1)
        #expect(load.totalUsage == 0.4 && load.idleLoad == 0.6)
        #expect(LoadReader.load(after, since: after) == nil)
        #expect(LoadReader.load(after, since: []) == nil)
    }

    @Test func cpuProcessRatesUseMachTicksAndPreserveMulticoreUsage() {
        let old = CPUProcessSample(start: 50, user: 100, system: 20)
        let next = CPUProcessSample(start: 50, user: 220, system: 50)
        #expect(next.percent(since: old, ticks: 100) == 150)
        #expect(next.percent(since: old, ticks: 400) == 37.5)
        #expect(next.percent(since: old, ticks: 0) == nil)
        #expect(old.percent(since: next, ticks: 100) == nil)
        #expect(next.percent(since: CPUProcessSample(start: 51, user: 100, system: 20), ticks: 100) == nil)
    }

    @Test func diskProcessSpeedRequiresTwoSamplesOfTheSameProcess() throws {
        let initial = DiskProcessSample(startTime: 10, read: 500, write: 100)
        let next = DiskProcessSample(startTime: 10, read: 1_000, write: 400)
        let rates = try #require(next.rates(since: initial, elapsed: 2))
        #expect(rates.read == 250)
        #expect(rates.write == 150)
        #expect(next.rates(since: initial, elapsed: 0.5)?.read == 1_000)
        #expect(next.rates(since: initial, elapsed: 0) == nil)
        #expect(next.rates(since: initial, elapsed: 60) == nil)
        #expect(initial.rates(since: next, elapsed: 1) == nil)
        let reusedPID = DiskProcessSample(startTime: 11, read: 2_000, write: 800)
        #expect(reusedPID.rates(since: next, elapsed: 1) == nil)
    }

    @Test func ataMissingAttributesRemainUnavailableWhileReportedZerosSurvive() {
        let missing = SMARTReader.decodeATA([:], logBuffer: [])
        #expect(missing.temperature == nil && missing.life == nil)
        #expect(missing.powerCycles == nil && missing.powerOnHours == nil)
        #expect(missing.totalRead == nil && missing.totalWritten == nil)

        let partial = SMARTReader.decodeATA([
            194: (100, [42]), 231: (85, [0]), 12: (100, [0]), 242: (100, [2])
        ], logBuffer: [])
        #expect(partial.temperature == 42 && partial.life == 85)
        #expect(partial.powerCycles == 0 && partial.powerOnHours == nil)
        #expect(partial.totalRead == 1_024 && partial.totalWritten == nil)

        var log = [UInt8](repeating: 0, count: 4096)
        log[512 + 0x18] = 3
        log[512 + 0x18 + 7] = 0xC0
        log[7 * 512 + 0x08] = 25
        log[7 * 512 + 0x08 + 7] = 0xC0
        let fromLog = SMARTReader.decodeATA([231: (85, [0])], logBuffer: log)
        #expect(fromLog.life == 75 && fromLog.totalWritten == 1_536)
        #expect(fromLog.totalRead == nil && fromLog.temperature == nil)
    }

    @Test func networkSpeedUsesElapsedTimeWithoutScalingByteTotals() {
        let initial = NetworkBandwidthSample(counters: .interface(Bandwidth(upload: 200, download: 100)), uptime: 10)
        let next = NetworkBandwidthSample(counters: .interface(Bandwidth(upload: 600, download: 900)), uptime: 12)
        let sample = next.changes(since: initial, interval: 1, adjustForVPN: false)
        #expect(sample.bytes.upload == 400 && sample.bytes.download == 800)
        #expect(sample.rate.upload == 200 && sample.rate.download == 400)
        let vpn = next.changes(since: initial, interval: 1, adjustForVPN: true)
        #expect(vpn.bytes.upload == 400 && vpn.bytes.download == 800)
        #expect(vpn.rate.upload == 100 && vpn.rate.download == 200)
        let resumed = NetworkBandwidthSample(counters: next.counters, uptime: 70)
            .changes(since: initial, interval: 1, adjustForVPN: false)
        #expect(resumed.bytes.download == 800 && resumed.rate.download == 0)
        #expect(next.changes(since: nil, interval: 1, adjustForVPN: false).bytes.upload == 0)
        let reset = NetworkBandwidthSample(counters: .interface(Bandwidth(upload: 0, download: 99_000_000_000)), uptime: 11)
            .changes(since: initial, interval: 1, adjustForVPN: false)
        #expect(reset.bytes.upload == 0 && reset.bytes.download == 0)
    }

    @Test func networkFlowClosureDoesNotDropOtherTrafficOrRetainDeadProcesses() throws {
        let table = ProcessTrafficTable()
        let id = NetworkBandwidthSample.ProcessID(pid: 10, unique: 100)
        table.update(1, owner: id, bytes: Bandwidth(upload: 100, download: 1000))
        table.update(2, owner: id, bytes: Bandwidth(upload: 50, download: 20))
        let first = try #require(table.snapshot()[id])
        #expect(first.download == 1020 && first.upload == 150)
        table.remove(1)
        table.update(2, owner: id, bytes: Bandwidth(upload: 60, download: 30))
        let next = try #require(table.snapshot()[id])
        #expect(next.download == 1030 && next.upload == 160)
        table.remove(2)
        #expect(table.snapshot()[id]?.upload == 160)
        #expect(table.snapshot().isEmpty)
    }

    @Test func networkReconnectAfterLastFlowClosedPreservesThePreviousBaseline() {
        let table = ProcessTrafficTable()
        let id = NetworkBandwidthSample.ProcessID(pid: 42, unique: 101)
        table.update(1, owner: id, bytes: Bandwidth(upload: 250, download: 1000))
        table.remove(1)
        let before = NetworkBandwidthSample(counters: .processes(table.snapshot()), uptime: 1)
        table.update(2, owner: id, bytes: Bandwidth(upload: 10, download: 20))
        let after = NetworkBandwidthSample(counters: .processes(table.snapshot()), uptime: 2)
        let change = after.changes(since: before, interval: 1, adjustForVPN: false)
        #expect(change.bytes.upload == 10 && change.bytes.download == 20)
    }

    @Test func networkProcessChurnCannotCancelTrafficFromSurvivingPIDs() {
        typealias ID = NetworkBandwidthSample.ProcessID
        let initial = [
            ID(pid: 10, unique: 100): Bandwidth(upload: 100, download: 300),
            ID(pid: 11, unique: 110): Bandwidth(upload: 4000, download: 3000),
            ID(pid: 12, unique: 120): Bandwidth(upload: 9000, download: 8000),
            ID(pid: 13, unique: 130): Bandwidth(upload: 300, download: 200)
        ]
        let next = [
            ID(pid: 10, unique: 100): Bandwidth(upload: 900, download: 500),
            ID(pid: 12, unique: 120): Bandwidth(upload: 10, download: 0),
            ID(pid: 14, unique: 140): Bandwidth(upload: 30000, download: 20000),
            ID(pid: 13, unique: 131): Bandwidth(upload: 10000, download: 30000)
        ]
        let before = NetworkBandwidthSample(counters: .processes(initial), uptime: 10)
        let after = NetworkBandwidthSample(counters: .processes(next), uptime: 12)
        let change = after.changes(since: before, interval: 1, adjustForVPN: false)
        #expect(change.bytes.upload == 800 && change.bytes.download == 200)
        #expect(change.rate.upload == 400 && change.rate.download == 100)
    }
}
