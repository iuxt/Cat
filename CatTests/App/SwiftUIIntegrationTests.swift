import SwiftUI
import Testing
@testable import Cat

@MainActor
struct SwiftUIIntegrationTests {
    @Test func archiveConfirmationShowsOnlyFirstFivePathsAndExplicitlyNamesDeletion() {
        let files = (1...7).map { URL(fileURLWithPath: "/tmp/archive-\($0).7z") }
        for extracting in [false, true] {
            let dialog = AlertDeleteConfirmation.archiveDialog(urls: files, extracting: extracting)
            #expect(dialog.cancel == AppLocalization.localized("Cancel"))
            #expect(dialog.button == AppLocalization.localized(extracting ? "Extract and Delete Archive" : "Compress and Delete"))
            for (index, file) in files.enumerated() {
                #expect(dialog.message.contains(file.path) == (index < 5))
            }
            #expect(dialog.message.contains(String(format: AppLocalization.localized("...and %lld more"), Int64(2))))
            #expect(dialog.message.contains(AppLocalization.localized("All parts of split archives will also be deleted.")) == extracting)
            #expect(dialog.message.hasSuffix(AppLocalization.localized("This cannot be undone and will not move items to Trash.")))
        }
    }

    @Test func unsupportedMessagesReportToPresentingSettingsPage() async throws {
        let unknown = URL(fileURLWithPath: "/tmp/\(UUID().uuidString).unsupported")
        var notices: [CatDialog] = []
        await PGPDecryptionWindowPresenter().openMessages([unknown]) { notices.append($0) }
        let notice = try #require(notices.first)
        #expect(notices.count == 1)
        #expect(notice.cancel == nil)
        #expect(notice.message == unknown.lastPathComponent)
    }

    @Test func fallbackSymbolsAndFileImagesRespectTheirSource() async throws {
        #expect(FileTypeIcon.symbolName(for: "icon-file-json") == "curlybraces")
        #expect(FileTypeIcon.symbolName(for: "custom") == "custom")
        #expect(FileTypeIcon.symbol("doc.text").swiftUIImage == Image(systemName: "doc.text"))
        #expect(FileTypeIcon.symbol("unavailable.\(UUID().uuidString)").swiftUIImage == Image(systemName: "doc"))

        let ext = UUID().uuidString
        let icon = NSImage(size: CGSize(width: 72, height: 72))
        let provider = FileTypeIconProvider.shared
        provider.mergeWarmedIcons([ext: icon])
        let source = try #require(await provider.loadSource(for: ext, fallbackSymbol: "doc"))
        guard case .image(let original) = source else {
            Issue.record("A cached file icon should take precedence over a fallback symbol")
            return
        }
        #expect(original === icon)
        #expect(original.size == CGSize(width: 72, height: 72))
    }

    @Test func explicitCopyUsesPlainTextAndReplacesThePreviousContents() {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.setString("previous", forType: .string)
        DesktopActions.copyText("some/path\n另一路径", to: pasteboard)
        #expect(pasteboard.string(forType: .string) == "some/path\n另一路径")
    }
}
