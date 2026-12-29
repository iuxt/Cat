//
//  MonitorPreferences.swift
//  Kit
//

import SwiftUI

public extension Notification.Name {
    static let popupPreferencesChanged = Notification.Name("Cat.Monitor.popupPreferencesChanged")
}

/// Observe changes from the controls of just this module. A periodic reader
/// writing traffic totals to the same store must not rebuild the settings page.
@Observable public final class MonitorPreferences {
    private let module: String
    private let store: Store
    private let popup: Bool
    private var revision = 0

    public init(_ module: ModuleType, popup: Bool = false, store: Store = .shared) {
        self.module = module.stringValue
        self.popup = popup
        self.store = store
    }

    private func binding<Value>(get: @escaping () -> Value, set: @escaping (Value) -> Void,
                                onChange: ((Value) -> Void)?) -> Binding<Value> {
        Binding(get: {
            _ = self.revision
            return get()
        }, set: { value in
            set(value)
            self.revision &+= 1
            onChange?(value)
            if self.popup {
                NotificationCenter.default.post(name: .popupPreferencesChanged, object: self.module)
            }
        })
    }

    public func bool(_ key: String, default value: Bool = false, onChange: ((Bool) -> Void)? = nil) -> Binding<Bool> {
        bool(fullKey: "\(module)_\(key)", default: value, onChange: onChange)
    }

    public func bool(fullKey key: String, default value: Bool, onChange: ((Bool) -> Void)? = nil) -> Binding<Bool> {
        binding(get: { self.store.bool(key: key, defaultValue: value) },
                set: { self.store.set(key: key, value: $0) }, onChange: onChange)
    }

    public func int(_ key: String, default value: Int, onChange: ((Int) -> Void)? = nil) -> Binding<Int> {
        let key = "\(module)_\(key)"
        return binding(get: { self.store.int(key: key, defaultValue: value) },
                       set: { self.store.set(key: key, value: $0) }, onChange: onChange)
    }

    public func string(_ key: String, default value: String, onChange: ((String) -> Void)? = nil) -> Binding<String> {
        string(fullKey: "\(module)_\(key)", default: value, onChange: onChange)
    }

    public func string(fullKey key: String, default value: String, onChange: ((String) -> Void)? = nil) -> Binding<String> {
        binding(get: { self.store.string(key: key, defaultValue: value) },
                set: { self.store.set(key: key, value: $0) }, onChange: onChange)
    }
}

public extension MonitorPreferences {
    @MainActor func processCount(_ count: Binding<Int>) -> some View {
        let options = NumbersOfProcesses.map { number in
            KeyValue_t(key: String(number), value: number == 0 ? "Do not show" : localizedString("%0 processes", String(number)))
        }
        return MonitorPicker("Processes to show", items: options, selection: count)
    }

    @MainActor func processes(summary: String, interval: @escaping (Int) -> Void, countChanged: @escaping () -> Void,
                              combine: Binding<Bool>? = nil) -> some View {
        let count = int("processes", default: 8) { _ in countChanged() }
        let footer = count.wrappedValue == 0
            ? localizedString("The process list is hidden in the popup.")
            : localizedString(summary, String(count.wrappedValue))
        return MonitorSection("Top processes", footer: footer) {
            MonitorPicker("Process update interval", items: ReaderUpdateIntervals,
                          selection: int("updateTopInterval", default: 1, onChange: interval))
            processCount(count)
            if let combine {
                MonitorToggle("Combine processes from the same app", isOn: combine)
            }
        }
    }

    @MainActor func color(_ title: String, _ key: String, _ fallback: SColor, items: [SColor] = SColor.allColors) -> some View {
        MonitorColorPicker(title, items: items, selection: string(key, default: fallback.key))
    }

    @MainActor func lineChartSettings() -> some View {
        let scale = string("lineChartScale", default: Scale.none.key)
        let fixed = int("lineChartFixedScale", default: 100)
        return MonitorSection("Chart history settings") {
            MonitorPicker("Chart history", items: LineChartHistory, selection: int("lineChartHistory", default: 180))
            color("Chart color", "chartColor", .systemAccent)
            MonitorPicker("Main chart scaling", items: Scale.allCases, selection: scale)
            if scale.wrappedValue == Scale.fixed.key {
                MonitorRow("Scale value") {
                    Slider(value: Binding(get: { Double(fixed.wrappedValue) }, set: { fixed.wrappedValue = Int($0.rounded()) }),
                           in: 1...100, step: 1)
                        .accessibilityLabel(localizedString("Scale value"))
                        .frame(width: 160)
                    Text("\(fixed.wrappedValue) %").monospacedDigit().frame(width: 50, alignment: .trailing)
                }
            }
        }
    }
}
