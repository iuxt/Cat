//
//  Stack.swift
//  Kit
//
//  Created by Serhiy Mytrovtsiy on 17/06/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import SwiftUI

public struct Stack_t: KeyValue_p, Equatable {
    public var key: String
    public var value: String
    public var label: String?

    var index: Int {
        get { Store.shared.int(key: "stack_\(self.key)_index", defaultValue: -1) }
        set { Store.shared.set(key: "stack_\(self.key)_index", value: newValue) }
    }

    public init(key: String, value: String, label: String? = nil) {
        self.key = key
        self.value = value
        self.label = label
    }
}

public class StackWidget: WidgetWrapper {
    private var values: [Stack_t] = []
    private var fitToContent: Bool { config["Fit to content"] as? Bool ?? false }
    private var mode: StackMode { StackMode(rawValue: choice("mode", StackMode.auto.rawValue)) ?? .auto }

    public init(title: String, config: NSDictionary) {
        super.init(.stack, title: title, config: config)
    }

    public func setValues(_ values: [Stack_t]) {
        let sorted = values.map { ($0, $0.index) }.sorted { $0.1 < $1.1 }.map { $0.0 }
        guard self.values != sorted else { return }
        self.values = sorted
        redraw()
    }

    func move(from offsets: IndexSet, to destination: Int) {
        values.move(fromOffsets: offsets, toOffset: destination)
        for index in values.indices { values[index].index = index }
        redraw()
    }

    override func display() -> AnyView {
        guard !values.isEmpty else { return AnyView(Image(systemName: "nosign")) }
        let rows = mode == .oneRow ? 1 : 2
        let columns = Array(stride(from: 0, to: values.count, by: rows))
        return AnyView(HStack(spacing: 2) {
            ForEach(columns, id: \.self) { index in
                let group = Array(self.values.dropFirst(index).prefix(rows))
                SensorColumn(values: group, stacked: group.count == 2 || self.mode == .twoRows,
                             fixed: self.flag("size"), fit: self.fitToContent, mono: self.flag("monospacedFont"),
                             alignment: self.alignment)
                    .id(group.map(\.key))
            }
        }.padding(.horizontal, 2))
    }

    override func controls() -> AnyView {
        AnyView(VStack(spacing: 12) {
            MonitorSection("Stack widget", footer: localizedString("Choose sensors in the Module tab. Drag rows to reorder.")) {
                MonitorPicker("Display mode", items: SensorsWidgetMode, selection: selection("mode", StackMode.auto.rawValue))
                MonitorToggle("Monospaced font", isOn: toggle("monospacedFont"))
                MonitorPicker("Alignment", items: Alignments, selection: selection("alignment", "left"))
                if !fitToContent { MonitorToggle("Static width", isOn: toggle("size")) }
            }
            if !values.isEmpty {
                List {
                    ForEach(values, id: \.key) { item in
                        HStack {
                            Image(systemName: "line.3.horizontal").foregroundStyle(.secondary)
                            Text(item.label ?? item.key)
                            Spacer()
                            Text(item.value).monospacedDigit()
                        }
                    }
                    .onMove(perform: move)
                }
                .listStyle(.bordered)
                .frame(height: min(220, 16 + 30 * CGFloat(values.count)))
            }
        })
    }
}

private struct SensorColumn: View {
    let values: [Stack_t]
    let stacked: Bool
    let fixed: Bool
    let fit: Bool
    let mono: Bool
    let alignment: HorizontalAlignment
    @State private var peak: CGFloat = 0

    var body: some View {
        VStack(alignment: alignment, spacing: 0) {
            ForEach(values, id: \.key) { item in
                Text(item.value)
                    .font(.system(size: stacked ? 9 : 12, design: mono ? .monospaced : .default))
                    .frame(height: stacked ? 9 : 18)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { if !fit { peak = max($0, peak) } }
        .frame(minWidth: fit ? 0 : max(peak, fixed ? 30 : 20), alignment: Alignment(horizontal: alignment, vertical: .center))
        .padding(.horizontal, 1)
    }
}
