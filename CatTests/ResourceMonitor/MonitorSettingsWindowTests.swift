import AppKit
import Sensors
import Testing
@testable import Kit

@MainActor
struct MonitorSettingsWindowTests {
    private final class ModuleControls: NSStackView, @MainActor Settings_v {
        var loads: [[widget_t]] = []
        var widgetLoads: [widget_t] = []

        func load(widgets: [widget_t]) { loads.append(widgets) }

        func widgetSettings(for type: widget_t) -> NSView? {
            widgetLoads.append(type)
            return nil
        }
    }

    private final class PopupControls: PopupWrapper {
        var loads = 0
        var page: NSView? = NSStackView()

        override func settings() -> NSView? {
            loads += 1
            return page
        }
    }

    @Test func settingsLoadOnlyTheRequestedPaneAndReuseItsControls() throws {
        let menu = MenuBar(config: module_c(module: .sensors, bundle: Bundle(for: Sensors.self)))
        let module = ModuleControls()
        let popup = PopupControls(.sensors, frame: .zero)
        let window = Kit.Window(menuBar: menu, moduleSettings: module, popupSettings: popup)

        #expect(window.content(for: -1) == nil)
        #expect(window.content(for: 3) == nil)
        #expect(module.loads.isEmpty && module.widgetLoads.isEmpty && popup.loads == 0)

        #expect(window.content(for: 0) === module)
        #expect(module.loads == [[menu.selected.type]])
        #expect(module.widgetLoads.isEmpty && popup.loads == 0)

        let widgets = try #require(window.content(for: 1))
        #expect(module.widgetLoads == [menu.selected.type])
        #expect(popup.loads == 0)
        #expect(window.content(for: 2) === popup.page)

        #expect(window.content(for: 0) === module)
        #expect(window.content(for: 1) === widgets)
        #expect(window.content(for: 2) === popup.page)
        #expect(module.loads.count == 1 && module.widgetLoads.count == 1 && popup.loads == 1)
    }

    @Test func openingPopupSettingsDirectlySkipsOtherPanesAndCachesMissingContent() {
        let menu = MenuBar(config: module_c(module: .CPU, bundle: Bundle(for: Kit.Module.self)))
        let module = ModuleControls()
        let popup = PopupControls(.CPU, frame: .zero)
        popup.page = nil
        let window = Kit.Window(menuBar: menu, moduleSettings: module, popupSettings: popup)

        #expect(window.content(for: 2) == nil)
        #expect(window.content(for: 2) == nil)
        #expect(popup.loads == 1)
        #expect(module.loads.isEmpty && module.widgetLoads.isEmpty)
    }
}
