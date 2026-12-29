import SwiftUI
import UniformTypeIdentifiers

extension ArchiveOutlineView {
    @ViewBuilder func contextMenu(_ ids: Set<String>) -> some View {
        let entries = model.entries(for: ids)
        if let first = entries.first {
            itemMenu(entries, first: first)
        } else if ids.isEmpty {
            Button(AppLocalization.localized("Extract All Here"), systemImage: "square.and.arrow.down", action: extractAll)
                .disabled(model.busy)
            Button(AppLocalization.localized("Add Files…"), systemImage: "plus") { pick(.add("")) }
                .disabled(!model.canEdit)
            Divider()
            Button(AppLocalization.localized("Expand All"), systemImage: "chevron.down") { model.setAllExpanded(true) }
                .disabled(model.outline.children.isEmpty)
            Button(AppLocalization.localized("Collapse All"), systemImage: "chevron.right") { model.setAllExpanded(false) }
                .disabled(model.outline.children.isEmpty)
            Divider()
            Button(AppLocalization.localized("Verify Archive"), systemImage: "checkmark.shield") { model.verify() }
                .disabled(model.busy)
            Button(AppLocalization.localized("Refresh"), systemImage: "arrow.clockwise") { model.reload() }
                .keyboardShortcut("r")
                .disabled(model.busy)
        }
    }

    @ViewBuilder private func itemMenu(_ entries: [ArchiveEntry], first: ArchiveEntry) -> some View {
        let single = entries.count == 1
        let extractable = !model.busy && entries.allSatisfy(\.canExtract)
        let ids = Set(entries.map(\.id))
        Button(title("Extract To…", "Extract %lld Items To…", entries.count), systemImage: "square.and.arrow.down") {
            model.select(ids)
            chooseDestination()
        }
        .keyboardShortcut("e")
        .disabled(!extractable)
        Button(AppLocalization.localized("Extract Beside Archive"), systemImage: "folder") {
            model.select(ids)
            model.extractSelected(into: model.url.deletingLastPathComponent())
        }
        .keyboardShortcut("e", modifiers: [.command, .shift])
        .disabled(!extractable)
        Divider()
        if single {
            if first.isDirectory {
                if !model.isFiltering {
                    let expanded = model.expandedFolders.contains(first.normalizedPath)
                    Button(AppLocalization.localized(expanded ? "Collapse" : "Expand"),
                           systemImage: expanded ? "chevron.up" : "chevron.down") {
                        model.setExpanded(!expanded, folder: first.normalizedPath)
                    }
                    .disabled(model.outline.children[first.normalizedPath] == nil)
                }
            } else {
                Button(AppLocalization.localized("Quick Look"), systemImage: "eye") {
                    model.select(ids)
                    model.openQuickLook()
                }
                .keyboardShortcut(.space, modifiers: [])
                .disabled(!extractable || !first.canPreview || first.size > ArchiveBrowserService.previewLimit)
                applicationMenu(for: first).disabled(!extractable)
            }
            if model.isFiltering {
                Button(AppLocalization.localized("Show in Containing Folder"), systemImage: "folder.badge.magnifyingglass") {
                    model.select(ids)
                    model.resetFilters()
                }
            }
        }
        Button(AppLocalization.localized("Get Info"), systemImage: "info.circle") {
            model.select(ids)
            dialog = .info(entries)
        }
        .keyboardShortcut("i")
        Divider()
        Button(title("Copy", "Copy %lld Items", entries.count), systemImage: "doc.on.doc") {
            model.select(ids)
            model.copyFiles()
        }
        .keyboardShortcut("c")
        .disabled(!extractable)
        Button(AppLocalization.localized("Copy Name"), systemImage: "textformat") { copyText(entries.map(\.name)) }
        Button(AppLocalization.localized("Copy Path in Archive"), systemImage: "link") { copyText(entries.map(\.normalizedPath)) }
            .keyboardShortcut("c", modifiers: [.command, .option])
        Divider()
        Group {
            if single {
                Button(AppLocalization.localized("Rename Archive Item…"), systemImage: "pencil") {
                    model.select(ids)
                    dialog = .rename(first)
                }
                if !first.isDirectory {
                    Button(AppLocalization.localized("Replace File…"), systemImage: "arrow.triangle.2.circlepath") {
                        model.select(ids)
                        pick(.replace(first))
                    }
                }
                Button(AppLocalization.localized("Add Files…"), systemImage: "plus") {
                    pick(.add(first.isDirectory ? first.normalizedPath : first.parent))
                }
                Divider()
            }
            Button(title("Delete from Archive…", "Delete %lld Items from Archive…", entries.count),
                   systemImage: "trash", role: .destructive) {
                model.select(ids)
                dialog = .delete(entries)
            }
            .keyboardShortcut(.delete)
        }
        .disabled(!model.canEdit)
        if !model.canEdit && !model.busy {
            Text(appLocalized: "Archive is read-only")
                .help(ArchiveEditor.Failure.readOnly.localizedDescription)
        }
    }

    private func title(_ single: String, _ plural: String, _ count: Int) -> String {
        count == 1 ? AppLocalization.localized(single) : String(format: AppLocalization.localized(plural), Int64(count))
    }

    private func applicationMenu(for entry: ArchiveEntry) -> some View {
        Menu(AppLocalization.localized("Open With"), systemImage: "arrow.up.forward.app") {
            let type = UTType(filenameExtension: (entry.name as NSString).pathExtension) ?? .data
            let applications = NSWorkspace.shared.urlsForApplications(toOpen: type)
            ForEach(applications, id: \.self) { app in
                Button {
                    model.selection = entry.id
                    model.openWith(app)
                } label: {
                    Label {
                        Text(verbatim: FileManager.default.displayName(atPath: app.path))
                    } icon: {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
                            .resizable().frame(width: 16, height: 16)
                    }
                }
            }
            if !applications.isEmpty { Divider() }
            Button(AppLocalization.localized("Other…")) {
                model.selection = entry.id
                pick(.application)
            }
        }
    }

    // Scope shortcuts to the focused table, leaving text fields' commands alone.
    func handleShortcut(_ event: KeyPress) -> KeyPress.Result {
        guard !model.selectedIDs.isEmpty, !model.busy, dialog == nil, !importing else { return .ignored }
        let flags = event.modifiers.intersection([.command, .shift, .option, .control])
        switch (event.key, flags) {
        case (.space, []) where model.canQuickLook: model.openQuickLook()
        case ("c", .command): model.copyFiles()
        case ("c", [.command, .option]): copyText(model.selectedEntries.map(\.normalizedPath))
        case ("e", .command): chooseDestination()
        case ("e", [.command, .shift]): model.extractSelected(into: model.url.deletingLastPathComponent())
        case ("i", .command): dialog = .info(model.selectedEntries)
        case (.delete, .command), (.deleteForward, .command):
            if model.canEdit { dialog = .delete(model.selectedEntries) }
        default: return .ignored
        }
        return .handled
    }

    private func copyText(_ lines: [String]) {
        DesktopActions.copyText(lines.joined(separator: "\n"))
    }
}
