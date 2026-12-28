import AppKit
import Combine
import CPU
import Disk
import GPU
import Kit
import Net
import RAM
import Sensors

/// Names are the module identifiers in Stats' config.plist and popup notifications.
nonisolated enum ResourceMonitorKind: String, CaseIterable, Identifiable, Sendable {
    case cpu = "CPU", memory = "RAM", network = "Network", disk = "Disk"
    case gpu = "GPU", sensors = "Sensors"

    static let sidebarOrder: [Self] = [.cpu, .gpu, .memory, .disk, .network, .sensors]

    // Match Stats' opt-in defaults without changing existing Cat installations.
    func isEnabled(in defaults: UserDefaults) -> Bool {
        defaults.object(forKey: preferenceKey) as? Bool ?? (self != .gpu && self != .sensors)
    }

    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .cpu: "cpu"
        case .gpu: "tv"
        case .sensors: "fanblades.fill"
        case .memory: "memorychip"
        case .disk: "internaldrive"
        case .network: "network"
        }
    }
    var preferenceKey: String { "resourceMonitor.\(rawValue).enabled" }

    @MainActor
    func makeModule() -> any ResourceMonitorModule {
        switch self {
        case .cpu: CPU()
        case .gpu: GPU()
        case .sensors: Sensors()
        case .memory: RAM()
        case .disk: Disk()
        case .network: Network()
        }
    }
}

@MainActor
protocol ResourceMonitorModule: AnyObject {
    var previewView: NSView { get }
    func setPreviewVisible(_ visible: Bool)
    func enable()
    func disable()
    func terminate()
    var chartPreview: NSImage? { get }
    func settingsView(for index: Int) -> NSView?
    func configureNetwork(publicIP: Bool, connectivity: Bool)
}

extension Kit.Module: ResourceMonitorModule {
    var previewView: NSView { preview }
    var chartPreview: NSImage? {
        guard let chart = menuBar.activeWidgets.first?.item, !chart.bounds.isEmpty,
              let bitmap = chart.bitmapImageRepForCachingDisplay(in: chart.bounds) else { return nil }
        chart.cacheDisplay(in: chart.bounds, to: bitmap)
        let image = NSImage(size: chart.bounds.size)
        image.addRepresentation(bitmap)
        return image
    }
    func settingsView(for index: Int) -> NSView? {
        ensureSettingsWindow()?.content(for: index)
    }

    func configureNetwork(publicIP: Bool, connectivity: Bool) {
        (self as? Network)?.setNetworkOptions(publicIP: publicIP, connectivity: connectivity)
    }
}

/// Owns the independent status items for the lifetime of Cat, including when
/// the user hides Cat's file tools menu or closes the settings window.
@MainActor
final class ResourceMonitorService: ObservableObject {
    private static let publicIPKey = "resourceMonitor.publicIP"
    private static let connectivityKey = "resourceMonitor.connectivity"
    // An imported settings file must never silently opt a Mac into external requests.
    static let backupKeys = ResourceMonitorKind.allCases.map(\.preferenceKey)

    private let defaults: UserDefaults
    private let center: NotificationCenter
    private let makeModule: @MainActor (ResourceMonitorKind) -> any ResourceMonitorModule
    @Published private var modules: [ResourceMonitorKind: any ResourceMonitorModule] = [:]
    private var settingsRequests: AnyCancellable?
    @Published private var enabledKinds: Set<ResourceMonitorKind>
    @Published var requestedSettings: ResourceMonitorKind?
    private(set) var monitorWindow: ResourceMonitorWindow?

    @Published var publicIPEnabled: Bool {
        didSet {
            defaults.set(publicIPEnabled, forKey: Self.publicIPKey)
            applyNetworkOptions()
        }
    }
    @Published var connectivityEnabled: Bool {
        didSet {
            defaults.set(connectivityEnabled, forKey: Self.connectivityKey)
            applyNetworkOptions()
        }
    }

    init(defaults: UserDefaults = .group, center: NotificationCenter = .default,
         makeModule: @escaping @MainActor (ResourceMonitorKind) -> any ResourceMonitorModule = { $0.makeModule() }) {
        self.defaults = defaults
        self.center = center
        self.makeModule = makeModule
        enabledKinds = Set(ResourceMonitorKind.allCases.filter { $0.isEnabled(in: defaults) })
        publicIPEnabled = defaults.bool(forKey: Self.publicIPKey)
        connectivityEnabled = defaults.bool(forKey: Self.connectivityKey)
    }

    func start() {
        guard settingsRequests == nil else { return }
        settingsRequests = center.publisher(for: .toggleSettings)
            .compactMap { ($0.userInfo?["module"] as? String).flatMap(ResourceMonitorKind.init(rawValue:)) }
            .sink { [weak self] kind in
                // Stats posts synchronously from the popup's AppKit button action.
                MainActor.assumeIsolated {
                    guard let self, self.isEnabled(kind) else { return }
                    self.openModule(kind)
                }
            }
        // macOS normally inserts new items to the left of the previous one.
        for kind in ResourceMonitorKind.allCases.reversed() where isEnabled(kind) { enable(kind) }
    }

    func stop() {
        settingsRequests = nil
        requestedSettings = nil
        monitorWindow?.close()
        monitorWindow = nil
        for module in modules.values { module.terminate() }
        modules.removeAll()
    }

    func isEnabled(_ kind: ResourceMonitorKind) -> Bool { enabledKinds.contains(kind) }

    func setEnabled(_ enabled: Bool, for kind: ResourceMonitorKind) {
        guard enabled != isEnabled(kind) else { return }
        defaults.set(enabled, forKey: kind.preferenceKey)
        if enabled {
            enabledKinds.insert(kind)
            if settingsRequests != nil { enable(kind) }
        } else {
            enabledKinds.remove(kind)
            if requestedSettings == kind { requestedSettings = nil }
            modules[kind]?.disable()
        }
        monitorWindow?.updateEnabledState(for: kind)
    }

    private func enable(_ kind: ResourceMonitorKind) {
        let module = modules[kind] ?? makeModule(kind)
        modules[kind] = module
        if kind == .network {
            if let network = module as? Network {
                network.publicIPChanged = { [weak self] enabled in self?.publicIPEnabled = enabled }
                network.connectivityChanged = { [weak self] enabled in self?.connectivityEnabled = enabled }
            }
            applyNetworkOptions()
        }
        module.enable()
    }

    private func applyNetworkOptions() {
        guard isEnabled(.network) else { return }
        modules[.network]?.configureNetwork(publicIP: publicIPEnabled, connectivity: connectivityEnabled)
    }

    func chartPreview(for kind: ResourceMonitorKind) -> NSImage? {
        isEnabled(kind) ? modules[kind]?.chartPreview : nil
    }

    func openModule(_ kind: ResourceMonitorKind) {
        guard isEnabled(kind), modules[kind] != nil else { return }
        let window = monitorWindow ?? ResourceMonitorWindow(monitors: self)
        monitorWindow = window
        window.open(kind)
    }

    // The settings scene can be closed or still mounting when the gear is clicked.
    func requestSettings(for kind: ResourceMonitorKind) {
        guard module(for: kind) != nil else { return }
        requestedSettings = kind
        center.post(name: .openSettingsRequested, object: nil)
    }

    func module(for kind: ResourceMonitorKind) -> (any ResourceMonitorModule)? {
        isEnabled(kind) ? modules[kind] : nil
    }

    func reloadConfiguration() {
        for kind in ResourceMonitorKind.allCases.reversed() {
            setEnabled(kind.isEnabled(in: defaults), for: kind)
        }
    }

    func resetConfiguration(resetModulePreferences: () -> Void = { Kit.Store.shared.resetPreferences() }) {
        // Stats reads per-module options, including the connectivity host, at construction.
        let running = settingsRequests != nil
        stop()
        resetModulePreferences()
        publicIPEnabled = false
        connectivityEnabled = false
        reloadConfiguration()
        if running { start() }
    }
}
