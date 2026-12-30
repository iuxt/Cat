import AppKit
import SwiftUI
import Testing
@testable import Cat

@MainActor
struct ArchiveOutlineInteractionTests {
    @Test func nativeTreeExpandsSelectsPreviewsAndSortsWithoutChangingSelection() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cat-outline-\(UUID())")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("temp/data/certs"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let contents = "{\n  \"server\": \"https://example.com\",\n  \"tls\": {\n    \"server_name\": \"example.com\"\n  }\n}\n"
        try Data(contents.utf8).write(to: root.appendingPathComponent("temp/data/config.json"))
        try Data("#!/bin/sh\necho hello\n".utf8).write(to: root.appendingPathComponent("temp/run.sh"))
        let archive = try await ArchiveService.perform(ArchiveRequest(operation: .zip, urls: [root.appendingPathComponent("temp")]))
        let model = ArchiveBrowserModel(url: archive)
        defer { model.close() }
        let controller = NSHostingController(rootView: ArchiveBrowserView(model: model, close: {}))
        let host = controller.view
        let window = NSWindow(contentRect: NSRect(x: -8000, y: -5000, width: 1280, height: 780),
                              styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.toolbarStyle = .unified
        window.contentViewController = controller
        window.setContentSize(NSSize(width: 1280, height: 780))
        window.orderBack(nil)
        defer { window.orderOut(nil); window.contentViewController = nil }
        try await waitUntil(host) { !model.loading && !model.entries.isEmpty && Self.outline(in: host) != nil }
        let toolbar = try #require(window.toolbar)
        let labels = toolbar.items.map(\.label)
        #expect(labels.contains(AppLocalization.localized("Refresh")))
        #expect(labels.contains(AppLocalization.localized("Verify Archive")))
        #expect(labels.contains(AppLocalization.localized("Extract Selected…")))
        #expect(window.title == archive.lastPathComponent)
        let outline = try #require(Self.outline(in: host))
        try await waitUntil(host) { outline.numberOfRows == 3 }
        let rootItem = try #require(outline.item(atRow: 0))
        #expect(outline.isItemExpanded(rootItem))
        let folder = try #require(outline.item(atRow: 1))
        outline.expandItem(folder)
        try await waitUntil(host) { outline.numberOfRows == 5 }
        let config = try #require(model.entries.first { $0.name == "config.json" })
        // The root and data directories, then certs, config.json and run.sh.
        outline.selectRowIndexes(IndexSet(integer: 3), byExtendingSelection: false)
        try await waitUntil(host) { model.previewText == contents }
        #expect(model.selection == config.id)
        #expect(model.fileCount == 2)
        #expect(model.folderCount == 3)
        let previousTree = model.outline.id
        model.sortOrder = [.init(field: .size, order: .reverse)]
        try await waitUntil(host) { model.outline.id != previousTree && outline.selectedRow >= 0 }
        #expect(model.selection == config.id)
        #expect(outline.selectedRow == 3)
        #expect(outline.isItemExpanded(outline.item(atRow: 1)))
        let scroll = try #require(outline.enclosingScrollView)
        let titles = ["Name", "Size", "Date Modified", "Kind"].map { AppLocalization.localized($0) }
        #expect(outline.tableColumns.filter { !$0.isHidden }.map(\.title) == titles)
        #expect(outline.rect(ofColumn: 3).maxX <= scroll.contentSize.width + 1)
        window.setContentSize(NSSize(width: 1060, height: 500))
        try await waitUntil(host) {
            scroll.frame.width < 600
                && outline.rect(ofColumn: 3).maxX <= scroll.contentSize.width + 1
        }

        let indices = IndexSet([1, 3])
        outline.selectRowIndexes(indices, byExtendingSelection: false)
        try await waitUntil(host) { model.selectedIDs.count == 2 && model.previewURL == nil }
        #expect(outline.selectedRowIndexes == indices)
        model.filter = .files
        try await waitUntil(host) { model.outline.children.isEmpty && model.outline.roots.count == 2 && model.previewText == contents }
        #expect(model.outline.roots.allSatisfy { !$0.isDirectory })
        model.filter = .all
        try await waitUntil(host) { !model.outline.children.isEmpty && outline.numberOfRows == 5 && outline.selectedRow == 3 }
        #expect(model.selection == config.id)
        window.makeFirstResponder(outline)
        let find = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: "f", charactersIgnoringModifiers: "f", isARepeat: false, keyCode: 3
        ))
        window.sendEvent(find)
        try await waitUntil(host) { window.firstResponder is NSTextView }
        let editor = try #require(window.firstResponder as? NSTextView)
        #expect(editor.delegate is NSSearchField)
        #expect(!editor.isAutomaticTextReplacementEnabled)
        editor.insertText("config", replacementRange: editor.selectedRange())
        try await waitUntil(host) { model.search == "config" }
        try await waitUntil(host) { model.outline.roots.map(\.name) == ["config.json"] }
        #expect(model.previewText == contents)

        window.makeFirstResponder(outline)
        #expect(window.firstResponder === outline)
        let info = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: "i", charactersIgnoringModifiers: "i", isARepeat: false, keyCode: 34
        ))
        window.sendEvent(info)
        try await waitUntil(host) { window.attachedSheet != nil }
        if let sheet = window.attachedSheet { window.endSheet(sheet) }
    }

    @Test func verificationToastPreservesOutlineLayoutAndDismisses() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cat-verification-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("notes.txt")
        try Data("Archive contents".utf8).write(to: file)
        let archive = try await ArchiveService.perform(ArchiveRequest(operation: .zip, urls: [file]))
        let model = ArchiveBrowserModel(url: archive)
        defer { model.close() }
        let host = NSHostingView(rootView: ArchiveBrowserView(model: model, close: {}))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1060, height: 500),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil }
        model.load()
        try await waitUntil(host) { !model.loading && Self.outline(in: host) != nil }
        let scroll = try #require(Self.outline(in: host)?.enclosingScrollView)
        let originalFrame = scroll.convert(scroll.bounds, to: host)

        model.verify()
        try await waitUntil(host) { model.verificationPassed && !model.verifying }
        #expect(scroll.convert(scroll.bounds, to: host) == originalFrame)
        try await waitUntil(host) { !model.verificationPassed }
        #expect(scroll.convert(scroll.bounds, to: host) == originalFrame)
    }

    static func outline(in view: NSView) -> NSOutlineView? {
        if let outline = view as? NSOutlineView { return outline }
        for child in view.subviews {
            if let outline = outline(in: child) { return outline }
        }
        return nil
    }

    private func waitUntil(_ host: NSView, sourceLocation: SourceLocation = #_sourceLocation, condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while !condition() {
            try #require(ContinuousClock.now < deadline, "Timed out waiting for archive table update", sourceLocation: sourceLocation)
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        host.layoutSubtreeIfNeeded()
    }
}

extension ArchiveOutlineInteractionTests {
    @Test func contextSelectionSearchClipboardAndReload() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cat-menu-\(UUID())")
        let folder = root.appendingPathComponent("files/sub/nested")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["first.txt", "second.txt"] {
            try Data(name.utf8).write(to: folder.appendingPathComponent(name))
        }
        let archive = try await ArchiveService.perform(.init(operation: .zip, urls: [root.appendingPathComponent("files")]))
        let model = ArchiveBrowserModel(url: archive)
        defer { model.close() }
        let host = NSHostingView(rootView: ArchiveBrowserView(model: model, close: {}))
        let window = NSWindow(contentRect: NSRect(x: -8000, y: -5000, width: 1200, height: 720),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        window.orderBack(nil)
        defer { window.orderOut(nil); window.contentView = nil }
        try await waitUntil(host) { !model.loading && !model.entries.isEmpty && Self.outline(in: host) != nil }
        let outline = try #require(Self.outline(in: host))
        func contextMenu(row: Int) throws -> NSMenu {
            let y = row < 0 ? outline.bounds.maxY - 5 : outline.rect(ofRow: row).midY
            let event = try #require(NSEvent.mouseEvent(
                with: .rightMouseDown, location: outline.convert(NSPoint(x: 45, y: y), to: nil), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ))
            let menu = try #require(outline.menu(for: event))
            menu.update()
            return menu
        }
        #expect(model.canEdit)
        let blank = try contextMenu(row: -1)
        #expect(blank.item(withTitle: AppLocalization.localized("Add Files…"))?.isEnabled == true)
        let rootMenu = try contextMenu(row: 0)
        #expect(rootMenu.item(withTitle: AppLocalization.localized("Replace File…")) == nil)
        // SwiftUI leaves the current selection alone until an action runs.
        #expect(rootMenu.item(withTitle: AppLocalization.localized("Collapse")) != nil)
        outline.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        try await waitUntil(host) { model.selectedEntry?.name == "files" }

        model.search = "txt"
        try await waitUntil(host) { model.outline.roots.count == 2 && outline.numberOfRows == 2 && model.selection == nil }
        outline.selectRowIndexes(IndexSet([0, 1]), byExtendingSelection: false)
        try await waitUntil(host) { model.selectedIDs.count == 2 }
        let multi = try contextMenu(row: 1)
        #expect(model.selectedEntries.count == 2)
        #expect(multi.item(withTitle: AppLocalization.localized("Rename Archive Item…")) == nil)
        let delete = String(format: AppLocalization.localized("Delete %lld Items from Archive…"), Int64(2))
        #expect(multi.item(withTitle: delete)?.isEnabled == true)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        model.copyFiles(to: board)
        try await waitUntil(host) { !model.extracting }
        let urls = try #require(board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])
        #expect(urls.count == 2)
        #expect(Self.outline(in: host) === outline)
        #expect(model.outline.roots.map(\.name) == ["first.txt", "second.txt"])
        model.selection = model.outline.roots.last?.id
        try await waitUntil(host) { outline.selectedRowIndexes == IndexSet(integer: 1) }
        #expect(model.selectedEntry?.name == "second.txt")
        let menu = try contextMenu(row: 0)
        #expect(menu.item(withTitle: AppLocalization.localized("Open With"))?.submenu?.items.isEmpty == false)
        #expect(menu.item(withTitle: AppLocalization.localized("Replace File…"))?.isEnabled == true)
        let show = menu.indexOfItem(withTitle: AppLocalization.localized("Show in Containing Folder"))
        try #require(show >= 0)
        menu.performActionForItem(at: show)
        try await waitUntil(host) { !model.isFiltering && outline.numberOfRows == 5 }
        #expect(model.selectedEntry?.name == "first.txt")
        #expect(outline.selectedRow == 3)
        let item = try #require(model.selectedEntry)
        model.edit(.rename(item, "renamed.txt"))
        try await waitUntil(host) { !model.busy && model.selectedEntry?.name == "renamed.txt" && model.previewText == "first.txt" }
        #expect(outline.selectedRow == 3)
        let renamed = try #require(model.selectedEntry)
        model.edit(.delete([renamed]))
        try await waitUntil(host) { !model.busy && model.fileCount == 1 && outline.numberOfRows == 4 }
        #expect(Self.outline(in: host) === outline)
        #expect(model.selectedIDs.isEmpty)
        model.close()
        for url in urls { #expect(try Data(contentsOf: url) == Data(url.lastPathComponent.utf8)) }
    }
}
