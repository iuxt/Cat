//
//  process.swift
//  Kit
//
//  Created by Serhiy Mytrovtsiy on 05/01/2024
//  Using Swift 5.0
//  Running on macOS 14.3
//
//  Copyright © 2024 Serhiy Mytrovtsiy. All rights reserved.
//

import SwiftUI

/// Native process metadata shared by the CPU, RAM, disk and network readers.
/// Enumeration and counter reads run on each reader's serial worker.
public enum ProcessMetrics {
    public static func processIDs() -> ArraySlice<pid_t> {
        let estimate = Int(proc_listallpids(nil, 0))
        guard estimate > 0 else { return [] }

        // proc_listallpids takes a byte size but returns a PID count. Retry if
        // new processes filled the buffer between the two calls.
        var capacity = estimate + 64
        while let bytes = Int32(exactly: capacity * MemoryLayout<pid_t>.stride) {
            var pids = [pid_t](repeating: 0, count: capacity)
            let count = pids.withUnsafeMutableBytes { Int(proc_listallpids($0.baseAddress, bytes)) }
            guard count > 0 else { return [] }
            if count < capacity { return pids.prefix(count) }
            capacity *= 2
        }
        return []
    }

    public static func usage(of pid: pid_t, at sampleStart: UInt64) -> rusage_info_v2? {
        var usage = rusage_info_v2()
        let status = withUnsafeMutablePointer(to: &usage) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V2, $0)
            }
        }
        guard status == 0, usage.ri_proc_exit_abstime == 0,
              usage.ri_proc_start_abstime > 0, usage.ri_proc_start_abstime <= sampleStart else { return nil }
        return usage
    }

    public static func name(_ pid: pid_t) -> String {
        let app = NSRunningApplication(processIdentifier: pid)?.localizedName
        if let app, !app.contains("Docker") { return app }
        var buffer = [UInt8](repeating: 0, count: 256)
        let size = buffer.withUnsafeMutableBytes { proc_name(pid, $0.baseAddress, UInt32($0.count)) }
        guard size > 0 else { return app ?? "PID \(pid)" }
        let command = String(decoding: buffer.prefix(Int(size)), as: UTF8.self)
        if app != nil && command.contains("com.apple.Virtua") { return "Docker" }
        return app ?? command
    }
}

public protocol Process_p {
    var pid: Int { get }
    var startTime: UInt64? { get set }
    var name: String { get }
    var icon: Image { get }
}

public extension Process_p {
    var icon: Image { Image(nsImage: ProcessIconCache.shared.icon(for: pid, startTime: startTime)) }

    // Resolve only the displayed rows, on the reader's queue. A process born
    // during a slow sample might already be reusing its PID.
    func identified(at sampleStart: UInt64) -> Self {
        var result = self
        if let pid = pid_t(exactly: pid), pid > 0,
           let start = ProcessIdentity.startTime(of: pid), start <= sampleStart {
            result.startTime = start
        } else {
            result.startTime = nil
        }
        return result
    }
}

struct ProcessIdentity: Equatable {
    let pid: pid_t
    let startTime: UInt64

    init?(_ process: Process_p) {
        guard let pid = pid_t(exactly: process.pid), pid > 0,
              let start = process.startTime, start > 0 else { return nil }
        self.pid = pid
        self.startTime = start
    }

    static func startTime(of pid: pid_t) -> UInt64? {
        var usage = rusage_info_v0()
        let result = withUnsafeMutablePointer(to: &usage) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V0, $0)
            }
        }
        guard result == 0, usage.ri_proc_exit_abstime == 0 else { return nil }
        return usage.ri_proc_start_abstime
    }

    static func auditToken(for pid: pid_t) -> audit_token_t? {
        var port = mach_port_name_t()
        guard task_name_for_pid(mach_task_self_, pid, &port) == KERN_SUCCESS else { return nil }
        defer { mach_port_deallocate(mach_task_self_, port) }
        var token = audit_token_t()
        let length = MemoryLayout<audit_token_t>.size / MemoryLayout<integer_t>.size
        var count = mach_msg_type_number_t(length)
        let result = withUnsafeMutablePointer(to: &token) {
            $0.withMemoryRebound(to: integer_t.self, capacity: length) {
                task_info(port, task_flavor_t(TASK_AUDIT_TOKEN), $0, &count)
            }
        }
        guard result == KERN_SUCCESS, count == length else { return nil }
        return token
    }
}

public typealias ProcessHeader = (title: String, color: Color?)

/// Row identities are tied to a start time as well as a PID. A rank remains
/// pinned only while that exact process is still present in the sample.
final class ProcessRows: ObservableObject {
    @Published private(set) var list: [ProcessRow] = []
    init(count: Int) { reset(count: count) }

    func reset(count: Int) {
        list = (0..<max(0, count)).map { _ in ProcessRow() }
    }

    func unlock() { list.forEach { $0.unlock() } }

    func update<P: Process_p>(_ processes: [P], format: (P) -> ([String], ColorValue?)) {
        func render(_ row: ProcessRow, _ process: P) {
            let (values, usage) = format(process)
            row.set(process, values, usage: usage)
        }
        var seen = Set<Int>()
        var remaining = processes.filter { seen.insert($0.pid).inserted }
        for row in list where row.lock {
            guard let id = row.identity,
                  let index = remaining.firstIndex(where: { ProcessIdentity($0) == id }) else {
                row.clear()
                continue
            }
            render(row, remaining.remove(at: index))
        }
        var ranked = remaining.makeIterator()
        for row in list where !row.lock {
            if let process = ranked.next() {
                render(row, process)
            } else {
                row.clear()
            }
        }
    }
}

final class ProcessRow: ObservableObject, Identifiable {
    private(set) var identity: ProcessIdentity?
    @Published private(set) var lock = false
    private(set) var icon: Image?
    private(set) var name = ""
    private(set) var values: [String] = []
    private(set) var usage: ColorValue?
    private(set) var pid: Int?

    var toolTip: String {
        guard let pid else { return "" }
        return "\(name) (PID: \(pid)) • \(values.joined(separator: ", "))"
    }

    fileprivate func set(_ process: Process_p, _ values: [String], usage: ColorValue?) {
        let id = ProcessIdentity(process)
        if id != nil, id == identity, name == process.name, self.values == values,
           self.usage == usage, self.usage?.color == usage?.color { return }
        objectWillChange.send()
        if id == nil || identity != id || icon == nil { icon = process.icon }
        identity = id
        pid = process.pid
        name = process.name
        self.values = values
        self.usage = usage
    }

    fileprivate func clear() {
        guard pid != nil else { return }
        objectWillChange.send()
        unlock()
        identity = nil
        pid = nil
        icon = nil
        name = ""
        values = []
        usage = nil
    }

    func toggleLock() {
        guard identity != nil else { return }
        lock.toggle()
    }

    func unlock() { if lock { lock = false } }

    func kill() {
        terminate(tokenFor: ProcessIdentity.auditToken, startTime: ProcessIdentity.startTime) {
            proc_signal_with_audittoken(&$0, SIGKILL) == 0
        }
    }

    func terminate(tokenFor: (pid_t) -> audit_token_t?, startTime: (pid_t) -> UInt64?,
                   signal: (inout audit_token_t) -> Bool) {
        guard lock, let identity else { return }
        // Capture the kernel token first. Even if the PID changes hands after
        // the start-time check, the signal is bound to the original process.
        guard var token = tokenFor(identity.pid), startTime(identity.pid) == identity.startTime else {
            clear()
            return
        }
        if signal(&token) { clear() }
    }
}

struct PreviewProcessesView: View {
    @ObservedObject var rows: ProcessRows
    let columns: [ProcessHeader]

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text(localizedString("Process"))
                Spacer()
                Text("PID").frame(width: 56, alignment: .trailing)
                ForEach(columns.indices, id: \.self) { index in
                    let column = columns[index]
                    HStack(spacing: 4) {
                        if let color = column.color {
                            Circle().fill(color).frame(width: 8, height: 8)
                        }
                        Text(localizedString(column.title))
                    }
                    .frame(width: 68, alignment: .trailing)
                }
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
            .frame(height: 22)
            ForEach(rows.list) { row in
                PreviewProcessView(row: row, count: columns.count)
            }
        }
        .lineLimit(1)
        .onDisappear { rows.unlock() }
    }
}

struct PreviewProcessView: View {
    @ObservedObject var row: ProcessRow
    let count: Int
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 6) {
            Group {
                if row.lock {
                    Button(action: row.kill) {
                        Label(localizedString("Kill process"), systemImage: "xmark.circle.fill")
                    }
                    .buttonStyle(.plain)
                    .labelStyle(.iconOnly)
                    .help(localizedString("Kill process"))
                } else if let image = row.icon {
                    image.resizable().scaledToFit()
                        .onTapGesture { row.toggleLock() }
                } else {
                    Color.clear
                }
            }
            .frame(width: 18, height: 18)
            Button(action: row.toggleLock) {
                HStack(spacing: 6) {
                    Text(verbatim: row.name).truncationMode(.tail)
                    Spacer(minLength: 0)
                    if let usage = row.usage, usage.value.isFinite {
                        ProgressView(value: max(0, min(1, usage.value)))
                            .tint(usage.color ?? SColor.systemAccent.color)
                            .frame(maxWidth: 94)
                    }
                    Text(row.pid.map(String.init) ?? "").frame(width: 56, alignment: .trailing)
                    ForEach(0..<count, id: \.self) { index in
                        Text(row.values.indices.contains(index) ? row.values[index] : "")
                            .frame(width: 68, alignment: .trailing)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(row.toolTip)
        }
        .frame(height: 28)
        .background(.primary.opacity(row.lock ? 0.1 : hovered ? 0.05 : 0), in: RoundedRectangle(cornerRadius: 4))
        .onHover { hovered = $0 }
    }
}
