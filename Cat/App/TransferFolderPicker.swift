import SwiftUI
import UniformTypeIdentifiers

/// Finder can request a destination with no open windows. MenuBarExtra's
/// content remains mounted even when its status item is hidden. Present one
/// import at a time so a second command never redirects an earlier transfer.
@MainActor @Observable
final class TransferFolderPicker {
    private struct Request {
        let id = UUID()
        let title: String
        let reply: CheckedContinuation<URL?, Never>
    }

    private var requests: [Request] = []
    var isPresented = false
    var title: String { requests.first?.title ?? "" }
    var requestID: UUID? { requests.first?.id }

    func choose(title: String) async -> URL? {
        await withCheckedContinuation { continuation in
            requests.append(Request(title: title, reply: continuation))
            if requests.count == 1 { present() }
        }
    }

    private func present() {
        NSApp.activate(ignoringOtherApps: true)
        isPresented = true
    }

    func finish(_ id: UUID?, folder: URL?) {
        guard let id, id == requestID else { return }
        isPresented = false
        requests.removeFirst().reply.resume(returning: folder)
        guard !requests.isEmpty else { return }
        // Let the previous presentation dismiss before reopening its binding.
        Task { @MainActor in
            await Task.yield()
            if !requests.isEmpty { present() }
        }
    }
}

extension View {
    func transferFolderPicker(_ picker: TransferFolderPicker) -> some View {
        @Bindable var picker = picker
        let id = picker.requestID
        return fileImporter(isPresented: $picker.isPresented, allowedContentTypes: [.folder],
                            allowsMultipleSelection: false) { result in
            picker.finish(id, folder: try? result.get().first)
        } onCancellation: {
            picker.finish(id, folder: nil)
        }
        .fileDialogMessage(picker.title)
    }
}
