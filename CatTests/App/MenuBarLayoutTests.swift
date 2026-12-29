import AppKit
import SwiftData
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import Cat

@MainActor
struct MenuBarLayoutTests {
    @Test func mainIconHasAnExplicitMenuBarSize() {
        let view = NSHostingView(rootView: CatMenuBarLabel())
        #expect(view.fittingSize == NSSize(width: 20, height: 20))
    }

    @Test func menuBarAssetHasNativeStatusBarSize() throws {
        let image = try #require(NSImage(named: "MenuBar"))
        #expect(image.size == NSSize(width: 20, height: 20))
        #expect(image.isTemplate)
    }

    @Test func nativeMenuUsesShortcutsAndShowsOnlyEnabledNonemptyFolders() throws {
        let suite = "cat-menu-test-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let container = try SharedDataManager.makeInMemoryContainer()
        let state = AppState(configService: ConfigService(modelContext: ModelContext(container)), menuDefaults: defaults)
        let runtime = RCRuntime(state: state, inputMethods: InputMethodService(defaults: defaults))
        func makeMenu() -> NSMenu {
            let menu = NSHostingMenu(rootView: MenuBarView(runtime: runtime))
            menu.update()
            return menu
        }
        let folderTitle = AppLocalization.localized("Common Dir")
        state.showCommonDirs = true
        let menu = makeMenu()
        #expect(menu.item(withTitle: folderTitle) == nil)
        #expect(menu.item(withTitle: FileTool.openArchive.title)?.keyEquivalent == "o")
        #expect(menu.item(withTitle: AppLocalization.localized("Settings…"))?.keyEquivalent == ",")
        #expect(menu.item(withTitle: AppLocalization.localized("Quit"))?.keyEquivalent == "q")
        for tool in FileTool.allCases {
            #expect(menu.item(withTitle: tool.title) != nil)
        }
        state.addCommonDirectory(CommonDir(id: "a", name: "Example", url: URL(fileURLWithPath: "/tmp"), icon: "folder"))
        let populated = makeMenu()
        let submenu = try #require(populated.item(withTitle: folderTitle)?.submenu)
        #expect(submenu.items.map(\.title) == ["Example"])
        state.showCommonDirs = false
        #expect(makeMenu().item(withTitle: folderTitle) == nil)
    }

    @Test func filePickersMatchTheirOperations() throws {
        for tool in FileTool.allCases {
            #expect(tool.contentTypes.contains(.folder) == (tool == .compress))
            #expect(tool.allowsMultipleSelection == (tool != .openArchive && tool != .verify))
            switch tool {
            case .verify, .decrypt:
                let extensions = tool == .verify ? ["sig", "asc"] : ["pgp", "gpg", "asc"]
                let types = try extensions.map { ext in try #require(UTType(filenameExtension: ext)) }
                #expect(Set(tool.contentTypes) == Set(types))
            default:
                #expect(tool.contentTypes.contains(.item))
            }
        }
    }

    @Test func archivePickerAllowsNavigationAndRecognizesCompoundExtensions() throws {
        let filter = FileTool.archiveFilter
        let folder = URL(fileURLWithPath: "/tmp/example", isDirectory: true)
        #expect(try filter.evaluate(folder))
        for suffix in ArchiveFormat.suffixes {
            for name in ["example." + suffix, "中文." + suffix.uppercased()] {
                #expect(try filter.evaluate(folder.appendingPathComponent(name)))
            }
        }
        for name in ["example.001", "example.7z.002", "example.zip.002", "example.txt", "example.zip.txt", "example"] {
            #expect(try !filter.evaluate(folder.appendingPathComponent(name)))
        }
    }

    @Test func pendingTransfersHaveIndependentDestinations() async throws {
        let picker = TransferFolderPicker()
        let first = Task { await picker.choose(title: "First") }
        for _ in 0..<50 where !picker.isPresented { await Task.yield() }
        let firstID = try #require(picker.requestID)
        let second = Task { await picker.choose(title: "Second") }
        await Task.yield()
        #expect(picker.title == "First")
        picker.finish(firstID, folder: nil)
        #expect(await first.value == nil)
        for _ in 0..<50 where !picker.isPresented { await Task.yield() }
        let secondID = try #require(picker.requestID)
        #expect(picker.title == "Second")
        #expect(firstID != secondID)
        picker.finish(firstID, folder: URL(filePath: "/tmp/stale"))
        #expect(picker.requestID == secondID)
        let chosen = URL(filePath: "/tmp/target")
        picker.finish(secondID, folder: chosen)
        #expect(await second.value == chosen)
        #expect(!picker.isPresented)
        #expect(picker.requestID == nil)
    }
}
