import Combine
import SwiftUI

/// Finder and file-open callbacks have no SwiftUI environment. Queue their
/// requests until the scene can service them, even when the menu is hidden.
/// Only opaque IDs cross the scene boundary. Never serialize a file operation
/// or replay one through macOS window restoration.
@MainActor
final class ToolWindowRequests: ObservableObject {
    static let shared = ToolWindowRequests()
    private var contents: [UUID: (@escaping () -> Void) -> AnyView] = [:]
    private var pending: [UUID] = []
    private var shouldActivate = false
    @Published private(set) var generation = 0

    func show<Content: View>(id: UUID = UUID(), activate: Bool = true,
                             @ViewBuilder content: @escaping (@escaping () -> Void) -> Content) {
        if contents[id] == nil {
            contents[id] = { close in AnyView(content(close)) }
        }
        if !pending.contains(id) { pending.append(id) }
        shouldActivate = shouldActivate || activate
        generation += 1
    }

    fileprivate func openPending(using openWindow: OpenWindowAction) {
        let ids = pending
        pending.removeAll()
        for id in ids where contents[id] != nil { openWindow(id: ToolWindows.id, value: id) }
        if shouldActivate { NSApp.activate(ignoringOtherApps: true) }
        shouldActivate = false
    }

    fileprivate func content(for id: UUID, close: @escaping () -> Void) -> AnyView? {
        contents[id]?(close)
    }

    fileprivate func remove(_ id: UUID) { contents[id] = nil }
}

struct ToolWindows: Scene {
    fileprivate static let id = "cat-file-tool"
    @StateObject private var requests = ToolWindowRequests.shared
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some Scene {
        WindowGroup("Cat", id: Self.id, for: UUID.self) { $id in
            if let id {
                let content = requests.content(for: id) {
                    dismissWindow(id: Self.id, value: id)
                }
                ToolWindowContent(content: content)
                    .id(id)
                    .onDisappear { requests.remove(id) }
            }
        }
        .commandsRemoved()
        .handlesExternalEvents(matching: [])
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        .windowResizability(.contentSize)
        .windowToolbarStyle(.unified)
        .defaultWindowPlacement { content, _ in
            WindowPlacement(.center, size: content.sizeThatFits(.unspecified))
        }
        .onChange(of: requests.generation, initial: true) {
            requests.openPending(using: openWindow)
        }
    }
}

/// The registry can forget a request on disappearance, before the system
/// finishes closing its window. Keep the original view for the lifetime of
/// that scene so opening another tool cannot replace it with an empty view.
private struct ToolWindowContent: View {
    @State var content: AnyView?

    var body: some View { content }
}
