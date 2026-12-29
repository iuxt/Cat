import AppKit
import SwiftUI
import Testing
@testable import Cat

@MainActor
struct SettingsWindowLifetimeTests {
    // Exercise the real hosting view without making a test window key or
    // depending on which app happens to cover it during a test run.
    private final class TestWindow: NSWindow {
        var exposed = false
        override var isVisible: Bool { exposed }
        override var occlusionState: NSWindow.OcclusionState { exposed ? .visible : [] }

        func setExposed(_ value: Bool) {
            exposed = value
            NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: self)
        }
    }

    private final class Probe {
        var session: UUID?
        var visible = false
    }

    private struct Page: View {
        let probe: Probe
        @State private var session = UUID()
        @Environment(\.isSettingsWindowVisible) private var visible

        var body: some View {
            Color.clear
                .onChange(of: visible, initial: true) {
                    probe.session = session
                    probe.visible = visible
                }
                .onDisappear { probe.session = nil }
        }
    }

    @Test func coveringPausesUpdatesAndClosingReleasesPagesUntilReopen() async throws {
        let window = TestWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                                styleMask: [.borderless], backing: .buffered, defer: false)
        window.identifier = NSUserInterfaceItemIdentifier(SettingsWindow.windowID)
        let probe = Probe()
        let host = NSHostingView(rootView: SettingsWindowContent { Page(probe: probe) })
        window.contentView = host
        defer {
            window.exposed = false
            window.contentView = nil
        }

        func waitFor(_ condition: () -> Bool) async throws {
            for _ in 0..<60 {
                host.layoutSubtreeIfNeeded()
                if condition() { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            Issue.record("Settings content did not follow its window's visibility")
        }

        try await waitFor { probe.session != nil && !probe.visible }
        let session = try #require(probe.session)
        window.setExposed(true)
        try await waitFor { probe.visible }
        window.setExposed(false)
        try await waitFor { !probe.visible }
        window.setExposed(true)
        try await waitFor { probe.visible }
        #expect(probe.session == session)

        NotificationCenter.default.post(name: NSWindow.willCloseNotification, object: window)
        window.setExposed(false)
        try await waitFor { probe.session == nil }
        window.setExposed(true)
        try await waitFor { probe.session != nil && probe.visible }
        #expect(probe.session != session)
    }
}
