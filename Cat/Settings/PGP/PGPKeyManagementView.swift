import SwiftUI
import UniformTypeIdentifiers

/// The settings window retains list metadata and in-flight operations when the page is evicted.
@MainActor @Observable
final class PGPKeyManagementState {
    enum KeyFilter: String, CaseIterable {
        case all = "All Keys"
        case secret = "Keys With a Private Key"
        case publicOnly = "Public Keys Only"
    }

    private(set) var keys: [PGPKey] = []
    let tablePosition = KeyTablePosition()
    var search = ""
    var filter = KeyFilter.all
    var selection: Set<PGPKey.ID> = []
    private(set) var busy = false
    private(set) var loadError: String?
    var operationError: String?
    var feedback: String?
    var export: CatFileExport?

    var filteredKeys: [PGPKey] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let hexQuery = query.filter { !$0.isWhitespace }
        return keys.filter { key in
            guard filter == .all || key.hasSecret == (filter == .secret) else { return false }
            return query.isEmpty || key.fingerprint.localizedCaseInsensitiveContains(hexQuery)
                || key.keyID.localizedCaseInsensitiveContains(hexQuery)
                || key.identities.contains { $0.value.localizedStandardContains(query) }
        }
    }

    func refresh(selecting fingerprint: String? = nil) {
        guard !busy else { return }
        busy = true
        Task {
            await reloadKeys()
            if let fingerprint, keys.contains(where: { $0.id == fingerprint }) { selection = [fingerprint] }
            busy = false
        }
    }

    private func reloadKeys() async {
        loadError = nil
        do {
            keys = try await PGPService.keys()
        } catch {
            loadError = error.localizedDescription
        }
    }

    func importFiles(_ files: [URL]) {
        guard !busy, !files.isEmpty else { return }
        busy = true
        feedback = nil
        Task {
            var accepted = 0
            var failures: [String] = []
            for file in files {
                do {
                    try await PGPService.importKeys(from: file)
                    accepted += 1
                } catch {
                    failures.append(file.lastPathComponent + "\n" + error.localizedDescription)
                }
            }
            await reloadKeys()
            if accepted > 0 {
                feedback = String(format: AppLocalization.localized("Processed %lld key files."), Int64(accepted))
            }
            if !failures.isEmpty { operationError = failures.joined(separator: "\n\n") }
            busy = false
        }
    }

    func exportKeys(_ selected: [PGPKey]) {
        guard !busy, let first = selected.first else { return }
        busy = true
        feedback = nil
        Task {
            defer { busy = false }
            do {
                let keys = try await PGPService.publicKeyData(selected.map(\.fingerprint))
                let success = selected.count == 1
                    ? AppLocalization.localized("Public key exported.")
                    : String(format: AppLocalization.localized("Exported %lld public keys."), Int64(selected.count))
                export = CatFileExport(data: keys, filename: selected.count == 1 ? first.keyID + ".asc" : "public-keys.asc",
                                       type: CatFileExport.publicKeyType, success: success)
            } catch {
                operationError = error.localizedDescription
            }
        }
    }

    func deleteKeys(_ selected: [PGPKey]) {
        guard !busy, !selected.isEmpty else { return }
        busy = true
        feedback = nil
        Task {
            defer { busy = false }
            do {
                try await PGPService.deleteKeys(selected.map(\.fingerprint))
                selection.subtract(selected.map(\.id))
                feedback = selected.count == 1
                    ? AppLocalization.localized("PGP key deleted.")
                    : String(format: AppLocalization.localized("Deleted %lld PGP keys."), Int64(selected.count))
            } catch {
                operationError = error.localizedDescription
            }
            await reloadKeys()
        }
    }
}

/// Table supports scrolling to IDs but doesn't report its ScrollPosition.
/// Track the visible name cells without invalidating the settings window.
@MainActor
final class KeyTablePosition {
    fileprivate var frame = CGRect.zero
    fileprivate var cells: [String: CGPoint] = [:]
    private var saved: (id: String, offset: CGPoint)?

    var centerID: String? {
        cells.min { abs($0.value.y - frame.midY) < abs($1.value.y - frame.midY) }?.key
    }

    func save() {
        guard let id = centerID, let point = cells[id] else { saved = nil; return }
        saved = (id, CGPoint(x: point.x - frame.minX, y: point.y - frame.minY))
    }

    fileprivate func restore(using reader: ScrollViewProxy) async {
        guard let saved else { return }
        await Task.yield()
        guard !frame.isEmpty, let leadingX = cells.values.map(\.x).max() else { return }
        let target = CGPoint(x: frame.minX + saved.offset.x, y: frame.minY + saved.offset.y)
        var anchor = UnitPoint(x: abs(leadingX - target.x) < 0.25 ? 0 : 0.5, y: 0.5)
        var previous: (anchor: CGFloat, y: CGFloat)?
        // A fractional anchor also restores partially visible rows. Measure
        // how far a unit anchor moves the row instead of assuming a fixed
        // header or row height. Bound corrections when the table clamps.
        for _ in 0..<4 {
            guard !Task.isCancelled else { return }
            let last = cells[saved.id]
            reader.scrollTo(saved.id, anchor: anchor)
            // Table reports cell geometry on a later layout pass. Never apply
            // the same correction twice if the layout hasn't caught up yet.
            let deadline = ContinuousClock.now + .milliseconds(100)
            while cells[saved.id] == nil || cells[saved.id] == last {
                guard ContinuousClock.now < deadline else { return }
                do { try await Task.sleep(for: .milliseconds(5)) } catch { return }
            }
            guard let point = cells[saved.id] else { return }
            let dy = target.y - point.y
            if abs(dy) < 0.25, abs(target.x - point.x) < 0.25 { return }
            if leadingX != point.x {
                anchor.x = min(1, max(0, anchor.x * (leadingX - target.x) / (leadingX - point.x)))
            }
            var range = frame.height
            if let previous, previous.anchor != anchor.y {
                let measured = (point.y - previous.y) / (anchor.y - previous.anchor)
                if measured > 0 { range = measured }
            }
            previous = (anchor.y, point.y)
            anchor.y = min(1, max(0, anchor.y + dy / range))
        }
    }
}

extension View {
    func keyTableCell(_ id: String, in position: KeyTablePosition) -> some View {
        onGeometryChange(for: CGPoint.self) { geometry in
            let cell = geometry.frame(in: .global)
            return CGPoint(x: cell.minX, y: cell.midY)
        } action: { position.cells[id] = $0 }
        .onDisappear { position.cells[id] = nil }
    }

    func preservingKeyTablePosition(_ position: KeyTablePosition) -> some View {
        ScrollViewReader { reader in
            self.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { position.frame = $0 }
                .task { await position.restore(using: reader) }
        }
    }
}

struct PGPKeyManagementView: View {
    @Bindable var state: PGPKeyManagementState
    @Environment(\.isSettingsPageActive) private var isActive
    @State private var details: PGPKey?
    @State private var keysToDelete: [PGPKey]?
    @State private var importing = false
    @State private var generating = false

    var body: some View {
        let rows = state.filteredKeys
        let selected = rows.filter { state.selection.contains($0.id) }
        VStack(alignment: .leading, spacing: 12) {
            toolbar(selected: selected)
            searchBar
            keyTable(rows)
                .onDeleteCommand {
                    if !state.busy, !selected.isEmpty { keysToDelete = selected }
                }
            if let loadError = state.loadError {
                Label(loadError, systemImage: "exclamationmark.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            if let feedback = state.feedback {
                Label(feedback, systemImage: "checkmark.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .onChange(of: isActive, initial: true) {
            if isActive { state.refresh() }
            else { state.tablePosition.save() }
        }
        .onChange(of: rows.map(\.id), initial: true) { _, ids in state.selection.formIntersection(ids) }
        .catFileExporter($state.export) { result in
            switch result {
            case .success(let message): state.feedback = message
            case .failure(let error): state.operationError = error.localizedDescription
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let files): state.importFiles(files)
            case .failure(let error): state.operationError = error.localizedDescription
            }
        }
        .sheet(isPresented: $generating) {
            GeneratePGPKeySheet { fingerprint in
                state.search = ""
                state.filter = .all
                state.feedback = AppLocalization.localized("PGP key pair generated.")
                state.refresh(selecting: fingerprint)
            }
        }
        .sheet(item: $details) { PGPKeyDetailsSheet(key: $0) }
        .alert(Text(appLocalized: "Confirm PGP Key Deletion"), isPresented: Binding(
            get: { keysToDelete != nil },
            set: { if !$0 { keysToDelete = nil } }
        ), presenting: keysToDelete) { selected in
            Button(AppLocalization.localized("Cancel"), role: .cancel) {}
            Button(AppLocalization.localized("Delete"), role: .destructive) { state.deleteKeys(selected) }
        } message: { selected in
            Text(deletionMessage(for: selected))
        }
        .alert(Text(appLocalized: "The PGP operation failed."), isPresented: Binding(
            get: { isActive && state.operationError != nil },
            set: { if !$0 { state.operationError = nil } }
        )) {
            Button(AppLocalization.localized("OK"), role: .cancel) { state.operationError = nil }
        } message: {
            Text(state.operationError ?? "")
        }
    }

    private func toolbar(selected: [PGPKey]) -> some View {
        HStack(spacing: 8) {
            Button(AppLocalization.localized("New Key Pair…"), systemImage: "plus") {
                generating = true
            }
            .buttonStyle(.borderedProminent)
            .disabled(state.busy)
            Button(AppLocalization.localized("Import Keys…"), systemImage: "square.and.arrow.down") {
                importing = true
            }
            .disabled(state.busy)
            Spacer(minLength: 4)
            if state.busy {
                ProgressView().controlSize(.small)
                    .accessibilityLabel(AppLocalization.localized("Working…"))
            }
            if selected.count > 1 {
                exportButton(for: selected)
                    .disabled(state.busy)
                deleteButton(for: selected)
                    .labelStyle(.iconOnly)
                    .disabled(state.busy)
            } else {
                Menu {
                    keyActions(for: selected)
                } label: {
                    Label(AppLocalization.localized("Key Actions"), systemImage: "ellipsis.circle")
                        .labelStyle(.iconOnly)
                }
                .disabled(state.busy || selected.isEmpty)
            }
            Button {
                state.refresh()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .help(AppLocalization.localized("Refresh"))
            .accessibilityLabel(AppLocalization.localized("Refresh"))
            .disabled(state.busy)
        }
    }

    private var searchBar: some View {
        HStack(spacing: 12) {
            CatSearchField(title: AppLocalization.localized("Search by name, email, key ID, or fingerprint"), text: $state.search)
            Picker(AppLocalization.localized("Key Type"), selection: $state.filter) {
                ForEach(PGPKeyManagementState.KeyFilter.allCases, id: \.self) { Text(appLocalized: $0.rawValue).tag($0) }
            }
            .labelsHidden()
        }
        .disabled(state.keys.isEmpty)
    }

    private func keyTable(_ rows: [PGPKey]) -> some View {
        Table(rows, selection: $state.selection) {
            TableColumn(AppLocalization.localized("Name")) { key in
                Label(key.name, systemImage: key.hasSecret ? "key.fill" : "key")
                    .lineLimit(1)
                    .help(key.name)
                    .keyTableCell(key.id, in: state.tablePosition)
            }
            .width(min: 80, ideal: 88)
            TableColumn(AppLocalization.localized("Email")) { key in
                Text(key.email.isEmpty ? "—" : key.email).lineLimit(1).help(key.email)
            }
            .width(min: 90, ideal: 100)
            TableColumn(AppLocalization.localized("Status")) { key in
                Text(appLocalized: key.statusKey)
                    .foregroundStyle(key.validity != "valid" ? Color.red : Color.secondary)
            }
            .width(min: 55, ideal: 60)
            TableColumn(AppLocalization.localized("Valid From")) { key in
                dateCell(key.created)
            }
            .width(min: 65, ideal: 68)
            TableColumn(AppLocalization.localized("Expires")) { key in
                dateCell(key.expires, fallback: "Never")
            }
            .width(min: 65, ideal: 68)
            TableColumn(AppLocalization.localized("Key ID")) { key in
                Text(key.keyID).font(.system(.caption, design: .monospaced)).lineLimit(1).help(key.fingerprint)
            }
            .width(min: 100, ideal: 104)
        }
        .preservingKeyTablePosition(state.tablePosition)
        .contextMenu(forSelectionType: PGPKey.ID.self) { selection in
            if !state.busy {
                keyActions(for: rows.filter { selection.contains($0.id) })
            }
        } primaryAction: { selection in
            if !state.busy, selection.count == 1, let id = selection.first { details = rows.first { $0.id == id } }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay {
            if rows.isEmpty && !state.busy && state.loadError == nil {
                SettingsEmptyState(title: state.keys.isEmpty ? "No OpenPGP Keys" : "No Matching Keys", symbol: "key")
            }
        }
    }

    private func dateCell(_ date: Date?, fallback: String? = nil) -> some View {
        let value = date?.formatted(date: .numeric, time: .omitted) ?? fallback.map(AppLocalization.localized) ?? "—"
        return Text(value)
            .font(.caption)
            .lineLimit(1)
            .monospacedDigit()
            .help(value)
    }

    @ViewBuilder private func keyActions(for selected: [PGPKey]) -> some View {
        if selected.count == 1, let key = selected.first {
            Button(AppLocalization.localized("Key Details")) { details = key }
            Button(AppLocalization.localized("Copy Fingerprint")) { DesktopActions.copyText(key.fingerprint) }
        }
        if !selected.isEmpty {
            exportButton(for: selected)
            Divider()
            deleteButton(for: selected)
        }
    }

    private func exportButton(for selected: [PGPKey]) -> some View {
        let title = selected.count == 1
            ? AppLocalization.localized("Export Public Key…")
            : String(format: AppLocalization.localized("Export %lld Public Keys…"), Int64(selected.count))
        return Button(title) { state.exportKeys(selected) }
    }

    private func deleteButton(for selected: [PGPKey]) -> some View {
        let title = selected.count == 1
            ? AppLocalization.localized("Delete PGP Key…")
            : String(format: AppLocalization.localized("Delete %lld PGP Keys…"), Int64(selected.count))
        return Button(title, systemImage: "trash", role: .destructive) { keysToDelete = selected }
            .help(title)
    }

    private func deletionMessage(for selected: [PGPKey]) -> String {
        if selected.count == 1, let key = selected.first {
            let message = key.hasSecret
                ? "Delete the public and private key for %@ (%@)? Keep a backup of the private key to decrypt files encrypted with this key."
                : "Delete the public key for %@ (%@)?"
            return String(format: AppLocalization.localized(message), key.name, key.keyID)
        }
        let privateCount = selected.count(where: \.hasSecret)
        if privateCount == 0 {
            return String(format: AppLocalization.localized("Delete the %lld selected public keys?"), Int64(selected.count))
        }
        let message = "Delete the %lld selected PGP keys? This will also delete the private keys for %lld of them. Back up the private keys first so you can still decrypt your files."
        return String(format: AppLocalization.localized(message), Int64(selected.count), Int64(privateCount))
    }
}

private struct PGPKeyDetailsSheet: View {
    @Environment(\.dismiss) private var dismiss
    let key: PGPKey

    var body: some View {
        SettingsSheet(title: "Key Details", subtitle: key.name) {
            SettingsEditor {
                SettingsSection {
                    SettingsRow {
                        LabeledContent(AppLocalization.localized("Fingerprint")) {
                            Text(key.fingerprint)
                                .font(.callout.monospaced())
                                .textSelection(.enabled)
                        }
                    }
                    SettingsRow {
                        LabeledContent(AppLocalization.localized("Key Type")) {
                            Text(appLocalized: key.hasSecret ? "Public and Private Key" : "Public Key")
                        }
                    }
                    SettingsRow {
                        LabeledContent(AppLocalization.localized("Status")) {
                            Text(appLocalized: key.statusKey)
                        }
                    }
                }
                if !key.identities.isEmpty {
                    SettingsSection("User IDs") {
                        ForEach(key.identities.indices, id: \.self) { index in
                            SettingsRow { Text(key.identities[index].value).textSelection(.enabled) }
                        }
                    }
                }
            }
        } footer: {
            Button(AppLocalization.localized("Copy Fingerprint")) { DesktopActions.copyText(key.fingerprint) }
            Spacer()
            Button(AppLocalization.localized("Done")) { dismiss() }
                .keyboardShortcut(.defaultAction)
        }
        .frame(width: 620, height: 365)
    }
}
