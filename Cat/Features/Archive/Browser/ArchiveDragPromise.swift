import Foundation
import UniformTypeIdentifiers

extension ArchiveBrowserModel {
    func addDroppedFiles(_ urls: [URL], to folder: String) {
        guard canEdit, !urls.isEmpty, urls.allSatisfy(\.isFileURL) else { return }
        edit(.add(urls, to: folder))
    }

    /// SwiftUI converts a table row's file representation into a Finder file
    /// promise. Don't extract or capture the password until the receiver asks.
    func dragProvider(for entry: ArchiveEntry) -> NSItemProvider? {
        guard canDrag(entry) else { return nil }
        var path = entry.normalizedPath
        while let slash = path.lastIndex(of: "/") {
            path.removeSubrange(slash...)
            if selectedFolderPaths.contains(path) { return nil }
        }

        let provider = NSItemProvider()
        provider.suggestedName = entry.name
        let type: UTType = entry.isDirectory ? .folder : .data
        provider.registerFileRepresentation(forTypeIdentifier: type.identifier, fileOptions: [], visibility: .all) { [weak self] deliver in
            let progress = Progress(totalUnitCount: 1)
            let task = Task {
                do {
                    guard let self else { throw CancellationError() }
                    try Task.checkCancellation()
                    let manager = FileManager.default
                    let directory = manager.temporaryDirectory.appendingPathComponent("cat-promise-\(UUID())", isDirectory: true)
                    try manager.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
                    // Without .openInPlace the provider copies before deliver returns.
                    defer { try? manager.removeItem(at: directory) }
                    let file = directory.appendingPathComponent(entry.name, isDirectory: entry.isDirectory)
                    try await self.extractDraggedEntry(entry, to: file)
                    try Task.checkCancellation()
                    deliver(file, false, nil)
                    progress.completedUnitCount = 1
                } catch { deliver(nil, false, error) }
            }
            progress.cancellationHandler = { task.cancel() }
            return progress
        }
        return provider
    }
}
