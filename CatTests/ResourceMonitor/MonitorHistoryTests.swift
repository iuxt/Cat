import Combine
import Foundation
import Testing
@testable import GPU
@testable import Kit

@MainActor
struct MonitorHistoryTests {
    @Test func chartDetectsMissingSecondsAcrossWrapAndHonorsExplicitGaps() {
        let history = LineChartData(capacity: 5)
        func append(_ seconds: Double) {
            history.append(DoubleValue(seconds, at: Date(timeIntervalSince1970: seconds)))
        }
        func samples() -> [Double?] { history.snapshot().map { $0?.value } }

        for second in 1...5 { append(Double(second)) }
        #expect(samples() == [1, 2, 3, 4, 5])
        append(7)
        #expect(samples() == [3, 4, 5, nil, 7])
        history.append(nil)
        append(12)
        #expect(samples() == [5, nil, 7, nil, 12])

        history.clear()
        for second in [0.0, 3, 6, 9, 12] { append(second) }
        #expect(samples() == [0, 3, 6, 9, 12])
        append(18)
        #expect(samples() == [6, 9, 12, nil, 18])
    }

    @Test func changingGPUSeparatesLiveAndMinuteCharts() throws {
        let preview = Preview(.GPU)
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        func device(id: String, usage: Int) throws -> GPU_Info {
            let fields: NSDictionary = ["IOClass": "Intel", "PerformanceStatistics": ["Device Utilization %": usage]]
            return try #require(InfoReader.parseDevice(fields, id: id, parentModel: nil, ane: nil, fps: nil))
        }
        let first = try device(id: "a", usage: 20)
        let second = try device(id: "b", usage: 75)
        let initial = GPUSample(devices: [first, second], date: date)
        #expect(initial.selection("automatic")?.id == "b")
        #expect(initial.selection("disconnected")?.id == "b")
        #expect(initial.selection("a")?.id == "a")
        preview.record(initial)
        preview.loadCallback(initial.selection("a"), at: date)
        preview.loadCallback(initial.selection("b"), at: date)
        preview.loadCallback(initial.selection("a"), at: date)
        let next = try device(id: "b", usage: 25)
        let sample = GPUSample(devices: [first, next], date: date.addingTimeInterval(1))
        preview.record(sample)
        preview.loadCallback(sample.selection("automatic"), at: sample.date)
        #expect(preview.summary(hours: 0, at: date)?.primary.points.compactMap { $0?.value } == [0.25])
        #expect(preview.summary(hours: 1, at: date)?.primary.points.compactMap { $0?.value } == [0.50])
        preview.loadCallback(nil, at: date.addingTimeInterval(2))
        #expect(preview.summary(hours: 0, at: date) == nil)
        preview.loadCallback(first, at: date.addingTimeInterval(3))
        #expect(preview.summary(hours: 0, at: date)?.primary.points.compactMap { $0?.value } == [0.2])
    }

    @Test func onlyVisibleDetailsRedrawWhenReadingsOrTheirPreferencesChange() {
        let source = Preview(.GPU)
        var redraws = 0
        let subscription = source.objectWillChange.sink { redraws += 1 }
        defer { subscription.cancel() }

        source.loadCallback(nil, at: .now)
        #expect(redraws == 0)
        source.setVisible(true)
        #expect(redraws == 1)
        NotificationCenter.default.post(name: .popupPreferencesChanged, object: "CPU")
        #expect(redraws == 1)
        NotificationCenter.default.post(name: .popupPreferencesChanged, object: "GPU")
        #expect(redraws == 2)

        let before = redraws
        source.loadCallback(nil, at: .now)
        #expect(redraws == before + 1)
        source.setVisible(false)
        source.loadCallback(nil, at: .now)
        #expect(redraws == before + 1)
    }

    @Test func queuedSamplesCannotCrossAnOffOnCycle() async throws {
        var received: [Int] = []
        let reader = Reader<Int>(.sensors) { sample in
            if let sample { received.append(sample) }
        }
        defer { reader.stop() }
        reader.start()
        reader.callback(1)
        reader.stop()
        reader.start()
        reader.callback(2)
        for _ in 0..<50 where received.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(received == [2])
    }
}
