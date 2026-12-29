import AppKit
import CoreServices
import Observation
import SwiftUI
import UniformTypeIdentifiers

nonisolated struct FileAssociationFormat: Identifiable, Sendable {
    let id: String
    let typeID: String
    let filenameExtensions: Set<String>

    init(id: String, typeID: String, filenameExtensions: Set<String>? = nil) {
        self.id = id
        self.typeID = typeID
        self.filenameExtensions = filenameExtensions ?? [id.lowercased()]
    }

    static let archives: [Self] = [
        Self(id: "ZIP", typeID: "public.zip-archive"),
        Self(id: "7Z", typeID: "org.7-zip.7-zip-archive"),
        Self(id: "RAR", typeID: "com.rarlab.rar-archive"),
        Self(id: "TAR", typeID: "public.tar-archive"),
        Self(id: "TGZ", typeID: "org.gnu.gnu-zip-tar-archive"),
    ]
    static let pgp: [Self] = [
        Self(id: ".pgp, .gpg", typeID: PGPEncryptedFile.typeID, filenameExtensions: PGPEncryptedFile.extensions)
    ]

    var contentTypes: Set<UTType> {
        // A declared archive type can exist without matching regular files.
        // Use Finder's effective type for both assignment and verification.
        var types: Set<UTType> = []
        for ext in filenameExtensions {
            guard let type = UTType(filenameExtension: ext, conformingTo: .data), !type.isDynamic else { return [] }
            types.insert(type)
        }
        return types
    }

    @concurrent
    static func associatedFormats(_ formats: [Self], bundleID: String) async -> Set<String> {
        Set(formats.filter { format in
            let types = format.contentTypes
            return !types.isEmpty && types.allSatisfy { type in
                guard let handler = LSCopyDefaultRoleHandlerForContentType(type.identifier as CFString, .viewer)?.takeRetainedValue() else { return false }
                return (handler as String).caseInsensitiveCompare(bundleID) == .orderedSame
            }
        }.map(\.id))
    }
}

@available(macOS 27, *)
struct FileAssociationSettingsView: View {
    let title: String
    let footer: String
    let formats: [FileAssociationFormat]
    let state: FileAssociationState
    @Environment(\.isSettingsPageActive) private var isActive
    @Environment(\.controlActiveState) private var windowState

    var body: some View {
        SettingsSection(title: title) {
            if formats.count > 1, let associated = state.associated, associated.count < formats.count {
                Button(AppLocalization.localized("Associate Selected Formats"), systemImage: "link") {
                    state.associate(state.selected, in: formats)
                }
                .buttonStyle(.borderedProminent)
                .disabled(state.selected.isEmpty || state.associating)
            }
        } content: {
            if let associated = state.associated {
                ForEach(formats) { format in
                    SettingsRow {
                        Text(verbatim: format.id)
                            .accessibilityHidden(true)
                        Spacer()
                        if associated.contains(format.id) {
                            Label(AppLocalization.localized("Associated"), systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.secondary)
                                .accessibilityLabel(format.id + " · " + AppLocalization.localized("Associated"))
                        } else if formats.count == 1 {
                            Button(AppLocalization.localized("Set as Default"), systemImage: "link") {
                                state.associate([format.id], in: formats)
                            }
                            .buttonStyle(.borderedProminent)
                            .accessibilityLabel(format.id + " · " + AppLocalization.localized("Set as Default"))
                            .disabled(state.associating)
                        } else {
                            Toggle(format.id, isOn: Binding(
                                get: { state.selected.contains(format.id) },
                                set: { if $0 { state.selected.insert(format.id) } else { state.selected.remove(format.id) } }
                            ))
                            .labelsHidden()
                            .toggleStyle(.checkbox)
                            .disabled(state.associating)
                        }
                    }
                }
            }
            if state.associating || state.associated == nil {
                SettingsRow {
                    ProgressView().controlSize(.small)
                    Text(appLocalized: "Working on settings…")
                }
            }
            if let result = state.result {
                SettingsRow { Text(result).font(.callout).textSelection(.enabled) }
            }
        }
        .task(id: isActive ? windowState : nil) {
            if isActive && !state.associating { await state.refresh(formats) }
        }
        VStack(alignment: .leading, spacing: 5) {
            Text(appLocalized: footer)
            if state.associated?.isEmpty == false {
                Text(appLocalized: "To change the default app, select a file in Finder, open Get Info and choose Open With → Change All.")
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
}

@MainActor @Observable
final class FileAssociationState {
    var selected: Set<String> = []
    private(set) var associated: Set<String>?
    private(set) var associating = false
    private(set) var result: String?

    func refresh(_ formats: [FileAssociationFormat]) async {
        let formats = await FileAssociationFormat.associatedFormats(formats, bundleID: Bundle.main.bundleIdentifier ?? "")
        guard !Task.isCancelled else { return }
        if associated != formats { result = nil }
        associated = formats
        selected.subtract(formats)
    }

    func associate(_ selection: Set<String>, in formats: [FileAssociationFormat]) {
        guard !associating else { return }
        associating = true
        result = nil
        Task {
            var failures: [String] = []
            var updated: Set<String> = []
            for format in formats where selection.contains(format.id) {
                let types = format.contentTypes
                guard !types.isEmpty else { failures.append(format.id); continue }
                var failed = false
                for type in types.sorted(by: { $0.identifier < $1.identifier }) {
                    do {
                        try await NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpen: type)
                    } catch {
                        failed = true
                        failures.append(format.id + ": " + error.localizedDescription)
                    }
                }
                if !failed { updated.insert(format.id) }
            }
            await refresh(formats)
            // An accepted request is not sufficient: verify the effective handler.
            failures += updated.subtracting(associated ?? []).sorted()
            associating = false
            result = failures.isEmpty ? AppLocalization.localized("File associations updated.")
                : AppLocalization.localized("Some file associations could not be updated:") + "\n" + failures.joined(separator: "\n")
        }
    }
}
