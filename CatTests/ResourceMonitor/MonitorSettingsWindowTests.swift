import CPU
import Sensors
import SwiftUI
import Synchronization
import Testing
@testable import Kit

@MainActor
struct MonitorSettingsWindowTests {
    private final class ModuleControls: Settings_v {
        var loads: [widget_t] = []
        var widgetLoads: [widget_t] = []
        var popupLoads = 0

        func moduleSettings(for type: widget_t) -> AnyView {
            loads.append(type)
            return AnyView(Text("Module"))
        }

        func widgetSettings(for type: widget_t) -> AnyView? {
            widgetLoads.append(type)
            return AnyView(Text("Widget"))
        }

        func popupSettings() -> AnyView? {
            popupLoads += 1
            return nil
        }
    }

    private func measure(_ content: AnyView?) throws -> CGSize {
        let page = try #require(content)
        let host = NSHostingView(rootView: page.frame(width: 540))
        return host.fittingSize
    }

    @Test func settingsLoadOnlyTheRequestedPane() throws {
        let menu = MenuBar(config: module_c(module: .sensors, bundle: Bundle(for: Sensors.self)))
        let module = ModuleControls()
        let window = Kit.Window(menuBar: menu, moduleSettings: module, popupSettings: PreviewWrapper(.sensors))

        #expect(window.content(for: -1) == nil)
        #expect(window.content(for: 3) == nil)
        #expect(module.loads.isEmpty && module.widgetLoads.isEmpty && module.popupLoads == 0)

        #expect(try measure(window.content(for: 0)).height > 0)
        #expect(module.loads == [menu.selected.type])
        #expect(module.widgetLoads.isEmpty && module.popupLoads == 0)

        #expect(try measure(window.content(for: 1)).height > 0)
        #expect(module.widgetLoads.contains(menu.selected.type))
        #expect(module.popupLoads == 0)
    }

    @Test func popupShowsTheShortcutEvenWithoutOtherOptions() throws {
        let menu = MenuBar(config: module_c(module: .CPU, bundle: Bundle(for: Kit.Module.self)))
        let module = ModuleControls()
        let window = Kit.Window(menuBar: menu, moduleSettings: module, popupSettings: PreviewWrapper(.CPU))

        #expect(try measure(window.content(for: 2)).height > 0)
        #expect(module.popupLoads == 1)
        #expect(module.loads.isEmpty && module.widgetLoads.isEmpty)
    }

    @Test func settingsRebuildOnDemandWithoutEnablingReaders() throws {
        let module = CPU()
        weak var previous: Kit.Window?
        try autoreleasepool {
            let first = try #require(module.ensureSettingsWindow())
            previous = first
            #expect(module.ensureSettingsWindow() === first)
            for index in 0...2 {
                let size = try measure(first.content(for: index))
                #expect(size.height > 44)
                #expect(size.width == 540)
            }
            module.releaseSettingsWindow()
            module.releaseSettingsWindow()
            #expect(module.window == nil)
        }
        #expect(previous == nil)

        let reopened = try #require(module.ensureSettingsWindow())
        #expect(try measure(reopened.content(for: 0)).height > 44)
        #expect(!module.enabled && module.menuBar.activeWidgets.isEmpty)
    }

    @Test func swiftUISettingsNotifyOnlyTheMatchingNativePopup() {
        final class TestPopup: PopupWrapper {
            var refreshes = 0

            override func reloadPreferences() { refreshes += 1 }
            override func loadContent() { addArrangedSubview(LabelField("Reading")) }
        }

        let cpu = TestPopup(.CPU, frame: .zero)
        let memory = TestPopup(.RAM, frame: .zero)
        let key = "Test.\(UUID().uuidString)"
        let store = Store()
        defer { store.remove(key) }
        let preferences = MonitorPreferences(.CPU, popup: true, store: store)
        let toggle = preferences.bool(fullKey: key, default: false)

        cpu.prepareForDisplay()
        #expect(cpu.arrangedSubviews.count == 1)
        toggle.wrappedValue = true
        #expect(cpu.refreshes == 1 && memory.refreshes == 0)
        cpu.releaseContent()
        toggle.wrappedValue = false
        #expect(cpu.refreshes == 2 && memory.refreshes == 0)
        #expect(cpu.arrangedSubviews.isEmpty && !cpu.contentLoaded)
    }

    @Test func controlsUpdateTheStoreAndRefreshDependentRows() {
        let key = "Test.\(UUID().uuidString)"
        let store = Store()
        defer { store.remove(key) }
        let preferences = MonitorPreferences(.CPU, store: store)
        let changed = Mutex(false)
        var callbacks: [Bool] = []
        let toggle = preferences.bool(fullKey: key, default: false) { callbacks.append($0) }

        let initial = withObservationTracking {
            toggle.wrappedValue
        } onChange: {
            changed.withLock { $0 = true }
        }
        #expect(!initial)
        toggle.wrappedValue = true
        #expect(changed.withLock { $0 })
        #expect(store.bool(key: key, defaultValue: false))
        #expect(callbacks == [true])
        let reopened = MonitorPreferences(.CPU, store: store)
        #expect(reopened.bool(fullKey: key, default: false).wrappedValue)
    }
}
