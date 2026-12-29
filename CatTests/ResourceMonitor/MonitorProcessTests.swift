import SwiftUI
import Testing
@testable import Kit
@testable import RAM

@MainActor
struct MonitorProcessTests {
    private struct Sample: Process_p {
        let pid: Int
        var startTime: UInt64?
        var name: String { "Test \(pid)" }
        var icon: Image { Image(systemName: "app") }
        var usage = "10%"
    }

    private func update(_ view: ProcessRows, _ samples: [Sample]) {
        view.update(samples) { ([$0.usage], nil) }
    }

    @Test func lockedRowsTakeTheirCurrentReadingsBeforeRemainingRanksAreFilled() throws {
        let view = ProcessRows(count: 3)
        let a = Sample(pid: 101, startTime: 1)
        let b = Sample(pid: 102, startTime: 2)
        var c = Sample(pid: 103, startTime: 3)
        update(view, [a, b, c])
        let rows = view.list
        try #require(rows.count == 3)
        rows[0].toggleLock()
        rows[2].toggleLock()
        c.usage = "75%"
        update(view, [c, a, b])
        #expect(rows.map { $0.identity?.pid } == [101, 102, 103])
        #expect(rows[2].toolTip.contains("75%"))
        update(view, [b, c])
        #expect(rows.map { $0.identity?.pid } == [102, nil, 103])
        #expect(!rows[0].lock && rows[2].lock)
        rows[2].toggleLock()
        update(view, [c, b])
        #expect(rows.map { $0.identity?.pid } == [103, 102, nil])
    }

    @Test func previewRowKeepsColumnsAndUpdatesLockedUsage() throws {
        let view = ProcessRows(count: 1)
        let row = try #require(view.list.first)
        var sample = Sample(pid: 101, startTime: 1)
        let preview = PreviewProcessesView(rows: view, columns: [("CPU", nil)])
        let host = NSHostingView(rootView: preview.frame(width: 460))
        update(view, [sample])
        let size = host.fittingSize
        #expect(size.width == 460 && size.height >= 50)
        #expect(row.values == ["10%"] && row.name == sample.name)
        #expect(row.icon != nil && !row.lock)
        row.toggleLock()
        sample.usage = "135.7%"
        update(view, [sample])
        #expect(row.lock && row.values == ["135.7%"])
        #expect(host.fittingSize == size)
        update(view, [])
        #expect(!row.lock && row.identity == nil && row.icon == nil)
        #expect(row.values.isEmpty && row.name.isEmpty)
    }

    @Test func reusedOrUnverifiablePIDsDoNotInheritALock() throws {
        let view = ProcessRows(count: 1)
        let row = try #require(view.list.last)
        update(view, [Sample(pid: 101, startTime: 1)])
        row.toggleLock()
        #expect(row.lock)
        update(view, [Sample(pid: 101, startTime: 2)])
        #expect(!row.lock)
        #expect(row.identity?.startTime == 2)
        for sample in [Sample(pid: 101, startTime: nil), Sample(pid: 0, startTime: 1), Sample(pid: 101, startTime: 0)] {
            update(view, [sample])
            row.toggleLock()
            #expect(!row.lock && row.identity == nil)
        }
    }

    @Test func terminationRechecksIdentityAndNeverSignalsAReusedPID() throws {
        let view = ProcessRows(count: 1)
        let row = try #require(view.list.last)
        let original = Sample(pid: 101, startTime: 1)
        var signals = 0
        func attempt(token: Bool, start: UInt64?) {
            row.terminate(tokenFor: { _ in token ? audit_token_t() : nil }, startTime: { _ in start }) { _ in
                signals += 1
                return true
            }
        }
        update(view, [original])
        attempt(token: true, start: 1)
        #expect(signals == 0)
        for (available, start) in [(false, 1 as UInt64?), (true, nil), (true, 2)] {
            update(view, [original])
            row.toggleLock()
            attempt(token: available, start: start)
            #expect(signals == 0)
            #expect(!row.lock && row.identity == nil)
        }
        update(view, [original])
        row.toggleLock()
        attempt(token: true, start: 1)
        #expect(signals == 1)
        #expect(!row.lock && row.identity == nil)
    }

    private func update(_ view: ProcessesView, _ samples: [Sample]) {
        view.update(samples) { [$0.usage] }
    }

    private func click(_ row: ProcessView) throws {
        let event = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [],
                                                   timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0,
                                                   clickCount: 1, pressure: 1))
        row.mouseDown(with: event)
    }

    @Test func popupLockedRowsTakeTheirCurrentReadingsBeforeRemainingRanksAreFilled() throws {
        let view = ProcessesView(values: [("CPU", nil)], n: 3)
        let a = Sample(pid: 101, startTime: 1)
        let b = Sample(pid: 102, startTime: 2)
        var c = Sample(pid: 103, startTime: 3)
        update(view, [a, b, c])
        let rows = view.arrangedSubviews.dropFirst().compactMap { $0 as? ProcessView }
        try #require(rows.count == 3)
        try click(rows[0])
        try click(rows[2])
        c.usage = "75%"
        update(view, [c, a, b])
        #expect(rows.map { $0.identity?.pid } == [101, 102, 103])
        #expect(rows[2].toolTip == "pid: 103")
        update(view, [b, c])
        #expect(rows.map { $0.identity?.pid } == [102, nil, 103])
        #expect(!rows[0].lock && rows[2].lock)
        try click(rows[2])
        update(view, [c, b])
        #expect(rows.map { $0.identity?.pid } == [103, 102, nil])
    }

    @Test func compactRowKeepsColumnsAndUpdatesLockedUsage() throws {
        let view = ProcessesView(frame: NSRect(x: 0, y: 0, width: 280, height: 44),
                                 values: [("CPU", nil)], n: 1)
        let row = try #require(view.arrangedSubviews.last as? ProcessView)
        var sample = Sample(pid: 101, startTime: 1)
        update(view, [sample])
        view.layoutSubtreeIfNeeded()
        let fields = row.subviews.flatMap(\.subviews)
        let label = try #require(fields.compactMap { $0 as? LabelField }.first)
        let usage = try #require(fields.compactMap { $0 as? ValueField }.first)
        let icon = try #require(fields.compactMap { $0 as? NSImageView }.first)
        let button = try #require(fields.compactMap { $0 as? NSButton }.first)
        let frame = usage.frame
        #expect(usage.stringValue == "10%" && frame.width == 68)
        #expect(!label.frame.intersects(frame) && !icon.frame.intersects(label.frame))
        #expect(button.isHidden && !icon.isHidden)
        try click(row)
        #expect(!button.isHidden && icon.isHidden && button.frame.intersects(icon.frame))
        sample.usage = "135.7%"
        update(view, [sample])
        view.layoutSubtreeIfNeeded()
        #expect(usage.stringValue == "135.7%" && usage.frame == frame)
        update(view, [])
        #expect(!row.lock && button.isHidden && !button.isEnabled)
        #expect(usage.stringValue.isEmpty && label.stringValue.isEmpty)
    }

    @Test func popupReusedOrUnverifiablePIDsDoNotInheritALock() throws {
        let view = ProcessesView(values: [("CPU", nil)], n: 1)
        let row = try #require(view.arrangedSubviews.last as? ProcessView)
        update(view, [Sample(pid: 101, startTime: 1)])
        try click(row)
        #expect(row.lock)
        update(view, [Sample(pid: 101, startTime: 2)])
        #expect(!row.lock)
        #expect(row.identity?.startTime == 2)
        for sample in [Sample(pid: 101, startTime: nil), Sample(pid: 0, startTime: 1), Sample(pid: 101, startTime: 0)] {
            update(view, [sample])
            try click(row)
            #expect(!row.lock && row.identity == nil)
        }
    }

    @Test func popupTerminationRechecksIdentityAndNeverSignalsAReusedPID() throws {
        let view = ProcessesView(values: [("CPU", nil)], n: 1)
        let row = try #require(view.arrangedSubviews.last as? ProcessView)
        let original = Sample(pid: 101, startTime: 1)
        var signals = 0
        func attempt(token: Bool, start: UInt64?) {
            row.terminate(tokenFor: { _ in token ? audit_token_t() : nil }, startTime: { _ in start }) { _ in
                signals += 1
                return true
            }
        }
        update(view, [original])
        attempt(token: true, start: 1)
        #expect(signals == 0)
        for (available, start) in [(false, 1 as UInt64?), (true, nil), (true, 2)] {
            update(view, [original])
            try click(row)
            attempt(token: available, start: start)
            #expect(signals == 0)
            #expect(!row.lock && row.identity == nil)
        }
        update(view, [original])
        try click(row)
        attempt(token: true, start: 1)
        #expect(signals == 1)
        #expect(!row.lock && row.identity == nil)
    }

    @Test func memoryGroupsKeepTheOwnerUsedForTheirMeasurements() {
        var lookups: [pid_t] = []
        let groups = ProcessReader.ranked([102, 101, 103], limit: 1, footprint: {
            [101: 2, 102: 3, 103: 4][$0]
        }, responsiblePID: { pid in
            lookups.append(pid)
            return pid == 102 ? 101 : pid
        }, name: { $0 == 101 ? "App" : "Other" })
        #expect(lookups == [102, 101, 103])
        #expect(groups.count == 1 && groups.first?.usage == 5)
        #expect(groups.first?.pid == 101 && groups.first?.name == "App")
    }

    @Test func memoryRankingSkipsUnavailableProcessesAndNamesOnlyVisibleRows() {
        var names: [pid_t] = []
        let rows = ProcessReader.ranked([0, -1, 12, 11, 10, 13], limit: 2, footprint: {
            [10: 999, 11: 12345, 12: 12345][$0]
        }, responsiblePID: { _ in -1 }, name: { pid in
            names.append(pid)
            return "Test"
        })
        #expect(rows.map(\.pid) == [11, 12])
        #expect(rows.map(\.usage) == [12345, 12345])
        #expect(names == [11, 12])
    }

    @Test func hiddenMemoryListSkipsSampling() {
        let rows = ProcessReader.ranked([101], limit: 0, footprint: { _ in
            Issue.record("Unexpected footprint query")
            return 100
        }, responsiblePID: { $0 }, name: { _ in "Test" })
        #expect(rows.isEmpty)
    }

    @Test func nativeMemorySampleIncludesCurrentProcessAndRejectsStaleIdentity() throws {
        let pid = getpid()
        #expect(ProcessMetrics.processIDs().contains(pid))
        let bytes = try #require(ProcessMetrics.usage(of: pid, at: mach_absolute_time())?.ri_phys_footprint)
        #expect(bytes > 0)
        #expect(ProcessMetrics.usage(of: pid, at: 0) == nil)
        #expect(ProcessMetrics.usage(of: -1, at: mach_absolute_time()) == nil)
    }

    @Test func captureRejectsProcessesBornAfterTheSampleStarted() {
        let sample = Sample(pid: Int(getpid()), startTime: nil)
        #expect(sample.identified(at: 0).startTime == nil)
        let current = sample.identified(at: mach_absolute_time())
        #expect(current.startTime != nil)
        #expect(current.startTime == ProcessIdentity.startTime(of: getpid()))
        #expect(ProcessIdentity.auditToken(for: getpid()) != nil)
    }
}
