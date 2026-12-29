# Stats modules in Cat

The sources in this directory are adapted from [Stats 3.1.6](https://github.com/exelban/stats/tree/15584a028df8278ac7941f8afa215fb946d40d9a), revision `15584a028df8278ac7941f8afa215fb946d40d9a`. See the [MIT license](LICENSE). The same notice is included in `Kit.framework/Resources/LICENSE`.

Cat targets macOS 27 and builds Kit (including read-only SMC), CPU, GPU, RAM, Disk, Net and Sensors as separate Swift 5 frameworks to keep each module's types and configuration resources together. Only the main application embeds them. Building Cat requires no sibling Stats checkout, separately installed Stats app or helper service.

- [ResourceMonitorService](../../Cat/Features/ResourceMonitor/ResourceMonitorService.swift) manages all six modules and routes popup settings requests to Cat Settings. Each enabled module owns one `NSStatusItem` and keeps its position when switching styles. The default lineup uses Stats’ LineChart for CPU, Mini for RAM, SpeedWidget for the network and a framed NetworkChart for disk activity.
- [Status items](Kit/module/widget.swift) host SwiftUI widgets. Clicking one or pressing its Carbon shortcut opens the module's [AppKit popup](Kit/module/popup.swift). The popup uses a 280 pt scrollable body, [native charts](Kit/plugins/PopupCharts.swift) and [process rows](Kit/module/PopupProcesses.swift). Its settings button opens the corresponding page in Cat Settings.
- [Cat Settings](../../Cat/Settings/ResourceMonitor/ResourceMonitorSettingsView.swift) supplies the sidebar, scroll view and segmented picker. [Settings pages](Kit/module/window.swift) present the module, widget and popup controls in SwiftUI. The [compact preview](../../Cat/Settings/ResourceMonitor/ResourceMonitorPreview.swift) uses existing live samples and minute averages. **Details** uses a separate SwiftUI view that shares readers with the popup. Covering or minimizing the settings window pauses its previews and any detail readers that a visible popup does not need.
- Live charts and up to 24 hours of per-minute averages stay in memory. Process lists and CPU detail readers run when a popup or preview is visible. CPU frequency is sampled once on startup to stabilize the first popup. SMART is read every 30 seconds by default. The network reader uses `NWPathMonitor` to observe local route changes without contacting a remote host.
- Process lists refresh once a second by default. CPU, RAM and disk use [libproc](Kit/process.swift) and skip processes that macOS restricts. Network traffic per process uses [NetworkStatistics](Modules/Net/ProcessTraffic.swift), a dynamically loaded private macOS framework. If the required symbols are unavailable, both the list and optional process-based totals lose their data source. The default interface counters remain independent.
- The host backs up module visibility. Widget label controls belong to each module. Detailed module preferences and traffic totals use a separate `<Cat bundle ID>.resource-monitor` defaults suite. Resetting Cat's settings preserves traffic totals. The network popup can reset the counters.
- The upstream app, updater, telemetry, remote services, desktop widgets, threshold notifications, database and privileged helpers are excluded. The five supported localizations are loaded from Kit.

## Menu bar styles

Open **Widgets** for a module and choose a live preview. The selected style and its settings persist independently for each module. The width shown above the previews excludes system spacing. Switching styles reuses the same status item and keeps the chart history.

- CPU offers a line chart, bars, a percentage, a ring and a gauge. Bars can show individual cores, averages by core type on supported hardware, total usage or a system/user stack.
- RAM offers a percentage, a line chart, bars, a ring and a two-line used/free reading. Bars can separate app, wired and compressed memory.
- Disk offers a read/write chart, read/write speeds and three capacity views (percentage, bar and ring). Changing the selected volume clears the previous activity samples.
- Network offers speeds, a traffic chart, an icon and a label. Both numeric styles use the configured activation threshold.

## GPU and Sensors

Both modules start disabled. Enabling either one adds a Mini widget. Choose another style under Widget in Cat Settings.

- GPU reads utilization and in-use system memory from the accelerator driver. Automatic selection follows the busiest reporting GPU. Selecting a specific device uses its I/O Registry path. Live charts restart when the device changes and minute averages remain separate per GPU. Apple silicon also supports GPU process time, estimated ANE utilization based on model-specific peak power, and the combined display swap rate across displays. The latter does not measure a single game's frame rate.
- GPU offers Mini, line chart, bar chart, tachometer, text, label and icon styles. Text supports `$usage`, `$render`, `$tiler`, `$ane`, `$memory` and `$fps`.
- Sensors reads SMC and available IOReport energy counters. Apple silicon also supports HID readings. The catalog varies by device. Mini shows a single reading, Stack shows multiple readings in a configurable order, and a bar chart can show fan speeds. Label and icon styles are available too. The fan icon can animate when fans are spinning. All fan access is read-only.
- Temperatures are stored in Celsius and converted for display. Fan percentages require a known maximum speed. The fastest fan in RPM may differ from the fan running closest to its maximum. Total system energy integrates successive valid power readings in watt-hours, excluding pauses. Missing readings are excluded from averages.

## Desktop smoke test

After building Cat, run `python3 scripts/test-resource-monitor.py <path-to-Build/Products/Debug-or-Release>` from the repository root on a logged-in Mac. The probe uses the embedded frameworks and a disposable bundle ID. It briefly displays menu items and panels, exercises the controls and exits. It does not launch Cat or Stats, request location access or terminate processes.
