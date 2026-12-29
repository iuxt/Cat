import AppKit
import UniformTypeIdentifiers

/// SwiftUI renders symbols in the view's current appearance. Finder needs
/// concrete menu images, so defer converting the fallback until presentation.
enum FileTypeIcon {
    case image(NSImage)
    case symbol(String)

    private static let legacyNames = [
        "icon-file-json": "curlybraces",
        "icon-file-txt": "doc.text",
        "icon-file-md": "doc.richtext",
        "icon-file-docx": "doc.richtext.fill",
        "icon-file-pptx": "rectangle.on.rectangle.fill",
        "icon-file-xlsx": "tablecells",
        "document": "doc",
    ]

    static func symbolName(for name: String) -> String { legacyNames[name] ?? name }
}

/// The main queue owns the caches in each process. Worker queues only query
/// LaunchServices, returning unmodified images for the main queue to merge.
final class FileTypeIconProvider: @unchecked Sendable {
    static let shared = FileTypeIconProvider()
    private var cache: [String: NSImage] = [:]
    private var resolvedWorkspaceIcons: Set<String> = []

    private init() {}

    func clearCache() {
        cache.removeAll()
        resolvedWorkspaceIcons.removeAll()
    }

    func source(for ext: String, fallbackSymbol: String = "doc") -> FileTypeIcon {
        if let cached = cache[ext] { return .image(cached) }
        if resolvedWorkspaceIcons.insert(ext).inserted, let icon = Self.workspaceIcon(for: ext) {
            cache[ext] = icon
            return .image(icon)
        }

        // A custom image can still be stored under an old PNG name.
        if let bundle = Bundle(identifier: SharedAppGroup.hostBundleIdentifier),
           let icon = bundle.image(forResource: "icon-file-\(Self.clean(ext))") ?? bundle.image(forResource: fallbackSymbol) {
            return .image(icon)
        }
        return .symbol(FileTypeIcon.symbolName(for: fallbackSymbol))
    }

    func loadSource(for ext: String, fallbackSymbol: String) async -> FileTypeIcon? {
        if !resolvedWorkspaceIcons.contains(ext) {
            let image = await Self.loadWorkspaceIcon(for: ext)
            guard !Task.isCancelled else { return nil }
            resolvedWorkspaceIcons.insert(ext)
            if cache[ext] == nil { cache[ext] = image }
        }
        return source(for: ext, fallbackSymbol: fallbackSymbol)
    }

    nonisolated private static func clean(_ ext: String) -> String {
        ext.hasPrefix(".") ? String(ext.dropFirst()) : ext
    }

    nonisolated private static func workspaceIcon(for ext: String) -> NSImage? {
        let ext = clean(ext)
        guard !ext.isEmpty else { return nil }
        let icon = NSWorkspace.shared.icon(for: UTType(filenameExtension: ext) ?? .data)
        return icon === NSWorkspace.shared.icon(for: .data) ? nil : icon
    }

    @concurrent
    nonisolated private static func loadWorkspaceIcon(for ext: String) async -> NSImage? {
        workspaceIcon(for: ext)
    }

    func computeWorkspaceIcons(forExts exts: [String]) -> [String: NSImage] {
        var icons: [String: NSImage] = [:]
        for ext in exts { icons[ext] = Self.workspaceIcon(for: ext) }
        return icons
    }

    func mergeWarmedIcons(_ icons: [String: NSImage]) {
        for (ext, icon) in icons where cache[ext] == nil {
            cache[ext] = icon
            resolvedWorkspaceIcons.insert(ext)
        }
    }
}
