import SwiftUI
import UniformTypeIdentifiers

/// Tools that work on an explicit selection, independently of the Finder extension.
enum FileTool: String, CaseIterable {
    case openArchive = "Open Archive…"
    case compress = "Compress Files…"
    case checksums = "Calculate Checksums…"
    case encrypt = "Sign/Encrypt with PGP…"
    case verify = "Verify PGP Signature…"
    case decrypt = "Open Encrypted Files…"

    var title: String { AppLocalization.localized(rawValue) }
    var allowsMultipleSelection: Bool { self != .openArchive && self != .verify }

    var contentTypes: [UTType] {
        switch self {
        case .compress: [.item, .folder]
        case .verify: ["sig", "asc"].compactMap { UTType(filenameExtension: $0) }
        case .decrypt: PGPEncryptedFile.extensions.union(["asc"]).sorted().compactMap { UTType(filenameExtension: $0) }
        default: [.item]
        }
    }

    /// A type filter alone can't distinguish .7z.001 and .zip.001 from other
    /// volumes. Build the predicate from the same suffix list Finder uses.
    static let archiveFilter: Predicate<URL> = {
        let suffixes = ArchiveFormat.suffixes.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
        guard let pattern = try? Regex<AnyRegexOutput>("(?i)\\.(?:" + suffixes + ")\\z") else {
            return #Predicate<URL> { $0.hasDirectoryPath }
        }
        return #Predicate<URL> { url in
            url.hasDirectoryPath || url.lastPathComponent.contains(pattern)
        }
    }()
}

/// In a window SwiftUI presents a sheet. In MenuBarExtra the same control
/// presents a standalone file importer after the menu closes.
struct FileToolButton: View {
    let tool: FileTool
    var systemImage: String?
    let onSelection: ([URL]) -> Void
    @State private var choosing = false

    var body: some View {
        if tool == .openArchive {
            button.fileDialogURLEnabled(FileTool.archiveFilter)
        } else {
            button
        }
    }

    private var button: some View {
        Button {
            NSApp.activate(ignoringOtherApps: true)
            choosing = true
        } label: {
            if let systemImage {
                Label(tool.title, systemImage: systemImage)
            } else {
                Text(verbatim: tool.title)
            }
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: tool.contentTypes,
                      allowsMultipleSelection: tool.allowsMultipleSelection) { result in
            if case .success(let urls) = result, !urls.isEmpty { onSelection(urls) }
        }
        .fileDialogMessage(tool.title)
    }
}
