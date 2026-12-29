import Testing
@testable import Kit
@testable import Sensors

@MainActor
struct MonitorSensorHistoryTests {
    @Test func fastestFanUsesIndependentRPMAndPercentageMaxima() throws {
        let left = Sensor(key: "F0Ac", name: "Left", value: 3000, group: .sensor, type: .fan, maxSpeed: 6000)
        let right = Sensor(key: "F1Ac", name: "Right", value: 2800, group: .sensor, type: .fan, maxSpeed: 4000)
        let fastest = try #require(SensorsReader.fastestFan([left, right]))
        #expect(fastest.value == 3000)
        #expect(fastest.speedPercentage == 70)
        #expect(SensorsReader.fastestFan([left, fastest]) == nil)

        let preview = Preview(.sensors)
        preview.usageCallback([left, right, fastest])
        for (unit, label, sample) in [(FanValue.rpm, "3000 RPM", 30.0), (.percentage, "70%", 0.7)] {
            let summary = try #require(preview.summary(history: nil, selectedKey: fastest.key, fanValue: unit))
            guard case let .sensors(rows) = summary.reading else {
                Issue.record("Expected sensor summary")
                return
            }
            #expect(rows.first?.value == label)
            #expect(summary.primary.points.compactMap { $0 }.last?.value == sample)
        }
    }

    @Test func missingFanLimitKeepsRPMOutOfPercentageHistory() throws {
        let preview = Preview(.sensors)
        var fan = Sensor(key: "F0Ac", name: "Left", value: 2400, group: .sensor, type: .fan, maxSpeed: 6000)
        preview.usageCallback([fan])
        fan.maxSpeed = nil
        fan.value = 3000
        preview.usageCallback([fan])
        let fallback = try #require(preview.summary(history: nil, selectedKey: fan.key, fanValue: .percentage))
        #expect(fallback.primary.points.compactMap { $0?.value } == [24, 30])
        fan.maxSpeed = 6000
        preview.usageCallback([fan])
        let restored = try #require(preview.summary(history: nil, selectedKey: fan.key, fanValue: .percentage))
        #expect(restored.primary.points.compactMap { $0?.value } == [0.5])
        let rpm = try #require(preview.summary(history: nil, selectedKey: fan.key, fanValue: .rpm))
        #expect(rpm.primary.points.compactMap { $0?.value } == [24, 30, 30])
    }

    @Test func unavailableSensorDoesNotSilentlySwitchToAnotherReading() {
        let preview = Preview(.sensors)
        #expect(preview.summary(history: nil) != nil)
        preview.usageCallback([])
        #expect(preview.summary(history: nil) == nil)
        let power = Sensor(key: "PSTR", name: "System Total", value: 20, group: .sensor, type: .power)
        var fan = Sensor(key: "F0Ac", name: "Left", value: 2472, group: .sensor, type: .fan)
        preview.usageCallback([power, fan])
        let summary = preview.summary(history: nil, selectedKey: fan.key, fanValue: .percentage)
        if case let .sensors(rows) = summary?.reading {
            #expect(rows.first?.value == "2472 RPM")
        } else {
            Issue.record("A fan with no maximum should fall back to its RPM reading")
        }
        fan.isAvailable = false
        preview.usageCallback([power, fan])
        #expect(preview.summary(history: nil, selectedKey: fan.key, fanValue: .rpm) == nil)
        preview.usageCallback([power])
        #expect(preview.summary(history: nil, selectedKey: fan.key, fanValue: .rpm) == nil)
    }
}
