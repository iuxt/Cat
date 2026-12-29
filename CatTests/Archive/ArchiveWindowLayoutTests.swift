import AppKit
import SwiftUI
import Testing
@testable import Cat

@MainActor
@Suite(.serialized)
struct ArchiveWindowLayoutTests {
    private func nextWindow(after previous: Set<Int>) async throws -> NSWindow {
        for _ in 0..<120 {
            if let window = NSApp.windows.first(where: {
                !previous.contains($0.windowNumber) && $0.isVisible && $0.title == AppLocalization.localized("Archives")
            }) { return window }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw CocoaError(.fileNoSuchFile, userInfo: [NSLocalizedDescriptionKey: "Archive window did not open"])
    }

    @Test func closingConfigurationWindowPreservesItsFrame() async throws {
        let previous = Set(NSApp.windows.map(\.windowNumber))
        let presenter = ArchiveWindowPresenter()
        presenter.show(requests: [.init(operation: .compress, urls: [URL(fileURLWithPath: "/tmp/example.txt")])])
        let window = try await nextWindow(after: previous)
        defer { window.orderOut(nil) }
        try await settle(window)
        let frame = window.frame

        window.performClose(nil)
        try await settle(window)
        #expect(!window.isVisible)
        #expect(window.frame == frame)

        // Once the original request is released, an unrelated request
        // must not collapse the old window during its final layout.
        let otherTitle = UUID().uuidString
        ToolWindowRequests.shared.show { _ in
            Text(otherTitle).frame(width: 450, height: 220).navigationTitle(otherTitle)
        }
        defer { NSApp.windows.first { $0.title == otherTitle }?.close() }
        try await settle(window)

        #expect(NSApp.windows.contains { $0.title == otherTitle && $0.isVisible })
        #expect(!window.isVisible)
        #expect(window.frame == frame)
        withExtendedLifetime(presenter) {}
    }

    @Test func customWindowCannotBeManuallyResized() async throws {
        let previous = Set(NSApp.windows.map(\.windowNumber))
        let presenter = ArchiveWindowPresenter()
        presenter.show(requests: [.init(operation: .compress, urls: [URL(fileURLWithPath: "/tmp/example.txt")])])
        let window = try await nextWindow(after: previous)
        defer { window.performClose(nil) }
        try await settle(window)
        #expect(!window.styleMask.contains(.resizable))
        #expect(abs(window.contentLayoutRect.width - 400) <= 1)
        #expect(window.contentLayoutRect.height > 350)
        #expect(window.frame.height <= (window.screen?.visibleFrame.height ?? 10000) + 1)
        let toolbar = try #require(window.toolbar)
        #expect(toolbar.isVisible)
        #expect(!toolbar.items.isEmpty)
        // The format picker must be directly accessible without opening the overflow menu.
        #expect(toolbar.visibleItems == toolbar.items)
        withExtendedLifetime(presenter) {}
    }

    @Test func formatAndValidationChangesResizeContentWithinScreenLimit() async throws {
        let model = ArchiveViewModel(requests: [.init(operation: .compress, urls: [URL(fileURLWithPath: "/tmp/example.txt")])])
        defer { model.cancel() }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 500),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: AnyView(EmptyView()))
        window.contentView = host
        defer { window.orderOut(nil); window.contentView = nil }
        var heights: [CGFloat] = []
        for format in [ArchiveCompressionFormat.zip, .sevenZip, .dmg] {
            var form = ArchiveFormState()
            form.format = format
            let root = ArchiveView(model: model, maximumContentHeight: 700, close: {}, minimumContentWidth: 400, form: form)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                    window.setContentSize(NSSize(width: 400, height: ceil($0)))
                }
            host.rootView = AnyView(root.id(UUID()))
            try await settle(window)
            heights.append(window.contentLayoutRect.height)
            #expect(window.contentLayoutRect.height >= 350)
            #expect(window.contentLayoutRect.height <= 701)
        }
        #expect(heights[1] > heights[0])
        var expanded = ArchiveFormState()
        expanded.format = .sevenZip
        expanded.volumeSizeText = "invalid volume"
        expanded.password = "password"
        expanded.confirmation = "different"
        host.rootView = AnyView(ArchiveView(model: model, maximumContentHeight: 450, close: {}, minimumContentWidth: 400, form: expanded)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                window.setContentSize(NSSize(width: 400, height: ceil($0)))
            }
            .id(UUID()))
        try await settle(window)
        #expect(window.contentLayoutRect.height <= 451)
        #expect(window.contentLayoutRect.height >= 449)
    }

    private func settle(_ window: NSWindow) async throws {
        for _ in 0..<12 {
            window.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(25))
        }
    }
}
