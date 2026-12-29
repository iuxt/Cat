import SwiftUI
import UniformTypeIdentifiers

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

enum ArchiveImportAction {
    case add(String), replace(ArchiveEntry), application

    var types: [UTType] {
        switch self {
        case .add: [.item, .folder]
        case .replace: [.data]
        case .application: [.applicationBundle]
        }
    }

    var allowsMultiple: Bool {
        if case .add = self { return true }
        return false
    }

    var defaultDirectory: URL? {
        if case .application = self { return URL(fileURLWithPath: "/Applications", isDirectory: true) }
        return nil
    }

    func message(archive: URL) -> String {
        switch self {
        case .add(let folder): AppLocalization.localized("Add Files…") + "\n" + archive.lastPathComponent + "/" + folder
        case .replace(let entry): AppLocalization.localized("Replace File…") + "\n" + archive.lastPathComponent + "/" + entry.normalizedPath
        case .application: AppLocalization.localized("Open With")
        }
    }
}

extension ArchiveOutlineView {
    func pick(_ action: ArchiveImportAction) {
        importAction = action
        importing = true
    }

    func finishImport(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result, let first = urls.first else { return }
        switch importAction {
        case .add(let folder): model.addDroppedFiles(urls, to: folder)
        case .replace(let entry):
            if model.canEdit, entry == model.selectedEntry { dialog = .replace(entry, first) }
        case .application: model.openWith(first)
        }
    }
}

enum ArchiveItemDialog: Identifiable {
    case info([ArchiveEntry]), delete([ArchiveEntry]), rename(ArchiveEntry), replace(ArchiveEntry, URL)

    var id: String {
        switch self {
        case .info: "info"
        case .delete: "delete"
        case .rename: "rename"
        case .replace: "replace"
        }
    }
}

struct ArchiveItemSheet: View {
    @ObservedObject var model: ArchiveBrowserModel
    let dialog: ArchiveItemDialog
    @Environment(\.dismiss) private var dismiss
    @State private var summary: ArchiveItemSummary?
    @State private var name = ""
    @State private var backup = false
    @FocusState private var renameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch dialog {
            case .info(let items):
                info(items)
            case .delete(let items):
                let title = items.count == 1
                    ? String(format: AppLocalization.localized("Delete “%@” from the archive?"), items[0].name)
                    : String(format: AppLocalization.localized("Delete %lld items from the archive?"), Int64(items.count))
                let details = String(format: AppLocalization.localized("Archive: %@"), model.url.lastPathComponent)
                    + "\n" + (summary?.counts ?? "…") + "\n" + items.prefix(4).map(\.normalizedPath).joined(separator: "\n")
                    + (items.count > 4 ? "\n…" : "")
                confirmation(title, details: details, button: "Delete", change: .delete(items), ready: summary != nil)
            case .replace(let entry, let file):
                let title = String(format: AppLocalization.localized("Replace “%@” in the archive?"), entry.name)
                let details = file.path + "\n→ " + model.url.lastPathComponent + "/" + entry.normalizedPath
                confirmation(title, details: details, button: "Replace", change: .replace(entry, file))
            case .rename(let entry):
                Text(appLocalized: "Rename").font(.headline)
                Text(verbatim: entry.normalizedPath).foregroundStyle(.secondary).lineLimit(3).truncationMode(.middle)
                TextField(AppLocalization.localized("Name"), text: $name).focused($renameFocused)
                    .onAppear { name = entry.name; renameFocused = true }
                HStack {
                    Spacer()
                    Button(AppLocalization.localized("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                    Button(AppLocalization.localized("Rename")) {
                        model.edit(.rename(entry, name))
                        dismiss()
                    }
                    .disabled(!model.canEdit || name.isEmpty || name == entry.name)
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(22)
        .frame(width: 430)
        .onChange(of: model.outline.id) { dismiss() }
        .onChange(of: model.selectedIDs) { dismiss() }
        .task {
            // A folder can cover the whole archive. Keep cancellation and the
            // pending summary tied to this particular sheet and selection.
            switch dialog {
            case .delete(let items), .info(let items):
                let result = await ArchiveItemSummary.calculate(items, in: model.entries)
                if !Task.isCancelled { summary = result }
            default: break
            }
        }
    }

    @ViewBuilder private func info(_ items: [ArchiveEntry]) -> some View {
        if let summary {
            let entry = items.count == 1 ? items.first : nil
            Text(verbatim: entry?.name ?? summary.counts).font(.headline).lineLimit(3).truncationMode(.middle)
            if entry?.isDirectory == true { Text(summary.counts) }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                if let entry {
                    row("Path in Archive", entry.normalizedPath)
                    if let date = entry.modifiedDate { row("Date Modified", date.formatted()) }
                    if let date = entry.createdDate { row("Date Created", date.formatted()) }
                }
                row("Size", size(summary.size))
                row("Compressed Size", size(summary.packed))
                row("Compression Ratio", summary.ratio)
                row("Encrypted", AppLocalization.localized(summary.encrypted ? "Yes" : "No"))
            }
            .textSelection(.enabled)
        } else {
            ProgressView().controlSize(.small)
        }
        HStack {
            Spacer()
            Button(AppLocalization.localized("Close")) { dismiss() }.keyboardShortcut(.defaultAction)
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow(alignment: .firstTextBaseline) {
            Text(appLocalized: label).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
            Text(verbatim: value).lineLimit(4).truncationMode(.middle).help(value)
        }
    }

    private func size(_ value: Int64?) -> String {
        value.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "—"
    }

    @ViewBuilder private func confirmation(_ title: String, details: String, button: String,
                                           change: ArchiveEditor.Change, ready: Bool = true) -> some View {
        Label(title, systemImage: "exclamationmark.triangle.fill").font(.headline).lineLimit(4)
        Text(verbatim: details).textSelection(.enabled).lineLimit(10).truncationMode(.middle).help(details)
        Text(appLocalized: "Extracted copies are unaffected. This cannot be undone.").foregroundStyle(.secondary)
        Toggle(AppLocalization.localized("Keep a backup of the original archive"), isOn: $backup)
            .toggleStyle(.checkbox)
        HStack {
            Spacer()
            Button(AppLocalization.localized("Cancel")) { dismiss() }.keyboardShortcut(.defaultAction)
            Button(AppLocalization.localized(button), role: .destructive) {
                model.edit(change, backup: backup)
                dismiss()
            }
            .disabled(!model.canEdit || !ready)
        }
    }
}
