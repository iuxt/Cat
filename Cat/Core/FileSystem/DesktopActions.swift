import AppKit

/// Commands that target Finder or the pasteboard directly, including when
/// the command comes from the extension and no view has keyboard focus.
@MainActor
enum DesktopActions {
    static func copyText(_ text: String, to pasteboard: NSPasteboard = .general) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    static func reveal(_ urls: [URL]) {
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }
}
