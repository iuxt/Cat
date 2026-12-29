# Stats modules in Cat

The sources in this directory are adapted from [Stats 3.1.6](https://github.com/exelban/stats/tree/15584a028df8278ac7941f8afa215fb946d40d9a), revision `15584a028df8278ac7941f8afa215fb946d40d9a`. See the [MIT license](LICENSE). The same notice is included in `Kit.framework/Resources/LICENSE`.

Cat builds Kit (including read-only SMC), CPU, GPU, RAM, Disk, Net and Sensors as separate Swift 5 frameworks to keep each module's types and configuration resources together. Only the main application embeds them. Building Cat requires no sibling Stats checkout, separately installed Stats app or helper service.

- [ResourceMonitorService](../../Cat/Features/ResourceMonitor/ResourceMonitorService.swift) manages all six modules and routes popup settings requests to Cat Settings. Each enabled module owns one `NSStatusItem` and keeps its position when switching styles. The default lineup uses Stats’ LineChart for CPU, Mini for RAM, SpeedWidget for the network and a framed NetworkChart for disk activity.
- [PopupWindow](Kit/module/popup.swift), the modules' popup views, history charts and process rows supply the native interaction. The ⌘ button opens the corresponding page in Cat Settings. Each enabled module can register its own Carbon shortcut.
- [Cat Settings](../../Cat/Settings/ResourceMonitor/ResourceMonitorSettingsView.swift) supplies the sidebar, scroll view and segmented picker. [Window](Kit/module/window.swift) keeps the native module, widget and popup controls alive across visits. The [compact preview](../../Cat/Settings/ResourceMonitor/ResourceMonitorPreview.swift) uses existing live samples and minute averages. **Details** expands the native preview in place and starts its detail readers.
- Live charts and up to 24 hours of per-minute averages stay in memory. Process lists and CPU detail readers run when a popup or preview is visible. CPU frequency is sampled once on startup to stabilize the first popup. SMART is read every 30 seconds by default. Local network changes use `NWPathMonitor`. Public IP requests and connectivity checks require separate opt-ins. The Wi-Fi permission prompt is initiated from the network popup.
- Process lists refresh once a second by default. CPU, RAM and disk use [libproc](Kit/process.swift) and skip processes that macOS restricts. Network traffic per process uses [NetworkStatistics](Modules/Net/ProcessTraffic.swift), a dynamically loaded private macOS framework. If the required symbols are unavailable, both the list and optional process-based totals lose their data source. The default interface counters remain independent.
- The host backs up module visibility. Widget label controls belong to each module. Network opt-ins stay on the device. Detailed module preferences and traffic totals use a separate `<Cat bundle ID>.resource-monitor` defaults suite. Resetting Cat's settings preserves traffic totals. The network popup can reset the counters.
- The upstream app, updater, telemetry, remote services, desktop widgets, threshold notifications, database and privileged helpers are excluded. The five supported localizations are loaded from Kit.

## GPU and Sensors

Both modules start disabled. Enabling either one adds a Mini widget. Choose another style under Widget in Cat Settings.

- GPU reads utilization and in-use system memory from the accelerator driver. Automatic selection follows the busiest reporting GPU. Selecting a specific device uses its I/O Registry path. Live charts restart when the device changes and minute averages remain separate per GPU. Apple silicon also supports GPU process time, estimated ANE utilization based on model-specific peak power, and the combined display swap rate across displays. The latter does not measure a single game's frame rate.
- GPU offers Mini, line chart, bar chart, tachometer, text, label and icon styles. Text supports `$usage`, `$render`, `$tiler`, `$ane`, `$memory` and `$fps`.
- Sensors reads SMC and available IOReport energy counters. Apple silicon also supports HID readings. The catalog varies by device. Mini shows a single reading, Stack shows multiple readings in a configurable order, and a bar chart can show fan speeds. Label and icon styles are available too. The fan icon can animate when fans are spinning. All fan access is read-only.
- Temperatures are stored in Celsius and converted for display. Fan percentages require a known maximum speed. The fastest fan in RPM may differ from the fan running closest to its maximum. Total system energy integrates successive valid power readings in watt-hours, excluding pauses. Missing readings are excluded from averages.

## Desktop smoke test

After building Cat, run `python3 scripts/test-resource-monitor.py <path-to-Build/Products/Debug-or-Release>` from the repository root on a logged-in Mac. The probe uses the embedded frameworks and a disposable bundle ID. It briefly displays menu items and panels, exercises the controls and exits. It does not launch Cat or Stats, request location access, run public IP checks or terminate processes.
