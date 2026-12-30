//
//  ActionServiceTests.swift
//  CatTests
//
//  ActionService 单测：用 mock 的 PermissionProviding / ActionStateProviding /
//  DeleteConfirmationProviding 验证授权取消、确认取消与授权→确认顺序。
//

import Foundation
import SwiftData
import Testing
@testable import Cat

@MainActor
final class ActionServiceTests {

    /// Shared ordered log so permission and confirmation mocks can record sequence.
    @MainActor
    private final class CallLog {
        var steps: [String] = []
    }

    @MainActor
    private final class MockPermission: PermissionProviding {
        var hasAccessResult = false
        var accessChecks = 0
        /// Simulates a restrictive file-access policy for failure-path tests.
        var authorizedDirs: Set<String> = []
        var promptResult: URL?
        var promptCalls: [URL] = []
        var callLog: CallLog?

        func hasAccess(to url: URL) -> Bool {
            accessChecks += 1
            return hasAccessResult || authorizedDirs.contains(url.resolvingSymlinksInPath().path)
        }
        func promptForPermission(for url: URL) async -> URL? {
            promptCalls.append(url)
            callLog?.steps.append("permission")
            if let granted = promptResult {
                authorizedDirs.insert(granted.resolvingSymlinksInPath().path)
            }
            return promptResult
        }
    }

    @MainActor
    private final class MockConfirmation: DeleteConfirmationProviding {
        var result = true
        var confirmCalls: [[String]] = []
        var callLog: CallLog?
        var duringConfirmation: (() throws -> Void)?

        func confirmArchiveDeletion(urls: [URL], extracting: Bool) -> Bool {
            confirmPermanentDelete(paths: urls.map(\.path))
        }

        func confirmPermanentDelete(paths: [String]) -> Bool {
            confirmCalls.append(paths)
            callLog?.steps.append("confirmation")
            do {
                try duringConfirmation?()
            } catch {
                Issue.record("Could not change the selection during confirmation: \(error)")
                return false
            }
            return result
        }
    }

    @MainActor
    private final class MockState: ActionStateProviding {
        var apps: [OpenWithApp] = []
        var actions: [RCAction] = []
        var newFiles: [NewFile] = []
        var cdirs: [CommonDir] = []
        var showCommonDirs = false

        func getAppItem(rid: String) -> OpenWithApp? { nil }
        func getActionItem(rid: String) -> RCAction? { actions.first { $0.id == rid } }
        func getFileType(rid: String) -> NewFile? { newFiles.first { $0.id == rid } }
    }

    @MainActor
    private final class MockChecksums: ChecksumPresenting {
        var inputs: [ChecksumInput] = []
        func show(inputs: [ChecksumInput]) { self.inputs = inputs }
    }

    @MainActor
    private final class MockArchives: ArchivePresenting {
        var requests: [ArchiveRequest] = []
        func show(requests: [ArchiveRequest]) { self.requests = requests }
    }

    @MainActor
    private final class MockPGP: PGPEncryptionPresenting {
        var selections: [[URL]] = []
        func show(files: [URL]) { selections.append(files) }
    }

    @Test func favoriteTransfersResolveOnlyEnabledDestinationsFromClickEvents() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let target = root.appendingPathComponent("favorite")
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let file = root.appendingPathComponent("notes.txt")
        try Data([3]).write(to: file)
        let state = MockState()
        state.actions = [.copyTo, .moveTo]
        state.cdirs = [CommonDir(id: "target", name: "Favorite", url: target, icon: "folder")]
        let permission = MockPermission()
        permission.hasAccessResult = true
        let service = ActionService(state: state, permission: permission, confirmation: MockConfirmation())
        let event = ClickEventPayload(itemId: RCAction.moveToID, itemType: .action,
                                      target: [file.path], trigger: .contextualItems, destinationID: "target")
        let decoded = try JSONDecoder().decode(ClickEventPayload.self, from: JSONEncoder().encode(event))
        await service.handleClickEvent(decoded)
        #expect(fm.fileExists(atPath: file.path))
        state.showCommonDirs = true
        await service.handleClickEvent(decoded)
        #expect(!fm.fileExists(atPath: file.path))
        #expect(try Data(contentsOf: target.appendingPathComponent("notes.txt")) == Data([3]))
    }

    @Test func pgpDispatchRequiresAnEnabledActionAndAFileSelection() async {
        let state = MockState()
        state.actions = [.pgpEncrypt]
        let permission = MockPermission()
        permission.hasAccessResult = true
        let pgp = MockPGP()
        let service = ActionService(state: state, permission: permission, confirmation: MockConfirmation(), pgp: pgp)
        let paths = ["/tmp/cat-pgp/a.txt", "/tmp/cat-pgp/b.txt"]
        await service.actionHandler(rid: RCAction.pgpEncryptID, target: paths, trigger: .contextualContainer)
        await service.actionHandler(rid: RCAction.pgpEncryptID, target: [], trigger: .contextualItems)
        #expect(pgp.selections.isEmpty)
        await service.actionHandler(rid: RCAction.pgpEncryptID, target: paths, trigger: .contextualItems)
        #expect(pgp.selections.map { $0.map(\.path) } == [paths])
        #expect(permission.accessChecks == 1)
        state.actions[0].enabled = false
        await service.actionHandler(rid: RCAction.pgpEncryptID, target: paths, trigger: .contextualItems)
        #expect(pgp.selections.count == 1)
    }

    @Test func newFileOpensWithItsConfiguredApplication() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("cat-created-open-\(UUID())")
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let state = MockState()
        var file = NewFile(ext: ".txt", name: "Notes", idx: 0)
        let app = root.appendingPathComponent("Editor.app")
        file.openApp = app
        state.newFiles = [file]
        let permission = MockPermission()
        permission.hasAccessResult = true
        var opened: [(URL, URL)] = []
        let service = ActionService(state: state, permission: permission, confirmation: MockConfirmation(),
                                    openCreatedFile: { opened.append(($0, $1)) })
        await service.createFile(rid: file.id, target: [root.path])
        let result = try #require(opened.first)
        #expect(opened.count == 1)
        #expect(result.1 == app)
        #expect(result.0.deletingLastPathComponent().path == root.path)
        #expect(fm.fileExists(atPath: result.0.path))
        #expect(result.0.pathExtension == "txt")
    }

    @Test func batchAuthorizationChecksSharedDirectoryOnceAndDoesNotCacheAcrossActions() async {
        let permission = MockPermission()
        permission.hasAccessResult = true
        let checksums = MockChecksums()
        let service = ActionService(state: MockState(), permission: permission, confirmation: MockConfirmation(), checksums: checksums)
        let paths = (0..<1000).map { "/tmp/cat-batch/file-\($0)" }
        await service.showChecksums(paths)
        #expect(permission.accessChecks == 1)
        #expect(checksums.inputs.count == paths.count)
        #expect(checksums.inputs.allSatisfy { $0.error == nil })
        permission.hasAccessResult = false
        await service.showChecksums(paths)
        #expect(permission.accessChecks == 2)
        #expect(permission.promptCalls.count == 1)
        #expect(checksums.inputs.allSatisfy { $0.error != nil })
    }

    @Test func productionPolicyProcessesUnregisteredFoldersWithoutFolderGrants() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("unregistered.txt")
        try Data("direct access".utf8).write(to: file)
        let permission = PermissionService()
        #expect(permission.hasAccess(to: root))
        #expect(permission.hasAccess(toResolvedURL: root))
        #expect(await permission.promptForPermission(for: root) == nil)
        let checksums = MockChecksums()
        let service = ActionService(state: MockState(), permission: permission,
                                    confirmation: MockConfirmation(), checksums: checksums)
        await service.showChecksums([file.path])
        #expect(checksums.inputs.count == 1)
        #expect(checksums.inputs.first?.error == nil)
        await service.hideFilesAndDirs([file.path], trigger: .contextualItems)
        #expect(try URL(fileURLWithPath: file.path).resourceValues(forKeys: [.isHiddenKey]).isHidden == true)
        await service.unhideFilesAndDirs([file.path], trigger: .contextualItems)
        #expect(try URL(fileURLWithPath: file.path).resourceValues(forKeys: [.isHiddenKey]).isHidden == false)
        await service.deleteFilesAndDirs([file.path], trigger: .contextualItems)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test(arguments: ["report%20.txt", "literal%2F.txt", "100%25.txt", "中文%20.txt"])
    func deletionPreservesLiteralPercentNames(name: String) async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("cat-literal-delete-\(UUID())")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let selected = root.appendingPathComponent(name)
        let other = root.appendingPathComponent(try #require(name.removingPercentEncoding))
        try fm.createDirectory(at: other.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("selected".utf8).write(to: selected)
        let otherContents = Data("unselected".utf8)
        try otherContents.write(to: other)
        let permission = MockPermission()
        permission.hasAccessResult = true
        let confirmation = MockConfirmation()
        let service = ActionService(state: MockState(), permission: permission, confirmation: confirmation)
        await service.deleteFilesAndDirs([selected.path], trigger: .contextualItems)
        #expect(!fm.fileExists(atPath: selected.path))
        #expect(try Data(contentsOf: other) == otherContents)
        #expect(confirmation.confirmCalls == [[selected.path]])
    }

    @Test func hidingAndNewFileTargetsPreserveLiteralNames() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("cat-literal-target-\(UUID())")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let literal = root.appendingPathComponent("literal%20.txt")
        let other = root.appendingPathComponent("literal .txt")
        try Data().write(to: literal)
        try Data().write(to: other)
        let permission = MockPermission()
        permission.hasAccessResult = true
        let service = ActionService(state: MockState(), permission: permission, confirmation: MockConfirmation())
        await service.hideFilesAndDirs([literal.path], trigger: .contextualItems)
        #expect(try URL(fileURLWithPath: literal.path).resourceValues(forKeys: [.isHiddenKey]).isHidden == true)
        #expect(try URL(fileURLWithPath: other.path).resourceValues(forKeys: [.isHiddenKey]).isHidden == false)
        await service.unhideFilesAndDirs([literal.path], trigger: .contextualItems)
        #expect(try URL(fileURLWithPath: literal.path).resourceValues(forKeys: [.isHiddenKey]).isHidden == false)
        let literalDirectory = root.appendingPathComponent("folder%2Fname")
        try fm.createDirectory(at: literalDirectory, withIntermediateDirectories: false)
        #expect(await service.targetDirectoryForNewFile([literalDirectory.path]) == literalDirectory.path)
        #expect(await service.targetDirectoryForNewFile([literal.path]) == root.path)
    }

    private func temporarySelection(_ names: [String], in root: URL) throws -> [String] {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        return try names.map {
            let file = root.appendingPathComponent($0)
            try Data().write(to: file)
            return file.path
        }
    }

    @Test func destructiveShortcutsRequireConsentEvenWithOptionPressed() async throws {
        let permission = MockPermission()
        permission.hasAccessResult = true
        let state = MockState()
        let confirmation = MockConfirmation()
        confirmation.result = false
        let archives = MockArchives()
        let service = ActionService(state: state, permission: permission, confirmation: confirmation, archives: archives)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let targets = try temporarySelection(["one.zip", "two.zip"], in: root)
        for action in RCAction.all where RCAction.destructiveArchiveIDs.contains(action.id) {
            #expect(!action.enabled)
            state.actions = [action]
            confirmation.confirmCalls = []
            await service.actionHandler(rid: action.id, target: targets, trigger: .contextualItems)
            #expect(confirmation.confirmCalls.isEmpty)
            state.actions[0].enabled = true
            await service.actionHandler(rid: action.id, target: targets, trigger: .contextualItems, optionKeyPressed: true)
            #expect(confirmation.confirmCalls == [targets])
            #expect(archives.requests.isEmpty)
        }
    }

    @Test func archiveDispatchKeepsLiteralNamesAndRejectsEmptySpaceMenus() async {
        let permission = MockPermission()
        permission.hasAccessResult = true
        let archives = MockArchives()
        let state = MockState()
        state.actions = [.compress, .compressZip, .compressTarGzip, .extract]
        let service = ActionService(state: state, permission: permission, confirmation: MockConfirmation(), archives: archives)
        await service.actionHandler(rid: "compress-zip", target: ["/tmp/literal%20.txt"], trigger: .contextualContainer)
        #expect(archives.requests.isEmpty)
        await service.actionHandler(rid: "compress-zip", target: ["/tmp/literal%20.txt"], trigger: .contextualItems)
        #expect(archives.requests.first?.urls.first?.lastPathComponent == "literal%20.txt")
        #expect(archives.requests.first?.operation == .zip)
        #expect(archives.requests.first?.error == nil)
        await service.actionHandler(rid: "compress", target: ["/tmp/literal%20.txt"], trigger: .contextualItems)
        #expect(archives.requests.first?.operation == .compress)
    }

    @Test func browserExtractionWritesContentsWithoutPresentingAnotherWindow() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("cat-silent-extract-\(UUID())")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let source = root.appendingPathComponent("literal%20.txt")
        let contents = Data("background extraction".utf8)
        try contents.write(to: source)
        let archive = try await ArchiveService.perform(ArchiveRequest(operation: .tarGzip, urls: [source]))
        let permission = MockPermission()
        permission.hasAccessResult = true
        let archives = MockArchives()
        let service = ActionService(state: MockState(), permission: permission, confirmation: MockConfirmation(), archives: archives)

        let output = try await service.extractArchive(archive)
        #expect(try Data(contentsOf: output.appendingPathComponent(source.lastPathComponent)) == contents)
        #expect(fm.fileExists(atPath: archive.path))
        #expect(permission.promptCalls.isEmpty)
        #expect(archives.requests.isEmpty)

        await #expect(throws: (any Error).self) {
            try await service.extractArchive(root.appendingPathComponent("missing.zip"))
        }
        #expect(permission.promptCalls.isEmpty)
        #expect(archives.requests.isEmpty)
    }

    @Test func browserExtractionPromptsAndReportsMissingPermission() async {
        let permission = MockPermission()
        let archives = MockArchives()
        let service = ActionService(state: MockState(), permission: permission, confirmation: MockConfirmation(), archives: archives)
        await #expect(throws: CocoaError.self) {
            try await service.extractArchive(URL(fileURLWithPath: "/tmp/denied/archive.zip"))
        }
        #expect(permission.promptCalls.count == 1)
        #expect(archives.requests.isEmpty)
    }

    @Test func separateZIPActionCreatesIndependentArchivesAndContinuesAfterFailure() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("cat-separate-\(UUID())")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let file = root.appendingPathComponent("literal%20.txt")
        let folder = root.appendingPathComponent("folder")
        try Data("file contents".utf8).write(to: file)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        try Data("nested contents".utf8).write(to: folder.appendingPathComponent("nested.txt"))
        let existing = root.appendingPathComponent("literal%20.txt.zip")
        let existingContents = Data("existing archive".utf8)
        try existingContents.write(to: existing)

        let permission = MockPermission()
        permission.hasAccessResult = true
        let archives = MockArchives()
        let state = MockState()
        state.actions = [.compressZipSeparately]
        let service = ActionService(state: state, permission: permission, confirmation: MockConfirmation(), archives: archives)
        let target = [root.appendingPathComponent("missing.txt").path, file.path, folder.path]
        for trigger in [MenuTrigger.contextualContainer, .toolbar, .contextualSidebar] {
            await service.actionHandler(rid: "compress-zip-separately", target: target, trigger: trigger)
            #expect(archives.requests.isEmpty)
        }
        await service.actionHandler(rid: "compress-zip-separately", target: [], trigger: .contextualItems)
        #expect(archives.requests.isEmpty)
        await service.actionHandler(rid: "compress-zip-separately", target: target, trigger: .contextualItems)

        let model = ArchiveViewModel(requests: archives.requests, compressionSettings: ArchiveCompressionSettings())
        model.start()
        let deadline = ContinuousClock.now + .seconds(15)
        while model.isRunning && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        defer { model.cancel() }
        #expect(!model.isRunning)
        try #require(model.rows.count == 3)
        #expect(model.rows[0].error != nil)
        let fileZIP = try #require(model.rows[1].output)
        let folderZIP = try #require(model.rows[2].output)
        #expect(fileZIP == root.appendingPathComponent("literal%20.txt (2).zip"))
        #expect(folderZIP == root.appendingPathComponent("folder.zip"))
        #expect(try Data(contentsOf: existing) == existingContents)
        for (archive, expectedPath, contents) in [(fileZIP, "literal%20.txt", "file contents"), (folderZIP, "folder/nested.txt", "nested contents")] {
            let output = try await ArchiveService.perform(ArchiveRequest(operation: .extract, urls: [archive]))
            #expect(try String(contentsOf: output.appendingPathComponent(expectedPath), encoding: .utf8) == contents)
            #expect(try fm.contentsOfDirectory(atPath: output.path).count == 1)
        }
    }

    @Test func separateZIPAuthorizationFailureAffectsOnlyItsDirectory() async throws {
        let permission = MockPermission()
        let allowed = URL(fileURLWithPath: "/tmp/allowed")
        permission.authorizedDirs = [allowed.resolvingSymlinksInPath().path]
        let archives = MockArchives()
        let state = MockState()
        state.actions = [.compressZipSeparately]
        let service = ActionService(state: state, permission: permission, confirmation: MockConfirmation(), archives: archives)
        await service.actionHandler(rid: "compress-zip-separately",
                                    target: ["/tmp/denied/a.txt", "/tmp/denied/b.txt", allowed.appendingPathComponent("c.txt").path],
                                    trigger: .contextualItems)
        #expect(permission.promptCalls.count == 1)
        try #require(archives.requests.count == 3)
        #expect(archives.requests[0].error != nil)
        #expect(archives.requests[1].error != nil)
        #expect(archives.requests[2].error == nil)
    }

    @Test func replacingASourceInsideTheConfirmationDialogPreventsDeletion() async throws {
        let permission = MockPermission()
        permission.hasAccessResult = true
        let confirmation = MockConfirmation()
        let archives = MockArchives()
        let service = ActionService(state: MockState(), permission: permission, confirmation: confirmation, archives: archives)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("original.txt")
        try Data("one".utf8).write(to: file)
        confirmation.duringConfirmation = { try Data("two".utf8).write(to: file, options: .atomic) }
        await service.showArchives([file.path], operation: .zip, deletesSourcesAfterSuccess: true)
        let request = try #require(archives.requests.first)
        await #expect(throws: ArchiveSourceSnapshot.Failure.changed) { try await ArchiveService.perform(request) }
        #expect(try String(contentsOf: file, encoding: .utf8) == "two")
    }

    @Test func fastZipCompatibleCompressionShortcutsDispatchFormatSeparationAndDeletion() async throws {
        let permission = MockPermission()
        permission.hasAccessResult = true
        let archives = MockArchives()
        let state = MockState()
        state.actions = [
            .compressSevenZip, .compressSevenZipSeparately,
            .compressZipAndDelete, .compressSevenZipAndDelete,
            .compressZipSeparatelyAndDelete, .compressSevenZipSeparatelyAndDelete,
        ]
        for index in state.actions.indices { state.actions[index].enabled = true }
        let service = ActionService(state: state, permission: permission,
                                    confirmation: MockConfirmation(), archives: archives)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let targets = try temporarySelection(["first.txt", "second.txt"], in: root)

        await service.actionHandler(rid: "compress-7z", target: targets, trigger: .contextualItems)
        #expect(archives.requests.count == 1)
        #expect(archives.requests[0].operation == .sevenZip)
        #expect(archives.requests[0].urls.count == 2)
        #expect(!archives.requests[0].deletesSourcesAfterSuccess)

        await service.actionHandler(rid: "compress-7z-separately", target: targets, trigger: .contextualItems)
        #expect(archives.requests.count == 2)
        #expect(archives.requests.allSatisfy { $0.operation == .sevenZip && $0.urls.count == 1 })

        let deleteActions: [(String, ArchiveOperation, Bool)] = [
            ("compress-zip-and-delete", .zip, false),
            ("compress-7z-and-delete", .sevenZip, false),
            ("compress-zip-separately-and-delete", .zip, true),
            ("compress-7z-separately-and-delete", .sevenZip, true),
        ]
        for (id, operation, separately) in deleteActions {
            await service.actionHandler(rid: id, target: targets, trigger: .contextualItems)
            #expect(archives.requests.count == (separately ? 2 : 1))
            #expect(archives.requests.allSatisfy {
                $0.error == nil && $0.operation == operation && $0.deletesSourcesAfterSuccess
                    && $0.urls.count == (separately ? 1 : 2)
            })
        }
    }

    @Test func cancelledArchiveAuthorizationPromptsOnceAndFailsWholeCompression() async {
        let permission = MockPermission()
        let archives = MockArchives()
        let service = ActionService(state: MockState(), permission: permission, confirmation: MockConfirmation(), archives: archives)
        await service.showArchives(["/tmp/a.txt", "/tmp/b.txt"], operation: .tarGzip)
        #expect(permission.promptCalls.count == 1)
        #expect(archives.requests.count == 1)
        #expect(archives.requests.first?.urls.count == 2)
        #expect(archives.requests.first?.error != nil)
    }

    @Test(arguments: [ArchiveOperation.encryptedZip, .encryptedSevenZip])
    func encryptedArchiveActionsDispatchToPasswordWindow(operation: ArchiveOperation) async {
        let permission = MockPermission()
        permission.hasAccessResult = true
        let archives = MockArchives()
        let state = MockState()
        state.actions = [.compressEncryptedZip, .compressEncryptedSevenZip]
        let service = ActionService(state: state, permission: permission, confirmation: MockConfirmation(), archives: archives)
        await service.actionHandler(rid: operation.rawValue, target: ["/tmp/file.txt"], trigger: .contextualItems)
        #expect(archives.requests.count == 1)
        #expect(archives.requests.first?.operation == operation)
        #expect(archives.requests.first?.error == nil)
    }

    @Test(arguments: [ArchiveOperation.extract, .extractAndDelete])
    func unrelatedArchivePermissionDoesNotAllowExtraction(operation: ArchiveOperation) async {
        let permission = MockPermission()
        permission.promptResult = URL(fileURLWithPath: "/unrelated")
        let archives = MockArchives()
        let service = ActionService(state: MockState(), permission: permission, confirmation: MockConfirmation(), archives: archives)
        await service.showArchives(["/tmp/a.zip", "/tmp/b.tar.gz"], operation: operation)
        #expect(permission.promptCalls.count == 1)
        #expect(archives.requests.count == 2)
        #expect(archives.requests.allSatisfy { $0.error != nil })
    }

    @Test(arguments: [ArchiveOperation.extract, .extractAndDelete, .autoExtract])
    func extractionDispatchesEachArchiveOnlyFromSelectionMenus(operation: ArchiveOperation) async throws {
        let permission = MockPermission()
        permission.hasAccessResult = true
        let archives = MockArchives()
        let state = MockState()
        state.actions = RCAction.all.filter { $0.id == operation.rawValue }
        state.actions[0].enabled = true
        let service = ActionService(state: state, permission: permission, confirmation: MockConfirmation(), archives: archives)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let target = try temporarySelection(["literal%20.zip", "other.7z"], in: root)
        for trigger in [MenuTrigger.contextualContainer, .toolbar, .contextualSidebar] {
            await service.actionHandler(rid: operation.rawValue, target: target, trigger: trigger)
            #expect(archives.requests.isEmpty)
        }
        await service.actionHandler(rid: operation.rawValue, target: target, trigger: .contextualItems)
        #expect(archives.requests.map(\.urls) == target.map { [URL(fileURLWithPath: $0)] })
        #expect(archives.requests.allSatisfy { $0.operation == operation && $0.error == nil })
    }

    @Test func checksumActionKeepsLiteralPercentPathsAndRequestsPermission() async {
        let permission = MockPermission()
        permission.promptResult = URL(fileURLWithPath: "/tmp")
        let checksums = MockChecksums()
        let state = MockState()
        state.actions = [.checksum]
        let service = ActionService(state: state, permission: permission, confirmation: MockConfirmation(), checksums: checksums)

        await service.actionHandler(rid: "checksum", target: ["/tmp/literal%20.txt"], trigger: .contextualItems)

        #expect(permission.promptCalls.count == 1)
        #expect(checksums.inputs.first?.url.lastPathComponent == "literal%20.txt")
        #expect(checksums.inputs.first?.error == nil)
    }

    @Test func cancelledChecksumAuthorizationIsReportedWithoutRepeatedPrompts() async {
        let permission = MockPermission()
        let checksums = MockChecksums()
        let service = ActionService(state: MockState(), permission: permission, confirmation: MockConfirmation(), checksums: checksums)

        await service.showChecksums(["/tmp/a.txt", "/tmp/b.txt"])

        #expect(permission.promptCalls.count == 1)
        #expect(checksums.inputs.count == 2)
        #expect(checksums.inputs.allSatisfy { $0.error != nil })
    }

    @Test func unrelatedChecksumAuthorizationDoesNotAllowReading() async {
        let permission = MockPermission()
        permission.promptResult = URL(fileURLWithPath: "/unrelated")
        let checksums = MockChecksums()
        let service = ActionService(state: MockState(), permission: permission, confirmation: MockConfirmation(), checksums: checksums)

        await service.showChecksums(["/tmp/a.txt"])

        #expect(checksums.inputs.first?.error != nil)
    }

    private func makeTempFile() throws -> (dir: URL, file: URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("cat-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("dummy.txt")
        try Data("x".utf8).write(to: file)
        return (dir, file)
    }

    @Test func deleteIsSkippedWhenAuthorizationIsCancelled() async throws {
        let (dir, file) = try makeTempFile()
        defer { try? FileManager.default.removeItem(at: dir) }

        let permission = MockPermission()
        permission.hasAccessResult = false
        permission.promptResult = nil
        let confirmation = MockConfirmation()
        let service = ActionService(state: MockState(), permission: permission, confirmation: confirmation)

        await service.deleteFilesAndDirs([file.path], trigger: .contextualItems)

        #expect(FileManager.default.fileExists(atPath: file.path))
        #expect(confirmation.confirmCalls.isEmpty)
    }

    @Test func deleteProceedsWhenAuthorizationGranted() async throws {
        let (dir, file) = try makeTempFile()
        defer { try? FileManager.default.removeItem(at: dir) }

        let permission = MockPermission()
        permission.hasAccessResult = false
        permission.promptResult = file.deletingLastPathComponent()
        let confirmation = MockConfirmation()
        let service = ActionService(state: MockState(), permission: permission, confirmation: confirmation)

        await service.deleteFilesAndDirs([file.path], trigger: .contextualItems)

        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(confirmation.confirmCalls == [[file.path]])
    }

    @Test func deleteIsSkippedWhenUserCancelsConfirmation() async throws {
        let (dir, file) = try makeTempFile()
        defer { try? FileManager.default.removeItem(at: dir) }

        let permission = MockPermission()
        permission.hasAccessResult = true
        let confirmation = MockConfirmation()
        confirmation.result = false
        let service = ActionService(state: MockState(), permission: permission, confirmation: confirmation)

        await service.deleteFilesAndDirs([file.path], trigger: .contextualItems)

        #expect(FileManager.default.fileExists(atPath: file.path))
        #expect(confirmation.confirmCalls.count == 1)
        #expect(confirmation.confirmCalls[0] == [file.path])
    }

    @Test(arguments: [false, true])
    func changedSelectionDuringConfirmationStopsTheEntireDeletion(addChild: Bool) async throws {
        let fm = FileManager.default
        let (dir, unchanged) = try makeTempFile()
        defer { try? fm.removeItem(at: dir) }
        let folder = dir.appendingPathComponent("folder", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        let original = folder.appendingPathComponent("report.txt")
        let old = dir.appendingPathComponent("previous.txt")
        let new = addChild ? folder.appendingPathComponent("new.txt") : original
        try Data("old".utf8).write(to: original)
        let confirmation = MockConfirmation()
        confirmation.duringConfirmation = {
            if !addChild { try fm.moveItem(at: original, to: old) }
            try Data("new".utf8).write(to: new)
        }
        var errors: [String] = []
        let service = ActionService(state: MockState(), permission: PermissionService(), confirmation: confirmation,
                                    showFileFailureAlert: { errors.append($0) })
        let paths = [unchanged.path, addChild ? folder.path : original.path]
        await service.deleteFilesAndDirs(paths, trigger: .contextualItems)

        #expect(confirmation.confirmCalls == [paths])
        #expect(errors == [FileDeletionSnapshot.Failure.changed.localizedDescription])
        #expect(try Data(contentsOf: unchanged) == Data("x".utf8))
        #expect(try Data(contentsOf: addChild ? original : old) == Data("old".utf8))
        #expect(try Data(contentsOf: new) == Data("new".utf8))
    }

    @Test func deleteFolderRemovesRecordedLinksAndLeavesTheirExternalTargets() async throws {
        let fm = FileManager.default
        let (dir, external) = try makeTempFile()
        defer { try? fm.removeItem(at: dir) }
        let folder = dir.appendingPathComponent("folder", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        try fm.createSymbolicLink(at: folder.appendingPathComponent("sym"), withDestinationURL: external)
        for name in ["first", "second"] {
            try fm.linkItem(at: external, to: folder.appendingPathComponent(name))
        }
        let confirmation = MockConfirmation()
        let service = ActionService(state: MockState(), permission: PermissionService(), confirmation: confirmation,
                                    showFileFailureAlert: { Issue.record("Unexpected deletion failure: \($0)") })
        await service.deleteFilesAndDirs([folder.path], trigger: .contextualItems)
        #expect(!fm.fileExists(atPath: folder.path))
        #expect(try Data(contentsOf: external) == Data("x".utf8))
    }

    @Test func missingItemStopsDeletionBeforeConfirmation() async throws {
        let (dir, file) = try makeTempFile()
        defer { try? FileManager.default.removeItem(at: dir) }
        let confirmation = MockConfirmation()
        var errors: [String] = []
        let service = ActionService(state: MockState(), permission: PermissionService(), confirmation: confirmation,
                                    showFileFailureAlert: { errors.append($0) })
        await service.deleteFilesAndDirs([file.path, dir.appendingPathComponent("missing").path], trigger: .contextualItems)
        #expect(confirmation.confirmCalls.isEmpty)
        #expect(errors.count == 1)
        #expect(try Data(contentsOf: file) == Data("x".utf8))
    }

    @Test func deleteProceedsWhenUserConfirms() async throws {
        let (dir, file) = try makeTempFile()
        defer { try? FileManager.default.removeItem(at: dir) }

        let permission = MockPermission()
        permission.hasAccessResult = true
        let confirmation = MockConfirmation()
        confirmation.result = true
        let service = ActionService(state: MockState(), permission: permission, confirmation: confirmation)

        await service.deleteFilesAndDirs([file.path], trigger: .contextualItems)

        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(confirmation.confirmCalls.count == 1)
    }

    @Test(arguments: [true, false])
    func unknownDeletionTriggerIsRejectedBeforeDispatch(option: Bool) {
        let event = """
        {"itemId":"delete-direct","itemType":"action","target":["/tmp/ignored"],
         "trigger":"unknown","optionKeyPressed":\(option)}
        """
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(ClickEventPayload.self, from: Data(event.utf8))
        }
    }

    @Test(arguments: [MenuTrigger.contextualSidebar, .contextualContainer], [true, false])
    func unrelatedSelectionsCannotBeDeleted(trigger: MenuTrigger, option: Bool) async throws {
        let (dir, file) = try makeTempFile()
        defer { try? FileManager.default.removeItem(at: dir) }
        let permission = MockPermission()
        permission.hasAccessResult = true
        let confirmation = MockConfirmation()
        let state = MockState()
        state.actions = [.deleteDirect]
        let service = ActionService(state: state, permission: permission, confirmation: confirmation)

        await service.handleClickEvent(ClickEventPayload(itemId: "delete-direct", itemType: .action,
                                                        target: [file.path], trigger: trigger, optionKeyPressed: option))
        #expect(FileManager.default.fileExists(atPath: file.path))
        #expect(permission.accessChecks == 0)
        #expect(confirmation.confirmCalls.isEmpty)
    }

    @Test(arguments: [MenuTrigger.contextualItems, .toolbar])
    func optionClickSkipsConfirmation(trigger: MenuTrigger) async throws {
        let (dir, file) = try makeTempFile()
        defer { try? FileManager.default.removeItem(at: dir) }

        let permission = MockPermission()
        permission.hasAccessResult = true
        let confirmation = MockConfirmation()
        let state = MockState()
        state.actions = [.deleteDirect]
        let service = ActionService(state: state, permission: permission, confirmation: confirmation)

        await service.handleClickEvent(ClickEventPayload(itemId: "delete-direct", itemType: .action,
                                                        target: [file.path], trigger: trigger, optionKeyPressed: true))

        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(confirmation.confirmCalls.isEmpty)
    }

    @Test func authorizationIsRequestedBeforeConfirmation() async throws {
        let (dir, file) = try makeTempFile()
        defer { try? FileManager.default.removeItem(at: dir) }

        let log = CallLog()
        let permission = MockPermission()
        permission.hasAccessResult = false
        permission.promptResult = file.deletingLastPathComponent()
        permission.callLog = log
        let confirmation = MockConfirmation()
        confirmation.result = true
        confirmation.callLog = log
        let service = ActionService(state: MockState(), permission: permission, confirmation: confirmation)

        await service.deleteFilesAndDirs([file.path], trigger: .contextualItems)

        #expect(log.steps == ["permission", "confirmation"])
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(confirmation.confirmCalls.count == 1)
        #expect(confirmation.confirmCalls[0] == [file.path])
    }


    @Test func deleteIsSkippedWhenPromptGrantsUnrelatedDirectory() async throws {
        let (dir, file) = try makeTempFile()
        defer { try? FileManager.default.removeItem(at: dir) }

        let unrelated = FileManager.default.temporaryDirectory
            .appendingPathComponent("cat-unrelated-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: unrelated, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: unrelated) }

        let permission = MockPermission()
        permission.hasAccessResult = false
        permission.promptResult = unrelated   // 面板返回了无关目录 → 目标目录仍未授权
        let confirmation = MockConfirmation()
        let service = ActionService(state: MockState(), permission: permission, confirmation: confirmation)

        await service.deleteFilesAndDirs([file.path], trigger: .contextualItems)

        #expect(FileManager.default.fileExists(atPath: file.path))
        #expect(confirmation.confirmCalls.isEmpty)
    }

    @Test func confirmationOnlySeesAuthorizedPaths() async throws {
        let (dirA, fileA) = try makeTempFile()
        let (dirB, fileB) = try makeTempFile()
        defer {
            try? FileManager.default.removeItem(at: dirA)
            try? FileManager.default.removeItem(at: dirB)
        }

        let permission = MockPermission()
        permission.authorizedDirs = [dirA.resolvingSymlinksInPath().path]
        permission.promptResult = nil          // B 的授权被取消 → B 在确认之前出局
        let confirmation = MockConfirmation()  // result 默认 true
        let service = ActionService(state: MockState(), permission: permission, confirmation: confirmation)

        await service.deleteFilesAndDirs([fileA.path, fileB.path], trigger: .contextualItems)

        #expect(!FileManager.default.fileExists(atPath: fileA.path))
        #expect(FileManager.default.fileExists(atPath: fileB.path))
        #expect(permission.promptCalls.count == 1)          // 非死字段：只为 B 弹了一次
        #expect(confirmation.confirmCalls == [[fileA.path]]) // 确认框只拿到已授权子集
    }

    @Test(arguments: ["/Applications/Safari.app", "/Applications/literal%20%2F.app"])
    func appEntityPersistsOpensNewInstanceAndLiteralPaths(path: String) throws {
        let container = try ModelContainer(
            for: AppEntity.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext

        var app = OpenWithApp(appURL: URL(fileURLWithPath: path))
        app.opensNewInstance = true
        context.insert(AppEntity(from: app, sortOrder: 0))
        try context.save()

        let fetched = try context.fetch(FetchDescriptor<AppEntity>())
        #expect(fetched.first?.opensNewInstance == true)
        #expect(fetched.first?.url.path == path)
    }

    @Test func fileTemplateSurvivesSaveAndReload() throws {
        let container = try SharedDataManager.makeInMemoryContainer()
        let service = ConfigService(modelContext: container.mainContext)
        var file = NewFile(ext: ".txt", name: "Template", idx: 0, id: "stable-template-id")
        file.template = URL(fileURLWithPath: "/tmp/template with spaces.txt")
        file.openApp = URL(fileURLWithPath: "/Applications/TextEdit.app")
        try service.save(AppConfigData(newFiles: [file]))

        for _ in 0..<2 {
            let loaded = try #require(service.load().newFiles.first)
            #expect(loaded.id == file.id)
            #expect(loaded.template == file.template)
            #expect(loaded.openApp == file.openApp)
            try service.save(AppConfigData(newFiles: [loaded]))
        }
    }

    @Test func visibilityActionsOnlyRunFromItemsAndContainerMenus() async {
        #expect(FinderActionTargets.canSetHidden(trigger: .contextualItems))
        #expect(FinderActionTargets.canSetHidden(trigger: .contextualContainer))
        let permission = MockPermission()
        let service = ActionService(state: MockState(), permission: permission, confirmation: MockConfirmation())
        for trigger in [MenuTrigger.toolbar, .contextualSidebar] {
            #expect(!FinderActionTargets.canSetHidden(trigger: trigger))
            await service.hideFilesAndDirs(["/tmp/ignored"], trigger: trigger)
            await service.unhideFilesAndDirs(["/tmp/ignored"], trigger: trigger)
        }
        #expect(permission.accessChecks == 0)
    }

    @Test func unhideProcessesAllSelectedItemsWithoutChangingTheirChildren() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("cat-unhide-selection-\(UUID())")
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let first = root.appendingPathComponent("first.txt")
        let folder = root.appendingPathComponent("folder")
        let child = folder.appendingPathComponent("child.txt")
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        try Data().write(to: first)
        try Data().write(to: child)
        for var url in [first, folder, child] {
            var values = URLResourceValues(); values.isHidden = true
            try url.setResourceValues(values)
        }
        let permission = MockPermission()
        permission.authorizedDirs.insert(root.resolvingSymlinksInPath().path)
        let service = ActionService(state: MockState(), permission: permission, confirmation: MockConfirmation())
        await service.unhideFilesAndDirs([first.path, folder.path], trigger: .contextualItems)
        #expect(try URL(fileURLWithPath: first.path).resourceValues(forKeys: [.isHiddenKey]).isHidden == false)
        #expect(try URL(fileURLWithPath: folder.path).resourceValues(forKeys: [.isHiddenKey]).isHidden == false)
        #expect(try URL(fileURLWithPath: child.path).resourceValues(forKeys: [.isHiddenKey]).isHidden == true)
        #expect(permission.promptCalls.isEmpty)

        permission.authorizedDirs.insert(folder.resolvingSymlinksInPath().path)
        await service.unhideFilesAndDirs([folder.path], trigger: .contextualContainer)
        #expect(try URL(fileURLWithPath: child.path).resourceValues(forKeys: [.isHiddenKey]).isHidden == false)
    }

}
