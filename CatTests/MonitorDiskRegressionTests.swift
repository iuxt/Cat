import AppKit
import Kit
import Testing
@testable import Disk

struct MonitorDiskRegressionTests {
    @MainActor
    @Test func renamedVolumeUpdatesBothActionTargetsAndRejectsReusedPaths() throws {
        var volume = drive(uuid: "volume-A", mediaName: "Old", removable: true,
                           path: URL(fileURLWithPath: "/Volumes/Old", isDirectory: true))
        let row = DiskRow(volume)
        let popup = DiskView(width: 280, drive: volume, history: NetworkChartData(capacity: 30), resize: {})
        let oldTarget = row.location

        let newPath = URL(fileURLWithPath: "/Volumes/New", isDirectory: true)
        volume.path = newPath
        volume.mediaName = "New"
        row.update(volume)
        popup.update(volume)
        let previewButton = try #require(row.cells.first as? NSButton)
        let popupButton = try #require(popup.nameView.arrangedSubviews.first as? NSButton)
        #expect(previewButton.title == "New")
        #expect(popupButton.title == "New")

        // Verify target resolution without opening Finder or ejecting a disk.
        func lookup(_ url: URL) -> String? { url == newPath ? "volume-A" : "volume-B" }
        #expect(oldTarget.verifiedPath(lookup: lookup) == nil)
        for target in [row.location, popup.nameView.location] {
            #expect(target.verifiedPath(lookup: lookup) == newPath)
            #expect(target.verifiedPath(lookup: { _ in nil }) == nil)
            #expect(target.verifiedPath(lookup: { _ in "volume-B" }) == nil)
        }
    }

    @Test func missingAndResetDiskCountersAreDistinctFromIdle() {
        let missing = ActivityReader.activity(nil, previous: 10, elapsed: 1)
        #expect(missing.bytes == nil && missing.rate == nil)
        let first = ActivityReader.activity(NSNumber(value: 0), previous: nil, elapsed: 1)
        #expect(first.bytes == 0 && first.rate == nil)
        let idle = ActivityReader.activity(NSNumber(value: 0), previous: first.bytes, elapsed: 1)
        #expect(idle.rate == 0)
        let reset = ActivityReader.activity(NSNumber(value: 2), previous: 100, elapsed: 1)
        #expect(reset.bytes == 2 && reset.rate == nil)
        #expect(ActivityReader.activity(NSNumber(value: 12), previous: reset.bytes, elapsed: 2).rate == 5)

        var cache: [UInt64: stats] = [:]
        let empty = ActivityReader.volumeActivity([:], values: &cache) { _, _ in stats() }
        #expect(empty.read == nil && empty.write == nil && empty.readBytes == nil && empty.writeBytes == nil)
        let partial = ActivityReader.volumeActivity([1: 1, 2: 2], values: &cache) { id, _ in
            id == 1 ? stats(read: 5, write: 10, readBytes: 50, writeBytes: 100)
                : stats(read: 0, write: nil, readBytes: 20, writeBytes: nil)
        }
        #expect(partial.read == 5 && partial.readBytes == 70)
        #expect(partial.write == nil && partial.writeBytes == nil)
    }

    @MainActor
    @Test func capacitySelectsByUUIDAcrossRenameAndMissingActivity() throws {
        let preview = Preview(.disk)
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let root = drive(uuid: "root", mediaName: "System", root: true, activity: stats(read: 700, write: 800))
        var external = drive(uuid: "A", mediaName: "Old", activity: stats(read: 5, write: 10))
        let replacement = drive(uuid: "B", mediaName: "Old", activity: stats(read: 900, write: 1_000))
        var selection = DiskSelection(preferredID: "", legacyName: "Old")
        let initial = Disks([root, external])
        #expect(selection.activity(in: initial).read == nil)
        let main = selection.resolve(initial)
        #expect(main?.uuid == "A" && selection.preferredID == "A")
        preview.capacityCallback(initial, main: main)
        preview.activityCallback(selection.activity(in: initial), at: date)

        external.mediaName = "New"
        let renamed = Disks([root, replacement, external])
        let current = selection.resolve(renamed)
        #expect(current?.uuid == "A" && current?.mediaName == "New")
        preview.capacityCallback(renamed, main: current)
        let missing = selection.activity(in: Disks([root, replacement]))
        #expect(missing.read == nil && missing.write == nil)
        preview.activityCallback(missing, at: date.addingTimeInterval(1))
        preview.activityCallback(selection.activity(in: renamed), at: date.addingTimeInterval(2))
        let live = try #require(preview.summary(hours: 0, at: date))
        #expect(live.primary.points.suffix(3).map { $0?.value } == [10, nil, 10])
        #expect(live.secondary?.points.suffix(3).map { $0?.value } == [5, nil, 5])

        // Only a capacity refresh can fall back to the startup disk.
        var restored = DiskSelection(preferredID: selection.preferredID, legacyName: "Old")
        let fallback = restored.resolve(Disks([root, replacement]))
        #expect(fallback?.uuid == "root" && restored.preferredID == "A")
        let reconnected = restored.resolve(renamed)
        #expect(reconnected?.uuid == "A")
    }

    @MainActor
    @Test func missingDirectionLeavesALiveGapAndDoesNotLowerMinuteMean() throws {
        let preview = Preview(.disk)
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let disk = drive(uuid: "A", root: true)
        preview.capacityCallback(Disks([disk]), main: disk)
        for (index, write) in [10, 20, 30, nil, 0].enumerated() {
            preview.activityCallback(stats(read: 5, write: write.map(Int64.init)), at: date.addingTimeInterval(Double(index)))
        }
        let live = try #require(preview.summary(hours: 0, at: date))
        #expect(live.primary.points.suffix(5).map { $0?.value } == [10, 20, 30, nil, 0])
        #expect(live.secondary?.points.suffix(5).compactMap { $0?.value } == [5, 5, 5, 5, 5])
        let next = date.addingTimeInterval(60)
        preview.activityCallback(stats(), at: next)
        let history = try #require(preview.summary(hours: 1, at: next))
        #expect(history.primary.points.suffix(2).map { $0?.value } == [15, nil])
        #expect(history.secondary?.points.suffix(2).map { $0?.value } == [5, nil])
    }

    private nonisolated static func blockedSample(_ reader: ActivityReader, started: DispatchSemaphore,
                                                  resume: DispatchSemaphore) -> DispatchWorkItem {
        DispatchWorkItem {
            let result = reader.collect { baseline in
                baseline.samples[42] = (100, 200, 1)
                started.signal()
                #expect(resume.wait(timeout: .now() + 3) == .success)
                return Disks([drive(uuid: "stale")])
            }
            #expect(result == nil)
        }
    }

    @MainActor
    @Test func stopInvalidatesAnInFlightSampleWithoutWaitingForIO() throws {
        let reader = ActivityReader(.disk)
        let started = DispatchSemaphore(value: 0)
        let resume = DispatchSemaphore(value: 0)
        let sample = Self.blockedSample(reader, started: started, resume: resume)
        DispatchQueue.global().async(execute: sample)
        try #require(started.wait(timeout: .now() + 3) == .success)
        reader.stop()
        resume.signal()
        try #require(sample.wait(timeout: .now() + 3) == .success)
        let fresh = reader.collect { baseline in
            #expect(baseline.samples.isEmpty)
            #expect(baseline.list.count == 0)
            return Disks([drive(uuid: "fresh")])
        }
        #expect(fresh?.array.first?.uuid == "fresh")
    }
}
