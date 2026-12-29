import SwiftUI

@MainActor
protocol ArchivePresenting: AnyObject {
    func show(requests: [ArchiveRequest])
}

@MainActor
final class ArchiveWindowPresenter: ArchivePresenting {
    func show(requests: [ArchiveRequest]) {
        guard !requests.isEmpty else { return }
        let model = ArchiveViewModel(requests: requests)
        let configuration = model.rows.contains { $0.needsConfiguration }
        ToolWindowRequests.shared.show { close in
            ArchiveWindow(model: model, configuration: configuration, close: close)
        }
    }
}

private struct ArchiveWindow: View {
    @ObservedObject var model: ArchiveViewModel
    let configuration: Bool
    let close: () -> Void

    private var title: String {
        guard model.isRunning else { return "Archives" }
        let operation = model.rows.first(where: \.isRunning)?.request.operation ?? model.rows.first?.request.operation
        return operation?.isExtraction == true ? "Extracting…" : "Processing archive…"
    }

    var body: some View {
        let compact = model.isRunning || model.shouldCloseAutomatically
        let configuring = !compact && model.pendingRow?.needsConfiguration == true
        let available = max(280, (NSScreen.main?.visibleFrame.height ?? 800) - 60)
        ArchiveView(model: model, maximumContentHeight: available, close: close,
                    minimumContentWidth: configuration ? 400 : 500)
            .frame(minWidth: configuration ? 400 : 500, idealWidth: configuration ? 400 : 520,
                   maxWidth: configuration ? 400 : .infinity,
                   idealHeight: configuring ? nil : model.preferredWindowHeight)
            .frame(height: compact ? 80 : configuration && !configuring ? model.preferredWindowHeight : nil)
            .navigationTitle(Text(appLocalized: title))
            .windowResizeBehavior(configuration ? .disabled : .automatic)
            .windowResizeAnchor(.top)
            .onChange(of: model.shouldCloseAutomatically) { if model.shouldCloseAutomatically { close() } }
            // Updating an idle form during dismissal would resize the closing window.
            .onDisappear { if model.isRunning { model.cancel() } }
    }
}
