import SwiftUI
import UniformTypeIdentifiers

struct ArchiveOutlineView: View {
    @ObservedObject var model: ArchiveBrowserModel
    let showsCreatedDate: Bool
    let extractAll: () -> Void
    let chooseDestination: () -> Void
    @State var dialog: ArchiveItemDialog?
    @State var importAction = ArchiveImportAction.add("")
    @State var importing = false

    var body: some View {
        ScrollViewReader { proxy in
            table
                .onChange(of: model.outline.children.isEmpty) { _, flat in
                    if !flat, let id = model.selection { proxy.scrollTo(id) }
                }
        }
        .contextMenu(forSelectionType: String.self, menu: contextMenu, primaryAction: openItem)
        .onKeyPress(phases: .down, action: handleShortcut)
        .dropDestination(for: URL.self, isEnabled: model.canEdit) { urls, _ in
            model.addDroppedFiles(urls, to: "")
        }
        .sheet(item: $dialog) { item in
            ArchiveItemSheet(model: model, dialog: item)
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: importAction.types,
                      allowsMultipleSelection: importAction.allowsMultiple, onCompletion: finishImport)
        .fileDialogDefaultDirectory(importAction.defaultDirectory)
        .fileDialogMessage(importAction.message(archive: model.url))
        .accessibilityLabel(AppLocalization.localized("Archive"))
    }

    private var table: some View {
        Table(of: ArchiveEntry.self,
              selection: Binding(get: { Set(model.selectedIDs) }, set: model.select),
              sortOrder: $model.sortOrder) {
            TableColumn(Text(appLocalized: "Name"), sortUsing: ArchiveEntrySortComparator()) { entry in
                HStack(spacing: 7) {
                    icon(entry).resizable().scaledToFit().frame(width: 18, height: 18)
                        .accessibilityHidden(true)
                    Text(verbatim: entry.name).truncationMode(.middle)
                }
                .lineLimit(1)
                .help(entry.normalizedPath)
            }
            .width(min: 125, ideal: 132)
            TableColumn(Text(appLocalized: "Size"), sortUsing: ArchiveEntrySortComparator(field: .size)) { entry in
                cell(entry.isDirectory ? "—" : ByteCountFormatter.string(fromByteCount: entry.size, countStyle: .file))
            }
            .width(min: 60, ideal: 65, max: 115)
            TableColumn(Text(appLocalized: "Date Modified"), sortUsing: ArchiveEntrySortComparator(field: .modified)) { entry in
                cell(entry.modifiedDate.map(Self.dateFormatter.string) ?? "—")
            }
            .width(min: 132, ideal: 137, max: 190)
            TableColumn(Text(appLocalized: "Kind")) { entry in
                cell(kind(entry))
            }
            .width(min: 60, ideal: 65, max: 180)
            if showsCreatedDate {
                TableColumn(Text(appLocalized: "Date Created"), sortUsing: ArchiveEntrySortComparator(field: .created)) { entry in
                    cell(entry.createdDate.map(Self.dateFormatter.string) ?? "—")
                }
                .width(min: 132, ideal: 137, max: 190)
            }
        } rows: {
            ArchiveRows(model: model, entries: model.outline.roots, children: model.outline.children,
                        expanded: model.expandedFolders)
        }
        .tableStyle(.inset(alternatesRowBackgrounds: false))
        .environment(\.defaultMinListRowHeight, 31)
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = .current
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }()

    private func cell(_ value: String) -> some View {
        Text(verbatim: value).lineLimit(1).help(value)
    }

    private func icon(_ entry: ArchiveEntry) -> Image {
        if entry.isLink { return Image(systemName: "link") }
        if entry.isDirectory { return Image(nsImage: NSWorkspace.shared.icon(for: .folder)) }
        let ext = (entry.name as NSString).pathExtension.lowercased()
        return FileTypeIconProvider.shared.source(for: ext).swiftUIImage
    }

    private func kind(_ entry: ArchiveEntry) -> String {
        if entry.isDirectory { return AppLocalization.localized("Folder") }
        if entry.isLink { return AppLocalization.localized("Link") }
        let ext = (entry.name as NSString).pathExtension
        return UTType(filenameExtension: ext)?.localizedDescription ?? (ext.isEmpty ? AppLocalization.localized("File") : ext.uppercased())
    }

    func openItem(_ ids: Set<String>) {
        guard ids.count == 1 else { return }
        model.select(ids)
        guard let entry = model.selectedEntry else { return }
        if entry.isDirectory {
            guard model.outline.children[entry.normalizedPath] != nil else { return }
            model.setExpanded(!model.expandedFolders.contains(entry.normalizedPath), folder: entry.normalizedPath)
        } else {
            model.openQuickLook()
        }
    }
}

/// SwiftUI builds each branch on demand. Selection and preview changes reuse
/// the sorted tree, even for archives with tens of thousands of entries.
private struct ArchiveRows: TableRowContent {
    typealias TableRowValue = ArchiveEntry
    let model: ArchiveBrowserModel
    let entries: [ArchiveEntry]
    let children: [String: [ArchiveEntry]]
    let expanded: Set<String>

    @TableRowBuilder<ArchiveEntry> var tableRowBody: some TableRowContent<ArchiveEntry> {
        ForEach(entries) { entry in
            if entry.isDirectory {
                folderRow(entry)
                    .itemProvider { model.dragProvider(for: entry) }
                    .dropDestination(for: URL.self) { urls in
                        model.addDroppedFiles(urls, to: entry.normalizedPath)
                    }
            } else {
                TableRow(entry).itemProvider { model.dragProvider(for: entry) }
            }
        }
    }

    @TableRowBuilder<ArchiveEntry>
    private func folderRow(_ entry: ArchiveEntry) -> some TableRowContent<ArchiveEntry> {
        let path = entry.normalizedPath
        if let items = children[path], !items.isEmpty {
            DisclosureTableRow(entry, isExpanded: Binding(
                get: { expanded.contains(path) },
                set: { model.setExpanded($0, folder: path) }
            )) {
                ArchiveRows(model: model, entries: items, children: children, expanded: expanded)
            }
        } else {
            TableRow(entry)
        }
    }
}
