import SwiftUI
import Testing
@testable import Cat

@MainActor
@Suite(.serialized)
struct ToolWindowTests {
    private func waitFor(sourceLocation: SourceLocation = #_sourceLocation, _ condition: () -> Bool) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        Issue.record("The requested tool windows did not reach the expected state.", sourceLocation: sourceLocation)
    }

    @Test func simultaneousRequestsReuseAnOpenDocumentAndDismissOnlyTheirOwnWindow() async throws {
        let id = UUID()
        let firstTitle = id.uuidString
        let secondTitle = UUID().uuidString
        let requests = ToolWindowRequests.shared
        var dismissFirst: (() -> Void)?
        func windows(_ title: String) -> [NSWindow] {
            NSApp.windows.filter { $0.isVisible && $0.title == title }
        }
        defer { (windows(firstTitle) + windows(secondTitle)).forEach { $0.close() } }
        requests.show(id: id) { close in
            Text(firstTitle).frame(width: 430, height: 150)
                .navigationTitle(firstTitle)
                .onAppear { dismissFirst = close }
        }
        requests.show { _ in
            Text(secondTitle).frame(width: 460, height: 170).navigationTitle(secondTitle)
        }
        try await waitFor { windows(firstTitle).count == 1 && windows(secondTitle).count == 1 && dismissFirst != nil }
        let first = try #require(windows(firstTitle).first)
        requests.show(id: id) { _ in EmptyView() }
        try await Task.sleep(for: .milliseconds(150))
        #expect(windows(firstTitle) == [first])
        dismissFirst?()
        try await waitFor { !first.isVisible }
        #expect(windows(secondTitle).count == 1)
    }

    @Test func fileActivityDismissesAfterWorkThrows() async throws {
        let title = AppLocalization.localized("Working on files…")
        let existing = Set(NSApp.windows)
        var activity: NSWindow?
        do {
            try await FileActionActivity.perform {
                try await waitFor {
                    activity = NSApp.windows.first { !existing.contains($0) && $0.isVisible && $0.title == title }
                    return activity != nil
                }
                throw CancellationError()
            }
        } catch is CancellationError {}
        let window = try #require(activity)
        defer { if window.isVisible { window.close() } }
        try await waitFor { !window.isVisible }
    }

    @Observable fileprivate final class Confirmation {
        var prompt: CatDialog?
        var accepted = false
    }

    private struct ConfirmationView: View {
        @Bindable var state: Confirmation
        let title: String

        var body: some View {
            Text(title).frame(width: 450, height: 240)
                .navigationTitle(title)
                .catDialog($state.prompt) { state.accepted = true }
        }
    }

    @Test func dismissingAConfirmationSheetDoesNotConfirmOrCloseItsParent() async throws {
        let id = UUID()
        let title = id.uuidString
        let state = Confirmation()
        ToolWindowRequests.shared.show(id: id) { _ in
            ConfirmationView(state: state, title: title)
        }
        try await waitFor { NSApp.windows.contains { $0.isVisible && $0.title == title } }
        let window = try #require(NSApp.windows.first { $0.title == title })
        defer { window.close() }
        // Exercise the sheet's actual shortcuts. Ending an AppKit sheet
        // directly skips SwiftUI's action and its presentation binding.
        for (key, keyCode) in [("\r", UInt16(36)), ("\u{1b}", UInt16(53))] {
            state.prompt = AlertDeleteConfirmation.archiveDialog(
                urls: [URL(fileURLWithPath: "/tmp/example.txt")], extracting: false
            )
            try await waitFor { window.attachedSheet?.isVisible == true }
            let sheet = try #require(window.attachedSheet)
            try await Task.sleep(for: .milliseconds(240))
            let event = try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: sheet.windowNumber,
                context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: keyCode
            ))
            sheet.sendEvent(event)
            try await waitFor { state.prompt == nil && window.attachedSheet == nil }
            #expect(!state.accepted)
            #expect(window.isVisible)
        }
    }
}
