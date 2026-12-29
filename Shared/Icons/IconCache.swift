import SwiftUI

/// Keep application icons at their native resolution. SwiftUI sizes each copy
/// for its row, including when the window moves between displays.
@MainActor
final class IconCache {
    static let shared = IconCache()

    private var images: [URL: Image] = [:]
    private init() {}

    func loadIcon(for url: URL) async -> Image {
        if let cached = images[url] { return cached }
        let image = await Self.workspaceIcon(for: url)
        if !Task.isCancelled { images[url] = image }
        return image
    }

    @concurrent
    nonisolated private static func workspaceIcon(for url: URL) async -> Image {
        Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
    }

    func clearCache() { images.removeAll() }
}
