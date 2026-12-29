import Foundation
import Testing
@testable import Kit
@testable import Sensors

@MainActor
struct MonitorSensorRegressionTests {
    @Test func retainedSettingsPageDoesNotKeepTheSensorsPopupAlive() {
        weak var releasedPopup: PreviewWrapper?
        let page = autoreleasepool {
            let module = Sensors()
            releasedPopup = module.preview
            return module.ensureSettingsWindow()?.content(for: 2)
        }
        #expect(page != nil)
        #expect(releasedPopup == nil)
    }

    @Test func systemTemperatureHonorsLocalizedSymbolsAndUnitOverrides() {
        for identifier in ["hi_IN", "ar_EG", "zh_CN", "en_US@mu=celsius"] {
            #expect(UnitTemperature.systemUnit(for: Locale(identifier: identifier)) == .celsius)
        }
        for identifier in ["en_US", "en_GB@mu=fahrenhe"] {
            #expect(UnitTemperature.systemUnit(for: Locale(identifier: identifier)) == .fahrenheit)
        }
    }

    @Test func miniTemperatureColorUsesCelsiusInBothDisplayUnits() throws {
        let sensor = Sensor(key: "TC0P", name: "CPU", value: 40, group: .CPU, type: .temperature)
        let celsius = try #require(sensor.miniReading(fanValue: .percentage, temperatureUnit: .celsius))
        let fahrenheit = try #require(sensor.miniReading(fanValue: .percentage, temperatureUnit: .fahrenheit))
        #expect(celsius.text == "40°")
        #expect(fahrenheit.text == "104°")
        #expect(celsius.level == 0.4)
        #expect(fahrenheit.level == celsius.level)
    }

    @Test func miniFanColorUsesRatedSpeedEvenWhenDisplayingRPM() throws {
        var fan = Sensor(key: "F0Ac", name: "Fan", value: 2500, group: .sensor, type: .fan, maxSpeed: 5000)
        let rpm = try #require(fan.miniReading(fanValue: .rpm, temperatureUnit: .celsius))
        let percent = try #require(fan.miniReading(fanValue: .percentage, temperatureUnit: .celsius))
        #expect(rpm.text == "2500")
        #expect(percent.text == "50%")
        #expect(percent.level == 0.5)
        #expect(rpm.level == percent.level)

        fan.maxSpeed = nil
        let fallback = try #require(fan.miniReading(fanValue: .percentage, temperatureUnit: .celsius))
        #expect(fallback.text == "2500")
        #expect(fallback.level == nil)
        fan.isAvailable = false
        #expect(fan.miniReading(fanValue: .rpm, temperatureUnit: .celsius) == nil)
    }
}
