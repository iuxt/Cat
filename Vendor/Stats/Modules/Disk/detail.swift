//
//  detail.swift
//  Disk
//
//  Created by Serhiy Mytrovtsiy on 11/05/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import SwiftUI
import Kit

struct DiskDetail: View {
    @ObservedObject var source: Preview
    let history: PreviewHistory?

    private var others: [drive] {
        source.drives.filter { $0.uuid != source.main?.uuid }
    }

    var body: some View {
        let summary = source.summary(history: history)
        VStack(spacing: 8) {
            if let disk = source.main {
                ReadingSection {
                    HStack(spacing: 14) {
                        UsageRing(summary)
                        VStack {
                            DiskActions(disk: disk)
                            if disk.size > 0, disk.free >= 0 {
                                let free = min(disk.size, disk.free)
                                MetricRow("Used", DiskSize(disk.size - free).getReadableMemory(),
                                          color: source.summaryColor("mainColor", .secondBlue))
                                MetricRow("Free", DiskSize(free).getReadableMemory(), color: SColor.lightGray.color)
                            } else {
                                MetricRow("Disk usage", localizedString("Unavailable"))
                            }
                        }
                    }
                }
                ReadingSection("Read / Write history") {
                    source.historyChart(summary, format: source.speed)
                    source.rates(source.latestActivity)
                }
                VolumeDetails(disk: disk, activity: source.latestActivity, health: source.health[disk.uuid])
            } else {
                Text(localizedString("Unavailable")).foregroundStyle(.secondary)
            }
            if !others.isEmpty {
                ReadingSection("All disks") {
                    let external = source.drives.filter(\.removable).count
                    Text("\(source.drives.count) \(localizedString("mounted")) · \(external) \(localizedString("removable"))")
                        .foregroundStyle(.secondary)
                    ForEach(others, id: \.uuid) { disk in
                        Divider()
                        DiskActions(disk: disk)
                        VolumeCapacity(disk: disk)
                    }
                }
            }
            source.processes(columns: [("Read", source.readColor), ("Write", source.writeColor)])
        }
    }
}

private extension Preview {
    var readColor: Color { summaryColor("readColor", .secondBlue) }
    var writeColor: Color { summaryColor("writeColor", .secondRed) }
    func speed(_ value: Double) -> String {
        Units(bytes: Int64(value)).getReadableSpeed(base: base, unit: speedUnit)
    }

    @MainActor func rates(_ activity: stats) -> some View {
        HStack {
            MetricRow("Read", activity.read.map { speed(Double($0)) }, color: readColor)
            Divider().frame(height: 14)
            MetricRow("Write", activity.write.map { speed(Double($0)) }, color: writeColor)
        }
    }
}

/// Both presentations resolve the current path from the displayed snapshot.
/// The volume identity is checked again immediately before each action.
struct DiskActions: View {
    let disk: drive
    var location: DiskLocation { DiskLocation(disk) }

    var body: some View {
        HStack(spacing: 5) {
            Button(disk.mediaName) {
                guard let path = location.verifiedPath(),
                      let finder = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder") else { return }
                NSWorkspace.shared.open([path], withApplicationAt: finder, configuration: NSWorkspace.OpenConfiguration())
            }
            .disabled(disk.path == nil)
            .lineLimit(1)
            .help(disk.path?.path ?? disk.mediaName)
            Spacer(minLength: 2)
            Text(disk.fileSystem.uppercased()).foregroundStyle(.secondary)
            if disk.removable {
                Button {
                    guard let path = location.verifiedPath() else { return }
                    do {
                        try NSWorkspace.shared.unmountAndEjectDevice(at: path)
                    } catch let failure {
                        Kit.error("failed to eject \(path.path): \(failure.localizedDescription)")
                    }
                } label: {
                    Label(localizedString("Eject"), systemImage: "eject")
                }
                .labelStyle(.iconOnly)
                .help(localizedString("Eject"))
                .disabled(disk.path == nil)
            }
        }
        .buttonStyle(.borderless)
    }
}

private struct VolumeCapacity: View {
    let disk: drive
    let key: String
    @State private var used: Bool

    init(disk: drive) {
        self.disk = disk
        key = "\(disk.uuid)_preview_usedSpace"
        _used = State(initialValue: Store.shared.bool(key: key, defaultValue: false))
    }

    private var label: String {
        guard disk.size > 0 else { return localizedString("Unavailable") }
        let free = min(disk.size, max(0, disk.free))
        let value = used ? disk.size - free : free
        let label = localizedString(used ? "Used disk memory" : "Free disk memory",
                                    DiskSize(value).getReadableMemory(), DiskSize(disk.size).getReadableMemory())
        return "\(label) (\(readingPercent(Double(value) / Double(disk.size))))"
    }

    var body: some View {
        Button {
            used.toggle()
            Store.shared.set(key: key, value: used)
        } label: {
            VStack(spacing: 2) {
                ProgressView(value: min(1, max(0, disk.percentage)))
                Text(label).font(.caption)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(localizedString("Switch view"))
    }
}

private struct VolumeDetails: View {
    let disk: drive
    let activity: stats
    let health: smart_t?

    var body: some View {
        ReadingSection {
            Text(localizedString("Details")).font(.headline)
            details
        }
    }

    private var details: some View {
        VStack(spacing: 4) {
            MetricRow("Total read", activity.readBytes.map { Units(bytes: $0).getReadableMemory() })
            MetricRow("Total written", activity.writeBytes.map { Units(bytes: $0).getReadableMemory() })
            MetricRow("Model", disk.model.isEmpty ? nil : disk.model)
            MetricRow("Connection type", disk.connectionType.isEmpty ? nil : disk.connectionType)
            MetricRow("BSD name", disk.BSDName.isEmpty ? nil : disk.BSDName)
            MetricRow("Encrypted", localizedString(disk.encrypted ? "Yes" : "No"))
            MetricRow("Writable", localizedString(disk.writable ? "Yes" : "No"))
            if let health {
                Divider()
                Text("SMART").font(.headline)
                MetricRow("Total read", health.totalRead.map { Units(bytes: $0).getReadableMemory() })
                MetricRow("Total written", health.totalWritten.map { Units(bytes: $0).getReadableMemory() })
                MetricRow("Temperature", health.temperature.map { temperature(Double($0)) })
                MetricRow("Health", health.life.map { "\($0)%" })
                MetricRow("Power cycles", health.powerCycles.map(String.init))
                MetricRow("Power on hours", health.powerOnHours.map(String.init))
                MetricRow("Critical warning", health.criticalWarning.map {
                    let warnings = smartCriticalWarnings($0)
                    return warnings.isEmpty ? localizedString("None") : warnings.joined(separator: ", ")
                })
                .foregroundStyle((health.criticalWarning ?? 0) == 0 ? Color.primary : Color.red)
                MetricRow("Available spare", health.availableSpare.map { "\($0)%" })
                    .foregroundStyle((health.availableSpare ?? 100) < (health.spareThreshold ?? 0) ? Color.red : Color.primary)
                    .help(health.spareThreshold.map { "\(localizedString("Threshold")): \($0)%" } ?? "")
                MetricRow("Unsafe shutdowns", health.unsafeShutdowns.map(String.init))
                MetricRow("Media errors", health.mediaErrors.map(String.init))
                    .foregroundStyle((health.mediaErrors ?? 0) > 0 ? Color.red : Color.primary)
            } else {
                MetricRow("SMART", localizedString("Unavailable"))
            }
        }
    }
}
