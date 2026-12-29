import SwiftUI
import Testing
@testable import CPU
@testable import Kit

@MainActor
struct MenuBarStyleTests {
    @Test func cpuBarsUseHardwareIDsAndPreserveMissingGroups() {
        let bars = CPUBarDisplay(cores: [
            core_s(id: 2, type: .super), core_s(id: 0, type: .efficiency), core_s(id: 1, type: .efficiency)
        ])
        var load = CPU_Load()
        load.totalUsage = 0.4
        load.usagePerCore = [0, 0.5, 0.7, 0.4]
        load.usageECores = 0.25
        load.usageSCores = 0.7
        let colors: [coreType: Color] = [.efficiency: .teal, .super: .orange]
        let parts = [ColorValue(0.1, color: .red), ColorValue(0.3, color: .blue)]
        func columns(_ mode: CPUBarMode) -> [[ColorValue]] {
            bars.columns(for: load, mode: mode, colors: colors, split: parts)
        }
        #expect(columns(.cores) == [[ColorValue(0, color: .teal)], [ColorValue(0.5, color: .teal)],
                                    [ColorValue(0.7, color: .orange)], [ColorValue(0.4)]])
        #expect(columns(.clusters) == [[ColorValue(0.25, color: .teal)], [ColorValue(0.7, color: .orange)]])
        #expect(columns(.total) == [[ColorValue(0.4)]])
        #expect(columns(.split) == [parts])
        load.usageECores = nil
        load.usageSCores = nil
        #expect(columns(.clusters) == columns(.total))
    }

    @Test func recoloringAnUnchangedSampleRefreshesTheWidget() {
        let chart = BarChart(title: UUID().uuidString, config: [:])
        chart.setValue([[ColorValue(0.5, color: .indigo)]])
        chart.setValue([[ColorValue(0.5)]])
        #expect(chart.columns.first?.first?.color == nil)
        let ring = RingChart(title: UUID().uuidString, config: [:])
        ring.setValue([ColorValue(0), ColorValue(.nan), ColorValue(-1)])
        #expect(ring.segments == [ColorValue(0)])
        ring.setValue([])
        #expect(ring.segments.isEmpty)
    }

    @Test func stylePreviewsUseNaturalMenuWidths() {
        let bars = BarChart(title: UUID().uuidString, config: [:])
        for (count, width) in [(1, 11), (2, 22), (8, 40), (10, 50), (16, 76), (24, 84), (64, 118)] {
            bars.setValue(Array(repeating: [ColorValue(0.45)], count: count))
            let size = NSHostingView(rootView: WidgetContent(model: bars)).fittingSize
            #expect(size.width == CGFloat(width))
            #expect(size.height == Constants.Widget.chartHeight)
        }
        let ring = RingChart(title: UUID().uuidString, config: [:])
        ring.setValue([ColorValue(0.5, color: .red), ColorValue(0.3, color: .blue)])
        let size = NSHostingView(rootView: WidgetContent(model: ring)).fittingSize
        #expect(size.height == Constants.Widget.chartHeight && size.width == size.height)
    }

    @Test func diskSpeedDistinguishesMissingRatesFromIdle() {
        let missing = SpeedWidget.Reading(nil, base: .byte, unit: NetworkSpeedUnitAuto)
        let idle = SpeedWidget.Reading(0, base: .byte, unit: NetworkSpeedUnitAuto)
        #expect(missing.text(showUnits: true) == "—")
        #expect(missing.text(showUnits: false) == "—")
        #expect(idle.text(showUnits: true) != missing.text(showUnits: true))
    }
}
