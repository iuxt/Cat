import AppKit
import UniformTypeIdentifiers

nonisolated private final class ArchiveMenuItem: NSMenuItem {
    @MainActor var invoke: (() -> Void)?
    @MainActor @objc func performAction() { invoke?() }
}

extension ArchiveOutlineView.Coordinator {
    func contextMenu(row: Int) -> NSMenu? {
        guard let outline else { return nil }
        let model = parent.model
        let menu = NSMenu()
        menu.autoenablesItems = false
        let readOnly = ArchiveEditor.Failure.readOnly.localizedDescription
        @discardableResult
        func add(_ key: String, _ symbol: String, _ shortcut: String = "", modifiers: NSEvent.ModifierFlags = .command,
                 enabled: Bool = true, editing: Bool = false, count: Int? = nil, action: @escaping () -> Void) -> NSMenuItem {
            let label = AppLocalization.localized(key)
            let title = count.map { String(format: label, Int64($0)) } ?? label
            let item = ArchiveMenuItem(title: title, action: #selector(ArchiveMenuItem.performAction), keyEquivalent: shortcut)
            item.target = item
            item.invoke = action
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            item.keyEquivalentModifierMask = modifiers
            item.isEnabled = enabled && (!editing || model.canEdit)
            if editing && !model.canEdit && !model.busy { item.toolTip = readOnly }
            menu.addItem(item)
            return item
        }

        guard row >= 0, let node = outline.item(atRow: row) as? ArchiveOutlineView.Node else {
            add("Extract All Here", "square.and.arrow.down", enabled: !model.busy, action: parent.extractAll)
            add("Add Files…", "plus", editing: true) { self.pickFiles(in: "") }
            menu.addItem(.separator())
            add("Expand All", "chevron.down", enabled: !model.outline.children.isEmpty) { outline.expandItem(nil, expandChildren: true) }
            add("Collapse All", "chevron.right", enabled: !model.outline.children.isEmpty) { outline.collapseItem(nil, collapseChildren: true) }
            menu.addItem(.separator())
            add("Verify Archive", "checkmark.shield", enabled: !model.busy) { model.verify() }
            add("Refresh", "arrow.clockwise", "r", enabled: !model.busy) { model.reload() }
            return menu
        }
        if !outline.isRowSelected(row) {
            outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        let selected = model.selectedEntries
        guard !selected.isEmpty else { return nil }
        let single = selected.count == 1
        let entry = node.entry
        let extractable = !model.busy && selected.allSatisfy(\.canExtract)
        add(single ? "Extract To…" : "Extract %lld Items To…", "square.and.arrow.down", "e",
            enabled: extractable, count: single ? nil : selected.count, action: parent.chooseDestination)
        add("Extract Beside Archive", "folder", "e", modifiers: [.command, .shift], enabled: extractable) {
            model.extractSelected(into: model.url.deletingLastPathComponent())
        }
        menu.addItem(.separator())
        if single {
            if entry.isDirectory {
                if !model.isFiltering {
                    let expanded = outline.isItemExpanded(node)
                    add(expanded ? "Collapse" : "Expand", expanded ? "chevron.up" : "chevron.down",
                        enabled: outline.isExpandable(node)) {
                        if expanded { outline.collapseItem(node) } else { outline.expandItem(node) }
                    }
                }
            } else {
                let previewable = !model.busy && entry.canPreview && entry.size <= ArchiveBrowserService.previewLimit
                add("Quick Look", "eye", " ", modifiers: [], enabled: previewable, action: parent.quickLook)
                let open = add("Open With", "arrow.up.forward.app", enabled: extractable) {}
                open.submenu = applicationMenu(for: entry)
            }
            if model.isFiltering {
                add("Show in Containing Folder", "folder.badge.magnifyingglass") { model.resetFilters() }
            }
        }
        add("Get Info", "info.circle", "i") { self.showInfo(selected) }
        menu.addItem(.separator())
        add(single ? "Copy" : "Copy %lld Items", "doc.on.doc", "c", enabled: extractable,
            count: single ? nil : selected.count) { model.copyFiles() }
        add("Copy Name", "textformat") { self.copyText(selected.map(\.name)) }
        add("Copy Path in Archive", "link", "c", modifiers: [.command, .option]) { self.copyText(selected.map(\.normalizedPath)) }
        menu.addItem(.separator())
        if single {
            add("Rename Archive Item…", "pencil", editing: true) { self.rename(entry) }
            if !entry.isDirectory {
                add("Replace File…", "arrow.triangle.2.circlepath", editing: true) { self.pickFiles(in: entry.parent, replacing: entry) }
            }
            add("Add Files…", "plus", editing: true) {
                self.pickFiles(in: entry.isDirectory ? entry.normalizedPath : entry.parent)
            }
            menu.addItem(.separator())
        }
        let deletion = add(single ? "Delete from Archive…" : "Delete %lld Items from Archive…", "trash", "\u{8}",
                           editing: true, count: single ? nil : selected.count) { self.confirmDelete(selected) }
        if deletion.isEnabled {
            deletion.attributedTitle = NSAttributedString(string: deletion.title, attributes: [.foregroundColor: NSColor.systemRed])
            deletion.image = deletion.image?.withSymbolConfiguration(.init(hierarchicalColor: .systemRed))
        } else if !model.busy {
            let reason = NSMenuItem(title: AppLocalization.localized("Archive is read-only"), action: nil, keyEquivalent: "")
            reason.toolTip = readOnly
            reason.isEnabled = false
            menu.addItem(reason)
        }
        return menu
    }

    func handleShortcut(_ event: NSEvent) -> Bool {
        let model = parent.model
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard !model.selectedIDs.isEmpty, !model.busy else { return false }
        switch (event.charactersIgnoringModifiers?.lowercased(), flags) {
        case ("c", .command): model.copyFiles()
        case ("c", [.command, .option]): copyText(model.selectedEntries.map(\.normalizedPath))
        case ("e", .command): parent.chooseDestination()
        case ("e", [.command, .shift]): model.extractSelected(into: model.url.deletingLastPathComponent())
        case ("i", .command): showInfo(model.selectedEntries)
        case ("\u{7f}", .command), ("\u{8}", .command):
            if model.canEdit && !event.isARepeat { confirmDelete(model.selectedEntries) }
        default: return false
        }
        return true
    }

    private func copyText(_ lines: [String]) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
    }

    private func applicationMenu(for entry: ArchiveEntry) -> NSMenu {
        let menu = NSMenu()
        let type = UTType(filenameExtension: (entry.name as NSString).pathExtension) ?? .data
        let applications = NSWorkspace.shared.urlsForApplications(toOpen: type)
        for app in applications {
            let item = ArchiveMenuItem(title: FileManager.default.displayName(atPath: app.path),
                                       action: #selector(ArchiveMenuItem.performAction), keyEquivalent: "")
            item.target = item
            item.invoke = { self.parent.model.openWith(app) }
            item.image = NSWorkspace.shared.icon(forFile: app.path)
            item.image?.size = NSSize(width: 16, height: 16)
            menu.addItem(item)
        }
        if !applications.isEmpty { menu.addItem(.separator()) }
        let other = ArchiveMenuItem(title: AppLocalization.localized("Other…"),
                                    action: #selector(ArchiveMenuItem.performAction), keyEquivalent: "")
        other.target = other
        other.invoke = {
            guard let window = self.outline?.window else { return }
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.applicationBundle]
            panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
            panel.beginSheetModal(for: window) { response in
                if response == .OK, let app = panel.url { self.parent.model.openWith(app) }
            }
        }
        menu.addItem(other)
        return menu
    }

    func outlineView(_ outlineView: NSOutlineView, validateDrop info: NSDraggingInfo, proposedItem item: Any?,
                     proposedChildIndex index: Int) -> NSDragOperation {
        guard parent.model.canEdit, info.draggingSource as? NSOutlineView !== outlineView,
              info.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]),
              item == nil || (item as? ArchiveOutlineView.Node)?.entry.isDirectory == true else { return [] }
        outlineView.setDropItem(item, dropChildIndex: NSOutlineViewDropOnItemIndex)
        return .copy
    }

    func outlineView(_ outlineView: NSOutlineView, acceptDrop info: NSDraggingInfo, item: Any?, childIndex index: Int) -> Bool {
        guard parent.model.canEdit, let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self],
              options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty else { return false }
        let folder = (item as? ArchiveOutlineView.Node)?.entry.normalizedPath ?? ""
        parent.model.edit(.add(urls, to: folder))
        return true
    }
}
