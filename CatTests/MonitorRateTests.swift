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

    @Test func networkProcessChurnCannotCancelTrafficFromSurvivingPIDs() throws {
        let initial = try #require(NetworkBandwidthSample.processCounters("""
            ,bytes_in,bytes_out,
            com.app,helper.10,300,100,
            other.11,3000,4000,
            reset.12,8000,9000,
            gone.13,200,300,
            """))
        let next = try #require(NetworkBandwidthSample.processCounters("""
            ,bytes_in,bytes_out,
            com.app,helper.10,500,900,
            reset.12,0,10,
            new.14,20000,30000,
            reused.13,30000,10000,
            malformed.15,,30,
            """))
        #expect(next.count == 4)
        let before = NetworkBandwidthSample(counters: .processes(initial), uptime: 10)
        let after = NetworkBandwidthSample(counters: .processes(next), uptime: 12)
        let change = after.changes(since: before, interval: 1, adjustForVPN: false)
        #expect(change.bytes.upload == 800 && change.bytes.download == 200)
        #expect(change.rate.upload == 400 && change.rate.download == 100)
    }
}
