import AppKit
import Kit
import SwiftUI

extension ResourceMonitorKind {
    var menuBarTitle: String {
        switch self {
        case .cpu: "Show CPU in menu bar"
        case .gpu: "Show GPU in menu bar"
        case .sensors: "Show sensors in menu bar"
        case .memory: "Show memory in menu bar"
        case .disk: "Show disk in menu bar"
        case .network: "Show network in menu bar"
        }
    }

    static let settingsAbbreviations: [String: Self] = [
        "CPU": .cpu, "GPU": .gpu, "RAM": .memory, "SSD": .disk, "NET": .network
    ]

    // Index the labels once without constructing modules or starting their readers.
    // Match menu and pane titles before individual controls, in display order.
    @MainActor private static let searchLabels: [Self: [(pane: MonitorSettingsPane, text: String)]] =
        Dictionary(uniqueKeysWithValues: allCases.map { kind in
            func labels(_ key: String) -> String { key + "\n" + AppLocalization.localized(key) }
            let panes = MonitorSettingsPane.allCases
            var entries: [(MonitorSettingsPane, String)] = [(.module, "Stats\n" + labels(kind.menuBarTitle))]
            entries += panes.map { ($0, labels($0.titleKey)) }
            entries += panes.map { pane in
                let keys = kind.settingsKeys(for: pane)
                return (pane, keys.flatMap { [$0, Kit.localizedString($0)] }.joined(separator: "\n"))
            }
            return (kind, entries)
        })

    @MainActor func settingsPane(matching search: String) -> MonitorSettingsPane? {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return nil }
        if let kind = Self.settingsAbbreviations[query.uppercased()] {
            return self == kind ? .module : nil
        }
        return Self.searchLabels[self]?.first { $0.text.localizedStandardContains(query) }?.pane
    }

    private func settingsKeys(for pane: MonitorSettingsPane) -> [String] {
        switch pane {
        case .module:
            var keys = ["Top processes", "Processes to show"]
            switch self {
            case .gpu:
                keys += ["Data collection", "GPU to show", "Show GPU type", "GPU utilization", "ANE utilization",
                         "FPS", "Update interval", "Process update interval"]
            case .sensors:
                return ["Data collection", "Update interval", "Sensor to show", "Temperature units", "HID sensors",
                        "Show unknown sensors", "Fan value", "Fans", "Power", "Voltage", "Current", "Energy", "RPM",
                        "Celsius", "Fahrenheit", "Average CPU", "Average GPU", "System Total", "GPU Power", "CPU Power"]
            case .cpu, .memory:
                keys += ["Data collection", "Process update interval"]
                keys += self == .cpu ? ["CPU usage update interval"]
                    : ["RAM", "Memory usage update interval", "Combine processes from the same app"]
            case .disk:
                keys += ["SSD", "Disk monitoring", "Disk to monitor", "Show removable disks", "Capacity update interval",
                         "Disk health", "Read SMART data", "Update interval", "ATA SMART"]
            case .network:
                keys += ["Network Access", "Look up public IP address", "Check Internet connectivity",
                         "Network traffic", "Traffic source", "Network interface", "Measurement base", "Speed units",
                         "Reset data usage", "VPN mode", "Auto-refresh public IP address", "Check method", "Check address",
                         "Check interval", "Widget visibility", "Widget activation threshold"]
            }
            return keys
        case .widgets:
            let chart = ["Show vertical label", "Show background", "Show border", "Gradient fill",
                         "Chart range", "Sample count", "Scaling"]
            switch self {
            case .gpu, .sensors:
                let common = ["Mini widget", "Bar chart widget", "Display mode", "Label", "Value color", "Icon",
                              "Alignment", "Monospaced font", "Static width"]
                return common + (self == .gpu
                    ? chart + ["Line chart widget", "Tachometer widget", "Text widget value"]
                    : ["Stack widget", "Animate icon"])
            case .cpu: return chart + ["Line chart widget", "Line color", "Show CPU usage", "Colorize value"]
            case .memory: return ["Memory percentage", "Show RAM label", "Value color", "Alignment"]
            case .disk: return chart + ["Read/write chart", "Swap reads and writes", "Read color", "Write color"]
            case .network:
                return ["Upload and download speeds", "Display content", "Display mode", "Pictogram", "Icon color",
                        "Icon position", "Show speed", "Value alignment", "Value color", "Show units",
                        "Monochrome accent", "Color of upload", "Color of download"]
            }
        case .popup:
            var keys = ["Open popup", "Keyboard shortcut", "Chart history settings", "Chart history", "Colors"]
            if self != .disk { keys += ["Main chart scaling", "Scale value"] }
            switch self {
            case .gpu: return ["Open popup", "Keyboard shortcut"]
            case .sensors: return ["Open popup", "Keyboard shortcut", "Fan value"]
            case .cpu:
                keys += ["Chart color", "System color", "User color", "Idle color", "Core colors",
                         "Efficiency cores color", "Performance cores color", "Super cores color"]
            case .memory: keys += ["Chart color", "App color", "Wired color", "Compressed color", "Free color"]
            case .disk: keys += ["Used space", "Disks to show"]
            case .network: keys += ["Swap upload and download", "Address display", "Show country code instead of emoji"]
            }
            return keys
        }
    }
}

enum MonitorSettingsPane: Int, CaseIterable {
    case module, widgets, popup

    var titleKey: String {
        switch self {
        case .module: "Module"
        case .widgets: "Widgets"
        case .popup: "Popup"
        }
    }
}

struct ResourceMonitorSettingsView: View {
    let kind: ResourceMonitorKind
    @Binding var pane: MonitorSettingsPane
    var revealRequest = 0
    @State private var showsDetails = false
    @EnvironmentObject private var monitors: ResourceMonitorService
    @Environment(\.isSettingsPageActive) private var isActive

    private var isEnabled: Binding<Bool> {
        Binding(get: { monitors.isEnabled(kind) }, set: { monitors.setEnabled($0, for: kind) })
    }

    var body: some View {
        // Hidden pages must detach shortcut recorders and stop updating thumbnails.
        if isActive {
            let module = monitors.module(for: kind)
            SettingsSection(footer: isEnabled.wrappedValue
                ? "Click an icon for details. Hold ⌘ and drag an icon to move it."
                : "Monitoring is off. Sampling has stopped. Your settings will be kept when you turn it back on."
            ) {
                SettingsRow {
                    menuBarPreview
                    Text(appLocalized: kind.menuBarTitle).accessibilityHidden(true)
                    Spacer(minLength: 8)
                    if module != nil {
                        Toggle(isOn: $showsDetails) {
                            Label(Kit.localizedString("Details"), systemImage: showsDetails ? "chevron.up" : "chevron.down")
                        }
                        .toggleStyle(.button)
                        .controlSize(.small)
                    }
                    Toggle(AppLocalization.localized(kind.menuBarTitle), isOn: isEnabled)
                        .labelsHidden()
                }
                if let module {
                    if showsDetails {
                        detailedPreview(module)
                    } else {
                        ResourceMonitorPreview(kind: kind, module: module)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 18)
                    }
                }
            }
            if let module {
                panePicker
                if let controls = module.settingsView(for: pane.rawValue) {
                    MonitorNativeControls(controls: controls)
                        .id(ObjectIdentifier(controls))
                        .frame(maxWidth: .infinity)
                } else {
                    Text(appLocalized: "Unavailable").foregroundStyle(.secondary)
                }
            } else if isEnabled.wrappedValue {
                SettingsEmptyState(title: "Unavailable", symbol: kind.symbol)
            }
            HStack {
                Spacer()
                Link("Stats · MIT", destination: URL(string: "https://github.com/exelban/stats")!)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func detailedPreview(_ module: any ResourceMonitorModule) -> some View {
        MonitorNativeControls(controls: module.previewView)
            .id(ObjectIdentifier(module))
            .padding(12)
            .onAppear { module.setPreviewVisible(true) }
            .onDisappear {
                module.setPreviewVisible(false)
                showsDetails = false
            }
            // Searching again can target the same pane, so a pane change alone
            // cannot reliably signal that the controls should come into view.
            .onChange(of: revealRequest) { showsDetails = false }
            .onReceive(monitors.$requestedSettings) { destination in
                if destination == kind { showsDetails = false }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { event in
                guard event.object as? NSWindow === module.previewView.window else { return }
                module.setPreviewVisible(false)
                showsDetails = false
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didMiniaturizeNotification)) { event in
                if event.object as? NSWindow === module.previewView.window { module.setPreviewVisible(false) }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didDeminiaturizeNotification)) { event in
                if event.object as? NSWindow === module.previewView.window { module.setPreviewVisible(true) }
            }
    }

    private var panePicker: some View {
        Picker(AppLocalization.localized("Monitor settings"), selection: $pane) {
            ForEach(MonitorSettingsPane.allCases, id: \.self) { item in
                Text(appLocalized: item.titleKey).tag(item)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(maxWidth: 342)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var menuBarPreview: some View {
        Group {
            if monitors.module(for: kind) != nil {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    if let image = monitors.chartPreview(for: kind) {
                        Image(nsImage: image)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFit()
                            .frame(width: min(160, image.size.width), height: image.size.height)
                    } else {
                        Image(systemName: kind.symbol).foregroundStyle(.secondary)
                    }
                }
            } else {
                Image(systemName: kind.symbol).foregroundStyle(.secondary)
            }
        }
        .frame(minWidth: 40, minHeight: 22)
        .accessibilityHidden(true)
    }
}

/// Cat supplies the scroll view. Each Stats pane keeps its controls and targets
/// across visits, and its intrinsic height changes as dependent rows appear.
private struct MonitorNativeControls: NSViewRepresentable {
    let controls: NSView

    func makeNSView(context: Context) -> NSView { controls }

    func updateNSView(_ nsView: NSView, context: Context) {}

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSView, context: Context) -> CGSize? {
        let fitting = nsView.fittingSize
        return CGSize(width: proposal.width ?? fitting.width, height: fitting.height)
    }
}
