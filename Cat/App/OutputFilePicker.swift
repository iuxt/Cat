import AppKit
import UniformTypeIdentifiers

/// Select a future destination without creating, replacing or moving any file.
/// Signing and encryption still require a separate confirmation in the tool.
@MainActor
enum OutputFilePicker {
    static func choose(suggested: URL, onSelection: @escaping (URL) -> Void) {
        guard let window = NSApp.keyWindow else { return }
        let panel = NSSavePanel()
        panel.title = AppLocalization.localized("Output File")
        panel.directoryURL = suggested.deletingLastPathComponent()
        panel.nameFieldStringValue = suggested.lastPathComponent
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        if let type = UTType(filenameExtension: suggested.pathExtension) {
            panel.allowedContentTypes = [type]
        }
        panel.beginSheetModal(for: window) { response in
            if response == .OK, let url = panel.url {
                onSelection(url.pathExtension.caseInsensitiveCompare(suggested.pathExtension) == .orderedSame
                    ? url : url.appendingPathExtension(suggested.pathExtension))
            }
        }
    }
}
