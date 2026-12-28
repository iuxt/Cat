import AppKit

/// Finder and external editors must still see their copies after the preview window closes.
@MainActor
final class ArchiveExternalCopies: NSObject {
    enum Failure: LocalizedError {
        case clipboard
        nonisolated var errorDescription: String? { AppLocalization.localized("Could not copy files. Please try again.") }
    }

    static let shared = ArchiveExternalCopies()
    private var directories = Set<URL>()

    override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(cleanUp),
                                               name: NSApplication.willTerminateNotification, object: nil)
    }

    func keep(_ directory: URL, pasteboard: NSPasteboard? = nil) {
        directories.insert(directory)
        guard let pasteboard else { return }
        let version = pasteboard.changeCount
        Task {
            repeat { try? await Task.sleep(for: .seconds(15)) } while pasteboard.changeCount == version && !Task.isCancelled
            // Allow a paste already in progress to finish reading its sources.
            try? await Task.sleep(for: .seconds(300))
            await ArchivePreparedPreview.removeDirectory(directory)
            directories.remove(directory)
        }
    }

    @objc private func cleanUp() {
        for directory in directories { try? FileManager.default.removeItem(at: directory) }
        directories.removeAll()
    }
}
