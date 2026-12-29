import Foundation
import Testing
@testable import Kit

@MainActor
struct MonitorChartStorageTests {
    private func date(_ minute: Int) -> Date {
        Date(timeIntervalSince1970: Double(minute * 60))
    }

    @Test func minuteColumnsHandleChangingSensorsAndPreserveSnapshots() {
        let history = PreviewMinutes()
        history.append(["cpu": 1, "fan": 6], at: date(0))
        history.append(["fan": 2, "cpu": 3], at: date(1))
        let earlier = history.snapshot(hours: 1, minute: 1)
        history.append(["cpu": 5, "fan": .nan, "gpu": 9], at: date(1))
        history.append(["gpu": 10, "cpu": .infinity], at: date(2))
        let latest = history.snapshot(hours: 1, minute: 2)
        #expect(earlier.points("cpu").compactMap { $0?.value } == [1, 3])
        #expect(earlier.points("gpu").allSatisfy { $0 == nil })
        #expect(latest.points("cpu").suffix(3).map { $0?.value } == [1, 4, nil])
        #expect(latest.points("fan").suffix(3).map { $0?.value } == [6, 2, nil])
        #expect(latest.points("gpu").suffix(3).map { $0?.value } == [nil, 9, 10])
    }

    @Test func minuteHistoryEvictsOldRowsAcrossWrapAndClockChanges() {
        let history = PreviewMinutes()
        for minute in 0...1440 {
            history.append(["x": Double(minute)], at: date(minute))
        }
        let day = history.snapshot(hours: 24, minute: 1440).points("x")
        #expect(day.compactMap { $0?.value } == (1...1440).map(Double.init))
        #expect(history.snapshot(hours: 1, minute: 0).points("x").allSatisfy { $0 == nil })

        history.append(["x": 1], at: date(1439))
        let rewind = history.snapshot(hours: 1, minute: 1440).points("x")
        #expect(rewind.suffix(2).map { $0?.value } == [720, nil])
        history.append(["x": 4], at: date(3000))
        #expect(history.snapshot(hours: 24, minute: 1440).points("x").allSatisfy { $0 == nil })
    }

    @Test func chartPadsPartialDataAndPreservesOrderThroughResizeAndGaps() {
        let chart = LineChartData(capacity: 5)
        func point(_ second: Double) -> DoubleValue {
            DoubleValue(second, at: Date(timeIntervalSince1970: second))
        }
        func values() -> [Double?] { chart.snapshot().map { $0?.value } }
        #expect(chart.capacity == 5)
        #expect(values() == [nil, nil, nil, nil, nil])
        for t in [0.0, 3, 6] { chart.append(point(t)) }
        #expect(values() == [nil, nil, 0, 3, 6])
        chart.resize(4)
        chart.append(point(12))
        #expect(values() == [3, 6, nil, 12])
        chart.resize(6)
        chart.append(point(15))
        #expect(values() == [nil, 3, 6, nil, 12, 15])
        chart.clear()
        #expect(chart.capacity == 6)
        #expect(values().allSatisfy { $0 == nil })

        chart.setPoints([point(1), point(2), point(3), point(4)])
        chart.append(point(6))
        #expect(values() == [3, 4, nil, 6])
        chart.setPoints([])
        chart.append(point(9))
        #expect(values().isEmpty)
    }
}
