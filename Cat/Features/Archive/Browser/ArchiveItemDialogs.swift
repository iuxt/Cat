import AppKit

nonisolated struct ArchiveItemSummary: Sendable {
    var files = 0
    var folders = 0
    var size: Int64? = 0
    var packed: Int64? = 0
    var encrypted = false

    init(_ selection: [ArchiveEntry], in entries: [ArchiveEntry]) {
        let roots = Set(selection.map(\.normalizedPath))
        let hasFolder = selection.contains(where: \.isDirectory)
        let folder = hasFolder && roots.count == 1 ? roots.first : nil
        let prefix = folder.map { $0 + "/" }
        for item in hasFolder ? entries : selection {
            if let folder, let prefix {
                let path = item.normalizedPath
                guard path == folder || path.hasPrefix(prefix) else { continue }
            } else if hasFolder {
                var path = item.normalizedPath
                while !roots.contains(path), let slash = path.lastIndex(of: "/") { path.removeSubrange(slash...) }
                guard roots.contains(path) else { continue }
            }
            encrypted = encrypted || item.encrypted
            if item.isDirectory { folders += 1; continue }
            files += 1
            size = Self.add(size, item.size)
            packed = Self.add(packed, item.packedSize)
        }
    }

    @concurrent
    static func calculate(_ selection: [ArchiveEntry], in entries: [ArchiveEntry]) async -> Self {
        Self(selection, in: entries)
    }

    private static func add(_ a: Int64?, _ b: Int64?) -> Int64? {
        guard let a, let b, b >= 0 else { return nil }
        let result = a.addingReportingOverflow(b)
        return result.overflow ? nil : result.partialValue
    }

    var ratio: String {
        guard let size, size > 0, let packed else { return "—" }
        return (Double(packed) / Double(size)).formatted(.percent.precision(.fractionLength(1)))
    }

    var counts: String {
        String(format: AppLocalization.localized("%lld files, %lld folders"), Int64(files), Int64(folders))
    }
}

extension ArchiveOutlineView.Coordinator {
    // A selected folder can cover the entire archive. Don't stall keyboard
    // navigation or present a stale confirmation after the selection changes.
    private func withSummary(_ selection: [ArchiveEntry], present: @escaping (ArchiveItemSummary) -> Void) {
        summaryTask?.cancel()
        guard let window = outline?.window, !selection.isEmpty else { return }
        let model = parent.model
        let snapshot = model.outline.id
        let selectedIDs = model.selectedIDs
        let entries = model.entries
        summaryTask = Task { [weak self, weak window] in
            guard !Task.isCancelled else { return }
            let summary = await ArchiveItemSummary.calculate(selection, in: entries)
            guard !Task.isCancelled, let self, let window, self.outline?.window === window,
                  window.isVisible, window.attachedSheet == nil, !model.loading,
                  model.outline.id == snapshot, model.selectedIDs == selectedIDs else { return }
            present(summary)
        }
    }

    func showInfo(_ selection: [ArchiveEntry]) {
        withSummary(selection) { [weak self] summary in self?.showInfo(selection, summary: summary) }
    }

    private func showInfo(_ selection: [ArchiveEntry], summary: ArchiveItemSummary) {
        guard let window = outline?.window, let first = selection.first else { return }
        func size(_ value: Int64?) -> String {
            value.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "—"
        }
        var rows = [(String, String)]()
        if selection.count == 1 {
            rows.append(("Path in Archive", first.normalizedPath))
            if let date = first.modifiedDate { rows.append(("Date Modified", date.formatted())) }
            if let date = first.createdDate { rows.append(("Date Created", date.formatted())) }
        }
        rows += [("Size", size(summary.size)), ("Compressed Size", size(summary.packed)),
                 ("Compression Ratio", summary.ratio), ("Encrypted", AppLocalization.localized(summary.encrypted ? "Yes" : "No"))]
        let alert = NSAlert()
        alert.messageText = selection.count == 1 ? first.name : summary.counts
        let labels = rows.map { AppLocalization.localized($0.0) + "  " + $0.1 }
        alert.informativeText = (selection.count == 1 && first.isDirectory ? [summary.counts] + labels : labels).joined(separator: "\n")
        alert.addButton(withTitle: AppLocalization.localized("Close"))
        alert.beginSheetModal(for: window)
    }

    func confirmDelete(_ selected: [ArchiveEntry]) {
        guard !selected.isEmpty, parent.model.canEdit else { return }
        withSummary(selected) { [weak self] summary in self?.confirmDelete(selected, summary: summary) }
    }

    private func confirmDelete(_ selected: [ArchiveEntry], summary: ArchiveItemSummary) {
        guard parent.model.canEdit else { return }
        let title = selected.count == 1
            ? String(format: AppLocalization.localized("Delete “%@” from the archive?"), selected[0].name)
            : String(format: AppLocalization.localized("Delete %lld items from the archive?"), Int64(selected.count))
        let details = String(format: AppLocalization.localized("Archive: %@"), parent.model.url.lastPathComponent)
            + "\n" + summary.counts + "\n" + selected.prefix(4).map(\.normalizedPath).joined(separator: "\n")
            + (selected.count > 4 ? "\n…" : "")
        confirm(.delete(selected), title: title, details: details, button: "Delete")
    }

    private func confirm(_ change: ArchiveEditor.Change, title: String, details: String, button: String) {
        guard let window = outline?.window else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = details + "\n\n" + AppLocalization.localized("Extracted copies are unaffected. This cannot be undone.")
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = AppLocalization.localized("Keep a backup of the original archive")
        alert.suppressionButton?.state = .off
        alert.addButton(withTitle: AppLocalization.localized("Cancel")).keyEquivalent = "\r"
        alert.addButton(withTitle: AppLocalization.localized(button)).hasDestructiveAction = true
        alert.beginSheetModal(for: window) { response in
            guard response == .alertSecondButtonReturn else { return }
            self.parent.model.edit(change, backup: alert.suppressionButton?.state == .on)
        }
    }

    func rename(_ entry: ArchiveEntry) {
        guard let window = outline?.window else { return }
        let alert = NSAlert()
        alert.messageText = AppLocalization.localized("Rename")
        alert.informativeText = entry.normalizedPath
        let field = NSTextField(string: entry.name)
        field.frame = NSRect(x: 0, y: 0, width: 290, height: 24)
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: AppLocalization.localized("Rename"))
        alert.addButton(withTitle: AppLocalization.localized("Cancel"))
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn, field.stringValue != entry.name else { return }
            self.parent.model.edit(.rename(entry, field.stringValue))
        }
    }

    func pickFiles(in folder: String, replacing entry: ArchiveEntry? = nil) {
        guard let window = outline?.window else { return }
        let panel = NSOpenPanel()
        panel.title = AppLocalization.localized(entry == nil ? "Add Files…" : "Replace File…")
        panel.message = parent.model.url.lastPathComponent + "/" + (entry?.normalizedPath ?? folder)
        panel.canChooseDirectories = entry == nil
        panel.allowsMultipleSelection = entry == nil
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let file = panel.url else { return }
            if let entry {
                let title = String(format: AppLocalization.localized("Replace “%@” in the archive?"), entry.name)
                self.confirm(.replace(entry, file), title: title,
                             details: file.path + "\n→ " + self.parent.model.url.lastPathComponent + "/" + entry.normalizedPath,
                             button: "Replace")
            } else {
                self.parent.model.edit(.add(panel.urls, to: folder))
            }
        }
    }
}
