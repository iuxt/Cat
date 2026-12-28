import Foundation
import Testing
@testable import GPU
@testable import Kit
@testable import Sensors

struct MonitorReadingTests {
    @Test func smcDistinguishesZeroFromMissingAndDecodesSignedFixedPoint() {
        func read(_ type: String, _ bytes: [UInt8]) -> Double? {
            var value = SMCVal_t("TEST")
            value.dataType = type
            value.dataSize = UInt32(bytes.count)
            value.bytes = bytes
            return SMC.decode(value)
        }
        #expect(read("fpe2", [0, 0]) == 0)
        #expect(read("fpe2", [0x13, 0x89]) == 1250.25)
        #expect(read("sp78", [0xfe, 0x80]) == -1.5)
        #expect(read("sp78", [0x2a, 0x40]) == 42.25)
        #expect(read("fp2e", [0x80, 0]) == 2)
        #expect(read("ui32", [0, 0, 1, 0]) == 256)
        #expect(read("flt ", [0, 0, 0x80, 0x3f]) == 1)
        #expect(read("flt ", [0, 0, 0x80, 0x7f]) == nil)
        #expect(read("sp78", [0x2a]) == nil)
        #expect(read("bad!", [0, 0]) == nil)
    }

    @Test func energyUsesJoulesAndOnlyIntegratesSampledIntervals() {
        #expect(1000.0.joules("mJ") == 1)
        #expect(1_000_000.0.joules("µJ") == 1)
        #expect(1_000_000_000.0.joules("nJ") == 1)
        #expect(0.0.joules("W") == nil)
        #expect(Double.nan.joules("mJ") == nil)
        var energy = SystemEnergy()
        energy.update(watts: 20, time: 0)
        energy.update(watts: 40, time: 60)
        #expect(energy.wattHours == 0.5)
        #expect(energy.average == 30)
        energy.pause()
        energy.update(watts: 60, time: 600)
        energy.update(watts: 60, time: 660)
        #expect(energy.wattHours == 1.5)
        #expect(energy.average == 45)
        energy.update(watts: nil, time: 700)
        energy.update(watts: 10, time: 800)
        #expect(energy.wattHours == 1.5)
    }

    @Test func fanSpeedRequiresAValidMaximumForPercentages() {
        var fan = Sensor(key: "F0Ac", name: "Fan", group: .system, type: .fan)
        #expect(fan.speedPercentage == nil)
        fan.maxSpeed = 5000
        #expect(fan.speedPercentage == 0)
        fan.value = 2500
        #expect(fan.previewValue == 50)
        #expect(fan.formattedPopupValue == "2500 RPM")
        fan.value = 5010
        #expect(fan.speedPercentage == 100)
    }

    @Test func gpuParserKeepsHardwareUnitsAndOmitsMissingReadings() throws {
        let properties: NSMutableDictionary = [
            "IOClass": "AGXAccelerator", "model": "Apple GPU", "gpu-core-count": 16,
            "PerformanceStatistics": ["Device Utilization %": 29, "Renderer Utilization %": 110,
                                      "Tiler Utilization %": -1, "In use system memory": 1048576]
        ]
        func parse() -> GPU_Info? {
            InfoReader.parseDevice(properties, id: "test", parentModel: nil, ane: 0.5, fps: 120)
        }
        let gpu = try #require(parse())
        #expect(gpu.utilization == 0.29)
        #expect(gpu.renderUtilization == 1)
        #expect(gpu.tilerUtilization == nil)
        #expect(gpu.memory == 1048576)
        #expect(gpu.cores == 16)
        #expect(gpu.formatted("$usage $ane $fps") == "29% 50% 120")
        #expect(gpu.formatted("显卡 $usage $usageExtra $usage") == "显卡 29% $usageExtra 29%")
        properties["AGCInfo"] = ["poweredOffByAGC": 1]
        #expect(parse() == nil)
        properties.removeObject(forKey: "AGCInfo")
        properties["IOClass"] = "AMDRadeon"
        properties["Removable"] = true
        properties["PerformanceStatistics"] = ["GPU Activity(%)": 0]
        let external = try #require(parse())
        #expect(external.type == "e" && external.utilization == 0)
        #expect(external.aneUtilization == nil && external.fps == nil && external.memory == nil)
        properties["PerformanceStatistics"] = ["Device Utilization %": Double.nan]
        #expect(parse() == nil)
    }

    @Test func gpuTimeUsesDeltasAndRejectsResets() throws {
        var usage = ProcessReader.Usage()
        func client(_ time: UInt64) -> ProcessReader.Client {
            ProcessReader.Client(pid: 100, name: "test", gpuTime: time, queues: 1)
        }
        #expect(usage.sample([1: client(10)], at: 1_000_000_000, interval: 1) == nil)
        let delta = usage.sample([1: client(500_000_010)], at: 3_000_000_000, interval: 1)
        let samples = try #require(delta)
        #expect(samples.map(\.usage) == [25])
        #expect(usage.sample([1: client(5)], at: 4_000_000_000, interval: 1)?.isEmpty == true)
        #expect(usage.sample([1: client(10)], at: 60_000_000_000, interval: 1) == nil)
    }

    @Test func chartUsesOneScaleForSamplesAboveAndBelowOneHundred() {
        for (value, expected) in [(0.6, 50.0), (1.2, 100.0)] {
            let height = scaleValue(scale: .none, value: value, maxValue: 1.2, zeroValue: 0, maxHeight: 100, limit: 1)
            #expect(abs(Double(height) - expected) < 1e-9)
        }
    }
}
