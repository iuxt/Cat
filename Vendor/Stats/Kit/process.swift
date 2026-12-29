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

import Cocoa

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
    var icon: NSImage { get }
}

public extension Process_p {
    var icon: NSImage { ProcessIconCache.shared.icon(for: pid, startTime: startTime) }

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

public typealias ProcessHeader = (title: String, color: NSColor?)

public class ProcessesView: NSStackView {
    public var count: Int {
        self.list.count
    }

    private let values: [ProcessHeader]
    private let showPID: Bool
    private let showChart: Bool
    private var list: [ProcessView] = []
    private var header: ProcessView? = nil
    private var windowObserver: NSObjectProtocol? = nil

    public init(frame: NSRect = .zero, values: [ProcessHeader], n: Int = 0, showPID: Bool = false, showChart: Bool = false) {
        self.values = values
        self.showPID = showPID
        self.showChart = showChart

        super.init(frame: frame)

        self.orientation = .vertical
        self.distribution = .fill
        self.setHuggingPriority(.required, for: .horizontal)
        self.spacing = 0

        let header = self.makeRow(header: true)
        self.addArrangedSubview(header)
        self.header = header
        self.setNumberOfProcesses(n)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let observer = self.windowObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()

        if let observer = self.windowObserver {
            NotificationCenter.default.removeObserver(observer)
            self.windowObserver = nil
        }
        self.setLock(false)
        if let window = self.window {
            self.windowObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
                self?.setLock(false)
            }
        }
    }

    public override func viewDidHide() {
        super.viewDidHide()
        self.setLock(false)
    }

    private func makeRow(header: Bool = false, alternate: Bool = false) -> ProcessView {
        let detailed = self.showPID || self.showChart
        let size = CGSize(width: self.frame.width > 0 ? self.frame.width : 264, height: detailed ? (header ? 24 : 28) : ProcessView.height)
        return ProcessView(size: size, values: self.values, showPID: self.showPID, showChart: self.showChart, header: header, alternate: detailed && alternate)
    }

    public func setNumberOfProcesses(_ n: Int) {
        let count = max(n, 0)
        while self.list.count > count {
            self.list.removeLast().removeFromSuperview()
        }
        for i in self.list.count..<count {
            let view = self.makeRow(alternate: i % 2 == 0)
            self.addArrangedSubview(view)
            self.list.append(view)
        }
    }

    public func setLock(_ newValue: Bool) {
        self.list.forEach{ $0.setLock(newValue) }
    }

    // Reserve locked rows before filling in the remaining ranks. A missing
    // identity releases the row, including when a PID has been reused.
    public func update<P: Process_p>(_ processes: [P], empty: String = "",
                                     format: (P) -> ([String], ColorValue?)) {
        func render(_ row: ProcessView, _ process: P) {
            let (values, usage) = format(process)
            row.set(process, values, usage: usage)
        }
        var seen = Set<Int>()
        var remaining = processes.filter { seen.insert($0.pid).inserted }
        for row in list where row.lock {
            guard let id = row.identity,
                  let index = remaining.firstIndex(where: { ProcessIdentity($0) == id }) else {
                row.clear(empty)
                continue
            }
            render(row, remaining.remove(at: index))
        }
        var ranked = remaining.makeIterator()
        for row in list where !row.lock {
            if let process = ranked.next() {
                render(row, process)
            } else {
                row.clear(empty)
            }
        }
    }

    public func setColor(_ idx: Int, _ newColor: NSColor) {
        self.header?.setColor(idx, newColor)
    }
}

public class ProcessView: NSStackView {
    static let height: CGFloat = 22

    private let header: Bool
    private let alternate: Bool
    private let detailed: Bool
    private(set) var identity: ProcessIdentity?
    private(set) var lock: Bool = false
    private var hovered: Bool = false

    private var imageView: NSImageView = NSImageView()
    private var killView: NSButton = NSButton()
    private var labelView: LabelField = {
        let view = LabelField()
        view.cell?.truncatesLastVisibleLine = true
        view.lineBreakMode = .byTruncatingTail
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }()
    private var pidView: LabelField? = nil
    private var bar: BarChartView? = nil
    private var valueViews: [ValueField] = []
    private var colorViews: [Int: ColorView] = [:]

    public convenience init(size: CGSize = CGSize(width: 264, height: 22), n: Int = 1, showPID: Bool = false, showChart: Bool = false) {
        self.init(size: size, values: Array(repeating: ("", nil), count: n), showPID: showPID, showChart: showChart, header: false, alternate: false)
    }

    fileprivate init(size: CGSize, values: [ProcessHeader], showPID: Bool, showChart: Bool, header: Bool, alternate: Bool) {
        self.header = header
        self.alternate = alternate
        self.detailed = showPID || showChart

        super.init(frame: NSRect(origin: .zero, size: size))

        self.wantsLayer = true
        self.orientation = .horizontal
        self.alignment = .centerY
        self.distribution = self.detailed ? .fill : .fillProportionally
        self.spacing = self.detailed ? Constants.Settings.margin : 0
        self.layer?.cornerRadius = 3
        if self.detailed {
            self.edgeInsets = NSEdgeInsets(top: 0, left: 6, bottom: 0, right: 6)
            self.labelView.textColor = .labelColor
        } else {
            self.widthAnchor.constraint(equalToConstant: size.width).isActive = true
        }
        self.heightAnchor.constraint(equalToConstant: size.height).isActive = true

        let imageBox = NSView()
        let iconSize: CGFloat = self.detailed ? 18 : 12
        self.imageView.translatesAutoresizingMaskIntoConstraints = false
        self.imageView.imageScaling = .scaleProportionallyDown
        self.killView.bezelStyle = .regularSquare
        self.killView.translatesAutoresizingMaskIntoConstraints = false
        self.killView.imageScaling = .scaleNone
        self.killView.image = iconFromSymbol(name: "xmark", scale: .small)
        self.killView.contentTintColor = .secondaryLabelColor
        self.killView.isBordered = false
        self.killView.action = #selector(self.kill)
        self.killView.target = self
        self.killView.toolTip = localizedString("Kill process")
        self.killView.focusRingType = .none
        self.killView.isHidden = true
        self.killView.isEnabled = false
        imageBox.addSubview(self.imageView)
        imageBox.addSubview(self.killView)

        if !header && !self.detailed && values.count == 1 {
            self.setupCompactRow(in: imageBox, size: size, iconSize: iconSize)
        } else {
            self.setupColumns(in: imageBox, size: size, iconSize: iconSize, values: values,
                              showPID: showPID, showChart: showChart)
        }

        if header {
            self.labelView.stringValue = localizedString("Process")
            let fields: [NSTextField] = [self.labelView] + self.valueViews + [self.pidView].compactMap{ $0 }
            fields.forEach {
                $0.font = .systemFont(ofSize: 11, weight: .medium)
                $0.textColor = .tertiaryLabelColor
                $0.toolTip = $0.stringValue
            }
        } else {
            self.addTrackingArea(NSTrackingArea(
                rect: .zero,
                options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect],
                owner: self,
                userInfo: nil
            ))
        }
    }

    // The single-value popup has fixed columns. Keep changing text and
    // icons out of the stack's proportional layout calculation.
    private func setupCompactRow(in content: NSView, size: CGSize, iconSize: CGFloat) {
        let rtl = self.userInterfaceLayoutDirection == .rightToLeft
        let valueWidth: CGFloat = 68
        let iconX = rtl ? size.width - iconSize - 2 : 2
        let icon = NSRect(x: iconX, y: (size.height - iconSize) / 2, width: iconSize, height: iconSize)
        self.imageView.translatesAutoresizingMaskIntoConstraints = true
        self.killView.translatesAutoresizingMaskIntoConstraints = true
        self.imageView.frame = icon
        self.killView.frame = self.killView.frame(forAlignmentRect: icon)
        let y = (size.height - 16) / 2
        self.labelView.frame = NSRect(x: rtl ? valueWidth : size.height, y: y,
                                      width: max(0, size.width - size.height - valueWidth), height: 16)
        let value = ValueField(frame: NSRect(x: rtl ? 0 : size.width - valueWidth, y: y, width: valueWidth, height: 16))
        self.valueViews.append(value)
        content.addSubview(self.labelView)
        content.addSubview(value)
        self.addArrangedSubview(content)
        content.widthAnchor.constraint(equalToConstant: size.width).isActive = true
        content.heightAnchor.constraint(equalToConstant: size.height).isActive = true
    }

    private func setupColumns(in imageBox: NSView, size: CGSize, iconSize: CGFloat,
                              values: [ProcessHeader], showPID: Bool, showChart: Bool) {
        if self.detailed {
            let process = NSStackView()
            process.orientation = .horizontal
            process.alignment = .centerY
            process.distribution = .fill
            process.spacing = 6
            process.addArrangedSubview(imageBox)
            process.addArrangedSubview(self.labelView)
            self.addArrangedSubview(process)
            if showChart {
                process.widthAnchor.constraint(equalTo: self.widthAnchor, multiplier: 0.35).isActive = true
            }
        } else {
            self.addArrangedSubview(imageBox)
            self.addArrangedSubview(self.labelView)
        }

        if showPID {
            let field = LabelField(header ? "PID" : "")
            field.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            field.widthAnchor.constraint(equalToConstant: 54).isActive = true
            self.addArrangedSubview(field)
            self.pidView = field
        }
        if showChart {
            let bar = BarChartView(size: 8, horizontal: true, animation: false)
            bar.heightAnchor.constraint(equalToConstant: 8).isActive = true
            bar.setAccessibilityElement(false)
            bar.alphaValue = header ? 0 : 1
            self.addArrangedSubview(bar)
            self.bar = bar
        }
        self.valuesViews(values).forEach{ self.addArrangedSubview($0) }

        NSLayoutConstraint.activate([
            imageBox.widthAnchor.constraint(equalToConstant: self.detailed ? iconSize : size.height),
            imageBox.heightAnchor.constraint(equalToConstant: size.height),
            self.imageView.leadingAnchor.constraint(equalTo: imageBox.leadingAnchor, constant: self.detailed ? 0 : 2),
            self.imageView.centerYAnchor.constraint(equalTo: imageBox.centerYAnchor),
            self.imageView.widthAnchor.constraint(equalToConstant: iconSize),
            self.imageView.heightAnchor.constraint(equalToConstant: iconSize),
            self.killView.centerXAnchor.constraint(equalTo: self.imageView.centerXAnchor),
            self.killView.centerYAnchor.constraint(equalTo: self.imageView.centerYAnchor),
            self.killView.widthAnchor.constraint(equalToConstant: iconSize),
            self.killView.heightAnchor.constraint(equalToConstant: iconSize),
            self.labelView.heightAnchor.constraint(equalToConstant: 16)
        ])

    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func valuesViews(_ values: [ProcessHeader]) -> [NSView] {
        var list: [NSView] = []
        let width: CGFloat = self.detailed ? 64 : 68

        for (i, value) in values.enumerated() {
            if self.header && values.count > 1, let color = value.color {
                let container = NSView()
                let block = ColorView(color: color, state: true, radius: 4)
                block.translatesAutoresizingMaskIntoConstraints = false
                block.toolTip = value.title
                container.addSubview(block)
                NSLayoutConstraint.activate([
                    block.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                    block.centerYAnchor.constraint(equalTo: container.centerYAnchor),
                    block.widthAnchor.constraint(equalToConstant: 12),
                    block.heightAnchor.constraint(equalToConstant: 12),
                    container.widthAnchor.constraint(equalToConstant: width),
                    container.heightAnchor.constraint(equalToConstant: ProcessView.height)
                ])
                self.colorViews[i] = block
                list.append(container)
            } else {
                let field = ValueField(self.header ? value.title : "")
                if self.detailed {
                    field.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
                } else if values.count != 1 {
                    field.font = .systemFont(ofSize: 10, weight: .regular)
                }
                if self.header {
                    field.widthAnchor.constraint(greaterThanOrEqualToConstant: width).isActive = true
                    field.setContentCompressionResistancePriority(.required, for: .horizontal)
                } else {
                    field.widthAnchor.constraint(equalToConstant: width).isActive = true
                }
                self.valueViews.append(field)
                list.append(field)
            }
        }

        return list
    }

    public override var wantsUpdateLayer: Bool { true }

    public override func updateLayer() {
        if self.lock {
            self.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.1).cgColor
        } else if self.hovered {
            self.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.05).cgColor
        } else {
            self.layer?.backgroundColor = self.alternate ? NSColor.alternatingContentBackgroundColors[1].cgColor : NSColor.clear.cgColor
        }
    }

    public override func mouseEntered(with: NSEvent) {
        guard !self.header else { return }
        self.hovered = true
        if self.lock {
            self.imageView.isHidden = true
            self.killView.isHidden = false
        }
        self.needsDisplay = true
    }

    public override func mouseExited(with: NSEvent) {
        self.hovered = false
        self.imageView.isHidden = false
        self.killView.isHidden = true
        self.needsDisplay = true
    }

    public override func mouseDown(with: NSEvent) {
        guard !self.header, self.identity != nil else { return }
        self.setLock(!self.lock)
    }

    fileprivate func set(_ process: Process_p, _ values: [String], usage: ColorValue?) {
        // Most ticks only change the numbers. Reassigning a text field or
        // image also invalidates the row's intrinsic size and stack layout.
        if self.labelView.stringValue != process.name { self.labelView.stringValue = process.name }
        for (i, field) in self.valueViews.enumerated() {
            let text = values.indices.contains(i) ? values[i] : ""
            if field.stringValue != text { field.stringValue = text }
        }
        let identity = ProcessIdentity(process)
        if identity == nil || self.identity != identity || self.imageView.image == nil {
            let icon = process.icon
            if self.imageView.image !== icon { self.imageView.image = icon }
        }
        self.identity = identity
        if let pidView, pidView.stringValue != "\(process.pid)" { pidView.stringValue = "\(process.pid)" }
        if self.killView.isEnabled != (identity != nil) { self.killView.isEnabled = identity != nil }
        if let usage {
            let value = usage.value.isFinite ? min(max(usage.value, 0), 1) : 0
            self.bar?.setValue(ColorValue(value, color: usage.color))
        } else {
            self.bar?.setValue(ColorValue(0))
        }
        if let bar, bar.toolTip != values.first { bar.toolTip = values.first }
        let tip = self.detailed ? "\(process.name) (PID: \(process.pid)) • \(values.joined(separator: ", "))" : "pid: \(process.pid)"
        if self.toolTip != tip { self.toolTip = tip }
    }

    fileprivate func clear(_ symbol: String = "") {
        self.labelView.stringValue = symbol
        self.pidView?.stringValue = symbol
        self.valueViews.forEach({ $0.stringValue = symbol })
        self.bar?.setValue(ColorValue(0))
        self.bar?.toolTip = nil
        self.imageView.image = nil
        self.killView.isEnabled = false
        self.identity = nil
        self.setLock(false)
        self.toolTip = symbol
    }

    fileprivate func setLock(_ state: Bool) {
        let locked = state && self.identity != nil
        guard self.lock != locked else { return }
        self.lock = locked
        self.imageView.isHidden = self.lock
        self.killView.isHidden = !self.lock
        self.needsDisplay = true
    }

    fileprivate func setColor(_ idx: Int, _ color: NSColor) {
        self.colorViews[idx]?.setColor(color)
    }

    @objc private func kill() {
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
            self.clear()
            return
        }
        if signal(&token) { self.clear() }
    }
}
