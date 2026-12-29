import SwiftUI

typealias ArchiveExtraction = @MainActor (URL, String?) async throws -> URL

@MainActor
final class ArchiveBrowserPresenter {
    private let extractArchive: ArchiveExtraction

    init(extractArchive: @escaping ArchiveExtraction) {
        self.extractArchive = extractArchive
    }

    private var windows: [URL: UUID] = [:]

    func open(_ url: URL) {
        let key = url.standardizedFileURL
        let id = windows[key] ?? UUID()
        windows[key] = id
        ToolWindowRequests.shared.show(id: id) { [weak self, extractArchive] close in
            ArchiveBrowserWindow(url: url, extractArchive: extractArchive,
                                 openArchive: { [weak self] in self?.open($0) }, close: close)
                .onDisappear { [weak self] in self?.windows[key] = nil }
        }
    }
}

private struct ArchiveBrowserWindow: View {
    @StateObject private var model: ArchiveBrowserModel
    let openArchive: (URL) -> Void
    let close: () -> Void

    init(url: URL, extractArchive: @escaping ArchiveExtraction, openArchive: @escaping (URL) -> Void,
         close: @escaping () -> Void) {
        _model = StateObject(wrappedValue: ArchiveBrowserModel(url: url, extractArchive: extractArchive))
        self.openArchive = openArchive
        self.close = close
    }

    var body: some View {
        ArchiveBrowserView(model: model, openArchive: openArchive, close: close)
            .navigationDocument(model.url)
            .frame(minWidth: 1060, idealWidth: 1280, minHeight: 500, idealHeight: 780)
            .onDisappear { model.close() }
    }
}
