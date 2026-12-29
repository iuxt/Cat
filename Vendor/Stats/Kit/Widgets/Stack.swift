//
//  Stack.swift
//  Kit
//
//  Created by Serhiy Mytrovtsiy on 17/06/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Cocoa

public struct Stack_t: KeyValue_p, Equatable {
    public var key: String
    public var value: String
    public var label: String?

    var index: Int {
        get { Store.shared.int(key: "stack_\(self.key)_index", defaultValue: -1) }
        set { Store.shared.set(key: "stack_\(self.key)_index", value: newValue) }
    }

    public init(key: String, value: String, label: String? = nil) {
        self.key = key
        self.value = value
        self.label = label
    }
}

public class StackWidget: WidgetWrapper {
    private var modeState: StackMode = .auto
    private var fixedSizeState: Bool = false
    private var monospacedFontState: Bool = false
    private var alignmentState: String = "left"

    private var values: [Stack_t] = []
    private let fitToContent: Bool
    private var stickyWidths: [String: CGFloat] = [:]
    private let textCache = WidgetTextCache(limit: 256)

    private let orderTableView: OrderTableView = OrderTableView()

    private var alignment: NSTextAlignment {
        if let alignmentPair = Alignments.first(where: { $0.key == self.alignmentState }) {
            return alignmentPair.additional as? NSTextAlignment ?? .left
        }
        return .left
    }

    public init(title: String, config: NSDictionary) {
        self.fitToContent = config["Fit to content"] as? Bool ?? false

        super.init(.stack, title: title, frame: CGRect(
            x: 0,
            y: Constants.Widget.margin.y,
            width: Constants.Widget.width,
            height: Constants.Widget.chartHeight
        ))

        self.modeState = StackMode(rawValue: Store.shared.string(key: "\(self.title)_\(self.type.rawValue)_mode", defaultValue: self.modeState.rawValue)) ?? .auto
        if !self.fitToContent {
            self.fixedSizeState = Store.shared.bool(key: "\(self.title)_\(self.type.rawValue)_size", defaultValue: self.fixedSizeState)
        }
        self.monospacedFontState = Store.shared.bool(key: "\(self.title)_\(self.type.rawValue)_monospacedFont", defaultValue: self.monospacedFontState)
        self.alignmentState = Store.shared.string(key: "\(self.title)_\(self.type.rawValue)_alignment", defaultValue: self.alignmentState)

        self.orderTableView.getList = { [weak self] in
            self?.values ?? []
        }
        self.orderTableView.setList = { [weak self] newList in
            self?.values = newList
            self?.stickyWidths.removeAll()
            self?.needsDisplay = true
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        guard !self.values.isEmpty else {
            self.setWidth(0)
            return
        }

        let rows = self.modeState == .oneRow ? 1 : 2
        var x = Constants.Widget.spacing
        for i in stride(from: 0, to: self.values.count, by: rows) {
            let top = self.values[i]
            let bottom = self.values.indices.contains(i + 1) ? self.values[i + 1] : nil
            if rows == 1 || (self.modeState == .auto && bottom == nil) {
                x += self.drawOneRow(x, top)
            } else {
                x += self.drawTwoRows(x, top, bottom)
            }
            x += Constants.Widget.spacing
        }
        self.setWidth(x)
    }

    private func drawOneRow(_ x: CGFloat, _ element: Stack_t) -> CGFloat {
        let monospacedFontState = self.monospacedFontState
        let alignment = self.alignment

        let entry = self.textCache.entry(element.value, key: "one|\(monospacedFontState)|\(alignment.rawValue)") {
            let font: NSFont = monospacedFontState
                ? NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)
                : NSFont.systemFont(ofSize: 13, weight: .regular)
            let style = NSMutableParagraphStyle()
            style.alignment = alignment
            return [
                NSAttributedString.Key.font: font,
                NSAttributedString.Key.foregroundColor: NSColor.textColor,
                NSAttributedString.Key.paragraphStyle: style
            ]
        }

        let width = self.columnWidth(entry.width, key: "one|\(element.key)", minimumTextWidth: self.fixedSizeState ? 43 : 0)

        let rect = CGRect(x: x, y: (self.bounds.height-13)/2, width: width, height: 13)
        entry.string.draw(with: rect)

        return width
    }

    private func drawTwoRows(_ x: CGFloat, _ topElement: Stack_t, _ bottomElement: Stack_t?) -> CGFloat {
        let rowHeight: CGFloat = self.frame.height / 2
        let monospacedFontState = self.monospacedFontState
        let alignment = self.alignment

        let key = "two|\(monospacedFontState)|\(alignment.rawValue)"
        let attributes: () -> [NSAttributedString.Key: Any] = {
            let font: NSFont = monospacedFontState
                ? NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .light)
                : NSFont.systemFont(ofSize: 10, weight: .light)
            let style = NSMutableParagraphStyle()
            style.alignment = alignment
            return [
                NSAttributedString.Key.font: font,
                NSAttributedString.Key.foregroundColor: NSColor.textColor,
                NSAttributedString.Key.paragraphStyle: style
            ]
        }

        let top = self.textCache.entry(topElement.value, key: key, attributes: attributes)
        let bottom = bottomElement.map { self.textCache.entry($0.value, key: key, attributes: attributes) }

        let column = "two|\(topElement.key)|\(bottomElement?.key ?? "")"
        let width = self.columnWidth(max(top.width, bottom?.width ?? 0), key: column, minimumTextWidth: self.fixedSizeState ? 30 : 20)

        top.string.draw(with: CGRect(x: x, y: rowHeight+1, width: width, height: rowHeight))
        if let bottom {
            bottom.string.draw(with: CGRect(x: x, y: 1, width: width, height: rowHeight))
        }

        return width
    }

    private func columnWidth(_ textWidth: CGFloat, key: String, minimumTextWidth: CGFloat = 0) -> CGFloat {
        let width = textWidth.rounded(.up) + 2
        if self.fitToContent { return width }
        let peakWidth = max(width, self.stickyWidths[key] ?? 0, minimumTextWidth + 2)
        self.stickyWidths[key] = peakWidth
        return peakWidth
    }

    public func setValues(_ values: [Stack_t]) {
        // The reader delivers snapshots on the main thread, as do drag and drop
        // and all settings callbacks. Read each stored rank only once per sample.
        let sorted = values.map { ($0, $0.index) }.sorted { $0.1 < $1.1 }.map { $0.0 }
        guard self.values != sorted else { return }
        let changed = !self.values.elementsEqual(sorted, by: { $0.key == $1.key && $0.label == $1.label })
        self.values = sorted
        if changed {
            self.stickyWidths.removeAll()
            self.orderTableView.update()
        }
        self.needsDisplay = true
    }

    // MARK: - Settings

    public override func settings() -> NSView {
        let view = SettingsContainerView()

        var rows = [
            PreferencesRow(localizedString("Display mode"), component: self.selectView(
                action: #selector(self.changeDisplayMode),
                items: SensorsWidgetMode,
                selected: self.modeState.rawValue
            )),
            PreferencesRow(localizedString("Monospaced font"), component: self.switchView(
                action: #selector(self.toggleMonospacedFont),
                state: self.monospacedFontState
            )),
            PreferencesRow(localizedString("Alignment"), component: self.selectView(
                action: #selector(self.toggleAlignment),
                items: Alignments,
                selected: self.alignmentState
            ))
        ]
        if !self.fitToContent {
            rows.append(PreferencesRow(localizedString("Static width"), component: self.switchView(
                action: #selector(self.toggleSize),
                state: self.fixedSizeState
            )))
        }
        let section = PreferencesSection(group: "Stack widget", rows)
        section.setFooter(localizedString("Choose sensors in the Module tab. Drag rows to reorder."))
        view.addArrangedSubview(section)

        view.addArrangedSubview(self.orderTableView)

        return view
    }

    @objc private func changeDisplayMode(_ sender: NSPopUpButton) {
        guard let key = sender.selectedItem?.representedObject as? String else { return }
        self.modeState = StackMode(rawValue: key) ?? .auto
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_mode", value: key)
        self.display()
    }

    @objc private func toggleSize(_ sender: NSControl) {
        self.fixedSizeState = controlState(sender)
        self.stickyWidths.removeAll()
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_size", value: self.fixedSizeState)
        self.display()
    }

    @objc private func toggleMonospacedFont(_ sender: NSControl) {
        self.monospacedFontState = controlState(sender)
        self.stickyWidths.removeAll()
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_monospacedFont", value: self.monospacedFontState)
        self.display()
    }

    @objc private func toggleAlignment(_ sender: NSPopUpButton) {
        guard let key = sender.selectedItem?.representedObject as? String else { return }
        if let newAlignment = Alignments.first(where: { $0.key == key }) {
            self.alignmentState = newAlignment.key
        }
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_alignment", value: key)
        self.display()
    }
}

private class OrderTableView: NSView, NSTableViewDelegate, NSTableViewDataSource {
    private let scrollView = NSScrollView()
    private let tableView = NSTableView()
    private let dragDropType = NSPasteboard.PasteboardType(rawValue: "\(Bundle.main.bundleIdentifier ?? "Cat").sensors-row")

    fileprivate var getList: () -> [Stack_t] = { [] }
    fileprivate var setList: ([Stack_t]) -> Void = { _ in }

    init() {
        super.init(frame: NSRect.zero)

        self.translatesAutoresizingMaskIntoConstraints = false
        self.wantsLayer = true
        self.layer?.cornerRadius = 3

        self.scrollView.translatesAutoresizingMaskIntoConstraints = false
        self.scrollView.documentView = self.tableView
        self.scrollView.hasHorizontalScroller = false
        self.scrollView.hasVerticalScroller = true
        self.scrollView.autohidesScrollers = true
        self.scrollView.backgroundColor = NSColor.clear
        self.scrollView.drawsBackground = true

        self.tableView.frame = self.scrollView.bounds
        self.tableView.delegate = self
        self.tableView.dataSource = self
        self.tableView.headerView = nil
        self.tableView.allowsMultipleSelection = false
        self.tableView.backgroundColor = NSColor.clear
        self.tableView.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        self.tableView.registerForDraggedTypes([self.dragDropType])
        self.tableView.gridColor = .gridColor
        self.tableView.gridStyleMask = [.solidVerticalGridLineMask, .solidHorizontalGridLineMask]
        self.tableView.style = .plain

        self.tableView.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier(rawValue: "name")))

        self.addSubview(self.scrollView)

        NSLayoutConstraint.activate([
            self.scrollView.leftAnchor.constraint(equalTo: self.leftAnchor),
            self.scrollView.rightAnchor.constraint(equalTo: self.rightAnchor),
            self.scrollView.topAnchor.constraint(equalTo: self.topAnchor),
            self.scrollView.bottomAnchor.constraint(equalTo: self.bottomAnchor),

            self.heightAnchor.constraint(equalToConstant: 120)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    fileprivate func update() {
        self.tableView.reloadData()
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        return self.getList().count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let list = self.getList()
        if !list.indices.contains(row) { return nil }
        let item = list[row]

        let text: NSTextField = NSTextField()
        text.drawsBackground = false
        text.isBordered = false
        text.isEditable = false
        text.isSelectable = false
        text.translatesAutoresizingMaskIntoConstraints = false
        text.identifier = NSUserInterfaceItemIdentifier(item.key)

        switch tableColumn?.identifier.rawValue {
        case "name": text.stringValue = item.label ?? item.key
        default: break
        }

        text.sizeToFit()

        let cell = NSTableCellView()
        cell.addSubview(text)

        NSLayoutConstraint.activate([
            text.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6),
            text.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -6),
            text.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])

        return cell
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        let list = self.getList()
        guard list.indices.contains(row) else { return nil }
        let item = NSPasteboardItem()
        item.setString(list[row].key, forType: self.dragDropType)
        return item
    }

    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int, proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
        if dropOperation == .above, info.draggingSource as? NSTableView === tableView {
            return .move
        }
        return []
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
        var list = self.getList()
        guard info.draggingSource as? NSTableView === tableView,
              let key = info.draggingPasteboard.string(forType: self.dragDropType),
              let source = list.firstIndex(where: { $0.key == key }),
              (0...list.count).contains(row) else { return false }
        list.insert(list.remove(at: source), at: source < row ? row - 1 : row)
        for i in list.indices { list[i].index = i }
        self.setList(list)
        tableView.reloadData()
        return true
    }
}
