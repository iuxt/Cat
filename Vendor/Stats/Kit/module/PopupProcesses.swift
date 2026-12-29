//
//  PopupProcesses.swift
//  Kit
//
//  Created by Serhiy Mytrovtsiy on 05/01/2024
//  Using Swift 5.0
//  Running on macOS 14.3
//
//  Copyright © 2024 Serhiy Mytrovtsiy. All rights reserved.
//

import AppKit

public typealias PopupProcessHeader = (title: String, color: NSColor?)

public class ProcessesView: NSStackView {
    public var count: Int {
        self.list.count
    }

    private let values: [PopupProcessHeader]
    private var list: [ProcessView] = []
    private var header: ProcessView? = nil
    private var windowObserver: NSObjectProtocol? = nil

    public init(frame: NSRect = .zero, values: [PopupProcessHeader], n: Int = 0) {
        self.values = values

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

    private func makeRow(header: Bool = false) -> ProcessView {
        let size = CGSize(width: self.frame.width > 0 ? self.frame.width : 264, height: ProcessView.height)
        return ProcessView(size: size, values: self.values, header: header)
    }

    public func setNumberOfProcesses(_ n: Int) {
        let count = max(n, 0)
        while self.list.count > count {
            self.list.removeLast().removeFromSuperview()
        }
        for _ in self.list.count..<count {
            let view = self.makeRow()
            self.addArrangedSubview(view)
            self.list.append(view)
        }
    }

    public func setLock(_ newValue: Bool) {
        self.list.forEach{ $0.setLock(newValue) }
    }

    // Reserve locked rows before filling in the remaining ranks. A missing
    // identity releases the row, including when a PID has been reused.
    public func update<P: Process_p>(_ processes: [P], empty: String = "", format: (P) -> [String]) {
        func render(_ row: ProcessView, _ process: P) {
            row.set(process, format(process))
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
    private var valueViews: [ValueField] = []
    private var colorViews: [Int: ColorView] = [:]

    fileprivate init(size: CGSize, values: [PopupProcessHeader], header: Bool) {
        self.header = header

        super.init(frame: NSRect(origin: .zero, size: size))

        self.wantsLayer = true
        self.orientation = .horizontal
        self.alignment = .centerY
        self.distribution = .fillProportionally
        self.spacing = 0
        self.layer?.cornerRadius = 3
        self.widthAnchor.constraint(equalToConstant: size.width).isActive = true
        self.heightAnchor.constraint(equalToConstant: size.height).isActive = true

        let imageBox = NSView()
        let iconSize: CGFloat = 12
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

        if !header && values.count == 1 {
            self.setupCompactRow(in: imageBox, size: size, iconSize: iconSize)
        } else {
            self.setupColumns(in: imageBox, size: size, iconSize: iconSize, values: values)
        }

        if header {
            self.labelView.stringValue = localizedString("Process")
            let fields: [NSTextField] = [self.labelView] + self.valueViews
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
                              values: [PopupProcessHeader]) {
        self.addArrangedSubview(imageBox)
        self.addArrangedSubview(self.labelView)
        self.valuesViews(values).forEach{ self.addArrangedSubview($0) }

        NSLayoutConstraint.activate([
            imageBox.widthAnchor.constraint(equalToConstant: size.height),
            imageBox.heightAnchor.constraint(equalToConstant: size.height),
            self.imageView.leadingAnchor.constraint(equalTo: imageBox.leadingAnchor, constant: 2),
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

    private func valuesViews(_ values: [PopupProcessHeader]) -> [NSView] {
        var list: [NSView] = []
        let width: CGFloat = 68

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
                if values.count != 1 {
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
            self.layer?.backgroundColor = NSColor.clear.cgColor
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

    fileprivate func set(_ process: Process_p, _ values: [String]) {
        // Most ticks only change the numbers. Reassigning a text field or
        // image also invalidates the row's intrinsic size and stack layout.
        if self.labelView.stringValue != process.name { self.labelView.stringValue = process.name }
        for (i, field) in self.valueViews.enumerated() {
            let text = values.indices.contains(i) ? values[i] : ""
            if field.stringValue != text { field.stringValue = text }
        }
        let identity = ProcessIdentity(process)
        if identity == nil || self.identity != identity || self.imageView.image == nil {
            let icon = ProcessIconCache.shared.icon(for: process.pid, startTime: process.startTime)
            if self.imageView.image !== icon { self.imageView.image = icon }
        }
        self.identity = identity
        if self.killView.isEnabled != (identity != nil) { self.killView.isEnabled = identity != nil }
        let tip = "pid: \(process.pid)"
        if self.toolTip != tip { self.toolTip = tip }
    }

    fileprivate func clear(_ symbol: String = "") {
        self.labelView.stringValue = symbol
        self.valueViews.forEach { $0.stringValue = symbol }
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
